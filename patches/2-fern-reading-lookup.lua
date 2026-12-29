--[[
Fern lookups: the Selected word sheet's Dictionary answers inside the sheet, a lookup the
reader cancels or that finds no exact match asks nothing, and the dictionary window, Wikipedia,
translation, the lookup field, its history, links and Vocabulary builder have Fern's look.

1. Lookup subpage (gallery "Dictionary lookup", approved). Dictionary on the
   Selected word sheet (2-kobo-reader-sheets.lua) opens the result as a subpage of that
   sheet, beside the word:
   - header: ← back to the Selected word sheet, the headword, × to the page (QR17);
   - the definition as body text, at most four lines;
   - "Oxford · 1 of 4 ›": the dictionary, and which result this is; with
     more than one result it opens the list of results to pick another;
   - "Full entry ›": the sheet of point 4 with the same results, at the
     same result;
     a miss calls this "Dictionary actions" so vocabulary capture stays available;
   - "Wikipedia ›": stock's Wikipedia lookup of the word; offline, the row
     says "Offline · Connect" (QR9) and the tap still runs stock's lookup,
     which turns Wi-Fi on as the reader's Wi-Fi setting says.
   Rows the Selected word sheet already has (Highlight, Find in book, Play narration)
   are one ← away and not repeated. Every other lookup (a passage, a link in
   a definition, the lookup field, gestures) opens the sheet of point 4.
   Stock's lookup runs unchanged before it: history, the WordLookedUp event
   (Vocabulary builder) and the "Searching dictionary" wait.

2. A cancelled lookup closes quietly (QR4). Stock answers the reader's own
   cancel with a window or box: "Dictionary lookup interrupted.",
   "Wikipedia request interrupted.", "Translation interrupted.". Fern shows
   nothing and clears the selection, as stock does for a cancel in the first
   seconds.

3. No exact match runs fuzzy search at once (QR8). With fuzzy search turned
   off (Dictionary settings), stock asks "Would you like to use fuzzy
   search?" on every miss. Fern runs it without asking; the setting still
   keeps exact matches first. With search presets, stock's dialog stays (it
   offers them).

4. The dictionary window is a sheet beside the word. Stock's window stays
   underneath: it looks up, holds the entry (selection, links, pictures, find)
   and runs every button, a plugin's too. Fern draws a header, a tab for each
   dictionary and for Wikipedia, page buttons and the tools. Another tab's
   result arrives in the same sheet. A result that comes after the sheet was
   closed is dropped.
5. "Look up" is one field for the dictionary and Wikipedia, with its own draft;
   the lookup history and the lists use Fern's rows; a wait is a clock, one
   phrase and Cancel.
6. Translation: the original stays above its translation, also when it fails.
7. Links that leave the book.
8. Vocabulary builder: FernVocabulary.lua.

Set the reader setting kobo_reader_sheets_off to true for stock behavior.
]]
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local ok_rd, ReaderDictionary = pcall(require, "apps/reader/modules/readerdictionary")
if not ok_rd or type(ReaderDictionary) ~= "table" then
    logger.warn("Fern lookup: no ReaderDictionary", ReaderDictionary)
    return M
end

-- ── 2. Quiet cancel ─────────────────────────────────────────────────────
function M.cancelled(results)
    if type(results) ~= "table" then return false end
    -- Stock can return matches from one directory when the next is cancelled.
    if results.lookup_cancelled then return true end
    return #results == 1 and results[1].definition == _("Wikipedia request interrupted.")
end

-- Stock's own quick-cancel path (stardictLookup's lookupCancelled).
function M.closeQuietly(dict, dict_close_callback)
    pcall(dict.dismissLookupInfo, dict)
    if dict.highlight and dict.highlight.clear then dict.highlight:clear() end
    if dict_close_callback then dict_close_callback() end
end

local ok_tr, Translator = pcall(require, "ui/translator")
ok_tr = ok_tr and type(Translator) == "table"

