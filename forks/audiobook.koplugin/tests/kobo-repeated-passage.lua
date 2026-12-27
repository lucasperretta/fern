-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- A book that repeats a passage: the page and the narration highlight are at the copy being read.
--
-- On the Kobo, a chapter held one passage four times, two copies a page. At the first sentence of the third copy
-- the page stayed, and the same sentence of the first copy was highlighted: the cue's own place in the book was on
-- the next page, so the highlighter looked for its words on the page shown, and found an earlier copy.
--
-- Checked here: the page turns to the copy the cue names, forwards and back; a cue whose words differ a little from
-- the page too; nothing is highlighted on a page the cue is not on; and a cue whose place the renderer cannot tell,
-- whose text does not match at its id, or whose end is on the page shown, is still found by its words.
--
-- What is real: MediaSync, MediaEngine on the speed-world clock, HighlightManager with its search by id and by
-- words, main.lua's page turns in case 4, and stock's refresh queue and page turns (support/reader.lua). The page is
-- a model: every sentence starts a line of up to 50 letters of 10 px, eight lines a page.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local Reader = T.use("reader")(W)
local check, case = W.check, W.case

local COLUMNS, LINES = 50, 8
local PASSAGE = {
    "The kettle sang on the green stove.",
    "Mara counted seven boats in the bay.",
    "Nobody had asked for the blue one.",
    "Then the wind took her hat away.",
}

