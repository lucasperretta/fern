--[[
Fern lookups: the Selected word sheet's Dictionary answers inside the sheet, and a
lookup the reader cancels or that finds no exact match asks nothing.

1. Lookup subpage (gallery "Dictionary lookup", approved). Dictionary on the
   word sheet (2-kobo-reader-sheets.lua) opens the result as a subpage of that
   sheet, beside the word:
   - header: ← back to the Selected word sheet, the headword, × to the page (QR17);
   - the definition as body text, at most four lines;
   - "Oxford · 1 of 4 ›": the dictionary, and which result this is; with
     more than one result it opens the list of results to pick another;
   - "Full entry ›": stock's dictionary window with the same results, at
     the same result (scrolling, links, plugin buttons, Wikipedia language);
     a miss calls this "Dictionary actions" so vocabulary capture stays available;
   - "Wikipedia ›": stock's Wikipedia lookup of the word; offline, the row
     says "Offline · Connect" (QR9) and the tap still runs stock's lookup,
     which turns Wi-Fi on as the reader's Wi-Fi setting says.
   Rows the Selected word sheet already has (Highlight, Find in book, Play narration)
   are one ← away and not repeated. Every other lookup (a passage, a link in
   a definition, the Dictionary lookup field, gestures) opens stock's window.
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

-- Translation: the box is shown from inside the translation, which waits
-- for the service in a coroutine (Trapper), so UIManager:show is not swapped
-- around it. One standing filter drops a widget with exactly that text, and
-- only while a translation runs.
local ok_tr, Translator = pcall(require, "ui/translator")
if ok_tr and type(Translator) == "table" and type(Translator._showTranslation) == "function" then
    M.translating = 0
    local stock_translation = Translator._showTranslation
    Translator._showTranslation = function(self, ...)
        if disabled() then return stock_translation(self, ...) end
        M.translating = M.translating + 1
        local out = { pcall(stock_translation, self, ...) }
        M.translating = math.max(0, M.translating - 1)
        if not out[1] then error(out[2], 0) end
        return unpack(out, 2, table.maxn(out))
    end
    local show = UIManager.show
    UIManager.show = function(um, widget, ...)
        if M.translating > 0 and type(widget) == "table" and widget.text == _("Translation interrupted.") then
            return
        end
        return show(um, widget, ...)
    end
end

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

package.loaded.fern_reading_lookup = M
return M
