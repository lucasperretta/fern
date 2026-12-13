-- run-host: {patches}/2-fern-reading-lists.lua {stock}
-- Host test for patches/2-fern-reading-lists.lua (stock LuaSettings, no UI).
-- Contents, bookmarks and find results run inside the shared list restyle
-- (Lists.during) with the reading callers' options: TOC dot leaders exactly
-- as stock's own switch says (stock's LuaSettings and its nilOrTrue /
-- flipNilOrTrue switch: off, then on again), the query as the bare subtitle
-- (no "Query:"), the current bookmark row marked by ✓ instead of bold.
-- Menu.init is restored in every case; off or without the list restyle,
-- stock runs untouched.
local patch = assert(arg[1], "pass the reading lists patch path")
local stock_dir = assert(arg[2], "pass the stock KOReader directory")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

package.loaded.logger = { warn = function() end, dbg = function() end, info = function() end }
-- Stock's own settings class (luasettings.lua), with the file layer stubbed.
package.loaded.dump = function() return "" end
package.loaded["libs/libkoreader-lfs"] = { attributes = function() end }
package.loaded.util = {}
local LuaSettings = dofile(stock_dir .. "/frontend/luasettings.lua")
G_reader_settings = LuaSettings:wrap({})
local settings = G_reader_settings.data
check(type(G_reader_settings.flipNilOrTrue) == "function", "stock LuaSettings loaded")
-- Stock's Contents › ☰ › Dot leaders row (readertoc.lua:1400-1409).
local dots_switch = {
    checked = function() return G_reader_settings:nilOrTrue("toc_items_with_dots") end,
    tap = function() G_reader_settings:flipNilOrTrue("toc_items_with_dots") end,
}

-- Menu with an inherited init, as KOReader's.
local Menu = {}
Menu.__index = Menu
local built = {}
function Menu:new(o)
    o = setmetatable(o or {}, self)
    o:init()
    return o
