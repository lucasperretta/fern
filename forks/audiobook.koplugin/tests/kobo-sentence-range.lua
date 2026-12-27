-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua forks/audiobook.koplugin/focusdim.lua
-- covers: forks/audiobook.koplugin/highlightmanager.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- needs: zip unzip
-- Which letters are highlighted for a narrated sentence: from its id in the book to the first and last letter on
-- the page, on the small made-up book. The renderer is a model of what CREngine answers about a chapter's text
-- (kobo-cue-end asks the real one); the timing, the ids and the search are the plugin's own.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
T.koreader()
T.module("audiobook_gettext", function(s) return s end)
T.module("ui/widget/infomessage", {})
package.loaded.logger.warn = function() end -- the plugin's log
local Book = T.use("book")

-- The renderer: every piece of text of the book's documents in order, at CREngine's own addresses,
-- /body/DocFragment[n]/body/p[2]/span/text().offset, with an index where a name repeats in its parent. An id of
-- document n is known as "_doc_fragment_<n-1>_ id".
local function renderer(documents)
    local nodes, ids, by_path = {}, {}, {}
    local function chars(text)
        local list = {}
        for char in text:gmatch("[^\128-\191][\128-\191]*") do list[#list + 1] = char end
        return list
    end
    for n, html in ipairs(documents) do
        html = html:match("(<body.*</body>)")
        local root = { path = ("/body/DocFragment[%d]"):format(n), children = {}, counts = {} }
        local stack = { root }
        local function add(name)
            local parent = stack[#stack]
            parent.counts[name] = (parent.counts[name] or 0) + 1
            local child = { name = name, number = parent.counts[name], parent = parent, children = {}, counts = {} }
            parent.children[#parent.children + 1] = child
            return child
        end
        for before, tag in (html .. "<>"):gmatch("([^<]*)<([^>]*)>") do
            if before:gsub("\n", "") ~= "" then
                add("text()").text = before:gsub("&amp;", "&")
            end
            if tag:sub(1, 1) == "/" then stack[#stack] = nil
            elseif tag ~= "" then
                local element = add(tag:match("^%w+"))
                element.id = tag:match('%f[%w]id="([^"]+)"')
                if tag:sub(-1) ~= "/" then stack[#stack + 1] = element end
            end
        end
        local function address(element)
            for _, child in ipairs(element.children) do
                child.path = element.path .. "/" .. child.name
                    .. (element.counts[child.name] > 1 and "[" .. child.number .. "]" or "")
                if child.id then
                    ids[("_doc_fragment_%d_ %s"):format(n - 1, child.id)] = child.path
                    by_path[child.path:gsub("%[%d+%]$", "") .. ("[@id='_doc_fragment_%d_ %s']"):format(n - 1, child.id)] = child.path
                end
                if child.text then
                    nodes[#nodes + 1] = { path = child.path, chars = chars(child.text), text = child.text }
                    by_path[child.path] = #nodes
                end
                address(child)
            end
        end
        address(root)
    end
    local function at(xp) -- text node and offset; an element is its first text
        local path, offset = xp:match("^(.*)%.(%d+)$")
        if path and by_path[path] then return by_path[path], tonumber(offset) end
        for i, node in ipairs(nodes) do if node.path:sub(1, #xp + 1) == xp .. "/" then return i, 0 end end
    end
    local function word(char) return char and char:match("^[%w\128-\255]") and not ("“”’…"):find(char, 1, true) end
    local doc = { ids = ids }
    function doc:getNormalizedXPointer(xp)
        if xp:sub(1, 1) == "#" then return self.ids[xp:sub(2)] or false end
        return type(by_path[xp]) == "string" and by_path[xp] or false
    end
    function doc:getTextFromXPointer(xp) return nodes[at(xp)].text end
    function doc:getTextFromXPointers(from, to)
        local a, first = at(from)
        local b, last = at(to)
        local out = {}
        for i = a, b do
            for j = (i == a and first or 0) + 1, i == b and last or #nodes[i].chars do out[#out + 1] = nodes[i].chars[j] end
        end
        return table.concat(out)
    end
    function doc:getNextVisibleChar(xp)
        local i, offset = at(xp)
        if not xp:match("%.%d+$") then return nodes[i].path .. ".0" end
        if offset < #nodes[i].chars then return nodes[i].path .. "." .. offset + 1 end
        return nodes[i + 1] and nodes[i + 1].path .. ".0"
    end
    function doc:getNextVisibleWordEnd(xp)
        local i, offset = at(xp)
        while nodes[i] do
            for j = offset + 1, #nodes[i].chars do
                if word(nodes[i].chars[j]) and not word(nodes[i].chars[j + 1]) then return nodes[i].path .. "." .. j end
            end
            i, offset = i + 1, 0
        end
    end
    function doc:getPrevVisibleWordEnd(xp)
        local i, offset = at(xp)
        while nodes[i] do
            for j = offset - 1, 1, -1 do
                if word(nodes[i].chars[j]) and not word(nodes[i].chars[j + 1]) then return nodes[i].path .. "." .. j end
            end
            i = i - 1
            offset = nodes[i] and #nodes[i].chars + 1
        end
    end
    function doc:compareXPointers(a, b) -- 1: b comes after a
        local i, m = at(a)
        local j, n = at(b)
        if i == j and m == n then return 0 end
        return (i < j or i == j and m < n) and 1 or -1
    end
    return doc
end

-- The book, its timing as the plugin reads it, and the plugin's own highlighter on the renderer.
package.loaded["libs/libkoreader-lfs"] = Book.lfs()
local files = Book.files()
local home = T.folder()
local parser = dofile(T.plugin() .. "/epubmediaoverlay.lua"):new{}
local timing = assert(parser:loadFromEpub(Book.zip(home .. "/book.epub", files), home))
local doc = renderer{ files["OEBPS/text/cover.xhtml"], files["OEBPS/text/one.xhtml"], files["OEBPS/text/chapter two.xhtml"] }
local plugin = { _smil_parser = parser, getSetting = function(_, _, default) return default end }
local HighlightManager = dofile(T.plugin() .. "/highlightmanager.lua")
local manager = HighlightManager:new{ plugin = plugin, ui = { document = doc } }
plugin.media_sync = dofile(T.plugin() .. "/mediasync.lua"):new{ plugin = plugin, highlight_manager = manager, media_engine = {} }
plugin.media_sync.timing_data = timing

local ONE, TWO = "/body/DocFragment[2]/body/p", "/body/DocFragment[3]/body/div/p"
local function range(what, sentence, from, to, text)
    local first, last = manager:_fragmentTextRange(doc, sentence.fragment_id, sentence)
    T.eq(first, from, what .. ": starts at")
    T.eq(last, to, what .. ": ends at")
    T.eq(first and last and doc:getTextFromXPointers(first, last), text, what .. ": the letters")
end

-- From the id. Both chapters have an "s1": the sentence's own document decides.
T.eq(manager:_resolveFragmentXPointer(doc, "s1", timing[1].text_doc), ONE .. "/span[1]", "s1 in the first chapter")
T.eq(manager:_resolveFragmentXPointer(doc, "s1", timing[3].text_doc), TWO .. "/span[1]", "s1 in the second chapter")
T.eq(manager:_resolveFragmentXPointer(doc, "s9", timing[1].text_doc), nil, "an id the book does not have")
T.eq(manager:_resolveFragmentXPointer(doc, "s1", "OEBPS/text/elsewhere.xhtml"), nil, "a document the book does not have")

range("a sentence over nested elements and a page mark", timing[1], ONE .. "/span[1]", ONE .. "/span[1]/text()[3].6",
    "The green lamp & the bell rang.")
range("the full stop printed after the closing quote", timing[2], ONE .. "/span[2]", ONE .. "/text()[2].1", "“Look up”.")
range("the last sentence of a paragraph", timing[3], TWO .. "/span[1]", TWO .. "/span[1]/text().22", "Then the tide came in.")
local group = { fragment_id = "s1", last_fragment_id = "s2", limit_fragment_id = false, text_doc = timing[1].text_doc,
    text = timing[1].text .. " " .. timing[2].text }
range("two short sentences highlighted as one", group, ONE .. "/span[1]", ONE .. "/text()[2].1",
    "The green lamp & the bell rang. “Look up”.")
range("an id the book does not have", { fragment_id = "s9", text = "Gone.", text_doc = timing[1].text_doc }, nil, nil, nil)

-- A renderer that does not find ids by themselves, only by path.
doc.ids = {}
T.eq(manager:_resolveFragmentXPointer(doc, "s2", timing[1].text_doc), ONE .. "/span[2]", "found by its path in the chapter")

-- A renderer that cannot go letter by letter: whole words, never one of the next sentence.
doc = renderer{ files["OEBPS/text/cover.xhtml"], files["OEBPS/text/one.xhtml"], files["OEBPS/text/chapter two.xhtml"] }
doc.getNextVisibleChar = nil
range("by words", timing[1], ONE .. "/span[1]", ONE .. "/span[1]/text()[3].5", "The green lamp & the bell rang")
range("by words, the last sentence of the chapter with narration", timing[2], ONE .. "/span[2]", ONE .. "/span[2]/text().8", "“Look up")
T.finish()
