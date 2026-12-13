-- run-host: {patches}/2-fern-reading-lookup.lua
-- Host test for patches/2-fern-reading-lookup.lua (no KOReader frontend):
-- 1. the word sheet's Dictionary shows its result as a subpage of the word
--    sheet (← back to the word, × to the page), with the dictionary and
--    count, Full entry (stock's window at the same result) and Wikipedia
--    ("Offline · Connect" when offline); Dictionary actions opens stock on
--    a miss; every other lookup is stock's;
-- 2. a cancelled lookup, Wikipedia request or translation shows nothing;
-- 3. no exact match runs fuzzy search without asking (presets keep stock).
-- The stand-ins follow stock's ReaderDictionary.stardictLookup/showDict/
-- showNoResultsDialog (readerdictionary.lua:1425-1565) and
-- Translator:_showTranslation (translator.lua:657-674).
local patch = assert(arg[1], "pass the reading lookup patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

local stack, ticks, events = {}, {}, {}
local UIManager = {
    show = function(_, w) stack[#stack + 1] = w end,
    close = function(_, w)
        for i = #stack, 1, -1 do if stack[i] == w then table.remove(stack, i) end end
        if w.onCloseWidget then w:onCloseWidget() end
    end,
    nextTick = function(_, fn) ticks[#ticks + 1] = fn end,
    setDirty = function() end,
}
local function runTicks()
    local list = ticks
    ticks = {}
    for _, fn in ipairs(list) do fn() end
end
local function shown(text)
    for _, w in ipairs(stack) do if w.text == text then return true end end
    return false
end
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/event"] = { new = function(_, name, ...) return { name = name, args = { ... } } end }
package.loaded.logger = { warn = function(...) print("warn", ...) end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
package.loaded.util = { htmlToPlainTextIfHtml = function(t) return (t:gsub("<[^>]+>", "")) end }
local online = true
package.loaded["ui/network/manager"] = { isConnected = function() return online end }
local presets = {}
package.loaded["ui/presets"] = { getPresets = function() return presets end }
local settings = {}
G_reader_settings = { isTrue = function(_, k) return settings[k] == true end }

-- DictQuickLookup: stock's window list and changeDictionary.
local DQL = { window_list = {} }
package.loaded["ui/widget/dictquicklookup"] = DQL

-- ReaderDictionary: the flow stock runs.
local RD = {}
RD.__index = RD
local stock_shown = {}
function RD:dismissLookupInfo()
    self.info_dismissed = (self.info_dismissed or 0) + 1
    if self.lookup_progress_msg then UIManager:close(self.lookup_progress_msg) end
    self.lookup_progress_msg = nil
end
function RD:startSdcv(word, _names, fuzzy)
    self.sdcv_calls[#self.sdcv_calls + 1] = { word = word, fuzzy = fuzzy }
    return self.next_results(fuzzy)
end
function RD:stardictLookup(word, dict_names, fuzzy_search, boxes, link, dict_close_callback)
    self.lookup_events = (self.lookup_events or 0) + 1
    self.lookup_progress_msg = { text = "Searching…" }
    UIManager:show(self.lookup_progress_msg)
    local results = self:startSdcv(word, dict_names, fuzzy_search)
    local function lookupCancelled()
        if self.highlight then self.highlight:clear() end
        if dict_close_callback then dict_close_callback() end
    end
    if self.quick_cancel and results and results.lookup_cancelled then
        lookupCancelled()
        return
    end
    if results and results[1].no_result then
        local handled = self:showNoResultsDialog(word, dict_names, fuzzy_search, boxes, link, dict_close_callback, lookupCancelled)
        if handled then return end
    end
    self:showDict(word, results, boxes, link, dict_close_callback)
end
function RD:showDict(word, results, _boxes, _link, _cb)
    self:dismissLookupInfo()
    local window = { word = word, results = results, text = "dict window", dict_index = 1 }
    function window:changeDictionary(i) self.dict_index = i end
    self.dict_window = window
    stock_shown[#stock_shown + 1] = window
    UIManager:show(window)
end
function RD:showNoResultsDialog(word, _names, fuzzy_search)
    self:dismissLookupInfo()
    if fuzzy_search and #presets == 0 then return false end
    UIManager:show({ text = "Would you like to use fuzzy search?", word = word })
    return true
end
package.loaded["apps/reader/modules/readerdictionary"] = RD

local Translator = {}
function Translator:_showTranslation(text)
    if self.cancel then UIManager:show({ text = "Translation interrupted." }); return end
    UIManager:show({ text = "translation of " .. text })
end
package.loaded["ui/translator"] = Translator

local M = dofile(patch)
check(package.loaded.fern_reading_lookup == M, "module published")

-- The word sheet (2-kobo-reader-sheets.lua) as far as the lookup uses it.
local Sheets = {}
package.loaded.kobo_reader_sheets = Sheets
local function newSheet(hl)
    local sheet = { stack = { { title = "Selected word", rows = {} } }, kind = "word" }
    function sheet:page() return self.stack[#self.stack] end
    function sheet:push(p) self.stack[#self.stack + 1] = p end
    function sheet:back() if #self.stack > 1 then table.remove(self.stack) end end
    function sheet:relayout() self.relayouts = (self.relayouts or 0) + 1 end
    function sheet:onClose()
        if hl.hold_pos then hl:clear() end
        UIManager:close(self)
    end
    function sheet:onCloseWidget() if hl.highlight_dialog == self then hl.highlight_dialog = nil end end
    return sheet
end
function Sheets.showSelection(hl)
    local sheet = newSheet(hl)
    hl.highlight_dialog = sheet
    UIManager:show(sheet)
    Sheets.opened = (Sheets.opened or 0) + 1
    return sheet
end

local function results2()
    return {
        { dict = "Oxford", word = "shore", definition = "noun · the land along the edge of a sea.\n\nverb · to prop." },
        { dict = "Collins", word = "shore", definition = "<b>the land</b> by water", is_html = true },
    }
end
local function setup(opts)
    opts = opts or {}
    stack, ticks, stock_shown = {}, {}, {}
    Sheets.opened = 0
    local hl = { selected_text = { text = "shore" }, hold_pos = {}, clear_id = 0, cleared = 0 }
    hl.ui = { handleEvent = function(_, e)
        e.hold_pos = hl.hold_pos
        events[#events + 1] = e
    end }
    function hl:getClearId() self.clear_id = self.clear_id + 1; return self.clear_id end
    function hl:clear()
        self.cleared = self.cleared + 1
        self.hold_pos = nil
        self.selected_text = nil
    end
    local dict = setmetatable({ highlight = hl, sdcv_calls = {},
        next_results = opts.results or function() return results2() end }, RD)
    if opts.from_sheet ~= false then
        Sheets._word_return = { hl = hl, selected = hl.selected_text, before = {} }
    else
        Sheets._word_return = nil
    end
    return hl, dict
end
local function ids(page)
    local out = {}
    for _, r in ipairs(page.rows) do out[#out + 1] = r.id end
    return table.concat(out, ",")
end
local function row(page, id)
    for _, r in ipairs(page.rows) do if r.id == id then return r end end
end

-- 1. From the word sheet: one tap (Dictionary) to the result, beside the word.
local hl, dict = setup()
dict:stardictLookup("shore", {}, true)
local sheet = hl.highlight_dialog
check(sheet ~= nil, "the word sheet is back")
eq(#stock_shown, 0, "no stock dictionary window")
eq(sheet and #sheet.stack, 2, "the result is a subpage: ← returns to the word sheet")
local page = sheet and sheet:page()
eq(page and page.title, "shore", "headword as the title")
eq(page and page.quote, "noun · the land along the edge of a sea.\nverb · to prop.", "definition as body text")
eq(page and page.quote_style, "body", "body text, not a quote")
eq(page and ids(page), "source,full,wiki", "rows: source, Full entry, Wikipedia (none the word sheet has)")
eq(page and row(page, "source").text, "Oxford · 1 of 2", "source names the dictionary and the count")
check(hl.clear_id == 1, "stock's delayed clear dropped: the word stays marked")
check((dict.info_dismissed or 0) >= 1, "the wait message is closed")
check(Sheets._word_return == nil, "pending return used")
eq(hl.cleared, 0, "the word is still selected")
-- ← (one tap) back to the word sheet.
sheet:back()
eq(#sheet.stack, 1, "←: the word sheet")

-- 2. The source row lists the results; a pick shows that result.
hl, dict = setup()
dict:stardictLookup("shore", {}, true)
sheet = hl.highlight_dialog
local list = row(sheet:page(), "source").page()
eq(#list.rows, 2, "results list: one row per result")
check(list.rows[1].checked_func() and not list.rows[2].checked_func(), "results list: ✓ on the current result")
sheet:push(list)
list.rows[2].callback()
eq(#sheet.stack, 2, "pick: back on the lookup page, ← still to the word")
eq(sheet:page().quote, "the land by water", "pick: the second result, HTML as plain text")
eq(row(sheet:page(), "source").text, "Collins · 2 of 2", "pick: source and count follow")

-- 3. Full entry: stock's window at the same result; the sheet closes, the
--    word stays marked and "Back to word" is armed again.
row(sheet:page(), "full").callback()
eq(#stock_shown, 1, "Full entry: stock's window")
eq(stock_shown[1].dict_index, 2, "Full entry: at the same result")
check(hl.highlight_dialog == nil, "Full entry: the sheet closed")
eq(hl.cleared, 0, "Full entry: the word stays marked")
check(Sheets._word_return and Sheets._word_return.hl == hl, "Full entry: Back to word armed")

-- 4. Wikipedia: "Offline · Connect" when offline; the tap runs stock's lookup.
hl, dict = setup()
dict:stardictLookup("shore", {}, true)
sheet = hl.highlight_dialog
local wiki = row(sheet:page(), "wiki")
eq(wiki.value_func(), nil, "online: no note on the Wikipedia row")
online = false
eq(wiki.value_func(), "Offline · Connect", "offline: the row says so in the sheet")
online = true
events = {}
wiki.callback()
eq(events[1] and events[1].name, "LookupWikipedia", "Wikipedia: stock's lookup")
eq(events[1] and events[1].args[1], "shore", "Wikipedia: for the word")
check(hl.highlight_dialog == nil, "Wikipedia: the sheet makes way")
eq(hl.cleared, 1, "Wikipedia: dismissing the sheet clears the word once")
eq(events[1] and events[1].hold_pos, nil, "Wikipedia: no stale hold to catch the next page-turn tap")

-- 5. A miss keeps Wikipedia and the stock dictionary actions reachable.
hl, dict = setup({ results = function() return { { dict = "Not available", word = "shroe",
    definition = "No results.", no_result = true } } end })
dict:stardictLookup("shroe", {}, true)
sheet = hl.highlight_dialog
eq(sheet and sheet:page().quote, "No results.", "no result: said in the sheet")
page = sheet and sheet:page()
eq(page and ids(page), "full,wiki", "no result: Dictionary actions and Wikipedia")
local actions = page and row(page, "full")
eq(actions and actions.text, "Dictionary actions", "no result: native actions have a visible label")
if actions then actions.callback() end
eq(#stock_shown, 1, "Dictionary actions opens the native window that supplies vocabulary capture")
local miss = stock_shown[1]
eq(miss and miss.word, "shroe", "the dictionary window receives the unmatched word")
check(miss and miss.results[1].no_result, "the dictionary window receives the original miss")
check(hl.highlight_dialog == nil and hl.cleared == 0, "native actions close the sheet and keep the selection")
check(Sheets._word_return and Sheets._word_return.hl == hl, "native actions keep Back to word armed")

-- 6. Not from the word sheet, or Wikipedia: stock's window.
hl, dict = setup({ from_sheet = false })
dict:stardictLookup("shore", {}, true)
eq(#stock_shown, 1, "a passage or gesture lookup: stock's window")
eq(Sheets.opened, 0, "no sheet")
hl, dict = setup()
dict.is_wiki = true
dict:showDict("shore", results2())
eq(#stock_shown, 1, "Wikipedia result: stock's window")

-- 7. A result that arrives while the word sheet is still open waits a tick.
hl, dict = setup()
hl.highlight_dialog = { still = true }
dict:showDict("shore", results2())
eq(Sheets.opened, 0, "result before the sheet closed: deferred")
hl.highlight_dialog = nil
runTicks()
eq(Sheets.opened, 1, "deferred: shown on the next tick")

-- 8. QR4: a cancelled lookup shows nothing and clears the word.
local closed = 0
hl, dict = setup({ results = function()
    return { { dict = "Not available", word = "shore", definition = "Dictionary lookup interrupted.",
        no_result = true, lookup_cancelled = true }, lookup_cancelled = true }
end })
dict:stardictLookup("shore", {}, true, nil, nil, function() closed = closed + 1 end)
eq(#stack, 0, "cancelled: no window, no box")
eq(hl.cleared, 1, "cancelled: the selection is cleared")
eq(closed, 1, "cancelled: the caller's close callback runs")
-- With fuzzy search off, the cancel still asks nothing.
hl, dict = setup({ results = function()
    return { { no_result = true, lookup_cancelled = true, definition = "x" }, lookup_cancelled = true }
end })
dict:stardictLookup("shore", {}, false)
eq(#stack, 0, "cancelled, fuzzy off: no fuzzy question")
eq(#dict.sdcv_calls, 1, "cancelled, fuzzy off: no second lookup")
-- Cancelling the retry can return completed hits from the first directory.
for _, quick_cancel in ipairs({ false, true }) do
    closed = 0
    hl, dict = setup({ results = function(fuzzy)
        if not fuzzy then return { { no_result = true, definition = "No results" } } end
        local partial = results2()
        partial.lookup_cancelled = true
        return partial
    end })
    dict.quick_cancel = quick_cancel
    dict:stardictLookup("shore", {}, false, nil, nil, function() closed = closed + 1 end)
    eq(#dict.sdcv_calls, 2, "cancelled retry: exact and fuzzy queries ran")
    eq(#stack, 0, "cancelled retry: partial results open no window")
    eq(hl.cleared, 1, "cancelled retry: the selection is cleared once")
    eq(closed, 1, "cancelled retry: the close callback runs once")
    eq(Sheets._word_return, nil, "cancelled retry: the word-sheet return is cleared")
end
-- Wikipedia interrupted.
hl, dict = setup({ from_sheet = false })
dict.is_wiki = true
dict:showDict("shore", { { dict = "Wikipedia EN", word = "shore", definition = "Wikipedia request interrupted." } })
eq(#stack, 0, "Wikipedia interrupted: nothing shown")
-- Translation interrupted; other boxes still show, and outside a translation
-- nothing is filtered.
Translator.cancel = true
Translator:_showTranslation("orilla")
check(not shown("Translation interrupted."), "translation interrupted: no box")
Translator.cancel = false
Translator:_showTranslation("orilla")
check(shown("translation of orilla"), "translation: the result shows")
UIManager:show({ text = "Translation interrupted." })
check(shown("Translation interrupted."), "outside a translation: not filtered")

-- 9. QR8: no exact match with fuzzy search off runs fuzzy search at once.
hl, dict = setup({ results = function(fuzzy)
    if fuzzy then return results2() end
    return { { dict = "Not available", word = "shores", definition = "No results.", no_result = true } }
end })
dict:stardictLookup("shores", {}, false)
check(not shown("Would you like to use fuzzy search?"), "fuzzy: not asked")
eq(#dict.sdcv_calls, 2, "fuzzy: two dictionary queries")
eq(dict.lookup_events, 1, "fuzzy: one word lookup event and history entry")
check(not shown("Searching…"), "fuzzy: no orphaned wait message")
eq(dict.sdcv_calls[2] and dict.sdcv_calls[2].fuzzy, true, "fuzzy: the second lookup is fuzzy")
eq(hl.highlight_dialog and hl.highlight_dialog:page().title, "shore", "fuzzy: the closest word in the sheet")
hl, dict = setup({ results = function()
    return { { no_result = true, definition = "No results." } }
end })
dict:stardictLookup("shores", {}, false)
eq(#dict.sdcv_calls, 2, "fuzzy miss: only one retry")
check(not shown("Searching…") and not shown("Would you like to use fuzzy search?"),
    "fuzzy miss: no leftover wait or redundant question")
-- With presets, stock's dialog (it offers them).
presets = { "Mine" }
hl, dict = setup({ results = function() return { { no_result = true, definition = "No results." } } end })
dict:stardictLookup("shores", {}, false)
check(shown("Would you like to use fuzzy search?"), "presets: stock's dialog")
presets = {}

-- 10. Off: stock throughout.
settings.kobo_reader_sheets_off = true
hl, dict = setup()
dict:stardictLookup("shore", {}, true)
eq(#stock_shown, 1, "off: stock's window")
hl, dict = setup({ results = function() return { { no_result = true, definition = "No results." } } end })
dict:stardictLookup("shores", {}, false)
check(shown("Would you like to use fuzzy search?"), "off: stock asks")
Translator.cancel = true
Translator:_showTranslation("orilla")
check(shown("Translation interrupted."), "off: stock's box")
Translator.cancel = false
settings.kobo_reader_sheets_off = nil

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
