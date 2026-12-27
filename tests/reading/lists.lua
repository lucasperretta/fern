-- run-host:
-- covers: patches/2-fern-reading-lists.lua
-- covers: patches/FernNavigation.lua
-- covers: patches/FernWindow.lua
-- covers: patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- tier: everyday
-- Find results inside the shared list restyle (2-fern-reading-lists.lua, called through Lists.during with
-- the reading callers' options): the query is the bare subtitle (no "Query:"), the match stays in view and
-- the list opens at the first match from the current page on. Menu.init is restored in every case; off or
-- without the list restyle, stock runs untouched. Without FernNavigation.lua, or with
-- kobo_reader_sheets_off, Chapters keeps stock's list. Fern's own pages are tested in tests/phase9/n.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()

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
T.module("ui/widget/menu", Menu)
local menu_init = Menu.init

-- The shared list restyle's during(): records the options in force.
local seen_opts
T.module("fern_lists", {
    during = function(opts, fn, ...)
        seen_opts = opts
        local r = { fn(...) }
        seen_opts = nil
        return unpack(r)
    end,
})

local ReaderToc, ReaderSearch = {}, {}
local opts_at_build = {}
function ReaderToc:onShowToc()
    self.toc_menu = "stock"
    return true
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
T.module("apps/reader/modules/readertoc", ReaderToc)
T.module("apps/reader/modules/readersearch", ReaderSearch)

local M = T.patch("2-fern-reading-lists")
check(package.loaded.fern_reading_lists == M, "module published")

-- Off, Chapters is stock's list.
local toc = setmetatable({}, { __index = ReaderToc })
G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
check(toc:onShowToc() == true, "off: stock's return value")
eq(toc.toc_menu, "stock", "off: stock's list")
G_reader_settings:delSetting("kobo_reader_sheets_off")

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

-- New results open at the first match from the current page on.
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
eq(here_search.findall_results_item_index, 4, "opens at the first match on the current page")
here_search = located(63, false)
here_search:onShowFindAllResults(true)
eq(here_search.findall_results_item_index, 6, "opens at the next match after this page (page numbers)")
here_search = located(95, true)
here_search:onShowFindAllResults(true)
eq(here_search.findall_results_item_index, nil, "no match after this page: stock's start")
here_search = located(50, true)
here_search.findall_results_item_index = 2
here_search:onShowFindAllResults()
eq(here_search.findall_results_item_index, 2, "reopened results keep the reader's list page")

-- Errors: Menu.init restored, the error passes through.
local ok = pcall(M.withMenuFields, { with_dots = false }, function() error("x") end)
check(not ok, "errors pass through")
eq(Menu.init, menu_init, "Menu.init restored after an error")

-- Off: stock untouched.
G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
search:onShowFindAllResults()
eq(search.result_menu.subtitle, "Query: shore", "off: stock subtitle")
check(opts_at_build.find == nil, "off: not inside Lists.during")
G_reader_settings:delSetting("kobo_reader_sheets_off")

-- Without the list restyle: stock untouched.
package.loaded.fern_lists = nil
search:onShowFindAllResults()
eq(search.result_menu.subtitle, "Query: shore", "no list restyle: stock subtitle")
T.finish()