end
function Menu:init() built[#built + 1] = self end
package.loaded["ui/widget/menu"] = Menu
local menu_init = Menu.init

-- The shared list restyle's during(): records the options in force.
local seen_opts
package.loaded.fern_lists = {
    during = function(opts, fn, ...)
        seen_opts = opts
        local r = { fn(...) }
        seen_opts = nil
        return unpack(r)
    end,
}

local ReaderToc, ReaderBookmark, ReaderSearch = {}, {}, {}
local opts_at_build = {}
function ReaderToc:onShowToc()
    opts_at_build.toc = seen_opts
    -- stock readertoc.lua:814 and :941
    local items_with_dots = G_reader_settings:nilOrTrue("toc_items_with_dots")
    self.toc_menu = Menu:new{ subtitle = self.search_string and ("Query: " .. self.search_string) or "",
        with_dots = items_with_dots }
    return true
end
function ReaderBookmark:onShowBookmark()
    opts_at_build.bm = seen_opts
    self.bookmark_menu = Menu:new{ item_table = { { text = "a", bold = true }, { text = "b" } } }
    return "shown"
end
function ReaderSearch:onShowFindAllResults(not_cached)
    opts_at_build.find = seen_opts
    -- stock readersearch.lua:715-735: the row text is built from the
    -- context only when the results are new.
    if not_cached then
        for _, item in ipairs(self.findall_results or {}) do
            item.text = (item.prev_text or "") .. "<b>" .. item.matched_text .. "</b>" .. (item.next_text or "")
        end
    end
    self.result_menu = Menu:new{ subtitle = "Query: " .. self.last_search_text }
end
function ReaderSearch:boom() error("stock failed") end
package.loaded["apps/reader/modules/readertoc"] = ReaderToc
package.loaded["apps/reader/modules/readerbookmark"] = ReaderBookmark
package.loaded["apps/reader/modules/readersearch"] = ReaderSearch

local M = dofile(patch)
check(package.loaded.fern_reading_lists == M, "module published")

-- Contents.
local toc = setmetatable({}, { __index = ReaderToc })
check(toc:onShowToc() == true, "contents: stock's return value")
-- Dot leaders: the list shows what stock's switch shows, both ways (R3-2).
eq(dots_switch.checked(), true, "dots: stock's switch reads on while unset")
eq(toc.toc_menu.with_dots, true, "dots: unset draws dots, as the switch says")
eq(toc.toc_menu.subtitle, "", "contents: stock's empty subtitle")
check(opts_at_build.toc == M.OPTIONS.toc, "contents: built inside Lists.during")
eq(Menu.init, menu_init, "Menu.init restored")
dots_switch.tap()
eq(dots_switch.checked(), false, "dots: switch turned off")
toc:onShowToc()
eq(toc.toc_menu.with_dots, false, "dots: off draws no dots")
dots_switch.tap()
eq(dots_switch.checked(), true, "dots: switch turned on again")
eq(settings.toc_items_with_dots, nil, "dots: stock deletes the setting when turned on")
toc:onShowToc()
eq(toc.toc_menu.with_dots, true, "dots: on again draws dots again")
dots_switch.tap()
toc:onShowToc()
eq(toc.toc_menu.with_dots, false, "dots: off a second time")
dots_switch.tap()
check(M.tocFields(toc).with_dots == nil, "dots: Fern sets no with_dots field")
toc.search_string = "storm"
toc:onShowToc()
eq(toc.toc_menu.subtitle, "storm", "contents search: the query without \"Query:\"")

-- Bookmarks.
local bm = setmetatable({}, { __index = ReaderBookmark })
eq(bm:onShowBookmark(), "shown", "bookmarks: stock's return value")
check(opts_at_build.bm == M.OPTIONS.bookmarks, "bookmarks: built inside Lists.during")
local rows = bm.bookmark_menu.item_table
local current = M.OPTIONS.bookmarks.current
eq(current(rows[1]), true, "bookmarks: the current page's row is current")
eq(rows[1].bold, nil, "bookmarks: ✓ replaces bold")
eq(current(rows[1]), true, "bookmarks: a relayout keeps the same current row")
eq(current(rows[2]), false, "bookmarks: other rows are not current")

-- Find results.
local search = setmetatable({ last_search_text = "shore" }, { __index = ReaderSearch })
search:onShowFindAllResults()
eq(search.result_menu.subtitle, "shore", "find results: the query without \"Query:\"")
check(opts_at_build.find == M.OPTIONS.find, "find results: built inside Lists.during")
-- The excerpt keeps the match in view: the context before it is cut to its
-- last words; the stored results keep their full context.
local long = "the gulls walked between them as if they owned the "
search.findall_results = {
    { prev_text = long, matched_text = "harbour", next_text = " and the boats" },
    { prev_text = "The ", matched_text = "harbour", next_text = " posts" },
}
search:onShowFindAllResults(true)
eq(search.findall_results[1].text, "\u{2026}as if they owned the <b>harbour</b> and the boats",
    "find results: long context cut to its last words before the match")
eq(search.findall_results[2].text, "The <b>harbour</b> posts", "find results: short context kept whole")
eq(search.findall_results[1].prev_text, long, "find results: the stored context is stock's")
search.findall_results[1].text = "kept"
search:onShowFindAllResults()
eq(search.findall_results[1].text, "kept", "find results: cached rows are not rebuilt")
eq(M.trimBefore("one two", 5), "one two", "trim: fewer words than kept")
eq(M.trimBefore(nil, 5), nil, "trim: no context")
-- An error in stock still gives the context back.
local boom = { { prev_text = long, matched_text = "x" } }
check(not pcall(M.withTrimmedContext, boom, function() error("x") end), "trim: errors pass through")
eq(boom[1].prev_text, long, "trim: context restored after an error")

-- QR14: new results open at the first match from the current page on.
local function located(here, rolling)
    local s = setmetatable({ last_search_text = "harbour" }, { __index = ReaderSearch })
    s.ui = { rolling = rolling, getCurrentPage = function() return here end,
        document = { getPageFromXPointer = function(_, xp) return tonumber(xp:match("%d+")) end } }
    s.findall_results = {}
    for _, page in ipairs({ 3, 12, 40, 62, 62, 90 }) do
        s.findall_results[#s.findall_results + 1] = { start = rolling and ("/p[" .. page .. "]") or page,
            prev_text = "the ", matched_text = "harbour" }
    end
    return s
end
local here_search = located(62, true)
here_search:onShowFindAllResults(true)
eq(here_search.findall_results_item_index, 4, "QR14: opens at the first match on the current page")
here_search = located(63, false)
here_search:onShowFindAllResults(true)
eq(here_search.findall_results_item_index, 6, "QR14: opens at the next match after this page (page numbers)")
here_search = located(95, true)
here_search:onShowFindAllResults(true)
eq(here_search.findall_results_item_index, nil, "QR14: no match after this page: stock's start")
here_search = located(50, true)
here_search.findall_results_item_index = 2
here_search:onShowFindAllResults()
eq(here_search.findall_results_item_index, 2, "QR14: reopened results keep the reader's list page")

-- Errors: Menu.init restored, the error passes through.
local ok = pcall(M.withMenuFields, { with_dots = false }, function() error("x") end)
check(not ok, "errors pass through")
eq(Menu.init, menu_init, "Menu.init restored after an error")

-- Off: stock untouched.
G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
toc.search_string = nil
toc:onShowToc()
eq(toc.toc_menu.with_dots, true, "off: stock dots")
check(opts_at_build.toc == nil, "off: not inside Lists.during")
G_reader_settings:delSetting("kobo_reader_sheets_off")

-- Without the list restyle: stock untouched.
package.loaded.fern_lists = nil
search:onShowFindAllResults()
eq(search.result_menu.subtitle, "Query: shore", "no list restyle: stock subtitle")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