-- A book of these sentences, and a session on it. A sentence is its text, or { text = what the timing says,
-- page = what the page says, lost = true when the renderer does not know its id }.
local function open(sentences, opts)
    local cues, texts = {}, {}
    local line = 0
    for i, sentence in ipairs(sentences) do
        if type(sentence) == "string" then sentence = { text = sentence } end
        local shown = sentence.page or sentence.text
        local count = math.ceil(#shown / COLUMNS)
        local first, last = math.floor(line / LINES) + 1, math.floor((line + count - 1) / LINES) + 1
        cues[i] = { id = "s" .. i, dur = 2, doc = "c1.xhtml", page = first, page_to = last > first and last or nil }
        texts[i] = { text = shown, timing = sentence.text, line = line, lost = sentence.lost,
            path = ("/body/DocFragment[1]/body/p[%d]/span"):format(i) }
        line = line + count
    end
    local book = W.book{ { path = "/b/one.mp4", cues = cues } }
    for i, entry in ipairs(book.parts[1].timing) do entry.text = texts[i].timing end
    local s = Reader.session(book, opts)
    s.hm._fragmentTextRange, s.hm._fragmentOnCurrentDoc = nil, nil -- the real ones

    -- The renderer. An address is a sentence's element, or a letter in it.
    local doc = s.app.ui.document
    local function at(xp)
        local id = xp:match("^#_doc_fragment_0_ s(%d+)$")
        if id then return texts[tonumber(id)] and not texts[tonumber(id)].lost and tonumber(id) or nil, 0 end
        local i, offset = xp:match("^/body/DocFragment%[1%]/body/p%[(%d+)%]/span/text%(%)%.(%d+)$")
        i = i or xp:match("^/body/DocFragment%[1%]/body/p%[(%d+)%]/span$")
        return tonumber(i), tonumber(offset or 0)
    end
    local function letter(i, offset) return texts[i].path .. "/text()." .. offset end
    local function lineOf(i, offset) return texts[i].line + math.floor(math.min(offset, #texts[i].text - 1) / COLUMNS) end
    local function pageOf(row) return math.floor(row / LINES) + 1 end
    function doc.getNormalizedXPointer(_, xp) local i = at(xp); return i and texts[i].path or false end
    function doc.isXPointerInDocument(_, xp) return at(xp) ~= nil end
    function doc.getPageFromXPointer(_, xp)
        local i, offset = at(xp)
        return i and pageOf(lineOf(i, offset)) or 1 -- as CRe: page 1 for what it cannot resolve
    end
    function doc.isXPointerInCurrentPage(_, xp) return at(xp) ~= nil and doc:getPageFromXPointer(xp) == s.page end
    function doc.getXPointer()
        for i, text in ipairs(texts) do
            for offset = 0, #text.text - 1, COLUMNS do
                if pageOf(lineOf(i, offset)) == s.page then return letter(i, offset) end
            end
        end
    end
    function doc.compareXPointers(_, a, b) -- 1: b comes after a
        local i, m = at(a)
        local j, n = at(b)
        if not i or not j then return nil end
        if i == j and m == n then return 0 end
        return (i < j or i == j and m < n) and 1 or -1
    end
    function doc.getTextFromXPointer(_, xp) return texts[(at(xp))].text end
    function doc.getTextFromXPointers(_, a, b)
        local i, m = at(a)
        local j, n = at(b)
        local out = {}
        for k = i, j do out[#out + 1] = texts[k].text:sub(k == i and m + 1 or 1, k == j and n or -1) end
        return table.concat(out, "\n")
    end
    function doc.getNextVisibleChar(_, xp)
        local i, offset = at(xp)
        if not xp:find("text()", 1, true) then return letter(i, 0) end
        if offset < #texts[i].text then return letter(i, offset + 1) end
        return texts[i + 1] and letter(i + 1, 0) or nil
    end
    function doc.getNextVisibleWordEnd(_, xp)
        local i, offset = at(xp)
        local _, last = texts[i].text:find("%w+", offset + 1)
        if last then return letter(i, last) end
        if not texts[i + 1] then return nil end
        _, last = texts[i + 1].text:find("%w+")
        return letter(i + 1, last)
    end
    function doc.getPrevVisibleWordEnd(_, xp)
        local i = at(xp)
        return letter(i - 1, #texts[i - 1].text:match("^(.*%w)"))
    end
    function doc.getScreenBoxesFromPositions(_, a, b)
        local i, m = at(a)
        local j, n = at(b)
        local boxes = {}
        for k = i, j do
            local from, to = k == i and m or 0, k == j and n or #texts[k].text
            while from < to do
                local row = lineOf(k, from)
                local stop = math.min(to, (math.floor(from / COLUMNS) + 1) * COLUMNS)
                if pageOf(row) == s.page then
                    boxes[#boxes + 1] = { x = 20 + 10 * (from % COLUMNS), y = 20 + 40 * (row % LINES),
                        w = 10 * (stop - from), h = 30 }
                end
                from = stop
            end
        end
        return boxes
    end
    -- The words between two points of the page, whole words as CRe gives them.
    s.word_searches = 0
    function doc.getTextFromPositions(_, a, b)
        s.word_searches = s.word_searches + 1
        local function hit(pos)
            local row = (s.page - 1) * LINES + math.max(0, math.min(LINES - 1, math.floor((pos.y - 20) / 40)))
            for i = #texts, 1, -1 do
                if texts[i].line <= row then
                    local column = math.max(0, math.min(COLUMNS, math.floor((pos.x - 20) / 10)))
                    return i, math.min((row - texts[i].line) * COLUMNS + column, #texts[i].text)
                end
            end
        end
        local i, m = hit(a)
        local j, n = hit(b)
        while m > 0 and texts[i].text:sub(m, m):match("%S") do m = m - 1 end
        while n < #texts[j].text and texts[j].text:sub(n + 1, n + 1):match("%S") do n = n + 1 end
        local from, to = letter(i, m), letter(j, n)
        return { text = doc:getTextFromXPointers(from, to), pos0 = from, pos1 = to }
    end

    -- The sentences the highlight is on: of the page shown, by where it was drawn.
    function s.lit()
        local found = {}
        local boxes = s.hm.is_highlighting and s.hm:_boxesMatchCurrentView() and s.hm._last_boxes or {}
        for i, text in ipairs(texts) do
            local here = false
            for offset = 0, #text.text - 1, COLUMNS do
                local row = lineOf(i, offset)
                for _, box in ipairs(boxes) do
                    here = here or pageOf(row) == s.page and box.y == 20 + 40 * (row % LINES)
                end
            end
            if here then found[#found + 1] = "s" .. i end
        end
        return #found > 0 and table.concat(found, " ") or "nothing"
    end
    function s.expect(page, lit, what)
        check(s.page == page and s.lit() == lit,
            ("%s: page %d with %s highlighted, not page %d with %s"):format(what, s.page, s.lit(), page, lit))
    end
    function s.hear(i) s:runTo(s.cue("s" .. i).start_time + 0.5) end
    return s
end

local function copies(count)
    local sentences = {}
    for _ = 1, count do for _, text in ipairs(PASSAGE) do sentences[#sentences + 1] = text end end
    return sentences
end

case("1. every copy is highlighted where it stands, and the page turns to the third", function()
    local s = open(copies(4))
    for i = 1, 16 do
        s.hear(i)
        s.expect(i <= 8 and 1 or 2, "s" .. i, "hearing sentence " .. i)
    end
    s:assertSync("from the first copy to the last")
end)

case("2. the turn to the next copy is one page turn, painted with its sentence, without a search by words", function()
    local s = open(copies(4))
    s.hear(8)
    s.mark()
    s.word_searches = 0
    s.hear(9)
    s.expect(2, "s9", "the third copy")
    check(s.page_updates == 1, "page turns: " .. s.page_updates)
    check(#s.frames == 1 and s.frames[1].page == 2 and s.frames[1].focus == "s9", "painted " .. Reader.painted(s))
    check(s.word_searches == 0, "looked at the words of the page " .. s.word_searches .. " times")
end)

case("3. back to an earlier copy: a jump goes to its page", function()
    local s = open(copies(4))
    s.hear(10)
    s.expect(2, "s10", "in the third copy")
    Reader.doubleTap(s, "s2")
    s:run(0.8)
    s.expect(1, "s2", "after a jump to the first copy")
    s.ms:seekToTime(s.cue("s14").start_time + 0.1, true)
    s:run(0.8)
    s.expect(2, "s14", "after a seek to the last copy")
    s.ms:seekToTime(s.cue("s6").start_time + 0.1, true)
    s:run(0.8)
    s.expect(1, "s6", "after a seek back to the second copy")
end)

case("4. a reader looking at another copy is not pulled to it; Return to narration goes to the one being read", function()
    local s = open(copies(4), { main = true })
    s.hear(10)
    s.expect(2, "s10", "in the third copy")
    s.app.ui.rolling:_gotoPage(1)
    s:run(0.5)
    s.expect(1, "nothing", "the reader turned back to the first two copies")
    s.hear(11)
    s.expect(1, "nothing", "the next sentence of the third copy")
    check(s.app._readaloud_browsing_away and s.return_shown, "Return to narration is offered")
    s.ms:returnToNarration()
    s:run(0.5)
    s.expect(2, "s11", "after Return to narration")
end)

case("5. with Follow narration page (aligned) off, no other copy is highlighted instead", function()
    local s = open(copies(4), { settings = { media_follow_page_turn = false } })
    s.hear(8)
    s.expect(1, "s8", "the end of the second copy")
    s.hear(9)
    s.expect(1, "nothing", "the third copy, one page on")
end)

case("6. a sentence the timing words a little differently still turns the page", function()
    for _, shown in ipairs{ "The kettle sang 7 on the green stove.", "7 The kettle sang on the green stove." } do
        local sentences = copies(4)
        sentences[9] = { text = PASSAGE[1], page = shown }
        local s = open(sentences)
        s.hear(8)
        s.expect(1, "s8", "the end of the second copy")
        s.hear(9)
        s.expect(2, "s9", shown)
    end
end)

case("7. a sentence whose id the renderer does not know is found by its words on the page", function()
    local sentences = copies(1)
    sentences[2] = { text = PASSAGE[2], lost = true }
    local s = open(sentences)
    for i = 1, 4 do
        s.hear(i)
        s.expect(1, "s" .. i, "hearing sentence " .. i)
    end
end)

case("8. a sentence with a mark before it that the timing lacks is found by its words on the page", function()
    local sentences = copies(1)
    sentences[3] = { text = PASSAGE[3], page = "7 " .. PASSAGE[3] } -- nothing matches at its id
    local s = open(sentences)
    for i = 1, 4 do
        s.hear(i)
        s.expect(1, "s" .. i, "hearing sentence " .. i)
    end
end)

case("9. the end of a long sentence is found by its words on the page it runs onto", function()
    local long = "A lamp was lit in the harbour house, and after it another, until the whole shore was awake."
    local sentences = copies(2)
    -- The mark in the page's text is not in the timing, so the place by id ends before it.
    sentences[8] = { text = long, page = long:gsub("house,", "house 7,") }
    sentences[9] = "It was Tuesday."
    local s = open(sentences)
    s.hear(8)
    s.expect(1, "s8", "the start of the long sentence")
    s:runTo(s.cue("s8").end_time - 0.2)
    s.expect(2, "s8", "its end, on the next page")
end)

case("10. a page turn logs no warning", function()
    local s = open(copies(3))
    s.hear(8)
    local logger = package.loaded.logger
    local warn, warnings = logger.warn, {}
    function logger.warn(...) warnings[#warnings + 1] = table.concat({ tostring((...)), tostring((select(2, ...))) }, " ") end
    s.hear(9)
    logger.warn = warn
    s.expect(2, "s9", "after the turn")
    check(#warnings == 0, "logged: " .. table.concat(warnings, "; "))
end)
T.finish()
