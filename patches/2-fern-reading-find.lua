--[[
Fern find bar (gallery "Find in book: next and previous", approved): the bar
that steps through the matches of Find in book is one Fern sheet with one
control row, in place of stock's row of five glyph buttons.

- Header: ← back to all results (QR21), the query in quotes and, after the
  results list, which match this is ("“shore” · 3 of 12"), and ×.
  - After the results list, ← opens that list at this match, as stock's
    "3 / 12" button did.
  - After a search from the input's ▷ or ◁ (no list yet), ← finds all the
    matches and opens the list, as the input's "All" does.
- One pair row: Previous and Next. Hold either for the first or the last
  match (stock's holds and its |◁ and ▷| buttons). No standing hint.
- Placement: the bottom edge, above the page footer, so it stays put from
  match to match. When the current match would be under it, it sits directly
  above the match, so it never covers the match.
- A page turn the reader makes by hand closes the bar and turns the page
  (QR18): a tap or swipe outside the bar goes on to the page, and a page
  button turns the page. Stock needed a tap to close the bar first.
- Dropped with the old row: ↺ (the list's ☰ › "Go back to original page"
  keeps it) and the search glyph (Book › Find in book).

The searches, the page moves, the match marks, skim mode on PDF, the slow
regex wait and the Fulltext search list stay stock's: its own step runs and only
its button row is replaced. Moving between matches redraws the bar in place
instead of closing and reopening it. Set the reader setting
kobo_reader_sheets_off to true for stock behavior.
]]
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {
    -- The stock dialogs to show as the Fern bar, by widget (weak keys).
    watch = setmetatable({}, { __mode = "k" }),
}

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local ok_rs, ReaderSearch = pcall(require, "apps/reader/modules/readersearch")
if not ok_rs or type(ReaderSearch) ~= "table" then
    logger.warn("Fern find bar: no ReaderSearch", ReaderSearch)
    return M
end

function M.sheet()
    local Sheet = package.loaded.kobo_action_sheet
    if type(Sheet) == "table" then return Sheet end
    local ok, loaded = pcall(dofile, directory .. "KoboActionSheet.lua")
    if ok and type(loaded) == "table" then return loaded end
    logger.warn("Fern find bar: KoboActionSheet.lua did not load:", loaded)
end

local function screen()
    local ok, Device = pcall(require, "device")
    return ok and Device.screen
end

-- ── Where the match is ──────────────────────────────────────────────────
-- The vertical band of screen the current match takes, or nil.
local function union(rects)
    local top, bottom
    local H = screen() and screen():getHeight() or math.huge
    for _, r in ipairs(rects) do
        if r and r.y and r.h and r.y + r.h > 0 and r.y < H then
            top = math.min(top or r.y, r.y)
            bottom = math.max(bottom or (r.y + r.h), r.y + r.h)
        end
    end
    if top then return { y = top, h = bottom - top } end
end

-- Rolling: the screen boxes of a {start, end} range. Paging: the temporary
-- match marks stock just set (view.highlight.temp), in screen coordinates.
function M.matchBand(search, ranges)
    local ui = search.ui
    if not ui then return end
    if ui.rolling then
        local doc = ui.document
        if not (doc and doc.getScreenBoxesFromPositions) then return end
        for _, r in ipairs(ranges or {}) do
            if r.start and r["end"] then
                local ok, boxes = pcall(doc.getScreenBoxesFromPositions, doc, r.start, r["end"], true)
                local band = ok and type(boxes) == "table" and union(boxes)
                if band then return band end
            end
        end
        return
    end
    local view = search.view
    local temp = view and view.highlight and view.highlight.temp
    if type(temp) ~= "table" or not view.pageToScreenTransform then return end
    local rects = {}
    for page, boxes in pairs(temp) do
        if type(boxes) == "table" then
            for _, box in ipairs(boxes) do
                local ok, r = pcall(view.pageToScreenTransform, view, page, box)
                if ok and r then rects[#rects + 1] = r end
            end
        end
    end
    return union(rects)
end

-- The top of the page footer (the status bar at the bottom), or the screen's
-- bottom when it is hidden.
function M.footerTop(search)
    local s = screen()
    local h = s and s:getHeight() or 0
    local view = search.ui and search.ui.view or search.view
    if view and view.footer_visible and view.footer and view.footer.getHeight then
        local ok, fh = pcall(view.footer.getHeight, view.footer)
        if ok and type(fh) == "number" then return h - fh end
    end
    return h
end

-- limits_func: above the footer; directly above the match when the bar at
-- the bottom would cover it; below the match when there is no room above.
function M.limits(bar, search)
    return function(top, bottom)
        local Sheet = M.sheet()
        local margin = Sheet and Sheet.u and Sheet.u(8) or 8
        bottom = math.min(bottom, M.footerTop(search) - margin)
        local band, h = bar._fern_band, bar.frame_h
        if band and h and band.y + band.h > bottom - h and band.y < bottom then
            local pad = Sheet and Sheet.u and Sheet.u(4) or 4
            if band.y - pad - top >= h then
                bottom = band.y - pad
            else
                top = math.min(band.y + band.h + pad, bottom - h)
            end
        end
        return top, bottom
    end
end

-- ── The bar ─────────────────────────────────────────────────────────────
-- opts: title, previous/next/first/last (functions), has_previous,
-- has_next, back (function), band.
local function barPage(opts)
    return {
        title = opts.title,
        rows = {},
        pairs = { {
            { id = "previous", text = _("Previous"), enabled = opts.has_previous ~= false,
              callback = opts.previous, hold_callback = opts.first },
            { id = "next", text = _("Next"), enabled = opts.has_next ~= false,
              callback = opts.next, hold_callback = opts.last },
        } },
    }
end

-- Close the bar, then let the page have the reader's page turn (QR18).
function M.passOn(bar, search, event)
    if bar.closing then return true end
    if bar.tap_close_callback then bar.tap_close_callback() end
    UIManager:close(bar)
    local ui = search.ui
    if ui and ui.handleEvent and event then ui:handleEvent(event) end
    return true
end

function M.newBar(search, opts)
    local Sheet = M.sheet()
    if not Sheet then return end
    local bar
    -- The root is never shown: it gives the bar's page the header's ←,
    -- which goes back to all results instead of to it.
    bar = Sheet:new{
        name = "fern_find_bar", title = "", rows = {},
        tap_close_callback = function() search:restorePageView() end,
        close_callback = function()
            if search._fern_find_bar == bar then search._fern_find_bar = nil end
        end,
    }
    bar.limits_func = M.limits(bar, search)
    bar._fern_band = opts.band
    bar.stack[2] = barPage(opts)
    bar._fern_back = opts.back
    bar.back = function(self)
        if self.closing then return true end
        UIManager:close(self)
        if self._fern_back then self._fern_back() end
        return true
    end
    local ok_gr, GestureRange = pcall(require, "ui/gesturerange")
    if ok_gr then
        bar.ges_events.SwipeSheet = { GestureRange:new{ ges = "swipe", range = bar.dimen } }
    end
    bar.onTapSheet = function(self, arg, ges)
        if self.visible and ges and ges.pos and not self:bounds():contains(ges.pos) then
            return M.passOn(self, search, Event:new("Gesture", ges))
        end
        return Sheet.onTapSheet(self, arg, ges)
    end
    bar.onSwipeSheet = function(self, _, ges)
        if not self.visible then return false end
        if ges and ges.pos and self:bounds():contains(ges.pos) then return true end
        return M.passOn(self, search, Event:new("Gesture", ges))
    end
    bar.onPageNext = function(self) return M.passOn(self, search, Event:new("GotoViewRel", 1)) end
    bar.onPagePrev = function(self) return M.passOn(self, search, Event:new("GotoViewRel", -1)) end
    bar:layout()
    search._fern_find_bar = bar
    UIManager:show(bar)
    return bar
end

-- The bar for the next match: the shown bar redraws in place.
function M.showBar(search, opts)
    local bar = search._fern_find_bar
    if bar and bar.visible and not bar.closing then
        bar._fern_band = opts.band
        bar._fern_back = opts.back
        bar.stack[2] = barPage(opts)
        bar.placed, bar.side = nil, nil
        bar:relayout()
        return bar
    end
    return M.newBar(search, opts)
end

local function quoted(text) return "\u{201C}" .. tostring(text or "") .. "\u{201D}" end

-- Find has its own return action. Keep stock's location history while
-- skipping the jump Undo when a native Find action records that history.
local function callFind(search, action, ...)
    local link = search.ui and search.ui.link
    local previous = link and link._fern_find_jump
    if link then link._fern_find_jump = true end
    local ok, result = pcall(action, ...)
    if link then link._fern_find_jump = previous end
    return ok, result
end

-- ── After the results list: stock's gotoResultsItem ─────────────────────
local function isResultsDialog(widget)
    local row = type(widget) == "table" and type(widget.buttons) == "table" and widget.buttons[1]
    return type(row) == "table" and row[1] and row[1].text == "\u{21BA}" and #row == 5
end

function M.resultsOpts(search, index)
    local items = search.result_menu and search.result_menu.item_table or {}
    local count = #items
    local item = items[index]
    return {
        title = T(_("%1 · %2 of %3"), quoted(search.last_search_text), index, count),
        has_previous = index > 1, has_next = index < count,
        previous = function() search:gotoResultsItem(index - 1) end,
        first = function() search:gotoResultsItem(1) end,
        next = function() search:gotoResultsItem(index + 1) end,
        last = function() search:gotoResultsItem(count) end,
        back = function()
            search:restorePageView()
            search.findall_results_item_index = index
            search:onShowFindAllResults()
        end,
        band = item and M.matchBand(search, { item }),
    }
end

local stock_goto = ReaderSearch.gotoResultsItem
if type(stock_goto) == "function" then
    ReaderSearch.gotoResultsItem = function(self, index, ...)
        if disabled() or not M.sheet() then return stock_goto(self, index, ...) end
        M.capture = isResultsDialog
        local ok, err = callFind(self, stock_goto, self, index, ...)
        local captured = M.captured
        M.capture, M.captured = nil, nil
        if not ok then error(err, 0) end
        if not captured then return end
        local shown, err_bar = pcall(M.showBar, self, M.resultsOpts(self, index))
        if not shown or not err_bar then
            logger.warn("Fern find bar: stock bar instead:", err_bar)
            UIManager:show(captured)
        end
    end
end

-- ── After ▷ or ◁ in the input: stock's onShowSearchDialog ──────────────
-- The last result of stock's search, for the match's place on the page.
local stock_search = ReaderSearch.search
if type(stock_search) == "function" then
    ReaderSearch.search = function(self, ...)
        local res = stock_search(self, ...)
        self._fern_last_res = res
        return res
    end
end

local function placeAfterStep(search)
    local bar = search._fern_find_bar
    if bar and bar.visible and not bar.closing then
        bar._fern_band = M.matchBand(search, search._fern_last_res)
        bar.placed, bar.side = nil, nil
        bar:relayout()
    end
end

-- Stock queues a slow regex only after showing its wait button. Track that
-- callback so a step places the bar after stock has moved to the match.
local function runSearch(search, after, action, ...)
    local previous = M.search_action
    local run = { search = search }
    local tick = UIManager.tickAfterNext
    M.search_action = run
    if tick then
        UIManager.tickAfterNext = function(manager, callback, ...)
            if not run.wait_shown then return tick(manager, callback, ...) end
            run.wait_shown = false
            run.deferred = true
            return tick(manager, function(...)
                local ok, result = callFind(search, callback, ...)
                if not ok then error(result, 0) end
                if after then after(search) end
                return result
            end, ...)
        end
    end
    local ok, result = callFind(search, action, ...)
    UIManager.tickAfterNext = tick
    M.search_action = previous
    if ok and after and not run.deferred then after(search) end
    return ok, result
end

function M.searchOpts(search, dialog, text)
    local row = dialog.buttons[1]
    local function run(button)
        return function()
            if not (button and button.callback) then return end
            local ok, result = runSearch(search, placeAfterStep, button.callback)
            if not ok then error(result, 0) end
        end
    end
    return {
        title = quoted(text),
        previous = run(row[2]), first = run(row[1]),
        next = run(row[4]), last = run(row[5]),
        back = function()
            search:restorePageView()
            local ok_t, Trapper = pcall(require, "ui/trapper")
            if ok_t and Trapper and Trapper.wrap then
                Trapper:wrap(function() search:findAllText(text) end)
            else
                search:findAllText(text)
            end
        end,
        band = M.matchBand(search, search._fern_last_res),
    }
end

local function isSearchDialog(search)
    return function(widget) return widget ~= nil and widget == search.search_dialog end
end

function M.showSearchBar(search, dialog, text)
    local ok, bar = pcall(M.showBar, search, M.searchOpts(search, dialog, text))
    if ok and bar then return bar end
    logger.warn("Fern find bar: stock bar instead:", bar)
    return nil
end

local stock_dialog = ReaderSearch.onShowSearchDialog
if type(stock_dialog) == "function" then
    ReaderSearch.onShowSearchDialog = function(self, text, ...)
        if disabled() or not M.sheet() then return stock_dialog(self, text, ...) end
        local bar = self._fern_find_bar
        if bar and bar.visible and not bar.closing then UIManager:close(bar) end
        M.capture = isSearchDialog(self)
        local ok, result = runSearch(self, nil, stock_dialog, self, text, ...)
        local captured = M.captured
        M.capture, M.captured = nil, nil
        if not ok then error(result, 0) end
        if captured then
            if not M.showSearchBar(self, captured, text) then UIManager:show(captured) end
        elseif self.search_dialog then
            -- A slow regex: stock shows its bar after the wait.
            M.watch[self.search_dialog] = { search = self, text = text }
        end
        return result
    end
end

-- One standing filter: while stock builds its bar, and for a bar stock shows
-- after a wait, the Fern bar is shown instead.
local stock_show = UIManager.show
UIManager.show = function(um, widget, ...)
    local run = M.search_action
    if run and widget and widget == run.search.wait_button then run.wait_shown = true end
    if M.capture and not M.captured and M.capture(widget) then
        M.captured = widget
        return
    end
    local pending = widget and M.watch[widget]
    if pending then
        M.watch[widget] = nil
        if not disabled() and M.showSearchBar(pending.search, widget, pending.text) then return end
    end
    return stock_show(um, widget, ...)
end

-- Keep the original group intact when a reader lacks the extraction API
-- or when an optional part was removed. Load the new code only on entry.
function M.group(ui, item)
    if disabled() or not (item and item.sub_item_table_func) then return item end
    local fallback = item.sub_item_table_func
    item.fern_find = true
    item.sub_item_table_func = function(...)
        if not disabled() then
            local ok, rows = pcall(function()
                if not M.passages then M.passages = dofile(directory .. "FernFindInBook.lua") end
                return M.passages.rows(ui)
            end)
            if ok and rows then
                rows.kobo_title = _("Find in book")
                return rows
            end
            if not ok then logger.warn("Find in book: using Fulltext search", rows) end
        end
        return fallback(...)
    end
    return item
end

-- What the ranked passages have to know about the book. Sleep ends a search:
-- its process reads the whole book.
for _,name in ipairs{"onPreserveCurrentSession","onCloseDocument","onDocumentRerendered",
        "onDocumentPartiallyRerendered","onTocReset","onSuspend","onResume"} do
    local original = ReaderSearch[name]
    ReaderSearch[name] = function(self,...)
        if M.passages then M.passages.event(self,name) end
        if original then return original(self,...) end
    end
end

package.loaded.fern_reading_find = M
return M
