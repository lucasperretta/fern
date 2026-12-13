--[[
Fern reading lists: contents, bookmarks and find results take the one Fern
list row (2-fern-dialogs-lists.lua, `Lists.during`) with the reading
callers' detail and current row (round 3, consistency first):
- Contents: the page number as stock gives it; the current chapter marked by
  the one ✓ (stock's collapsed_toc.current). Dot leaders follow stock's own
  switch (Contents › ☰ › Dot leaders, "toc_items_with_dots", on while unset):
  Fern never writes or reinterprets it, so the switch works both ways.
- Bookmarks: the page as stock gives it; the row on the current page marked
  by ✓ instead of bold.
- Find results: the context line with the match in bold, the page trailing.
  The subtitle is the query itself, without the "Query:" label (R17). The
  context before the match keeps its last M.CONTEXT_WORDS words after "…",
  so the match sits near the middle of the line and is never cut off at the
  end (S22). The stored results keep stock's full context.
The contents search keeps its query as the subtitle the same way.

Taps, holds, the pager, the title bar and refreshes stay stock's. Without
2-fern-dialogs-lists.lua, or with kobo_reader_sheets_off set, every list is
stock's.
]]
local logger = require("logger")

local M = {}

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local function lists() return package.loaded.fern_lists end

-- Every Menu created while fn(...) runs takes `fields` before its init.
-- Restored in every case, errors included.
function M.withMenuFields(fields, fn, ...)
    local ok_menu, Menu = pcall(require, "ui/widget/menu")
    if not (ok_menu and type(Menu) == "table" and Menu.init) or not next(fields) then return fn(...) end
    local init = Menu.init
    Menu.init = function(menu, ...)
        for k, v in pairs(fields) do menu[k] = v end
        return init(menu, ...)
    end
    local results = { pcall(fn, ...) }
    Menu.init = init
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2, table.maxn(results))
end

-- Run a stock list builder with the Fern row options and the Menu fields.
function M.run(opts, fields, stock, ...)
    local L = lists()
    if disabled() or not L then return stock(...) end
    local args = { n = select("#", ...), ... }
    return M.withMenuFields(fields or {}, function()
        return L.during(opts, stock, unpack(args, 1, args.n))
    end)
end

-- Bookmarks: stock marks the current page's row bold; the Fern row marks it
-- with ✓ instead. The answer is kept on the row (stock deep-copies the rows
-- on every show), so a relayout keeps the same current row.
function M.bookmarkCurrent(item)
    if type(item) ~= "table" then return false end
    if item._fern_current == nil then item._fern_current = item.bold == true end
    item.bold = nil
    return item._fern_current
end

M.OPTIONS = {
    toc = {},
    bookmarks = { current = M.bookmarkCurrent },
    find = {},
}

-- Contents: a search's query as the bare subtitle. Dot leaders are left to
-- stock (round 3 forced them off while the setting was unset, which stock
-- shows as on, so the switch could never bring them back: blocking R3-2).
function M.tocFields(toc)
    local fields = {}
    if toc and type(toc.search_string) == "string" and toc.search_string ~= "" then
        fields.subtitle = toc.search_string
    end
    return fields
end

function M.findFields(search)
    local query = search and search.last_search_text
    return { subtitle = type(query) == "string" and query or "" }
end

-- Find results: the words of context kept before the match.
M.CONTEXT_WORDS = 5

-- The context before a match, cut to its last `n` words after "…".
function M.trimBefore(text, n)
    if type(text) ~= "string" then return text end
    local words = {}
    for word in text:gmatch("%S+") do words[#words + 1] = word end
    if #words <= n then return text end
    local kept = table.concat(words, " ", #words - n + 1)
    if text:find("%s$") then kept = kept .. " " end
    return "\u{2026}" .. kept
end

-- Run stock's result builder with each result's context cut (stock builds
-- the row text only when the results are new: not_cached), then give the
-- results their full context back.
function M.withTrimmedContext(results, fn, ...)
    local saved = {}
    if type(results) == "table" then
        for i, item in ipairs(results) do
            if type(item) == "table" and type(item.prev_text) == "string" then
                saved[i] = item.prev_text
                item.prev_text = M.trimBefore(item.prev_text, M.CONTEXT_WORDS)
            end
        end
    end
    local out = { n = 0 }
    local function keep(...)
        out.n = select("#", ...)
        for i = 1, out.n do out[i] = (select(i, ...)) end
    end
    keep(pcall(fn, ...))
    for i, text in pairs(saved) do results[i].prev_text = text end
    if not out[1] then error(out[2], 0) end
    return unpack(out, 2, out.n)
end

local function wrap(class, name, options, fields_of)
    local stock = class and class[name]
    if type(stock) ~= "function" then
        logger.warn("Fern reading lists: no", name)
        return
    end
    class[name] = function(self, ...)
        if disabled() or not lists() then return stock(self, ...) end
        local ok, fields = pcall(fields_of or function() return {} end, self)
        return M.run(options, ok and fields or {}, stock, self, ...)
    end
    M["stock_" .. name] = stock
end

local ok_toc, ReaderToc = pcall(require, "apps/reader/modules/readertoc")
if ok_toc then wrap(ReaderToc, "onShowToc", M.OPTIONS.toc, M.tocFields) end

local ok_bm, ReaderBookmark = pcall(require, "apps/reader/modules/readerbookmark")
if ok_bm then wrap(ReaderBookmark, "onShowBookmark", M.OPTIONS.bookmarks) end

-- Find results open at the first match from the current page on (QR14):
-- the reader's next match is on the first list page, not the book's first.
-- Results come in book order, so the scan stops at that match. Nothing after
-- the current page: stock's start.
function M.firstFromHere(search)
    local results = search.findall_results
    local ui = search.ui
    if type(results) ~= "table" or not (ui and ui.getCurrentPage) then return nil end
    local here = ui:getCurrentPage()
    if type(here) ~= "number" then return nil end
    for i, item in ipairs(results) do
        local page = item.start
        if ui.rolling then page = ui.document:getPageFromXPointer(item.start) end
        if type(page) == "number" and page >= here then return i end
    end
end

local ok_rs, ReaderSearch = pcall(require, "apps/reader/modules/readersearch")
if ok_rs then
    wrap(ReaderSearch, "onShowFindAllResults", M.OPTIONS.find, M.findFields)
    local listed = ReaderSearch.onShowFindAllResults
    if listed then
        ReaderSearch.onShowFindAllResults = function(self, not_cached, ...)
            if disabled() then return listed(self, not_cached, ...) end
            if not_cached then
                local ok, index = pcall(M.firstFromHere, self)
                if ok and index then self.findall_results_item_index = index end
            end
            if not lists() or not not_cached then return listed(self, not_cached, ...) end
            return M.withTrimmedContext(self.findall_results, listed, self, not_cached, ...)
        end
    end
end

package.loaded.fern_reading_lists = M
return M
