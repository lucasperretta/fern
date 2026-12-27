-- run-host:
-- covers: patches/2-fern-reading-lookup.lua patches/2-kobo-reader-sheets.lua
-- covers: patches/FernVocabulary.lua
-- covers: patches/FernStatistics.lua patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/FernPlugin.lua
-- tier: everyday
-- The dictionary from the Selected word sheet.
-- Lookup (2-fern-reading-lookup.lua):
-- 1. the sheet's Dictionary shows its result as a subpage of the sheet (← back to the word, × to the
--    page), with the dictionary and count, Full entry (stock's window at the same result) and Wikipedia
--    ("Offline · Connect" when offline); Dictionary actions opens stock on a miss; every other lookup is
--    stock's;
-- 2. a cancelled lookup, Wikipedia request or translation shows nothing (the translation's sheet: tests/phase9/o.lua);
-- 3. no exact match runs fuzzy search without asking (presets keep stock).
-- Closing stock's window (2-kobo-reader-sheets.lua): × goes to the page as stock (the word is cleared after
-- stock's delay); its "Close" button becomes "Back to word", which shows the Selected word sheet again with
-- the word still marked; the Back key does the same, and an outside tap goes to the page as ×. Wikipedia,
-- nested lookups and lookups not from the sheet are stock. The value of an earlier option for this is deleted.
-- The stand-ins follow stock's ReaderDictionary.stardictLookup/showDict/showNoResultsDialog
-- (readerdictionary.lua:1425-1565) and Translator:_showTranslation (translator.lua:657-674).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq

-- ── Lookup: the result on the Selected word sheet ───────────────────────
-- With the parts that draw Fern's window, and once without: a sheet still answers when they don't load.
for _, parts in ipairs({ true, false }) do
    local k = T.koreader{ width = 1264, height = 1680, color = true }
    local ui, UIManager, settings = k.ui, k.ui.manager, k.settings
    local events = {}
    local online, presets = true, {}
    T.module("ui/network/manager", { isConnected = function() return online end })
    T.module("ui/presets", { getPresets = function() return presets end })
    local warned = 0
    if parts then
        T.use("widgets")
        T.use("registry")
    else
        T.module("fern_statistics", "broken")
        package.loaded.logger.warn = function() warned = warned + 1 end
    end

    -- DictQuickLookup: stock's window list and changeDictionary.
    local DQL = { window_list = {} }
    T.module("ui/widget/dictquicklookup", DQL)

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
        UIManager:show({ text = "Would you like to use fuzzy search?", word = word, fuzzy = fuzzy_search })
        return true
    end
    T.module("apps/reader/modules/readerdictionary", RD)

    local Translator = {}
    function Translator:_showTranslation(text)
        if self.cancel then UIManager:show({ text = "Translation interrupted." }); return end
        UIManager:show({ text = "translation of " .. text })
    end
    function Translator:loadPage() end
    T.module("ui/translator", Translator)

    local M = T.patch("2-fern-reading-lookup")
    check(package.loaded.fern_reading_lookup == M, "module published")
    eq(M.parts ~= nil and M.field ~= nil, parts, "the parts of Fern's window")
    eq(warned, parts and 0 or 1, "only parts that don't load leave a warning")

    -- The Selected word sheet (2-kobo-reader-sheets.lua) as far as the lookup uses it.
    local Sheets = {}
    T.module("kobo_reader_sheets", Sheets)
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
        ui.reset()
        stock_shown = {}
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

    -- 1. From the Selected word sheet: one tap (Dictionary) to the result, beside the word.
    local hl, dict = setup()
    dict:stardictLookup("shore", {}, true)
    local sheet = hl.highlight_dialog
    check(sheet ~= nil, "the Selected word sheet is back")
    eq(#stock_shown, 0, "no stock dictionary window")
    eq(sheet and #sheet.stack, 2, "the result is a subpage: ← returns to the Selected word sheet")
    local page = sheet and sheet:page()
    eq(page and page.title, "shore", "headword as the title")
    eq(page and page.quote, "noun · the land along the edge of a sea.\nverb · to prop.", "definition as body text")
    eq(page and page.quote_style, "body", "body text, not a quote")
    eq(page and ids(page), "source,full,wiki", "rows: source, Full entry, Wikipedia (none the Selected word sheet has)")
    eq(page and row(page, "source").text, "Oxford · 1 of 2", "source names the dictionary and the count")
    check(hl.clear_id == 1, "stock's delayed clear dropped: the word stays marked")
    check((dict.info_dismissed or 0) >= 1, "the wait message is closed")
    check(Sheets._word_return == nil, "pending return used")
    eq(hl.cleared, 0, "the word is still selected")
    -- ← (one tap) back to the Selected word sheet.
    sheet:back()
    eq(#sheet.stack, 1, "←: the Selected word sheet")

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
    eq(events[1] and events[1].handler, "onLookupWikipedia", "Wikipedia: stock's lookup")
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

    -- 6. Not from the Selected word sheet, or Wikipedia: stock's window.
    hl, dict = setup({ from_sheet = false })
    dict:stardictLookup("shore", {}, true)
    eq(#stock_shown, 1, "a passage or gesture lookup: stock's window")
    eq(Sheets.opened, 0, "no sheet")
    hl, dict = setup()
    dict.is_wiki = true
    dict:showDict("shore", results2())
    eq(#stock_shown, 1, "Wikipedia result: stock's window")

    -- 7. A result that arrives while the Selected word sheet is still open waits a tick.
    hl, dict = setup()
    hl.highlight_dialog = { still = true }
    dict:showDict("shore", results2())
    eq(Sheets.opened, 0, "result before the sheet closed: deferred")
    hl.highlight_dialog = nil
    ui.tick()
    eq(Sheets.opened, 1, "deferred: shown on the next tick")

    -- 8. A cancelled lookup shows nothing and clears the word.
    local closed = 0
    hl, dict = setup({ results = function()
        return { { dict = "Not available", word = "shore", definition = "Dictionary lookup interrupted.",
            no_result = true, lookup_cancelled = true }, lookup_cancelled = true }
    end })
    dict:stardictLookup("shore", {}, true, nil, nil, function() closed = closed + 1 end)
    eq(#ui.windows(), 0, "cancelled: no window, no box")
    eq(hl.cleared, 1, "cancelled: the selection is cleared")
    eq(closed, 1, "cancelled: the caller's close callback runs")
    -- With fuzzy search off, the cancel still asks nothing.
    hl, dict = setup({ results = function()
        return { { no_result = true, lookup_cancelled = true, definition = "x" }, lookup_cancelled = true }
    end })
    dict:stardictLookup("shore", {}, false)
    eq(#ui.windows(), 0, "cancelled, fuzzy off: no fuzzy question")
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
        eq(#ui.windows(), 0, "cancelled retry: partial results open no window")
        eq(hl.cleared, 1, "cancelled retry: the selection is cleared once")
        eq(closed, 1, "cancelled retry: the close callback runs once")
        eq(Sheets._word_return, nil, "cancelled retry: the Selected word sheet return is cleared")
    end
    -- Wikipedia interrupted.
    hl, dict = setup({ from_sheet = false })
    dict.is_wiki = true
    dict:showDict("shore", { { dict = "Wikipedia EN", word = "shore", definition = "Wikipedia request interrupted." } })
    eq(#ui.windows(), 0, "Wikipedia interrupted: nothing shown")
    -- Outside a translation nothing is filtered.
    UIManager:show({ text = "Translation interrupted." })
    check(ui.shown("Translation interrupted."), "outside a translation: not filtered")

    -- 9. No exact match with fuzzy search off runs fuzzy search at once.
    hl, dict = setup({ results = function(fuzzy)
        if fuzzy then return results2() end
        return { { dict = "Not available", word = "shores", definition = "No results.", no_result = true } }
    end })
    dict:stardictLookup("shores", {}, false)
    check(not ui.shown("Would you like to use fuzzy search?"), "fuzzy: not asked")
    eq(#dict.sdcv_calls, 2, "fuzzy: two dictionary queries")
    eq(dict.lookup_events, 1, "fuzzy: one word lookup event and history entry")
    check(not ui.shown("Searching…"), "fuzzy: no orphaned wait message")
    eq(dict.sdcv_calls[2] and dict.sdcv_calls[2].fuzzy, true, "fuzzy: the second lookup is fuzzy")
    eq(hl.highlight_dialog and hl.highlight_dialog:page().title, "shore", "fuzzy: the closest word in the sheet")
    hl, dict = setup({ results = function()
        return { { no_result = true, definition = "No results." } }
    end })
    dict:stardictLookup("shores", {}, false)
    eq(#dict.sdcv_calls, 2, "fuzzy miss: only one retry")
    check(not ui.shown("Searching…") and not ui.shown("Would you like to use fuzzy search?"),
        "fuzzy miss: no leftover wait or redundant question")
    -- With presets, stock's dialog (it offers them).
    presets = { "Mine" }
    hl, dict = setup({ results = function() return { { no_result = true, definition = "No results." } } end })
    dict:stardictLookup("shores", {}, false)
    check(ui.shown("Would you like to use fuzzy search?"), "presets: stock's dialog")
    -- The same after a word whose fuzzy search ran by itself: stock's dialog is told this one was exact.
    presets = {}
    dict:stardictLookup("shores", {}, false)
    presets = { "Mine" }
    ui.reset()
    dict:stardictLookup("shroe", {}, false)
    check(ui.shown("Would you like to use fuzzy search?"), "presets after a fuzzy retry: stock's dialog")
    check(not UIManager:getTopmostVisibleWidget().fuzzy, "presets after a fuzzy retry: asked for an exact search")
    presets = {}

    -- 10. Off: stock throughout.
    settings.kobo_reader_sheets_off = true
    hl, dict = setup()
    dict:stardictLookup("shore", {}, true)
    eq(#stock_shown, 1, "off: stock's window")
    hl, dict = setup({ results = function() return { { no_result = true, definition = "No results." } } end })
    dict:stardictLookup("shores", {}, false)
    check(ui.shown("Would you like to use fuzzy search?"), "off: stock asks")
    Translator.cancel = true
    Translator:_showTranslation("orilla")
    check(ui.shown("Translation interrupted."), "off: stock's box")
    Translator.cancel = false
    settings.kobo_reader_sheets_off = nil
end

-- ── Closing stock's dictionary window ───────────────────────────────────
do
    local k = T.koreader{ settings = { kobo_word_menu_default = true, kobo_dict_close_to_sheet = true } }
    local ui, UIManager, settings = k.ui, k.ui.manager, k.settings
    -- Stock's: the nth window from the top.
    function UIManager:getNthTopWidget(n)
        local windows = ui.windows()
        return windows[#windows - n + 1]
    end

    local Sheet = {}
    Sheet.__index = Sheet
    function Sheet:new(o) return setmetatable(o, Sheet) end
    T.module("kobo_action_sheet", Sheet)

    local ReaderHighlight = {}
    ReaderHighlight.__index = ReaderHighlight
    T.module("apps/reader/modules/readerhighlight", ReaderHighlight)

    -- DictQuickLookup: the parts the patch wraps, as stock behaves.
    local cleared = {}
    local DQL = { window_list = {} }
    DQL.__index = DQL
    function DQL:_getButtonPool()
        return { close = { id = "close", text = "Close", callback = function() self:onClose() end,
            hold_callback = function() self.held = true end }, search = { id = "search" } }
    end
    function DQL:new(o)
        o = setmetatable(o, DQL)
        o.pool = o:_getButtonPool()
        table.insert(DQL.window_list, o)
        UIManager:show(o)
        return o
    end
    function DQL:onCloseWidget()
        for i = #DQL.window_list, 1, -1 do if DQL.window_list[i] == self then table.remove(DQL.window_list, i) end end
    end
    function DQL:onClose(no_clear)
        UIManager:close(self)
        if self.highlight and not no_clear then
            local id = self.highlight:getClearId()
            cleared[#cleared + 1] = id -- stock: highlight:clear(id) after a delay
        end
        return true
    end
    -- stock dictquicklookup.lua:1651-1663: Back first leaves find-in-definition.
    function DQL:onCloseWithKeys(no_clear)
        if self.in_definition_search then
            self.in_definition_search = nil
            return true
        end
        self:onClose(no_clear)
        return true
    end
    T.module("ui/widget/dictquicklookup", DQL)

    local M = T.patch("2-kobo-reader-sheets")
    check(package.loaded.kobo_reader_sheets == M, "module published")
    eq(settings.kobo_dict_close_to_sheet, nil, "a saved earlier option is deleted, and × goes to the page")

    -- A reader with a pending one-word selection and the Selected word sheet's Dictionary row.
    local page = { name = "page" }
    local function reader()
        ui.reset()
        UIManager:show(page)
        local hl = setmetatable({ selected_text = { text = "shore" }, clear_id = 0, menus = 0 }, ReaderHighlight)
        function hl:getClearId() self.clear_id = self.clear_id + 1; return self.clear_id end
        function hl:onShowHighlightMenu() self.menus = self.menus + 1 end
        local row = M.returnAfterLookup(hl, { id = "06_dictionary", callback = function()
            hl.dict = DQL:new{ highlight = hl }
        end })
        return hl, row
    end

    -- 1. × (title bar) goes to the page: stock's delayed clear, no sheet.
    local hl, row = reader()
    row.callback()
    eq(hl.dict.pool.close.text, "Back to word", "Close becomes Back to word")
    hl.dict.pool.close.hold_callback()
    check(hl.dict.held, "Back to word keeps stock Close's hold (close all)")
    hl.dict:onClose()
    ui.tick()
    eq(#cleared, 1, "×: stock's delayed clear runs")
    eq(hl.menus, 0, "×: no Selected word sheet, back to the page")
    check(M._word_return == nil, "×: the pending return is dropped")

    -- 2. Back to word: the sheet again, the word kept marked.
    hl, row = reader()
    cleared = {}
    row.callback()
    hl.dict.pool.close.callback()
    eq(#cleared, 0, "Back to word: no delayed clear")
    ui.tick()
    eq(hl.menus, 1, "Back to word: the Selected word sheet again")
    eq(hl.clear_id, 1, "Back to word: a new clear id drops any pending clear")

    -- The Back key does what "Back to word" does.
    hl, row = reader()
    cleared = {}
    row.callback()
    check(hl.dict:onCloseWithKeys() == true, "Back key: handled")
    eq(#cleared, 0, "Back key: no delayed clear")
    ui.tick()
    eq(hl.menus, 1, "Back key: the Selected word sheet again")
    -- Back inside find-in-definition only leaves that search; a later × still
    -- goes to the page.
    hl, row = reader()
    cleared = {}
    row.callback()
    hl.dict.in_definition_search = true
    hl.dict:onCloseWithKeys()
    check(UIManager:getTopmostVisibleWidget() == hl.dict, "Back in find-in-definition: the window stays")
    check(hl.dict._fern_back_requested == nil, "Back in find-in-definition: no pending request")
    hl.dict:onClose()
    ui.tick()
    eq(hl.menus, 0, "× after that: back to the page")
    eq(#cleared, 1, "× after that: stock's delayed clear")

    -- 3. Something else opened meanwhile: no sheet.
    hl, row = reader()
    row.callback()
    local other = { name = "search" }
    hl.dict.pool.close.callback()
    UIManager:show(other)
    ui.tick()
    eq(hl.menus, 0, "another window on top: no Selected word sheet")

    -- 4. A nested lookup inside the definition keeps stock's Close; the return
    --    happens once the last window closes.
    hl, row = reader()
    row.callback()
    local first = hl.dict
    local nested = DQL:new{ highlight = hl }
    eq(nested.pool.close.text, "Close", "nested lookup: stock Close")
    nested:onClose()
    check(M._word_return ~= nil, "nested close: still pending")
    first.pool.close.callback()
    ui.tick()
    eq(hl.menus, 1, "first window's Back to word: the Selected word sheet")

    -- 5. Wikipedia and lookups not from the Selected word sheet: stock.
    hl, row = reader()
    row.callback()
    hl.dict:onClose()
    local wiki = DQL:new{ highlight = hl, is_wiki = true }
    eq(wiki.pool.close.text, "Close", "not from the Selected word sheet: stock Close")
    wiki:onClose()
    local passage = DQL:new{ highlight = hl }
    eq(passage.pool.close.text, "Close", "a passage lookup: stock Close")
    passage:onClose()
    M._word_return = { hl = hl, selected = hl.selected_text, before = {} }
    local w2 = DQL:new{ highlight = hl, is_wiki = true }
    eq(w2.pool.close.text, "Close", "Wikipedia: stock Close")
    w2:onClose()
    ui.tick()
    M._word_return = nil

    -- 6. Off: stock.
    settings.kobo_reader_sheets_off = true
    hl, row = reader()
    row.callback()
    eq(hl.dict.pool.close.text, "Close", "off: stock Close")
    hl.dict:onClose()
    ui.tick()
    eq(hl.menus, 0, "off: no Selected word sheet")
    hl, row = reader()
    row.callback()
    hl.dict:onCloseWithKeys()
    ui.tick()
    eq(hl.menus, 0, "off: the Back key goes to the page")
    settings.kobo_reader_sheets_off = nil

    -- 7. Copy: stock's "Selection copied to clipboard." toast
    --    is dropped while no notification level is chosen; the copy runs.
    eq(M.KNOWN["03_copy"].quiet, "Selection copied to clipboard.", "Copy: the toast it drops")
    local copied
    local copy = M.quietly("Selection copied to clipboard.", function()
        copied = true
        UIManager:show({ text = "Selection copied to clipboard." })
        return "done"
    end)
    ui.reset()
    UIManager:show(page)
    eq(copy(), "done", "Copy: stock's callback and its result")
    check(copied, "Copy: copied")
    eq(#ui.windows(), 1, "Copy: no toast over the page")
    UIManager:show({ text = "other" })
    eq(#ui.windows(), 2, "Copy: UIManager.show restored")
    settings.notification_sources_to_show_mask = 1
    ui.reset()
    UIManager:show(page)
    copy()
    eq(#ui.windows(), 2, "Copy: a chosen notification level shows stock's toast")
    settings.notification_sources_to_show_mask = nil
    local failing = M.quietly("x", function() error("boom") end)
    check(not pcall(failing), "Copy: errors pass through")
    ui.reset()
    UIManager:show(page)
    UIManager:show({ text = "x" })
    eq(#ui.windows(), 2, "Copy: UIManager.show restored after an error")
end
T.finish()
