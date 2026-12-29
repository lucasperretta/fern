--[[
Fern reading lists: Find results take the one Fern list row
(2-fern-dialogs-lists.lua, `Lists.during`), and Fern's navigation screens
(FernNavigation.lua) take the place of stock's.

Find results: the context line with the match in bold, the page trailing.
The subtitle is the query itself, without the "Query:" label (R17). The
context before the match keeps its last M.CONTEXT_WORDS words after "…",
so the match sits near the middle of the line and is never cut off at the
end (S22). The stored results keep stock's full context. The list and its
options keep stock's callbacks. A hold shows the chapter path.

Navigation: Chapters, Go to page, Skim, Publisher page numbers, Book map,
Page browser and the chapter title are installed over the stock methods, so
the panel, page buttons and gestures reach them as before. The small stock
questions and number windows around them are swapped as they are shown.
Image viewer and Manual crop stay stock's, with Fern's title, buttons and bar.

Without those files, or with kobo_reader_sheets_off set, every screen is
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

M.OPTIONS = { find = { page = true } }

function M.findFields(search)
    local query = search and search.last_search_text
    local fields = { subtitle = type(query) == "string" and query or "" }
    local nav = M.navigation
    if nav and nav.window and search and search.ui and search.ui.toc then
        fields.onMenuHold = function(_, item)
            local title = require("ffi/util").template(require("gettext")("Page: %1"), item.mandatory)
            local path = search.ui.toc:getFullTocTitleByPage(item.start)
            local body = table.concat(path, "\n")
            if not body:find("%S") then body = query and query:find("%S") and query or title end
            nav.window{ title = title, place = "bottom", pad = true,
                list = function(v, x, w) return v:paragraphs(body, x, w) end }
            return true
        end
    end
    return fields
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

-- ── Navigation ──────────────────────────────────────────────────────────
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok_nav, Nav = pcall(function() return package.loaded.fern_navigation or dofile(directory .. "FernNavigation.lua") end)
if not ok_nav or type(Nav) ~= "table" then
    logger.warn("Fern navigation: stock screens kept:", Nav)
    Nav = nil
end
M.navigation = Nav

-- The four native actions close the object returned by ButtonDialog:new.
-- Give them the sheet itself, so filtering and returning to the original
-- page still close exactly the window that owns the buttons.
local function optionsSheet(o)
    local buttons = o.buttons
    if not (buttons and #buttons == 5 and #buttons[3] == 0) then return end
    local rows = {}
    for _, i in ipairs{ 1, 2, 4, 5 } do
        local b = buttons[i][1]
        if #buttons[i] ~= 1 or not (b.callback and (b.text or b.text_func)) then return end
        rows[#rows + 1] = b
    end
    return Nav.View:new{ spec = { title = require("gettext")("Fulltext search"), place = "bottom",
        list = function(view, x, w)
            local entries = {}
            for i, b in ipairs(rows) do
                entries[i] = view:row({ id = "option"..i, text = b.text or b.text_func(),
                    run = b.callback }, x, w)
            end
            return entries
        end } }
end

local options = ok_rs and ReaderSearch.showAllResultsMenuDialog
if Nav and Nav.withBars and type(options) == "function" then
    function ReaderSearch:showAllResultsMenuDialog(...)
        if disabled() or not lists() then return options(self, ...) end
        return Nav.withBars({ buttondialog = optionsSheet }, options, self, ...)
    end
end

-- Fern's screen in the place of class[name]. A fault while it is built
-- leaves stock's.
local function replace(path, name, run, wanted)
    local ok, class = pcall(require, path)
    local stock = ok and type(class) == "table" and class[name]
    if not Nav or type(stock) ~= "function" then return end
    M["stock_" .. name] = stock
    class[name] = function(self, ...)
        if disabled() or wanted and not wanted(self, ...) then return stock(self, ...) end
        local shown, err = pcall(run, self, ...)
        if shown then return true end
        logger.warn("Fern navigation: stock kept for", name, err)
        return stock(self, ...)
    end
end

local MODULES = "apps/reader/modules/"
local ok_toc, ReaderToc = pcall(require, MODULES .. "readertoc")
if Nav and ok_toc then
    Nav.noteStart(ReaderToc, "toc_items")
    local register = ReaderToc.addToMainMenu
    if type(register) == "function" then
        function ReaderToc:addToMainMenu(items)
            register(self, items)
            -- Fern's Chapters uses plain page numbers.
            items.toc_items_with_dots = nil
        end
    end
end
replace(MODULES .. "readertoc", "onShowToc", function(self) Nav.chapters(self) end)
replace(MODULES .. "readergoto", "onShowGotoDialog", function(self) Nav.goTo(self) end)
replace(MODULES .. "readergoto", "onShowSkimtoDialog", function(self) Nav.skim(self) end)
replace(MODULES .. "readerpagemap", "onShowPageList", function(self) Nav.pageNumbers(self) end)
replace(MODULES .. "readerthumbnail", "onShowBookMap", function(self, overview) Nav.bookMap(self, overview) end)
replace(MODULES .. "readerthumbnail", "onShowPageBrowser", function(self) Nav.pageBrowser(self) end)

-- The chapter title: stock's dialog is built, not shown, and its buttons do
-- the work.
local ok_hand, ReaderHandMade = pcall(require, MODULES .. "readerhandmade")
if Nav and ok_hand and type(ReaderHandMade.addOrEditPageTocItem) == "function" then
    local UIManager = require("ui/uimanager")
    local stock = ReaderHandMade.addOrEditPageTocItem
    M.stock_addOrEditPageTocItem = stock
    ReaderHandMade.addOrEditPageTocItem = function(self, pageno, when_updated, selected_text, no_dialog)
        if disabled() then return stock(self, pageno, when_updated, selected_text, no_dialog) end
        local show = UIManager.show
        UIManager.show = function(um, widget, ...)
            if type(widget) == "table" and widget.buttons and widget.input ~= nil then
                UIManager.show = show
                local ok, view = pcall(Nav.chapterTitle, widget, selected_text and selected_text.text)
                if ok and view then
                    widget.onShowKeyboard = function() end
                    return
                end
            end
            return show(um, widget, ...)
        end
        local ok, result = pcall(stock, self, pageno, when_updated, selected_text, no_dialog)
        UIManager.show = show
        if not ok then error(result, 0) end
        return result
    end
end

-- Image viewer and Manual crop: stock's screens with Fern's bars.
local ok_iv, ImageViewer = pcall(require, "ui/widget/imageviewer")
if Nav and ok_iv and type(ImageViewer) == "table" and type(ImageViewer.init) == "function" and type(ImageViewer.update) == "function" then
    local init, update = ImageViewer.init, ImageViewer.update
    ImageViewer.init = function(self, ...)
        if disabled() then return init(self, ...) end
        self._fern_bars = true
        return Nav.imageViewer(self, init, ...)
    end
    ImageViewer.update = function(self, ...)
        local result = update(self, ...)
        if self._fern_bars then Nav.imageFrame(self) end
        return result
    end
end
local ok_rc, ReaderCropping = pcall(require, MODULES .. "readercropping")
if Nav and ok_rc and type(ReaderCropping) == "table" and type(ReaderCropping.onPageCrop) == "function" then
    local stock = ReaderCropping.onPageCrop
    ReaderCropping.onPageCrop = function(self, ...)
        if disabled() then return stock(self, ...) end
        return Nav.crop(self, stock, ...)
    end
end
if Nav then Nav.install() end

package.loaded.fern_reading_lists = M
return M