-- ── 3. Fuzzy search without asking ──────────────────────────────────────
if type(ReaderDictionary.showNoResultsDialog) == "function" and type(ReaderDictionary.startSdcv) == "function" then
    local stock_no_results = ReaderDictionary.showNoResultsDialog
    ReaderDictionary.showNoResultsDialog = function(self, word, dict_names, fuzzy_search, boxes, link,
                                                    dict_close_callback, lookupCancelled, ...)
        if disabled() then
            return stock_no_results(self, word, dict_names, fuzzy_search, boxes, link,
                dict_close_callback, lookupCancelled, ...)
        end
        -- The reader cancelled: nothing to offer (QR4).
        if self._fern_lookup_cancelled then
            pcall(self.dismissLookupInfo, self)
            if lookupCancelled then lookupCancelled() end
            return true
        end
        return stock_no_results(self, word, dict_names, fuzzy_search or self._fern_lookup_retried, boxes, link,
            dict_close_callback, lookupCancelled, ...)
    end

    local stock_sdcv = ReaderDictionary.startSdcv
    ReaderDictionary.startSdcv = function(self, word, dict_names, fuzzy_search, ...)
        local results = stock_sdcv(self, word, dict_names, fuzzy_search, ...)
        if disabled() then return results end

        self._fern_lookup_retried = nil
        if not fuzzy_search and results and results[1] and results[1].no_result
                and not results.lookup_cancelled then
            local okp, Presets = pcall(require, "ui/presets")
            local names = okp and Presets.getPresets and Presets.getPresets(self.preset_obj)
            if not (names and #names > 0) then
                -- Both queries share stock's lookup event, history and wait widget.
                results = stock_sdcv(self, word, dict_names, true, ...)
                self._fern_lookup_retried = true
            end
        end
        self._fern_lookup_cancelled = results and results.lookup_cancelled
        if self._fern_lookup_cancelled then
            local Sheets = package.loaded.kobo_reader_sheets
            if Sheets and Sheets._word_return and Sheets._word_return.hl == self.highlight then
                Sheets._word_return = nil
            end
            self:dismissLookupInfo()
        end
        return results
    end
end

-- ── 1. Lookup subpage ───────────────────────────────────────────────────
-- The definition as plain text, its lines joined by single line breaks.
function M.plain(result)
    local text = result and result.definition or ""
    if type(text) ~= "string" then return "" end
    if result.is_html then
        local okh, util = pcall(require, "util")
        if okh and util.htmlToPlainTextIfHtml then
            local okc, plain = pcall(util.htmlToPlainTextIfHtml, text)
            if okc and type(plain) == "string" then text = plain end
        end
    end
    text = text:gsub("\r", ""):gsub("\n%s*\n+", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return text
end

function M.online()
    local okn, NetworkMgr = pcall(require, "ui/network/manager")
    if not okn or type(NetworkMgr) ~= "table" or not NetworkMgr.isConnected then return true end
    local okc, connected = pcall(NetworkMgr.isConnected, NetworkMgr)
    return not okc or connected ~= false and connected ~= nil
end

-- The subpage for results[index]. `on` carries the actions: full(index),
-- wikipedia(), pick(index).
function M.page(word, results, index, on)
    local result = results[index] or {}
    local missing = result.no_result
    local rows = {}
    if not missing then
        local source = result.dict or ""
        if #results > 1 then
            source = T(_("%1 · %2 of %3"), source, index, #results)
        end
        rows[#rows + 1] = {
            id = "source", text = source, arrow = #results > 1, enabled = true,
            page = #results > 1 and function() return M.resultsPage(results, index, on) end or nil,
            callback = #results <= 1 and function() end or nil,
        }
    end
    rows[#rows + 1] = { id = "full", text = missing and _("Dictionary actions") or _("Full entry"),
        icon = "book", arrow = true, callback = function() on.full(index) end }
    rows[#rows + 1] = { id = "wiki", text = _("Wikipedia"), arrow = true,
        value_func = function() if not M.online() then return _("Offline · Connect") end end,
        callback = function() on.wikipedia() end }
    return {
        name = "fern_lookup", title = (not missing and result.word) or word, icon = "book",
        quote = M.plain(result), quote_style = "body", quote_lines = 4, quote_min_lines = 2,
        rows = rows, fern_lookup = true,
    }
end

-- Every result, one row each; a pick shows that result.
function M.resultsPage(results, current, on)
    local rows = {}
    for i, r in ipairs(results) do
        local label = (r.dict or "") .. (r.word and r.word ~= "" and (" · " .. r.word) or "")
        rows[#rows + 1] = { id = "result:" .. i, text = label, checked_func = function() return i == current end,
            callback = function() on.pick(i) end }
    end
    return { title = _("Results"), rows = rows }
end

-- Open the subpage on the Selected word sheet for this lookup: the sheet comes back
-- (the word stays marked) with the result pushed onto it.
function M.showOnSheet(dict, pending, word, results, boxes, link, dict_close_callback, stock_show)
    local Sheets = package.loaded.kobo_reader_sheets
    local hl = pending.hl
    if not (Sheets and Sheets.showSelection and hl and hl.selected_text == pending.selected) then return false end
    hl:getClearId() -- no delayed clear: the word stays marked
    local sheet = Sheets.showSelection(hl)
    if not (sheet and sheet.push) then return false end
    local index = 1
    local on = {}
    local function current() return sheet:page() and sheet:page().fern_lookup end
    function on.pick(i)
        index = i
        -- Back from the list, then the lookup page for the new result.
        if not current() then sheet.stack[#sheet.stack] = nil end
        sheet.stack[#sheet.stack] = M.page(word, results, index, on)
        sheet:relayout()
    end
    function on.full(i)
        -- Stock's window over the page, at this result; its own close
        -- clears the word (and "Back to word" returns to the Selected word sheet).
        Sheets._word_return = { hl = hl, selected = hl.selected_text, before = pending.before }
        UIManager:close(sheet)
        -- These results are already on the sheet. Reading them is not lookup time.
        dict._lookup_start_time = nil
        stock_show(dict, word, results, boxes, link, dict_close_callback)
        local window = dict.dict_window
        if i > 1 and window and window.changeDictionary then pcall(window.changeDictionary, window, i) end
    end
    function on.wikipedia()
        sheet:onClose()
        if hl.ui then hl.ui:handleEvent(Event:new("LookupWikipedia", word)) end
    end
    sheet:push(M.page(word, results, index, on))
    return true
end

if type(ReaderDictionary.showDict) == "function" then
    local stock_show = ReaderDictionary.showDict
    M.stock_show = stock_show
    ReaderDictionary.showDict = function(self, word, results, boxes, link, dict_close_callback, ...)
        if disabled() then return stock_show(self, word, results, boxes, link, dict_close_callback, ...) end
        if M.cancelled(results) then
            return M.closeQuietly(self, dict_close_callback)
        end
        local Sheets = package.loaded.kobo_reader_sheets
        local pending = Sheets and Sheets._word_return
        local okd, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
        local first = okd and #(DictQuickLookup.window_list or {}) == 0
        if not (pending and first and not self.is_wiki and type(results) == "table" and results[1]
                and pending.hl == self.highlight) then
            return stock_show(self, word, results, boxes, link, dict_close_callback, ...)
        end
        Sheets._word_return = nil
        self:dismissLookupInfo()
        local function open()
            local ok, shown = pcall(M.showOnSheet, self, pending, word, results, boxes, link,
                dict_close_callback, stock_show)
            if not ok then logger.warn("Fern lookup:", shown) end
            if not (ok and shown) then
                Sheets._word_return = pending
                stock_show(self, word, results, boxes, link, dict_close_callback)
            end
        end
        -- The Selected word sheet's Dictionary closes the sheet right after it starts
        -- the lookup: a result that is already there waits for that.
        if pending.hl.highlight_dialog then UIManager:nextTick(open) else open() end
    end
end

-- ── 4. The dictionary window ────────────────────────────────────────────
-- KOReader's window keeps the lookup, the entry's text (selection, links,
-- pictures, find) and every action. Fern draws the sheet around it: the word,
-- a tab for each dictionary and Wikipedia, page buttons and the tools. A
-- result for another tab arrives in the same sheet.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, Statistics = pcall(function() return package.loaded.fern_statistics or dofile(dir .. "FernStatistics.lua") end)
local P = loaded and type(Statistics) == "table" and Statistics.parts
if not P then
    logger.warn("Fern lookup: could not load its parts", Statistics)
    package.loaded.fern_reading_lookup = M
    return M
end
local W = package.loaded.fern_window
local Device = require("device")
local Geom = require("ui/geometry")
local userpatch = require("userpatch")
local util = require("util")
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min
M.parts = P

local function language(code)
    if type(code) ~= "string" then return "" end
    if ok_tr and Translator.getLanguageName then return (Translator:getLanguageName(code:lower(), code:upper())) end
    return code:upper()
end
M.language = language

-- Results a request brings go to the window that asked for them, found by the
-- close callback stock hands from the request to showDict. A window that was
-- closed, or asked for something newer, gets nothing.
local routes = setmetatable({}, { __mode = "k" })
local function route(window, request)
    local f = window._fern
    f.request = request
    local callback = function() end
    request.window = window
    routes[callback] = request
    return callback
end
local function current(request)
    return not request.window._fern_closed and request.window._fern.request == request
end

local function freeImages(results)
    for _i, r in ipairs(results or {}) do
        for _j, image in ipairs(r.images or {}) do
            if image.bb then image.bb:free() end
            if image.hi_bb then image.hi_bb:free() end
        end
    end
end

-- The length stock adds to an article's first lines is not part of the text.
local tail = P.pattern(T(_("(full article : %1 kB, = %2 x this intro length)"), "%1", "%2")):gsub("^%^", "\n"):gsub("%(%.%-%)", "%%d+")
local function clean(results, wiki)
    if wiki then
        for _i, r in ipairs(results) do
            if type(r.definition) == "string" then r.definition = r.definition:gsub(tail, "") end
        end
    end
    return results
end

-- What a result without a text says: icon, title, sentence, or nil.
local function nothing(result, wiki, window)
    local text = result.definition
    if wiki then
        if text == _("No results.") or text == _("Wikipedia article not found.") then
            return { icon = "book", title = _("No results"), text = _("Wikipedia has no article with this name."), again = true }
        elseif text == _("Failed searching Wikipedia.") or text == _("Failed to retrieve Wikipedia article.") then
            if not M.online() then return "offline" end
            return { icon = "warning", title = _("Wikipedia did not answer"), text = _("Try again in a moment."), retry = true }
        end
        return
    end
    if text == _([[No dictionaries installed. Please search for "Dictionary support" in the KOReader Wiki to get more information about installing new dictionaries.]]) then
        return { icon = "book", title = _("No dictionaries yet"), text = _("Download one in Dictionary settings.") }
    end
    if not result.no_result then return end
    if text == _("There are no enabled dictionaries.\nPlease check the 'Dictionary settings' menu.") then
        return { icon = "book", title = _("Every dictionary is off"), text = _("Turn one on in Dictionary settings.") }
    end
    local names = window.ui.dictionary and window.ui.dictionary.enabled_dict_names or {}
    return { icon = "book", title = _("No results"), text = #names > 0 and _("Fern also looked for similar words.") or nil, again = true }
end

local F = {} -- what a window of Fern's does; each takes the window
M.window = F

function F.sources(self)
    local f = self._fern
    local list, seen = {}, {}
    local results = f.dict
    for i, r in ipairs(results or {}) do
        if r.dict and r.dict ~= "" and not r.no_result and not seen[r.dict] then
            seen[r.dict] = true
            list[#list + 1] = { label = r.dict, dict = r.dict, index = i }
        end
    end
    for _i, name in ipairs(self.ui.dictionary and self.ui.dictionary.enabled_dict_names or {}) do
        if not seen[name] then
            seen[name] = true
            list[#list + 1] = { label = name, dict = name }
        end
    end
    -- Three fit beside Wikipedia. The rest are in Results.
    local shown = f.tab == "dict" and (f.missing or not results[self.dict_index].no_result and results[self.dict_index].dict)
    for i, tab in ipairs(list) do
        if i > 3 and tab.dict == shown then list[3] = tab end
    end
    for i = #list, 4, -1 do list[i] = nil end
    list[#list + 1] = { label = _("Wikipedia"), wiki = true }
    local at = f.tab == "wiki" and #list or 1
    if f.tab == "dict" then
        for i, tab in ipairs(list) do if tab.dict == shown then at = i end end
    end
    return list, at
end

-- Show other results in this window.
function F.switch(self, tab, results, index)
    local f = self._fern
    f.tab, f.missing, f.state = tab, nil, nil
    self.is_wiki = tab == "wiki"
    self.results = results
    if self.is_wiki and self.ui.wikipedia then
        self.wiki_languages, self.wiki_last_language = self.ui.wikipedia:getWikiLanguages()
    end
    self:changeDictionary(index or 1)
end

function F.pick(self, tab)
    local f = self._fern
    if tab.wiki then
        if f.wiki then return F.switch(self, "wiki", f.wiki, f.wiki_index) end
        if not M.online() then
            f.tab, f.state = "wiki", "offline"
            return F.redraw(self)
        end
        return F.wikipedia(self, {})
    end
    if tab.index then return F.switch(self, "dict", f.dict, tab.index) end
    if not f.dict then return F.dictionary(self, tab.dict) end
    F.absent(self, tab.dict)
end

-- An installed dictionary that has no entry for the word.
function F.absent(self, name)
    local f = self._fern
    self.is_wiki, self.results = false, f.dict
    f.missing, f.state = nil, nil
    self:changeDictionary(1, true)
    f.tab, f.missing = "dict", name
    F.redraw(self)
end

function F.wikipedia(self, how)
    local request = { kind = "wiki", full = how.full }
    self:lookupWikipedia(how.full, how.word or self.word, how.word ~= nil, how.lang, route(self, request))
end
-- `name`: the dictionary whose tab asked.
function F.dictionary(self, name)
    self.ui.dictionary:onLookupWord(self.word, true, self.word_boxes, nil, nil, route(self, { kind = "dict", dict = name }))
end

-- A result for this window.
function F.arrive(request, results)
    local self = request.window
    local f = self._fern
    f.request = nil
    if M.cancelled(results) then return end
    if request.kind == "wiki" then
        clean(results, true)
        if request.full then
            f.back_to = f.back_to or f.tab == "wiki" and not f.empty and f.wiki and { f.wiki, f.wiki_index or 1 } or nil
        else
            f.back_to = nil
        end
        if f.wiki and not (f.back_to and f.back_to[1] == f.wiki) then f.old = f.old or {}; table.insert(f.old, f.wiki) end
        f.wiki, f.wiki_index = results, 1
    else
        f.dict = results
        if request.dict then
            for i, r in ipairs(results) do
                if r.dict == request.dict and not r.no_result then return F.switch(self, "dict", results, i) end
            end
            return F.absent(self, request.dict)
        end
    end
    F.switch(self, request.kind, results, 1)
end

function F.leave(self)
    if self.in_definition_search then return self:endFindInDefinition() end
    return self:onHoldClose()
end
local function canGoBack(self)
    local f = self._fern
    return self.in_definition_search or f.back_to and f.tab == "wiki" or f.nested or self._fern_word_back
end
function F.back(self)
    local f = self._fern
    if self.in_definition_search then return self:endFindInDefinition() end
    if f.back_to and f.tab == "wiki" then
        -- Back leaves the article, including retries still waiting for Wi-Fi.
        if f.request and f.request.kind == "wiki" and f.request.full then
            f.request = nil
        end
        local results, index = f.back_to[1], f.back_to[2]
        f.old = f.old or {}
        table.insert(f.old, f.wiki)
        f.wiki, f.wiki_index, f.back_to = results, index, nil
        return F.switch(self, "wiki", results, index)
    end
    if self._fern_word_back and not f.nested then
        self._fern_back_requested = true
        return self:onClose(true)
    end
    return self:onClose()
end

-- The page's own words for the wait, the list and the languages.
local function near(self)
    local boxes = self.word_boxes
    if not (boxes and #boxes > 0) then return end
    local top, bottom
    for _i, box in ipairs(boxes) do
        top, bottom = min(top or box.y, box.y), max(bottom or 0, box.y + box.h)
    end
    return { x = 0, y = top, w = Screen:getWidth(), h = bottom - top }
end

function F.show(self, spec)
    local sheet
    spec.back = function() UIManager:close(sheet) end
    spec.near = near(self)
    spec.cancel = function() F.leave(self) end
    spec.onClose = function() self.menu_opened[sheet] = nil end
    sheet = P.choose(spec)
    self.menu_opened[sheet] = true
    return sheet
end

-- Every result, then what can be done with the word.
function F.results(self)
    local f = self._fern
    local rows, sheet = {}, nil
    local function to(tab, results, i)
        return function()
            UIManager:close(sheet)
            F.switch(self, tab, results, i)
        end
    end
    local function again(word, wiki)
        return function()
            UIManager:close(sheet)
            if wiki then F.wikipedia(self, { word = word }) else self.ui:handleEvent(Event:new("LookupWord", word)) end
        end
    end
    for i, r in ipairs(f.dict or {}) do
        if not nothing(r, false, self) then
            rows[#rows + 1] = { id = "result" .. i, text = r.dict, sub = r.word, run = to("dict", f.dict, i), hold = again(r.word),
                checked = f.tab == "dict" and not f.missing and i == self.dict_index }
        end
    end
    if f.wiki and not self.is_wiki_fullpage then
        for i, r in ipairs(f.wiki) do
            if not nothing(r, true, self) then
                rows[#rows + 1] = { id = "article" .. i, text = r.word, sub = _("Wikipedia") .. " · " .. language(r.lang), run = to("wiki", f.wiki, i),
                    hold = again(r.word, true), checked = f.tab == "wiki" and i == self.dict_index }
            end
        end
    else
        rows[#rows + 1] = { id = "wiki", text = _("Wikipedia"), sub = self.word, checked = f.tab == "wiki", run = function()
            UIManager:close(sheet)
            if f.tab ~= "wiki" then F.pick(self, { wiki = true }) end
        end }
    end
    rows[#rows + 1] = { id = "again", icon = "book", text = _("Look up another word"), run = function()
        UIManager:close(sheet)
        self:lookupInputWord(self.word)
    end }
    local ui = self.ui
    if f.tab == "dict" and not f.missing and ui.doc_settings and ui.dictionary and ui.dictionary.onTogglePreferredDict
            and not nothing(f.dict[self.dict_index], false, self) then
        local prefer = false
        for _i, name in ipairs(self.preferred_dictionaries or {}) do prefer = prefer or name == self.dictionary end
        rows[#rows + 1] = { id = "prefer", icon = prefer and "boxcheck" or "box", text = _("Show this dictionary first in this book"), sub = self.dictionary,
            run = function()
                UIManager:close(sheet)
                ui:handleEvent(Event:new("TogglePreferredDict", self.dictionary))
            end }
    end
    sheet = F.show(self, { title = _("Results"), name = "fern_lookup_results", rows = rows })
    return sheet
end

function F.languages(self)
    local rows, sheet = {}, nil
    if self.is_wiki_fullpage then
        local own = {}
        for _i, lang in ipairs(self.wiki_languages or {}) do own[lang] = true end
        local first, rest = {}, {}
        for _i, link in ipairs(self.results[1].lang_links or {}) do table.insert(own[link.lang] and first or rest, link) end
        for _i, links in ipairs({ first, rest }) do
            for _j, link in ipairs(links) do
                rows[#rows + 1] = { id = "lang:" .. link.lang, text = link["*"], sub = language(link.lang), run = function()
                    UIManager:close(sheet)
                    F.wikipedia(self, { full = true, word = link["*"], lang = link.lang })
                end }
            end
        end
        if #rows == 0 then rows[1] = { text = _.pgettext("Wikipedia", "No article in any other language") } end
    else
        for _i, lang in ipairs(self.wiki_languages or {}) do
            rows[#rows + 1] = { id = "lang:" .. lang, text = language(lang), checked = lang == self.lang, run = function()
                UIManager:close(sheet)
                if lang == self.lang then return end
                self.ui.wikipedia:setLastSelectedLanguage(lang)
                F.wikipedia(self, { lang = lang })
            end }
        end
    end
    sheet = F.show(self, { title = _("Language"), name = "fern_lookup_language", rows = rows })
    return sheet
end

-- The tools at the foot: the actions of stock's buttons, plugins' included.
local TOOLS = {
    highlight = { icon = "pen", order = 1 },
    vocabulary = { icon = "plus", order = 2 },
    audiobook_play_aligned = { icon = "play", order = 3, stock = "Play aligned audiobook from here", label = _("Play narration from here") },
    translate = { icon = "language", order = 5 },
    link = { icon = "arrow", order = 6, stock = "Follow Link", label = _("Follow link") },
}
local DRAWN = { close = true, prev_dict = true, next_dict = true, wikipedia = true, search = true, save = true, text_selection = true, forgot = true, got_it = true }
function F.tools(self)
    local list, f = {}, self._fern
    local shown = f.empty and self.word or self.lookupword
    for id, b in pairs(self.button_table and self.button_table.button_by_id or {}) do
        local known = TOOLS[id]
        if not DRAWN[id] and b.enabled ~= false then
            local text = b.text
            if known and known.stock and text == _(known.stock) then text = known.label end
            local icon = known and known.icon or "tools"
            local vocabulary = id == "vocabulary"
            if vocabulary then text = f.added[shown] and _("Remove from vocabulary builder") or _("Add to vocabulary builder") end
            if vocabulary and f.added[shown] then icon = "minus" end
            list[#list + 1] = { id = id, icon = icon, order = known and known.order or 9, label = text or "",
                run = function()
                    b.dimen = b.dimen or self._fern.canvas.dimen
                    if vocabulary then -- the button keeps one state for the window: it gets that of the word on screen
                        self.lookupword, f.vocabulary = shown, shown
                        self._vocabbuilder_action_state = not f.added[shown]
                    end
                    b.callback()
                end, hold = b.hold_callback }
        end
    end
    if self.highlight and not self:isDocless() then
        list[#list + 1] = { id = "find", icon = "search", order = 4, label = _("Find in book"), run = function()
            self.ui:handleEvent(Event:new("HighlightSearch"))
            self:onClose(true) -- as stock: a search hit must stay marked
        end }
    end
    if self.is_wiki_fullpage and self._fern.tab == "wiki" then
        list[#list + 1] = { id = "language", icon = "language", order = 7, label = _("Other languages"), run = function() F.languages(self) end }
        list[#list + 1] = { id = "save", icon = "download", order = 8, label = _("Save as EPUB"), run = function() self:_getButtonPool().save.callback() end }
    end
    table.sort(list, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.id < b.id end)
    return list
end

function F.pages(self)
    local text = self.text_widget
    if not text then return 1, 1 end
    if text.htmlbox_widget then return text.htmlbox_widget.page_number, text.htmlbox_widget.page_count end
    local box = text.text_widget
    local seen, all = max(1, box:getVisLineCount()), box:getAllLineCount()
    local count = max(1, math.ceil(all / seen))
    return min(count, math.ceil((box.virtual_line_num - 1) / seen) + 1), count
end

function F.draw(self, c)
    local f = self._fern
    self.is_wiki = f.tab == "wiki" -- the lookup field changes it for its own request
    local e, x, w = 4, 36, f.w
    local inner = w - 2 * x
    local result = self.results[self.dict_index]
    local empty
    if f.state == "offline" then empty = "offline"
    elseif f.missing then empty = { icon = "book", title = _("No results"), text = _("This dictionary does not list the word."), again = true }
    else empty = nothing(result, f.tab == "wiki", self) end
    if empty == "offline" then
        empty = { icon = "cloud", title = _("Wikipedia is offline"), text = _("Connect to Wi-Fi to read this article."), connect = true }
    end
    f.empty = empty
    local word = f.tab == "dict" and not empty and self.lookupword or self.word
    local sub = f.tab == "dict" and _("Dictionary") or f.dict and _("Dictionary") or _("Wikipedia")
    if f.tab == "dict" and not empty and word:lower() ~= tostring(self.word):lower() then sub = sub .. " · " .. T(_("found for “%1”"), self.word) end
    local y = e + P.header(c, e, e, w - 2 * e, { title = word, sub = sub, back = canGoBack(self) and function() F.back(self) end or nil,
        icons = { { icon = "list", id = "results", run = function() F.results(self) end } } }, { left = 30, right = 14, head = 134 }) + 22
    local tabs, at = F.sources(self)
    y = y + P.tabs(c, x, y, inner, tabs, at, function(i) F.pick(self, tabs[i]) end) + 22
    if empty then
        y = y + P.empty(c, x, y, inner, P.landscape() and 330 or 390, empty) + 8
        local function retry()
            -- Before the first lookup the offline tab still holds a dictionary entry.
            if f.state == "offline" then return F.wikipedia(self, {}) end
            F.wikipedia(self, { word = result.word, lang = result.lang, full = result.is_wiki_fullpage })
        end
        local button = empty.connect and { _("Connect"), "wifi", retry, true }
            or empty.retry and { _("Retry"), "refresh", retry, true }
            or empty.again and { _("Look up another word"), "book", function() self:lookupInputWord(self.word) end }
        if button then y = y + P.button(c, "act", x, y, inner, button[1], button[3], { icon = button[2], main = button[4] }) + 24 end
    else
        if f.tab == "wiki" then
            local from = P.italic(c, table.concat({ self.lookupword, _("Wikipedia"), language(self.lang) }, " · "), 33, inner - 16, 1)
            c:place(from, x + 8, y - 6)
            y = y + from:getSize().h + 4
        end
        f.x, f.y = x + 8, y
        y = y + (f.h or 0) + 18
        local page, count = F.pages(self)
        if f.h and count > 1 or f.measuring then
            local text = self.text_widget
            f.pager = y - 6
            P.pager(c, x, y - 6, inner, page .. " / " .. count, { on = page > 1, run = function() text:scrollText(-1) end },
                { on = page < count, run = function() text:scrollText(1) end })
            y = y + 104
        end
        if f.tab == "wiki" and not self.is_wiki_fullpage then
            local many = #(self.wiki_languages or {}) > 1
            local each = many and floor((inner - 18) / 2) or inner
            if many then P.button(c, "language", x, y, each, _("Language"), function() F.languages(self) end, { icon = "language" }) end
            y = y + P.button(c, "full", x + inner - each, y, each, _.pgettext("Wikipedia", "Full article"),
                function() F.wikipedia(self, { full = true, word = self.lookupword, lang = self.lang }) end, { main = true }) + 28
        end
    end
    local review = self.button_table and self.button_table.button_by_id or {}
    if f.tab == "dict" and review.forgot and review.got_it then
        local each = floor((inner - 18) / 2)
        P.button(c, "forgot", x, y, each, _("Forgot"), review.forgot.callback)
        y = y + P.button(c, "got_it", x + inner - each, y, each, _("Got it"), review.got_it.callback, { main = true }) + 28
    end
    local tools = F.tools(self)
    if #tools > 0 then y = y + P.tools(c, { x = e, w = w - 2 * e }, y, tools) end
    y = y + e
    local items = c.items
    c.items = {}
    c:rect(0, 0, w, y, "paper", 28)
    c:rect(0, 0, w, y, "edge", 28, 4)
    for _i, item in ipairs(items) do c.items[#c.items + 1] = item end
    return w, y
end

-- Where the sheet goes: below the word, else above it, else in the middle.
function F.settle(self)
    local f = self._fern
    local d, box = f.canvas.dimen, near(self)
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    d.x, d.y = floor((sw - d.w) / 2), floor((sh - d.h) / 2)
    if box then
        if box.y + box.h + 16 + d.h <= sh - 20 then d.y = box.y + box.h + 16
        elseif box.y - 16 - d.h >= 20 then d.y = box.y - 16 - d.h end
    end
    self.region = Geom:new{ x = 0, y = d.y, w = sw, h = d.h }
    self.movable.dimen = d
end

function F.refresh(self)
    local f = self._fern
    local old = f.canvas.dimen:copy()
    f.canvas:layout()
    F.settle(self)
    if f.empty then self.definition_widget.dimen = Geom:new{ x = -1, y = -1, w = 0, h = 0 } end
    UIManager:setDirty(self, function() return "ui", old:combine(f.canvas.dimen) end)
    local d = f.canvas.dimen
    if d.y > old.y or d.y + d.h < old.y + old.h then UIManager:setDirty("all", function() return "ui", old:combine(d) end) end
end
-- A page of the entry turned: stock redraws the text, this the page buttons.
function F.turned(self)
    local f = self._fern
    local d = f.canvas.dimen
    f.canvas:layout()
    F.settle(self)
    if f.pager then UIManager:setDirty(self, function() return "ui", Geom:new{ x = d.x + 36, y = d.y + f.pager, w = d.w - 72, h = 96 } end) end
end
-- The same with a new text.
function F.redraw(self)
    if self.text_widget and self.text_widget.free then self.text_widget:free() end
    self:_instantiateScrollWidget()
    self.definition_widget[1] = self.text_widget
    F.refresh(self)
end

local Host = require("ui/widget/container/widgetcontainer"):extend{}
function Host:getSize() return self.window._fern.canvas.dimen end
function Host:paintTo(bb)
    local window = self.window
    local f = window._fern
    local list = self.list
    if f.nested_over and list[#list] ~= window then return end -- a nested lookup is this sheet's next page
    if f.sw ~= Screen:getWidth() or f.sh ~= Screen:getHeight() then F.redraw(window) end
    local d = f.canvas.dimen
    f.canvas:paintTo(bb, d.x, d.y)
    if f.empty then return end
    window.definition_widget:paintTo(bb, d.x + f.x, d.y + f.y)
    local html = window.is_html and window.text_widget.htmlbox_widget
    local area = html and html.dimen
    -- On a buffer KOReader inverts itself, multiplying would take the letters away.
    if area and area.x and bb.multiplyRectRGB and Screen:isColorEnabled() and bb:getInverse() == 0 then
        pcall(bb.multiplyRectRGB, bb, area.x, area.y, area.w, area.h, f.canvas:color("paper"))
    end
end
function Host:propagateEvent(event)
    local f = self.window._fern
    if (not f.empty or event.handler == "onCloseWidget") and self.window.definition_widget:handleEvent(event) then return true end
    if event.handler == "onGesture" then return f.canvas:handleEvent(event) end
    if event.handler == "onCloseWidget" then f.canvas:free() end
end

function M.hookWindow(DQL)
    for _i, name in ipairs({ "init", "_instantiateScrollWidget", "update", "changeDictionary", "addQueryWordToResult", "getInitialVisibleArea", "onShow", "onTap",
            "onSwipe", "onClose", "onHoldClose", "onCloseWithKeys", "onCloseWidget", "lookupWikipedia", "lookupInputWord", "onShowResultsMenu", "showResultsAltMenu",
            "showWikiResultsMenu", "showWikiFullOtherLangsMenu", "setTemporaryLargeWindowMode", "onReadNextResult", "onReadPrevResult", "_getButtonPool",
            "endFindInDefinition", "isDocless" }) do
        if type(DQL[name]) ~= "function" then return logger.warn("Fern lookup: the dictionary window changed", name) end
    end
    local TextBox = require("ui/widget/textboxwidget")
    local stock = {}
    for name, value in pairs(DQL) do if type(value) == "function" then stock[name] = value end end
    local function override(name, fn)
        DQL[name] = function(self, ...)
            if not self._fern then return stock[name](self, ...) end
            return fn(self, ...)
        end
    end

    function DQL:init()
        if disabled() or not (self.ui and self.ui.dictionary and self.results and self.results[1]) then return stock.init(self) end
        local list = DQL.window_list
        local below = list[#list]
        local f = { tab = self.is_wiki and "wiki" or "dict", nested = below and true or nil, added = {}, large = G_reader_settings:isTrue("dict_largewindow") }
        self._fern = f
        clean(self.results, self.is_wiki)
        if self.is_wiki then f.wiki, f.wiki_index = self.results, 1 else f.dict = self.results end
        local ok, err = pcall(function()
            self.movable = { dimen = Geom:new{ x = 0, y = 0, w = 0, h = 0 } }
            stock.init(self)
            local frame = require("ui/widget/container/framecontainer"):new{ padding = 0, margin = 0, bordersize = 0, self.text_widget }
            self.definition_widget = frame
            local no = function() return false end
            self.movable = { dimen = f.canvas.dimen, onMovableSwipe = no, onMovableHold = no, onMovableHoldPan = no, onMovableHoldRelease = no,
                onMovableTouch = no, onMovablePan = no, onMovablePanRelease = no, resetEventState = no } -- every button of stock's calls the last one
            self.dict_frame = f.canvas
            for id, b in pairs(self.button_table.button_by_id or {}) do
                local set = b.setText
                b.setText = function(...)
                    set(...)
                    if id == "vocabulary" and f.vocabulary then f.added[f.vocabulary] = self._vocabbuilder_action_state == false or nil end
                    if not self._fern_closed then F.refresh(self) end
                end
            end
            self[1] = Host:new{ window = self, list = list }
            f.canvas:layout()
            F.settle(self)
        end)
        if not ok then
            logger.warn("Fern lookup:", err)
            self._fern = nil
            for i = #list, 1, -1 do if list[i] == self then table.remove(list, i) end end
            return stock.init(self)
        end
        if below and below._fern then below._fern.nested_over = true end
    end

    -- The entry's text at the sheet's size and in its colors. A short one
    -- makes the sheet shorter; a long one has pages, not a scroll bar.
    override("_instantiateScrollWidget", function(self)
        local f = self._fern
        f.sw, f.sh = Screen:getWidth(), Screen:getHeight()
        f.w = min(P.landscape() and 1480 or 1072, f.sw - 64)
        if not f.canvas then
            f.canvas = W._row(function(c) return F.draw(self, c) end, self)
            f.canvas.onBack = function() F.leave(self) return true end
            -- Only its controls: the rest of a tap is the entry's.
            function f.canvas:onGesture(ev)
                if ev.ges ~= "tap" and ev.ges ~= "hold" then return false end
                local px, py = ev.pos.x - self.dimen.x, ev.pos.y - self.dimen.y
                for _i, t in ipairs(self.controls) do
                    if px >= t.x and py >= t.y and px < t.x + t.w and py < t.y + t.h then return self:activate(t.id, ev.ges == "hold") end
                end
                return false
            end
        end
        self.text_widget, f.h, f.measuring = nil, nil, true
        f.canvas:layout()
        f.measuring = nil
        local line = self.definition_line_height
        local room = f.sh - 40 - f.canvas.dimen.h
        local limit = (f.large or self.is_wiki_fullpage) and room or min(room, floor(f.sh * (P.landscape() and 0.5 or 0.34)))
        self.content_width = f.w - 88 + Screen:scaleBySize(6) + Screen:scaleBySize(12)
        local function make(lines)
            self.definition_height = lines * line
            local own, new = rawget(TextBox, "new"), TextBox.new
            TextBox.new = function(class, o)
                o.fgcolor, o.bgcolor = f.canvas:color("ink"), f.canvas:color("paper")
                return new(class, o)
            end
            local ok, err = pcall(stock._instantiateScrollWidget, self)
            TextBox.new = own
            if not ok then error(err, 0) end
        end
        local most = max(2, floor(limit / line))
        make(most)
        local text = self.text_widget
        local box = text.text_widget
        if box and box:getAllLineCount() < most then
            local lines = max(1, box:getAllLineCount())
            text:free()
            make(lines)
            text = self.text_widget
        elseif text.htmlbox_widget then
            local ok, h = pcall(text.getSinglePageHeight, text)
            if ok and h and h > 0 and h < self.definition_height then
                text.htmlbox_widget.dimen.h = h
                text.htmlbox_widget:freeBb()
                self.definition_height = h
            end
        end
        f.h = self.definition_height
        text.v_scroll_bar.enable = false
        local reset = text.resetScroll
        text.resetScroll = function(...) reset(...); text.v_scroll_bar.enable = false end
        text.scroll_callback = function() if self[1] and self.text_widget == text then F.turned(self) end end
    end)
    override("update", function(self)
        local f = self._fern
        if f.tab == "wiki" then f.wiki_index = self.dict_index end
        F.redraw(self)
    end)
    -- A tab without a result of its own has nothing to turn to.
    override("changeDictionary", function(self, ...)
        if self._fern.missing or self._fern.state then return end
        return stock.changeDictionary(self, ...)
    end)
    override("addQueryWordToResult", function() end) -- the header says it
    override("getInitialVisibleArea", function(self) return self._fern.canvas.dimen:copy() end)
    override("onShow", function(self)
        local d = self._fern.canvas.dimen
        UIManager:setDirty(self._fern.nested and "all" or self, function() return "ui", d end)
        if self._fern.nested then UIManager:setDirty("all", "ui") end
        return true
    end)
    override("onCloseWidget", function(self)
        if self._fern_closed then return end
        self._fern_closed = true
        local f, list = self._fern, DQL.window_list
        local freed = {}
        for _i, results in ipairs({ self.results, f.dict or {}, f.wiki or {}, f.back_to and f.back_to[1] or {}, unpack(f.old or {}) }) do
            if not freed[results] then freed[results] = true; freeImages(results) end
        end
        for i = #list, 1, -1 do if list[i] == self then table.remove(list, i) end end
        local under = list[#list]
        if under and under._fern then under._fern.nested_over = nil end
        UIManager:setDirty(nil, function() return "ui", f.canvas.dimen end)
        if under then UIManager:setDirty("all", "ui") end
    end)
    override("onTap", function(self, _arg, ges)
        if ges.pos:notIntersectWith(self._fern.canvas.dimen) then F.leave(self) return true end
        if self._fern.empty or not ges.pos:intersectWith(self.definition_widget.dimen) then return true end
        return stock.onTap(self, _arg, ges)
    end)
    override("onSwipe", function(self, _arg, ges)
        local way = require("ui/bidi").flipDirectionIfMirroredUILayout(ges.direction)
        if way == "west" or way == "east" then
            local id = way == "west" and "next" or "prev"
            local control = self._fern.canvas:control(id)
            if control and control.enabled then self._fern.canvas:activate(id)
            elseif way == "west" then self:onReadNextResult() else self:onReadPrevResult() end
        elseif way == "south" then F.leave(self)
        elseif way ~= "north" then
            if self.refresh_callback then self.refresh_callback() end
            UIManager:setDirty(nil, "full")
            return false -- a long diagonal swipe takes a screenshot
        end
        return true
    end)
    override("onCloseWithKeys", function(self, no_clear)
        local f = self._fern
        if f.back_to and f.tab == "wiki" and not self.in_definition_search then return F.back(self) or true end
        return stock.onCloseWithKeys(self, no_clear)
    end)
    override("setTemporaryLargeWindowMode", function(self)
        self._fern.large = not self._fern.large
        F.redraw(self)
        return true
    end)
    for _i, name in ipairs({ "onShowResultsMenu", "showResultsAltMenu", "showWikiResultsMenu" }) do
        override(name, function(self) F.results(self) return true end)
    end
    override("showWikiFullOtherLangsMenu", function(self) F.languages(self) end)
end

local ok_dql, DQL = pcall(require, "ui/widget/dictquicklookup")
if ok_dql and type(DQL) == "table" and DQL._instantiateScrollWidget then
    local ok, err = pcall(M.hookWindow, DQL)
    if not ok then logger.warn("Fern lookup:", err) end
end

-- ── 5. The lookup field, its history and the lists ──────────────────────
-- One field for the dictionary and Wikipedia. Text typed in it is there again the
-- next time it opens for the same word, or for none, until a search uses it.
M.drafts = {}
local used -- forgets the text of the last field
function M.field(o)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    local row, more = {}, {}
    for _i, line in ipairs(o.buttons) do
        for _j, b in ipairs(line) do
            if b.id == "close" then -- the × and a tap outside do this
                o.fern_close = b.callback
            elseif b.text == _("Search Wikipedia") or b.text == _("Search dictionary") then
                row[b.text] = b
            else
                more[#more + 1] = b
            end
        end
    end
    local brought = o.input or ""
    local function done() M.drafts[brought] = nil end
    used = done
    local ui = o.fern_ui
    row[_("Search Wikipedia")] = row[_("Search Wikipedia")] or ui and ui.wikipedia and { text = _("Search Wikipedia"), callback = function()
        local text = dialog:getInputText()
        UIManager:close(dialog)
        ui.wikipedia:onLookupWikipedia(text, true)
    end } or nil
    row[_("Search dictionary")] = row[_("Search dictionary")] or ui and ui.dictionary and { text = _("Search dictionary"), callback = function()
        local text = dialog:getInputText()
        UIManager:close(dialog)
        ui.dictionary:onLookupWord(text, true)
    end } or nil
    o.buttons = {}
    if #more > 0 then o.buttons[1] = more end
    local last = {}
    for _i, name in ipairs({ _("Search Wikipedia"), _("Search dictionary") }) do
        local b = row[name]
        if b then
            local run = b.callback
            b.id, b.callback = "search" .. #last, function() done(); run() end
            last[#last + 1] = b
        end
    end
    o.buttons[#o.buttons + 1] = last
    for _i, b in ipairs(more) do
        b.id = b.id or "more" .. _i
        local run = b.callback
        if run and b.text ~= _("Search with preset") then b.callback = function() done(); run() end end
    end
    o.title, o.input_hint = _("Look up"), _("Word or phrase")
    o.input = M.drafts[brought] or brought
    local on
    local function toggle(redraw)
        if not (dialog and dialog.button_table) then return end
        local filled = dialog:getInputText():match("%S") ~= nil
        if filled == on then return end
        on = filled
        for _i, line in ipairs(o.buttons) do
            for _j, b in ipairs(line) do
                local button = dialog.button_table:getButtonById(b.id)
                if button then
                    button:enableDisable(filled)
                    if redraw then button:refresh() end
                end
            end
        end
    end
    o.edited_callback = function() toggle(true) end
    dialog = InputDialog:new(o)
    function dialog:onCloseDialog()
        local text = self:getInputText()
        M.drafts[brought] = text ~= "" and text ~= brought and text or nil
        if o.fern_close then o.fern_close() else UIManager:close(self) end
        return true
    end
    -- InputDialog builds itself again when the keyboard opens or the screen turns.
    local init = dialog.init
    function dialog:init(...)
        init(self, ...)
        on = nil
        M.closeButton(self)
        toggle()
    end
    M.closeButton(dialog)
    toggle()
    return dialog
end

-- The × of a field whose buttons are both searches.
function M.closeButton(dialog)
    local group, bar = dialog.vgroup, dialog.title_bar
    for i, child in ipairs(group or {}) do
        if child == bar then
            local size = bar:getSize()
            local overlap = require("ui/widget/overlapgroup"):new{ dimen = Geom:new{ w = size.w, h = size.h }, bar,
                require("ui/widget/iconbutton"):new{ icon = "close", width = 48, height = 48, padding = floor(max(0, min(24, (size.h - 48) / 2))),
                    overlap_align = "right", show_parent = dialog, callback = function() dialog:onCloseDialog() end } }
            group[i] = overlap
            if group.resetLayout then group:resetLayout() end
            return true
        end
    end
end

function M.history(o)
    local entries, book = {}, nil
    for _i, pair in ipairs(o.kv_pairs or {}) do
        if pair.callback then
            local text, full = tostring(pair[2]), nil
            text = text:gsub("^▱ ", ""):gsub("^▤ ", function() full = true return "" end)
            local lang
            text = text:gsub(" %[(%u[%u%-]*)%]$", function(code) lang = code return "" end)
            local sub = { book or "" }
            if full then sub[#sub + 1] = _.pgettext("Wikipedia", "Full article") end
            if lang then sub[#sub + 1] = language(lang) end
            entries[#entries + 1] = { text = text, sub = table.concat(sub, " · "), value = P.when(pair[1]), run = pair.callback }
        else
            book = tostring(pair[1]):gsub(":$", "")
        end
    end
    local title = o.title == _("Wikipedia history") and o.title or _("Lookup history")
    return P.sheet{ title = title, name = "fern_lookup_history", build = function(c, x, y, w, room)
        local h = P.list(c, x, y, w, room, #entries, function(i) return entries[i] end, 108)
        if c.pages > 1 then P.pager(c, x, y + h + 6, w); h = h + 108 end
        return h + 6
    end }
end

-- A stand-in for a class one stock file uses.
local function swap(fn, name, make)
    if type(fn) ~= "function" then return end
    local class, slot = userpatch.getUpValue(fn, name)
    if not class then return logger.warn("Fern lookup: no", name) end
    userpatch.replaceUpValue(fn, slot, setmetatable({ new = function(_class, o)
        if not disabled() then
            local ok, made = pcall(make, o, class)
            if ok and made then return made end
            if not ok then logger.warn("Fern lookup:", name, made) end
        end
        return class:new(o)
    end }, { __index = class }))
end
local LOOK_UP, HISTORY = _("Enter a word or phrase to look up"), { [_("Dictionary lookup history")] = true, [_("Wikipedia history")] = true }
local asking -- the module whose field is being made
local function lookupField(o)
    if o.title == LOOK_UP then
        o.fern_ui = asking and asking.ui
        return M.field(o)
    end
end
local function historyList(o) return HISTORY[o.title] and M.history(o) end
local function whileAsking(class, name)
    local fn = class[name]
    if type(fn) ~= "function" then return end
    class[name] = function(self, ...)
        asking = self
        local out = { pcall(fn, self, ...) }
        asking = nil
        if not out[1] then error(out[2], 0) end
        return unpack(out, 2, table.maxn(out))
    end
end
-- A search with a preset uses the text of the field, too.
local function presetRows(o, rows)
    for _i, row in ipairs(rows) do
        local run = row.run
        row.run = function() if used then used() end; run() end
    end
    return { title = o.title or _("Search with preset") }
end
-- Stock marks the order and the ones off for this book with a sign before the name.
function M.preferred(o, rows)
    if o.title ~= _("Select preferred dictionaries") then return presetRows(o, rows) end
    for _i, row in ipairs(rows) do
        local sign, name = row.text:match("^([^ ]+) (.+)$")
        local order = sign and #sign == 3 and util.splitToChars(sign)[1] == sign and row.hold
        if order then
            for n = 1, 20 do
                if sign == util.unicodeCodepointToUtf8(0x245F + n) then row.text, row.value, row.icon = name, tostring(n), "boxcheck" end
            end
            if sign == "⊗" then row.text, row.value, row.run = name, _("Off in this book"), row.hold end
        end
        row.icon, row.lines = row.icon or row.hold and "box" or "refresh", 4
    end
    return { title = _("Dictionaries for this book"), text = _("Tap the ones to show first, in the order you want. Hold one to turn it off or on for this book.") }
end
swap(ReaderDictionary.addToMainMenu, "KeyValuePage", historyList)
swap(ReaderDictionary.onShowDictionaryLookup, "InputDialog", function(o)
    if o.title == _("No results found") then
        o.title, o.input_hint, used = _("No results"), _("Word or phrase"), nil
        return
    end
    return lookupField(o)
end)
if ReaderDictionary.showSearchWithPresetDialog then
    local ButtonDialog, slot = userpatch.getUpValue(ReaderDictionary.showSearchWithPresetDialog, "ButtonDialog")
    if ButtonDialog then
        userpatch.replaceUpValue(ReaderDictionary.showSearchWithPresetDialog, slot, P.buttons(ButtonDialog, M.preferred))
    end
end
whileAsking(ReaderDictionary, "onShowDictionaryLookup")
local ok_rw, ReaderWikipedia = pcall(require, "apps/reader/modules/readerwikipedia")
if ok_rw and type(ReaderWikipedia) == "table" then
    swap(ReaderWikipedia.addToMainMenu, "KeyValuePage", historyList)
    swap(ReaderWikipedia.lookupInput, "InputDialog", lookupField)
    whileAsking(ReaderWikipedia, "lookupInput")
    local lookup = ReaderWikipedia.lookupWikipedia
    if type(lookup) == "function" then
        -- Wi-Fi can come up after the window that waited for it was closed.
        ReaderWikipedia.lookupWikipedia = function(self, word, is_sane, box, full, lang, callback)
            local request = callback and routes[callback]
            if request and not current(request) then return end
            return lookup(self, word, is_sane, box, full, lang, callback)
        end
    end
end
if ok_dql and type(DQL) == "table" and DQL.lookupInputWord then
    swap(DQL.lookupInputWord, "InputDialog", lookupField)
    local ButtonDialog, slot = userpatch.getUpValue(DQL.lookupInputWord, "ButtonDialog")
    if ButtonDialog then
        userpatch.replaceUpValue(DQL.lookupInputWord, slot, P.buttons(ButtonDialog, presetRows))
    end
end

-- Dictionaries to download: every one of a language, or those within it, or those to another.
function M.downloads(dictionary, lang, dicts)
    local filter, page = 1, nil
    local tabs = { { label = _("All") }, { label = tostring(lang), one = true }, { label = _("Bilingual"), one = false } }
    local function ask(dict)
        UIManager:show(W.frame{ title = _("Download this dictionary?"), body = table.concat({ dict.name,
                T(_("Language: %1–%2"), dict.lang_in, dict.lang_out), T(_("Entries: %1"), dict.entries), T(_("License: %1"), dict.license) }, "\n"),
            actions = { { label = _("Cancel"), cancel = true, id = "cancel", run = function() end }, W.primary(_("Download"), function()
                require("ui/network/manager"):runWhenOnline(function() dictionary:downloadDictionary(dict) end)
            end) } })
    end
    page = P.page{ title = _("Download a dictionary"), sub = tostring(lang), name = "fern_dictionary_download",
        build = function(c, x, y, w, room)
            local shown = {}
            for _i, dict in ipairs(dicts) do
                if tabs[filter].one == nil or tabs[filter].one == (dict.lang_in == dict.lang_out) then shown[#shown + 1] = dict end
            end
            local top = 24 + P.tabs(c, x, y + 24, w, tabs, filter, function(i) filter, c.page = i, 1; c:refresh() end) + 16
            if #shown == 0 then return P.empty(c, x, y + top, w, room - top, { icon = "book", title = _("No dictionaries here") }) end
            return top + P.list(c, x, y + top, w, room - top, #shown, function(i)
                local dict = shown[i]
                return { text = dict.name, sub = T(_("%1 · %2"), T(_("Language: %1–%2"), dict.lang_in, dict.lang_out), T(_("Entries: %1"), dict.entries)),
                    chevron = true, run = function() ask(dict) end }
            end)
        end }
    UIManager:show(page)
    return page
end
if type(ReaderDictionary.showDownload) == "function" and type(ReaderDictionary.downloadDictionary) == "function" then
    local stock_download = ReaderDictionary.showDownload
    ReaderDictionary.showDownload = function(self, lang, dicts)
        if disabled() then return stock_download(self, lang, dicts) end
        local ok, err = pcall(M.downloads, self, lang, dicts)
        if not ok then
            logger.warn("Fern lookup:", err)
            return stock_download(self, lang, dicts)
        end
    end
end

-- The waits: a clock, one phrase and Cancel.
local function short(word)
    local chars = util.splitToChars(tostring(word))
    return #chars > 24 and table.concat(chars, "", 1, 23) .. "…" or tostring(word)
end
if type(ReaderDictionary.showLookupInfo) == "function" then
    local stock_info = ReaderDictionary.showLookupInfo
    ReaderDictionary.showLookupInfo = function(self, word, show_delay)
        if disabled() then return stock_info(self, word, show_delay) end
        self.lookup_progress_msg = P.wait(T(self.is_wiki and _("Searching Wikipedia for “%1”…") or _("Looking up “%1”…"), short(word)), show_delay)
        UIManager:show(self.lookup_progress_msg)
    end
end
if type(ReaderDictionary.showDict) == "function" then
    local shown = ReaderDictionary.showDict
    ReaderDictionary.showDict = function(self, word, results, boxes, link, callback, ...)
        local request = callback and routes[callback]
        if not request then return shown(self, word, results, boxes, link, callback, ...) end
        self:dismissLookupInfo()
        if type(results) ~= "table" or not results[1] then return end
        if current(request) then F.arrive(request, results) else freeImages(results) end
    end
end

-- ── 6. Translation ──────────────────────────────────────────────────────
-- The original above its translation. A failure keeps the original on screen.
function M.readTranslation(result, text)
    local function filled(part) return type(part) == "table" and #part > 0 end
    local function line(part) return type(part) == "string" and part:gsub("\n", "") or "" end
    local function numbered(i) return util.unicodeCodepointToUtf8(10101 + min(i, 10)) end
    local out = { original = text, main = "", headings = {} }
    local all = {}
    if filled(result[1]) then
        local source, translated, sound = {}, {}, {}
        for _i, part in ipairs(result[1]) do
            translated[#translated + 1] = type(part[1]) == "string" and part[1] or ""
            source[#source + 1] = type(part[2]) == "string" and part[2] or nil
            sound[#sound + 1] = type(part[4]) == "string" and part[4] or nil
        end
        if #source > 0 then out.original = table.concat(source, " ") end
        out.main = table.concat(translated, " ")
        if #sound > 0 then all[1] = table.concat(sound, " ") end
    end
    all[#all + 1] = out.main
    if filled(result[6]) then
        out.headings[1] = _("Alternate translations:")
        all[#all + 1] = out.headings[1]
        for _i, part in ipairs(result[6]) do
            if type(part[3]) == "table" then
                all[#all + 1] = line(part[1])
                for j, choice in ipairs(part[3]) do all[#all + 1] = numbered(j) .. " " .. line(choice[1]) end
            end
        end
    end
    if filled(result[13]) then
        out.headings[#out.headings + 1] = _("Definition:")
        all[#all + 1] = _("Definition:")
        for i, part in ipairs(result[13]) do
            if type(part[2]) == "table" then
                all[#all + 1] = numbered(i) .. " " .. line(part[1])
                for _j, meaning in ipairs(part[2]) do all[#all + 1] = "– " .. line(meaning[1]) end
            end
        end
    end
    out.text = table.concat(all, "\n")
    out.more = #all > 1
    out.source = type(result[3]) == "string" and result[3] or nil
    return out
end

-- spec: original, from, to, found (what readTranslation made) or offline,
-- save(text), retry, dialog (the sheet it was opened from), clear, near.
function M.translationSheet(spec)
    local sheet
    local function leave()
        if spec.dialog and spec.dialog() then spec.dialog():onClose() end
        if spec.clear then spec.clear() end
    end
    local from = spec.from and spec.from ~= "auto" and language(spec.from) or nil
    local found = spec.found
    local actions
    if not found then
        actions = { { label = _("Close"), id = "cancel", run = function() end },
            W.primary(_("Retry"), function() spec.retry() end) }
    end
    local function copy(text) Device.input.setClipboardText(text) end
    local function either(title, run)
        if not found.more then return run(found.main) end
        return P.choose{ title = title, near = spec.near, rows = {
            { id = "main", text = _("Main translation"), sub = found.main, run = function() run(found.main) end },
            { id = "all", text = _("Everything"), sub = _("With alternate translations and definitions"), run = function() run(found.text) end } } }
    end
    local list -- the sheet that asks which part
    local function which(title, run)
        return function()
            list = either(title, function(text)
                if list then UIManager:close(list); list = nil end
                run(text)
            end)
        end
    end
    sheet = P.sheet{
        title = _("Translation"), sub = from and from .. " → " .. language(spec.to) or language(spec.to), name = "fern_translation",
        back = spec.dialog and function() UIManager:close(sheet) end or nil, mark = not found and "warning" or nil,
        cancel = leave, near = spec.near, actions = actions,
        icons = found and spec.long and { { icon = "search", id = "find", run = function() P.find(sheet) end } } or nil,
        build = function(c, x, y, w, room)
            local top = y
            local lines = sheet and sheet.unfolded and 14 or P.landscape() and 2 or 4
            local original, cut = P.italic(c, spec.original, 36, w - 16, lines)
            local oh = original:getSize().h
            c:place(original, x + 8, y + 26)
            if cut or sheet and sheet.unfolded then
                c:target("original", x - 20, y, w + 40, oh + 40, function() sheet.unfolded = not sheet.unfolded; c:refresh() end)
            end
            y = y + 26 + oh + 22
            if not found then
                local offline = spec.offline
                local head = c:box(offline and _("No connection") or _("No translation"), 38, w - 16, { bold = true })
                local text = c:box(offline and _("Connect to Wi-Fi and try again.") or _("The service did not answer. Try again in a moment."), 38, w - 16)
                c:place(head, x + 8, y + 10)
                c:place(text, x + 8, y + 14 + head:getSize().h)
                return y + 14 + head:getSize().h + text:getSize().h + 26 - top
            end
            local buttons = 96 + 28
            y = y + c:paragraph(found.text, x + 8, y, w - 16, room - (y - top) - buttons - 24, 44, found.headings) + 24
            local each = spec.save and floor((w - 18) / 2) or w
            P.button(c, "copy", x, y, each, _("Copy"), which(_("Copy"), copy), { icon = "copy" })
            if spec.save then
                P.button(c, "note", x + w - each, y, each, _("Save to note"), which(_("Save to note"), function(text)
                    UIManager:close(sheet)
                    spec.save(text)
                end), { icon = "sheet-note" })
            end
            return y + buttons - top
        end,
    }
    UIManager:show(sheet)
    return sheet
end

if ok_tr and type(Translator._showTranslation) == "function" and type(Translator.loadPage) == "function" then
    local stock_translation = Translator._showTranslation
    Translator._showTranslation = function(self, text, detailed, source, target, from_highlight, index)
        if disabled() then return stock_translation(self, text, detailed, source, target, from_highlight, index) end
        target = target or self:getTargetLanguage()
        source = source or self:getSourceLanguage()
        local wait = P.wait(_("Translating…"))
        UIManager:show(wait)
        UIManager:forceRePaint()
        local completed, result = require("ui/trapper"):dismissableRunInSubprocess(function()
            return self:loadPage(text, target, source)
        end, wait)
        if not completed then return end -- the reader stopped it
        wait.dismiss_callback = nil
        UIManager:close(wait)
        local reader = package.loaded["apps/reader/readerui"]
        local hl = from_highlight and reader and reader.instance and reader.instance.highlight or nil
        local spec = { original = text, from = source, to = target }
        if hl then
            local boxes = not hl.ui.paging and hl.selected_text and hl.selected_text.sboxes
            spec.near = near{ word_boxes = boxes }
            spec.dialog = hl.highlight_dialog and function() return hl.highlight_dialog end or nil
            spec.clear = function() if not hl.highlight_dialog then hl:clear() end end
            spec.save = function(saved)
                UIManager:close(hl.highlight_dialog)
                hl.highlight_dialog = nil
                if index then hl:editNote(index, false, saved) else hl:addNote(saved) end
            end
        end
        if type(result) == "table" then
            spec.found = M.readTranslation(result, text)
            spec.original, spec.from = spec.found.original, spec.found.source or source
            spec.long = #spec.found.text > 600
        else
            spec.offline = not M.online()
            spec.retry = function() self:showTranslation(text, detailed, source, target, from_highlight, index) end
        end
        M.translationSheet(spec)
    end
end

-- ── 7. Links that leave the book ────────────────────────────────────────
local ok_link, ReaderLink = pcall(require, "apps/reader/modules/readerlink")
if ok_link and type(ReaderLink) == "table" and type(ReaderLink.onGoToExternalLink) == "function" then
    local ButtonDialog, slot = userpatch.getUpValue(ReaderLink.onGoToExternalLink, "ButtonDialog")
    if ButtonDialog then
        local plain = P.pattern(_("External link:\n\n%1"))
        userpatch.replaceUpValue(ReaderLink.onGoToExternalLink, slot, P.buttons(ButtonDialog, function(o, rows)
            for i = #rows, 1, -1 do if rows[i].text == _("Cancel") then table.remove(rows, i) end end
            local address = tostring(o.title):match(plain)
            if address then return { title = _("External link"), sub = address, rows = rows } end
            -- A Wikipedia article: stock's sentence says which, and whether it is saved.
            return { title = _("Wikipedia"), rows = rows, text = o.title }
        end, { [_("Copy")] = "copy", [_("Read online")] = "cloud", [_("Read EPUB")] = "book", [_("Open in browser")] = "arrow",
            [_("Show QR code")] = "grid", [_("Add to Wallabag")] = "plus" }))
    end
end

P.reword{
    { stock = _("Would you like to read this local document?\n\n%1\n"), title = _("Read this document?"), body = "%1", ok = _("Read") },
    { stock = _("Invalid or external link:\n%1"), build = function(_widget, _entry, found)
        return W.frame{ title = _("This link does not open"), icon = P.ink .. "warning.svg", body = found[1],
            actions = { { label = _("Close"), cancel = true, id = "cancel", run = function() end } } }
    end },
    { stock = _("Dictionary filesize is %1. Continue with download?"), title = _("Continue with the download?"), body = _("The file is %1.") },
    { stock = _("%1 does not look like a valid Wikipedia language."), title = _("Check the language"),
        body = _("Wikipedia has no language “%1”. Write codes such as en or es, with a space between them.") },
    { stock = _("Clean dictionary lookup history?"), title = _("Clear lookup history?"), body = _("The list of looked-up words is erased."), ok = _("Clear") },
    { stock = _("Clean Wikipedia history?"), title = _("Clear Wikipedia history?"), body = _("The list of articles is erased."), ok = _("Clear") },
}

-- ── 8. Vocabulary builder ───────────────────────────────────────────────
local ok_vocabulary, Vocabulary = pcall(function() return dofile(dir .. "FernVocabulary.lua")(P, W) end)
if ok_vocabulary then
    M.vocabulary = Vocabulary
    P.reword{ { stock = _("Remove word \"%1\" from vocabulary builder?"), title = _("Remove word?"), body = "%1\n" .. _("Its review history goes with it."), ok = _("Remove") } }
    if userpatch.registerPatchPluginFunc then
        userpatch.registerPatchPluginFunc("vocabbuilder", function(plugin)
            local ok, err = pcall(Vocabulary.install, plugin)
            if not ok then logger.warn("Fern vocabulary:", err) end
        end)
    end
else
    logger.warn("Fern vocabulary:", Vocabulary)
end

package.loaded.fern_reading_lookup = M
return M
