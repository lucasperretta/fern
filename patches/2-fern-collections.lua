--[[
Collections & favorites on Home's shelves.

The list of collections, one collection, its search and Add a book share one
full-screen window, the shelf list, that 2-fern-recents.lua uses as well
(package.loaded.fern_shelf_list). It draws Home's own grid: the measures of
2-clean-library-grid.lua, moved down for the title line, with Home's background,
ledges, bindings, status bar and footer.

- A collection stays KOReader's: ReadCollection holds it and every change goes
  through its functions. The shelf list stands in for `booklist_menu`, so
  the callbacks other patches and plugins keep for these lists still work.
- A book whose file is gone stays in its collection as Deleted. KOReader drops it
  when it reads the file of the collections; `restoreMissing` puts it back.
- A book removed with Remove download stays too, as a book of the server: the
  note of the removed downloads says which collections it was in.
- Every change is saved at once, not when the book or Home closes.
- Search shows its results and keeps nothing. Save as collection keeps them.

Refresh: opening the list and turning a page take Home's own update ("full",
dithered) when the page has covers, else "ui". A tile, the footer and every
sheet take a "ui" of their own area.

Delete this file (and 2-fern-recents.lua, which needs it) to get the stock lists back.
]]
local BB = require("ffi/blitbuffer")
local BookList = require("ui/widget/booklist")
local Collection = require("apps/filemanager/filemanagercollection")
local DataStorage = require("datastorage")
local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local FileChooser = require("ui/widget/filechooser")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local ReadCollection = require("readcollection")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
local T = ffiUtil.template
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(patch_dir .. "KoboThemeLoad.lua")
local has_binding, Hardcover = pcall(dofile, patch_dir .. "FernHardcover.lua")

local M = {}

-- Device pixels of the approved drawing, 1264 on the short side.
local function px(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 1264 + 0.5) end
M.px = px

-- These patches load after this one, so they are asked for when needed.
local function sheets() return package.loaded.kobo_home_sheets end
local function chrome() return package.loaded.kobo_reader_chrome end

local function undoBar()
    local loaded = package.loaded.kobo_undo
    if loaded then return loaded end
    local load = loadfile(patch_dir .. "KoboUndo.lua")
    local ok, module = pcall(function() return load and load() end)
    return ok and type(module) == "table" and module or nil
end

local function windows() return package.loaded.fern_window or dofile(patch_dir .. "FernWindow.lua") end

local function homePath()
    return (filemanagerutil.getHomeFolder():gsub("/+$", ""))
end

local function isFile(path) return type(path) == "string" and lfs.attributes(path, "mode") == "file" end

local function displayName(path)
    local name = path:match("([^/]+)$") or path
    local browser = package.loaded.fern_library_browser
    if browser and browser.displayName then return browser.displayName(name, true) end
    return name:match("^(.+)%.%w+$") or name
end

local function bookCount(n)
    if n == 0 then return _("Empty") end
    return T(N_("1 book", "%1 books", n), n)
end
M.bookCount = bookCount

-- Fern's collection title: KOReader calls its first collection "favorites".
local function collectionTitle(name)
    if name == ReadCollection.default_collection_name then return _("Favorites") end
    return name
end
M.collectionTitle = collectionTitle

function M.notify(text)
    UIManager:show(require("ui/widget/notification"):new{ text = text })
end

-- ── Drawing ─────────────────────────────────────────────────────────────
local function face(kind, size)
    local scale = Screen:scaleBySize(100) / 100
    size = max(8, floor(size / scale + 0.5))
    if kind == "serif" then
        local s = sheets()
        return Font:getFace(s and s.serifFile and s.serifFile() or "NotoSerif-Bold.ttf", size)
    end
    return Font:getFace(kind == "bold" and "tfont" or "cfont", size)
end

local function label(text, kind, size, color, width)
    return TextWidget:new{ text = text, face = face(kind, size), padding = 0, fgcolor = color or BB.COLOR_BLACK,
        max_width = width }
end

local function widthOf(text, kind, size)
    local probe = label(text, kind, size)
    local width = probe:getSize().w
    probe:free()
    return width
end

-- Centered lines on a tile's own paper.
local function lines(text, kind, size, color, paper, width, count)
    return TextBoxWidget:new{ text = text, face = face(kind, size), width = width, alignment = "center",
        fgcolor = color, bgcolor = paper, line_height = 0.14, height = count * floor(1.36 * size),
        height_adjust = true, height_overflow_show_ellipsis = true }
end

local function rect(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    if BB.isColor8(color) then bb:paintRect(x, y, w, h, color) else bb:paintRectRGB32(x, y, w, h, color) end
end

-- How far a corner's circle is from the edge, `row` pixels down. The blitbuffer's own
-- corners are nearly straight at these small sizes.
local function inset(radius, row)
    local rise = radius - row - 0.5
    return rise <= 0 and 0 or floor(radius - math.sqrt(radius * radius - rise * rise) + 0.5)
end

local function fill(bb, x, y, w, h, color, radius)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    radius = min(radius or 0, floor(w / 2), floor(h / 2))
    for row = 0, radius - 1 do
        local left = inset(radius, row)
        rect(bb, x + left, y + row, w - 2 * left, 1, color)
        rect(bb, x + left, y + h - row - 1, w - 2 * left, 1, color)
    end
    rect(bb, x, y + radius, w, h - 2 * radius, color)
end

local function outline(bb, x, y, w, h, line, color, radius)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    radius = max(line, min(radius or 0, floor(w / 2), floor(h / 2)))
    for row = 0, radius - 1 do
        local left = inset(radius, row)
        for __, at in ipairs({ y + row, y + h - row - 1 }) do
            if row < line then
                rect(bb, x + left, at, w - 2 * left, 1, color)
            else
                local wide = line + inset(radius - line, row - line) - left
                rect(bb, x + left, at, wide, 1, color)
                rect(bb, x + w - left - wide, at, wide, 1, color)
            end
        end
    end
    rect(bb, x, y + radius, line, h - 2 * radius, color)
    rect(bb, x + w - line, y + radius, line, h - 2 * radius, color)
end

local own_glyphs = { flag = true, filter = true, star = true, ["star-fill"] = true, ["keyboard-hide"] = true,
    ["keyboard-show"] = true, ["return"] = true, more = true, plus = true, close = true,
    ["chevron-up"] = true, ["chevron-down"] = true }

-- The theme's color for a tone, { r, g, b }, gray without color.
local function toneColor(tone)
    local theme = Theme.resolved()
    local s = sheets()
    local colors = s and s.palette() or {}
    local color
    if tone == "black" then
        color = { 0, 0, 0 }
    elseif tone == "off" then
        color = theme.disabled
    elseif tone == "ink" or colors.night then
        color = theme.ink
    else
        color = theme.icon
    end
    if not colors.rgb then
        local gray = Theme.luma(color)
        color = { gray, gray, gray }
    end
    return color
end

-- A glyph in `size` pixels. tone: "black" for what stands on the shelves, as Home's
-- footer; else a sheet row's (nil: its accent, "off": greyed, "ink").
local function glyph(name, size, tone)
    local file
    if own_glyphs[name] then
        file = patch_dir .. "fern-shelf-icons/" .. name .. ".svg"
    elseif name == "sort-lines" or name == "up" then
        file = patch_dir .. "../icons/lucide-fine/" .. (name == "up" and "arrow_upward" or "arrow-down-wide-narrow") .. ".svg"
    else
        file = patch_dir .. "kobo-menu-icons/ink/" .. name .. ".svg"
    end
    if lfs.attributes(file, "mode") ~= "file" then file = patch_dir .. "kobo-menu-icons/ink/book.svg" end
    return Theme.tintedIcon(file, size, toneColor(tone))
end
M.glyph = glyph

-- ── Upstream parts without an export ────────────────────────────────────
local function upvalue(fn, name, depth, seen)
    if type(fn) ~= "function" then return end
    seen = seen or {}
    if seen[fn] then return end
    seen[fn] = true
    local index, nested = 1, {}
    while true do
        local key, value = debug.getupvalue(fn, index)
        if not key then break end
        if key == name and value ~= nil then return value end
        if type(value) == "function" then nested[#nested + 1] = value end
        index = index + 1
    end
    for i = 1, depth > 0 and #nested or 0 do
        local found = upvalue(nested[i], name, depth - 1, seen)
        if found ~= nil then return found end
    end
end
M._upvalue = upvalue

-- Storyteller Home's class: from Home itself, or in a book from the hooks the
-- cover grid put on the file browser.
local home_class
local function storytellerHome(controller)
    if controller then home_class = (getmetatable(controller) or {}).__index or home_class end
    if not home_class then
        home_class = upvalue(FileChooser.refreshPath, "Home", 4) or upvalue(UIManager.quit, "Home", 4)
    end
    return type(home_class) == "table" and home_class.downloadedBook and home_class or nil
end

-- The note of the removed downloads, by book id. Only ever read here, but for
-- the two lists a book can be taken out of while it is away.
local function removedBooks()
    local class = storytellerHome()
    local read = class and class.removedBooks
    local ok, books = pcall(function() return read and read() end)
    return ok and type(books) == "table" and books or {}
end
M.removedBooks = removedBooks

-- Without that note a book of the server looks like one whose file is gone. Then
-- nothing is cleared as Deleted.
function M.knowsRemoved()
    removedBooks()
    local class = storytellerHome()
    local read = class and class.removedBooks
    return read ~= nil and upvalue(read, "removed_unreadable", 0) == false
end

local function saveRemovedBooks()
    local class = storytellerHome()
    if class and class.saveRemovedBooks then return class.saveRemovedBooks() end
end
M.saveRemovedBooks = saveRemovedBooks

local function removedRecord(file)
    for uuid, record in pairs(removedBooks()) do
        if record.real == file or record.path == file then return record, uuid end
    end
end

local actions_module
local function bookActions()
    if actions_module == nil then
        local root = patch_dir .. "storyteller-home"
        local load = loadfile(root .. "/StorytellerBookActions.lua")
        local ok, module = pcall(function() return load and load(root) end)
        actions_module = ok and type(module) == "table" and module or false
        if actions_module then
            -- Every sheet it opens gets the list's rules, also that of another book of the
            -- series, which opens from inside the first one. Home finds this module too, in
            -- package.loaded: without a list, its sheet stays as it is.
            local open = module.open
            function module.open(chooser, entry, controller)
                if not chooser.fern_list then return open(chooser, entry, controller) end
                return chooser.fern_list:withBookSheet(entry, function(item) return open(chooser, item, controller) end)
            end
        end
    end
    return actions_module or nil
end

local tile_module
local function tilePainter()
    if tile_module == nil then
        local load = loadfile(patch_dir .. "storyteller-home/StorytellerHomeTile.lua")
        local ok, module = pcall(function() return load and load() end)
        tile_module = ok and type(module) == "table" and module or false
    end
    return tile_module or nil
end

-- ── Covers ──────────────────────────────────────────────────────────────
local function coverOf(path)
    local ok, manager = pcall(require, "bookinfomanager")
    if not ok or not manager then return end
    local found, info = pcall(manager.getBookInfo, manager, path, true)
    if found and info and info.cover_bb and not info.ignore_cover then return info.cover_bb end
end

local function cropTolerance()
    local value = G_reader_settings:readSetting("library_grid_crop_tolerance")
    if Screen:getWidth() > Screen:getHeight() then
        local landscape = G_reader_settings:readSetting("library_grid_crop_tolerance_landscape")
        if landscape ~= nil then value = landscape end
    end
    return max(0, min(30, tonumber(value) or 12))
end

-- Cropped to the tile within the crop tolerance, else fitted, as on Home.
local function scaledCover(image, w, h)
    local RenderImage = require("ui/renderimage")
    local iw, ih = image:getWidth(), image:getHeight()
    local scale = max(w / iw, h / ih)
    local sw, sh = max(w, floor(iw * scale + 0.5)), max(h, floor(ih * scale + 0.5))
    local keep = 1 - cropTolerance() / 100
    if w / sw < keep or h / sh < keep then
        scale = min(w / iw, h / ih)
        w, h = max(1, floor(iw * scale + 0.5)), max(1, floor(ih * scale + 0.5))
        sw, sh = w, h
    end
    local scaled = RenderImage:scaleBlitBuffer(image, sw, sh, false)
    return { bb = scaled, owned = scaled ~= image, x = floor((sw - w) / 2), y = floor((sh - h) / 2), w = w, h = h }
end

local function unfinished(info)
    return info == nil or (tonumber(info.in_progress) or 0) > 0
end

-- ── The shelf list ──────────────────────────────────────────────────────
-- One window over Home or a book. What it shows is its view, a table:
--   name, path      as the stock list it stands in for
--   load(win)       fills view.items (each with `key`) and view.total
--   head(win)       { title, star, up, marks, note, count, clear, close }
--   foot(win)       { more, right = { { icon, run, off, dot } }, word }
--   tap, hold(win, item), search(win), back(win), empty(win)
--   actions(win)    the Actions sheet of the selected books
local Shelf = InputContainer:extend{
    covers_fullscreen = true, disable_double_tap = true,
    _coverbrowser_overridden = true, -- the Cover browser leaves this list's drawing alone
}
M.Shelf = Shelf

function Shelf:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ui, self.show_parent = self.manager, self
    self.reader = self.manager.document ~= nil
    self.cache, self.paints, self.known = {}, 0, {}
    self.stack = {}
    if Device:hasKeys() then
        local group = Device.input.group
        self.key_events.Close = { { group.Back } }
        self.key_events.NextPage = { { group.PgFwd } }
        self.key_events.PrevPage = { { group.PgBack } }
    end
    local function range() return self.dimen end
    self.ges_events = {}
    for name, gesture in pairs({ Tap = "tap", Hold = "hold", Swipe = "swipe" }) do
        self.ges_events[name] = { GestureRange:new{ ges = gesture, range = range } }
    end
    self.close_callback = function() self:leave() end
    self:connect()
    self:makeBar()
    self:show(self.view)
end

-- ── Standing in for booklist_menu ───────────────────────────────────────
Shelf.resetBookInfoCache = BookList.resetBookInfoCache
function Shelf:updateItems() self:reload() end
function Shelf:switchItemTable() self:reload() end

function Shelf:sync()
    self.name, self.path, self.item_table = self.view.name, self.view.path, self.view.items
end

-- ── Storyteller ─────────────────────────────────────────────────────────
-- A view of Home's controller over this window, so a download started here
-- shows here: over Home it reads through Home's own controller.
function Shelf:connect()
    local win, real = self, self.manager
    local chooser = { ui = self, path = homePath(), path_items = {}, item_table = {} }
    function chooser:refreshPath() win:changed() end
    function chooser:updateItems() win:reload() end
    local function visible() return win.shown == true and UIManager:isWidgetShown(win) end
    local home = real.file_chooser and real.file_chooser._storyteller_home
    local class = storytellerHome(home)
    local controller
    if home then
        controller = setmetatable({ chooser = chooser, visible = visible, badges = {}, cover_on_screen = {},
            query = "", search = false, search_open = false }, { __index = home })
    elseif class then
        local ok, made = pcall(class.new, chooser, visible, function()
            local audio = real.audiobook
            return audio and audio._playAudioFile and audio or nil
        end)
        controller = ok and made or nil
        if controller then controller.own = true end
    end
    if not controller then
        local function nothing() end
        controller = { chooser = chooser, visible = visible, badges = {}, resolveBook = nothing, coverFor = nothing, downloadBadge = nothing, recordBadge = nothing }
    end
    function controller.refresh() end -- the catalog is Home's to ask for
    function controller.hideSearchKeyboard() win:hideKeyboard() end
    function controller:openLocal(path)
        if not DocumentRegistry:hasProvider(path) and class then
            return class.openLocal(home or self, path)
        end
        win:open(path)
    end
    self.home, self.controller = home, controller
end

-- Downloads report to the view their account knows. Home takes it back when it
-- lists its books again under this window.
function Shelf:takeDownloads()
    local state = self.controller.state
    if type(state) == "table" and state.view ~= self.controller then
        if state.view and state.view ~= self.home then return end
        state.view = self.controller
    end
end

function Shelf:releaseDownloads()
    local controller = self.controller
    if controller.book_popup then controller.book_popup:close() end
    if controller.own then
        pcall(controller.dispose, controller)
    elseif type(controller.state) == "table" and controller.state.view == controller then
        controller.state.view = self.home
    end
end

-- Turning the device builds Home anew, with a controller of its own.
function Shelf:reconnect()
    local home = self.manager.file_chooser and self.manager.file_chooser._storyteller_home
    if home == self.home then return end
    self.home = home
    self:releaseDownloads()
    self:connect()
end

-- ── Books ───────────────────────────────────────────────────────────────
function Shelf:catalogBook(uuid)
    local state = self.controller.state
    for __, book in ipairs(type(state) == "table" and state.books or {}) do
        if book.uuid == uuid then return book end
    end
end

-- The item of a file: a book that is here, one whose download was removed, or one
-- whose file is gone. Only the note of a removed download makes a book remote.
function Shelf:bookItem(file)
    local item = { key = file, path = file, file = file, is_file = true, text = displayName(file) }
    if isFile(file) then
        -- A recording has no page to open: its download record says what plays it.
        local state = not DocumentRegistry:hasProvider(file) and self.controller.state
        for uuid, download in pairs(type(state) == "table" and state.downloads or {}) do
            if type(download) == "table" and download.path == file then
                item.storyteller_book = self:catalogBook(uuid) or download.book
                item.storyteller_uuid, item.storyteller_local = uuid, true
            end
        end
        return item
    end
    local record, uuid = removedRecord(file)
    if not record then
        item.missing = true
        return item
    end
    return self:remoteItem(uuid, record, item)
end

function Shelf:remoteItem(uuid, record, item)
    item = item or { key = record.real, path = record.real, file = record.real, is_file = true,
        text = displayName(record.real) }
    item.remote, item.storyteller_uuid = true, uuid
    item.storyteller_book, item.storyteller_local = self:catalogBook(uuid), false
    if item.storyteller_book then
        item.text, item.author = item.storyteller_book.title, item.storyteller_book.author
    end
    return item
end

-- What is known of a book, without opening it: read once for all its places, until
-- the list is read again because something changed.
function Shelf:props(item)
    if item.props then return item.props end
    item.props = self.known[item.file]
    if item.props then return item.props end
    local props
    local bookinfo = self.manager.bookinfo
    if bookinfo and bookinfo.getDocProps then
        local ok, found = pcall(bookinfo.getDocProps, bookinfo, item.file, nil, true)
        props = ok and type(found) == "table" and found or nil
    end
    local book = item.storyteller_book
    local copy = {}
    for key, value in pairs(props or {}) do copy[key] = value end
    if book then
        copy.title, copy.authors = copy.title or book.title, copy.authors or book.author
        copy.series = copy.series or book.series
    end
    copy.display_title = copy.title or item.text
    item.props, self.known[item.file] = copy, copy
    return copy
end

function Shelf:author(item)
    local authors = self:props(item).authors
    return authors and authors:gsub("%s*\n%s*", ", ") or nil
end

function Shelf:status(item)
    if item.missing then return "deleted" end
    local document = self.manager.document
    if document and document.file == item.file and self.manager.doc_settings then
        local summary = self.manager.doc_settings:readSetting("summary")
        return summary and summary.status or "reading"
    end
    return BookList.getBookStatus(item.file)
end

function Shelf:isOpen(item)
    local document = self.manager.document
    return document ~= nil and document.file == item.file
end

-- ── Views ───────────────────────────────────────────────────────────────
function Shelf:show(view)
    self.view = view
    view.page = view.page or 1
    self:load()
end

function Shelf:push(view)
    self.stack[#self.stack + 1] = self.view
    self:show(view)
    self:refreshAll()
end

function Shelf:pop()
    local view = table.remove(self.stack)
    if not view then return self:leave() end
    if self.view.finder then self:dropFinder() end
    self:show(view)
    self:refreshAll()
end

function Shelf:load()
    self.view:load(self)
    self:sync()
    if self.selected and not self.view.pick then
        -- A book that left the list is no longer selected.
        local here = {}
        for __, item in ipairs(self.view.everything or self.view.items) do here[item.key] = true end
        for file in pairs(self.selected) do
            if not here[file] then self.selected[file] = nil end
        end
    end
    self:layout()
end

-- The list changed under the same view.
function Shelf:reload()
    if self.closed then return end
    if self.view.forget then self.view:forget() end
    self.known = {}
    self:load()
    if self.shown then self:refreshPage(true) end
end

-- A book changed: Home shows it when it is seen again.
function Shelf:changed()
    self.home_stale = true
    self:reload()
end

function Shelf:perPage() return self.grid.cols * self.grid.rows end
function Shelf:pages() return max(1, math.ceil(#self.view.items / self:perPage())) end

function Shelf:turn(delta)
    local pages = self:pages()
    if pages < 2 then return true end
    self.view.page = (self.view.page - 1 + delta) % pages + 1
    self:layout()
    self:refreshPage()
    return true
end

-- Shows the page that has this item.
function Shelf:showItem(key)
    for index, item in ipairs(self.view.items) do
        if item.key == key then
            self.view.page = math.ceil(index / self:perPage())
            return self:layout()
        end
    end
end

-- ── Measures ────────────────────────────────────────────────────────────
-- Home's grid, as 2-clean-library-grid.lua lays it out for this orientation, moved
-- down for the title line. Without that patch there is nothing to draw on.
local DROP, HEAD = 33, 86

local function measure(w, h, bar)
    local proxy = setmetatable({
        name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = homePath(),
        item_table = {}, page = 1, is_borderless = true, no_title = false,
        inner_dimen = Geom:new{ x = 0, y = 0, w = w, h = h },
        title_bar = { dimen = Geom:new{ x = 0, y = 0, w = w, h = bar } },
        page_info = { getSize = function() return Geom:new{ w = w, h = bar } end },
    }, { __index = FileChooser })
    local function lay()
        FileChooser._recalculateDimen(proxy)
        if not proxy._library_grid_top then error("no cover grid") end
        local iw, ih = proxy.item_width, proxy.item_height
        local ch = max(1, floor(ih * 0.96))
        return iw, ih, min(iw, max(1, floor(ch * 2 / 3))), ch
    end
    local iw, ih, cw, ch = lay()
    local rows, gap = proxy.nb_rows, proxy._library_row_gap
    local tail = proxy._library_shelf_tail or 0
    local top = bar + proxy._library_grid_top
    -- The tiles leave the title line its room, and the last ledge stays above the footer.
    local moved = max(top + px(DROP), bar + px(HEAD) - (ih - ch))
    local bottom = rows * ih + (rows - 1) * gap + tail
    if moved + bottom > h - bar + px(4) then
        proxy.title_bar.dimen.h = bar + px(HEAD) - px(24)
        iw, ih, cw, ch = lay()
        gap, tail = proxy._library_row_gap, proxy._library_shelf_tail or 0
        moved = max(proxy.title_bar.dimen.h + proxy._library_grid_top, bar + px(HEAD) - (ih - ch))
    end
    proxy.no_title, proxy.page_info = true, nil
    local dx, dy = 0, 0
    if proxy._fern_hardcover and has_binding then dx, dy = Hardcover.depth(cw, ch) end
    return { proxy = proxy, w = w, h = h, bar = bar, cols = proxy.nb_cols, rows = rows, all_cols = proxy.nb_cols,
        all_rows = rows, iw = iw, ih = ih, cw = cw, ch = ch, gap = proxy.item_margin, row_gap = gap, dx = dx, dy = dy,
        left = proxy._library_grid_left, top = moved, binding = proxy._fern_hardcover }
end
M.measure = measure

function Shelf:keyboardHeight()
    local finder = self.view.finder
    local input = finder and finder.row and finder.row.input
    if not (input and input:isKeyboardVisible()) then return 0 end
    local size = input:getKeyboardDimen()
    return size and size.h or 0
end

function Shelf:measureGrid()
    local w, h = Screen:getWidth(), Screen:getHeight()
    if not (self.base and self.base.w == w and self.base.h == h and self.base.look == M.look()) then
        if self.base then self:dropBackground() end
        self:dropCovers()
        self.base = measure(w, h, self.bar_height)
        self.base.look = M.look()
        self.dimen.w, self.dimen.h = w, h
    end
    local g = setmetatable({}, { __index = self.base })
    local keyboard = self:keyboardHeight()
    if keyboard > 0 then
        local room = h - keyboard
        if w > h then
            -- Sideways the options stand beside the books, which move up in their place.
            g.top = g.bar + px(15) - (g.ih - g.ch)
            g.side, g.cols = true, g.cols - 1
        end
        g.rows = 0
        for row = 1, g.all_rows do
            if g.top + (row - 1) * (g.ih + g.row_gap) + 0.86 * g.ih <= room then g.rows = row end
        end
        g.rows = max(1, g.rows)
    end
    g.first = g.left + floor((g.iw - g.cw) / 2)
    g.last = g.left + (g.all_cols - 1) * (g.iw + g.gap) + floor((g.iw - g.cw) / 2) + g.cw
    self.grid = g
end

-- What the measures and the covers depend on besides the screen.
function M.look()
    local settings = {}
    for i, key in ipairs({ "library_hardcover", "library_grid_gap", "library_grid_gap_landscape", "library_show_shelves",
            "library_grid_side_margin", "library_grid_side_margin_landscape", "library_grid_crop_tolerance",
            "library_shelf_angle", "library_home_background" }) do
        settings[i] = tostring(G_reader_settings:readSetting(key))
    end
    return table.concat(settings, "|") .. "|" .. tostring(FileChooser.nb_cols_portrait) .. tostring(FileChooser.nb_rows_portrait)
        .. tostring(FileChooser.nb_cols_landscape) .. tostring(FileChooser.nb_rows_landscape)
end

function Shelf:cell(slot)
    local g = self.grid
    local col, row = (slot - 1) % g.cols, floor((slot - 1) / g.cols)
    return Geom:new{ x = g.left + col * (g.iw + g.gap), y = g.top + row * (g.ih + g.row_gap), w = g.iw, h = g.ih }
end

-- The tile of a card (a collection, a folder, a missing book): the cover's own box.
function Shelf:cardBox(cell)
    local g = self.grid
    return Geom:new{ x = cell.x + floor((g.iw - g.cw) / 2), y = cell.y + g.ih - g.ch, w = g.cw, h = g.ch }
end

function Shelf:pageItems()
    local per = self:perPage()
    local first = (self.view.page - 1) * per + 1
    return first, min(#self.view.items, first + per - 1)
end

function Shelf:slotOf(item)
    local first, last = self:pageItems()
    for index = first, last do
        if self.view.items[index] == item then return index - first + 1 end
    end
end

-- ── Status bar ──────────────────────────────────────────────────────────
function Shelf:makeBar()
    local parts = chrome()
    if not (parts and parts.StatusBar and parts.StatusPopups) then error("no status bar") end
    self.bar_height = parts.StatusBar.height()
    if self.bar then self.bar:free() end
    self.bar = parts.StatusBar:new{
        width = Screen:getWidth(), host = self.manager, show_parent = self, popups = parts.StatusPopups,
        reader = self.reader or nil,
        back = function() self:leave() end,
        search = function() self:startSearch() end,
        is_current = function() return not self.closed and not self.view.finder end,
    }
    if self.reader then
        -- In a book the bar's first place takes the reader back to it. The bar has its
        -- other marks, and lays them all out, on its first paint.
        local slot = self.bar.slots[1]
        if slot.icon then slot.icon:free() end
        slot.icon, slot.icon_name = glyph("return", slot.icon_size, "black"), "fern-return"
        slot.icon_ink = { left = 0, right = slot.icon_size, top = 0, bottom = slot.icon_size }
        self.bar.onGesture = InputContainer.onGesture
    end
end

local function yes() return true end

-- The bar paints a background of its own. Here the shelves are already under it.
function Shelf:paintBar(bb)
    local background, paint = package.loaded.kobo_home_background, Theme.paintBar
    package.loaded.kobo_home_background, Theme.paintBar = { paintStrip = yes }, yes
    local ok, problem = pcall(self.bar.paintTo, self.bar, bb, 0, 0)
    package.loaded.kobo_home_background, Theme.paintBar = background, paint
    if not ok then error(problem, 0) end
end

-- ── Title and footer ────────────────────────────────────────────────────
function Shelf:put(widget, x, y)
    self.parts[#self.parts + 1] = { widget = widget, x = floor(x), y = floor(y) }
    return widget
end

-- Middle of the widget's height at cy. align: how the widget lies at x.
function Shelf:putAt(widget, x, cy, align)
    local size = widget:getSize()
    if align == "right" then x = x - size.w elseif align == "center" then x = x - size.w / 2 end
    self:put(widget, x, cy - size.h / 2)
    return size.w
end

function Shelf:shape(x, y, w, h, color, radius, line)
    self.parts[#self.parts + 1] = { x = floor(x), y = floor(y), w = floor(w), h = floor(h), color = color,
        radius = radius, line = line }
end

function Shelf:target(id, x, y, w, h, run, hold)
    self.targets[#self.targets + 1] = { id = id, x = floor(x), y = floor(y), w = floor(w), h = floor(h),
        run = run, hold = hold }
end

function Shelf:control(id)
    for __, target in ipairs(self.targets) do
        if target.id == id then return target end
    end
end

function Shelf:dropParts()
    for __, part in ipairs(self.parts or {}) do
        if part.widget and part.widget.free then part.widget:free() end
    end
    self.parts, self.targets = {}, {}
end

function Shelf:layout()
    self:dropParts()
    self:measureGrid()
    self.view.page = max(1, min(self.view.page, self:pages()))
    self.colors = sheets().palette()
    if self.view.finder then self:layoutFinder() else self:layoutHead() end
    self:layoutFoot()
    if #self.view.items == 0 and self.view.empty then self:layoutCard(self.view:empty(self)) end
end

-- The words of a text that fit in a width, and the rest of it.
local function wrapped(text, kind, size, width)
    local words = {}
    for word in text:gmatch("%S+") do words[#words + 1] = word end
    local first, index = words[1] or "", 2
    while words[index] and widthOf(first .. " " .. words[index], kind, size) <= width do
        first, index = first .. " " .. words[index], index + 1
    end
    return first, table.concat(words, " ", index)
end

function Shelf:layoutHead()
    local g, head, colors = self.grid, self.view:head(self), self.colors
    local top, bottom = g.bar, g.top + g.ih - g.ch
    local cy = min(px(154), floor((top + bottom) / 2))
    local right = g.last
    if head.close and not self.selected then
        self:putAt(glyph("close", px(52), "black"), right - px(24), cy, "center")
        self:target("close", right - px(84), top, g.w - right + px(84), bottom - top, head.close)
        right = right - px(84)
    end
    if head.clear and not self.selected then
        local text = label(_("Show all"), nil, px(36))
        local w, h = text:getSize().w + px(52), px(65)
        self:shape(right - w, cy - h / 2, w, h, colors.paper, floor(h / 2))
        self:shape(right - w, cy - h / 2, w, h, BB.COLOR_BLACK, floor(h / 2), px(3))
        self:putAt(text, right - w / 2, cy, "center")
        self:target("clear", right - w - px(10), top, w + px(20), bottom - top, head.clear)
        right = right - w - px(28)
    end
    local left = g.first
    if head.up then
        self:putAt(glyph("up", px(56), "black"), left + px(26), cy, "center")
        self:target("up", 0, top, left + px(80), bottom - top, head.up)
        left = left + px(80)
    end
    if head.star then
        self:putAt(glyph("star", px(46), "black"), left, cy)
        left = left + px(54)
    end
    local marks = head.marks or {}
    local marks_w = #marks * px(48)
    local note, count = head.note, head.count or ""
    local full = note and note .. " · " .. count or count
    local function room(width) return right - width - marks_w - left - px(28) end
    local wide = widthOf(full, nil, px(36))
    local size, stacked
    for __, try in ipairs({ px(50), px(42) }) do
        if not size and widthOf(head.title, "serif", try) <= room(wide) then size = try end
    end
    if not size and note then
        stacked = max(widthOf(note, nil, px(31)), widthOf(count, nil, px(31)))
        wide = stacked
        for __, try in ipairs({ px(50), px(42) }) do
            if not size and widthOf(head.title, "serif", try) <= room(wide) then size = try end
        end
    end
    if stacked then
        self:putAt(label(note, nil, px(31), colors.muted), right, cy - px(20), "right")
        self:putAt(label(count, nil, px(31), colors.muted), right, cy + px(20), "right")
    elseif full ~= "" then
        self:putAt(label(full, nil, px(36), colors.muted), right, cy, "right")
    end
    local x = right - wide - marks_w
    for __, mark in ipairs(marks) do
        self:putAt(glyph(mark, px(36), "black"), x, cy)
        x = x + px(48)
    end
    if size then
        self:putAt(label(head.title, "serif", size), left, cy)
        return
    end
    local width = max(px(200), room(wide))
    for __, try in ipairs({ px(33), px(30) }) do
        local first, second = wrapped(head.title, "serif", try, width)
        if try == px(30) or widthOf(second, "serif", try) <= width then
            self:putAt(label(first, "serif", try, nil, width), left, cy - try * 0.62)
            if second ~= "" then self:putAt(label(second, "serif", try, nil, width), left, cy + try * 0.62) end
            return
        end
    end
end

-- "1 of 3", in Home's own tones. Its left half turns back, its right half on.
function Shelf:layoutPages(cy, top, height)
    local pages = self:pages()
    if pages < 2 then return end
    local parts = { label(tostring(self.view.page), "bold", px(36), BB.COLOR_GRAY_1),
        label(_("of"), nil, px(30), BB.COLOR_GRAY_5), label(tostring(pages), nil, px(36), BB.COLOR_GRAY_4) }
    local gap, total = px(9), 0
    for __, part in ipairs(parts) do total = total + part:getSize().w end
    local x = floor((self.grid.w - total) / 2) - gap
    for __, part in ipairs(parts) do x = x + self:putAt(part, x, cy) + gap end
    local middle = floor(self.grid.w / 2)
    self:target("prev", middle - px(130), top, px(130), height, function() self:turn(-1) end)
    self:target("next", middle, top, px(130), height, function() self:turn(1) end)
end

function Shelf:layoutFoot()
    local g = self.grid
    local height = g.bar
    local top, cy = g.h - height, g.h - floor(height / 2)
    self.foot = Geom:new{ x = 0, y = top, w = g.w, h = height }
    if self.selected then
        local count = util.tableSize(self.selected)
        self:putAt(label(_("Cancel"), "bold", px(38)), px(42), cy)
        self:target("cancel", 0, top, px(320), height, function() self:endSelection() end)
        self:putAt(label(T(_("%1 selected"), count), "bold", px(38)), g.w / 2, cy, "center")
        local on = count > 0 or not self.view.pick -- Select all is in Actions
        local button = windows().selectionButton(self.view.pick and _("Add") or _("Actions"), nil,
            on and BB.COLOR_BLACK or BB.COLOR_GRAY_9)
        local x = g.w - px(42) - button:getSize().w
        self:putAt(button, x, cy)
        if on then
            self:target("actions", x - px(20), top, g.w - x + px(20), height, function()
                if self.view.pick then self.view:add(self) else self.view:actions(self) end
            end)
        end
        return
    end
    local foot = self.view:foot(self)
    local function button(id, name, x, run, off, dot)
        self:putAt(glyph(name, px(59), off and "off" or "black"), x, cy, "center")
        if dot then
            local size = px(22)
            self:shape(x + px(59) / 2 - px(8), top + px(20), size, size, BB.COLOR_BLACK, floor(size / 2))
        end
        if not off then self:target(id, x - px(65), top, px(130), height, run) end
    end
    button("back", "return", px(110), function() self:back() end)
    if foot.more then button("more", "more", px(244), foot.more) end
    if foot.word then
        local text = label(foot.word, "bold", px(38))
        local w = text:getSize().w
        self:putAt(text, g.w - px(42), cy, "right")
        self:target("word", g.w - px(62) - w, top, w + px(62), height, foot.word_run)
    end
    for index, spec in ipairs(foot.right or {}) do
        button(spec.id, spec.icon, g.w - px(110) - (#foot.right - index) * px(134), spec.run, spec.off, spec.dot)
    end
    self:layoutPages(cy, top, height)
end

-- A card in the middle of empty shelves.
function Shelf:layoutCard(card)
    if not card then return end
    local g, colors = self.grid, self.colors
    local width = min(px(856), g.w - px(120))
    local inner = width - px(96)
    local title = lines(card.title, "serif", px(48), colors.ink, colors.paper, inner, 2)
    local text = card.text and lines(card.text, nil, px(37), colors.muted, colors.paper, inner, 3)
    local button = card.button and label(card.button, "bold", px(37), colors.ink)
    local height = px(48) + title:getSize().h + (text and px(14) + text:getSize().h or 0)
        + (button and px(26 + 84) or 0) + px(44)
    local room = g.h - self:keyboardHeight()
    local x = floor((g.w - width) / 2)
    local y = max(g.bar + px(110), floor((g.bar + room - (room == g.h and g.bar or 0) - height) / 2) - px(24))
    self.card = Geom:new{ x = x, y = y, w = width, h = height }
    self:shape(x, y, width, height, colors.paper, px(24))
    self:shape(x, y, width, height, colors.edge_rgb or colors.edge, px(24), px(4))
    y = y + px(48)
    self:put(title, x + px(48), y)
    y = y + title:getSize().h
    if text then
        self:put(text, x + px(48), y + px(14))
        y = y + px(14) + text:getSize().h
    end
    if button then
        local w = button:getSize().w + px(56)
        local bx = floor((g.w - w) / 2)
        y = y + px(26)
        self:shape(bx, y, w, px(84), colors.ink, px(12), px(3))
        self:putAt(button, g.w / 2, y + px(42), "center")
        self:target("card", bx - px(20), y - px(14), w + px(40), px(112), card.run)
    end
end

-- ── Painting ────────────────────────────────────────────────────────────
function Shelf:dropBackground()
    local proxy = self.base and self.base.proxy
    local shelves = package.loaded.kobo_library_shelves
    if not (proxy and proxy._library_background and shelves) then return end
    -- Outside Home the painter lets go of what it drew.
    proxy.path = "/dev/null"
    pcall(shelves.paint, proxy, nil, 0, 0)
end

function Shelf:dropCovers(keep)
    for key, cover in pairs(self.cache) do
        if not keep or cover.used ~= keep then
            if cover.bb and cover.owned then cover.bb:free() end
            self.cache[key] = nil
        end
    end
end

function Shelf:forget(file)
    for key, cover in pairs(self.cache) do
        if cover.file == file then
            if cover.bb and cover.owned then cover.bb:free() end
            self.cache[key] = nil
        end
    end
end

-- The scaled cover of a book for a box of w × h, binding included.
function Shelf:cover(item, w, h)
    local key = item.key .. "|" .. w .. "|" .. h
    local cover = self.cache[key]
    if not cover then
        local image, free
        if item.storyteller_book then
            local file = self.controller:coverFor(item.storyteller_book)
            if file then
                local RenderImage = require("ui/renderimage")
                local ok, drawn = pcall(RenderImage.renderImageFile, RenderImage, file)
                image, free = ok and drawn or nil, true
            end
        end
        if not image and not item.missing then image, free = coverOf(item.file), false end
        cover = {}
        local dx, dy = 0, 0
        if self.grid.binding and has_binding then dx, dy = Hardcover.depth(w, h) end
        if image then
            local ok, scaled = pcall(scaledCover, image, w - dx, h - dy)
            if ok and scaled then cover = scaled end
            cover.dx, cover.dy = dx, dy
            if free then
                if cover.owned == false then cover.owned = true else image:free() end
            end
        end
        if not cover.bb then
            local props = self:props(item)
            local hills = dofile(patch_dir .. "FernHills.lua")
            cover = { x = 0, y = 0, dx = dx, dy = dy, w = w - dx, h = h - dy, owned = true,
                bb = hills.face(props.title, self:author(item), w - dx, h - dy, props.language, item.file or item.text) }
        end
        cover.file = item.file
        self.cache[key] = cover
    end
    cover.used = self.paints
    return cover.bb and cover or nil
end

local function paintBook(bb, cover, x, y, binding)
    if binding then Hardcover.back(bb, x, y, cover.w, cover.h, cover.dx, cover.dy) end
    bb:blitFrom(cover.bb, x, y, cover.x, cover.y, cover.w, cover.h)
    -- Night mode inverts the screen: inverted twice, a cover keeps its colors.
    if Screen.night_mode then bb:invertRect(x, y, cover.w, cover.h) end
    if binding then Hardcover.front(bb, x, y, cover.w, cover.h, cover.dx, cover.dy) end
end

local function paintWidget(bb, widget, x, y)
    widget:paintTo(bb, floor(x), floor(y))
    if widget.free then widget:free() end
end

-- A text field is black on white: its ink is a mask over what is below, as on Home.
local function paintInk(bb, field, x, y, width, height)
    local size = field:getSize()
    width, height = width or size.w, height or size.h
    local mask = BB.new(x + width + 1, y + height, BB.TYPE_BB8)
    mask:fill(BB.COLOR_WHITE)
    field:paintTo(mask, x, y)
    mask:invertRect(x, y, width, height)
    bb:colorblitFrom(mask, x, y, x, y, width, height, BB.COLOR_BLACK)
    mask:free()
end

local function paintCentered(bb, widget, cx, cy)
    local size = widget:getSize()
    paintWidget(bb, widget, cx - size.w / 2, cy - size.h / 2)
end

function Shelf:edge() return self.colors.edge_rgb or self.colors.edge end

function Shelf:paintBookTile(bb, item, cell)
    local g = self.grid
    local layer = g.proxy._library_background
    local ledge = layer and layer.ledge
    local cover = self:cover(item, g.cw, g.ch)
    item._fern_ribbon_rise = nil
    local binding = g.binding and cover.dx > 0 and cover.dy > 0
    local x = cell.x + floor((g.iw - cover.w) / 2) - floor(cover.dx / 2)
    local y = ledge and cell.y + g.ih - cover.h or cell.y + cover.dy + floor((g.ih - cover.h - cover.dy) / 2)
    paintBook(bb, cover, x, y, binding)
    if binding then
        item._fern_ribbon_rise = cover.dy
        if ledge and Hardcover.contact then
            Hardcover.contact(bb, x, y + cover.h, cover.w, layer.ledge_height, g.proxy._library_shelf_geometry,
                g.proxy._library_shelf_seat)
        end
    end
    self.has_cover = true
    return Geom:new{ x = x, y = y, w = cover.w, h = cover.h }
end

function Shelf:paintMissingTile(bb, item, cell)
    local colors, box, line = self.colors, self:cardBox(cell), px(4)
    fill(bb, box.x, box.y, box.w, box.h, colors.paper, px(10))
    outline(bb, box.x, box.y, box.w, box.h, line, self:edge(), px(10))
    local dash, gap = px(12), px(9)
    for x = box.x + px(14), box.x + box.w - px(24), dash + gap do
        fill(bb, x + dash, box.y, gap, line, colors.paper)
        fill(bb, x + dash, box.y + box.h - line, gap, line, colors.paper)
    end
    for y = box.y + px(14), box.y + box.h - px(24), dash + gap do
        fill(bb, box.x, y + dash, line, gap, colors.paper)
        fill(bb, box.x + box.w - line, y + dash, line, gap, colors.paper)
    end
    local cx, bottom = box.x + box.w / 2, box.y + box.h
    paintCentered(bb, lines(self:props(item).display_title, "serif", px(32), colors.muted, colors.paper,
        box.w - px(36), 3), cx, box.y + box.h * 0.37)
    local author = self:author(item)
    if author then
        paintCentered(bb, lines(author, nil, px(27), colors.muted, colors.paper, box.w - px(36), 1), cx, bottom - px(110))
    end
    fill(bb, box.x + px(18), bottom - px(72), box.w - px(36), px(3), colors.rule_rgb or colors.rule)
    paintCentered(bb, label(_("Deleted"), "bold", px(27), colors.ink), cx, bottom - px(38))
    return box
end

-- A collection or a folder: up to three small covers, its name, marks and count.
function Shelf:paintGroupTile(bb, item, cell)
    local colors, box = self.colors, self:cardBox(cell)
    fill(bb, box.x, box.y, box.w, box.h, colors.paper, px(10))
    outline(bb, box.x, box.y, box.w, box.h, px(4), self:edge(), px(10))
    local cx, covers = box.x + box.w / 2, {}
    local w, h, gap = floor(box.w * 0.275), floor(box.h * 0.282), px(7)
    for __, book in ipairs(self:firstBooks(item)) do
        local cover = #covers < 3 and self:cover(book, w, h)
        if cover then covers[#covers + 1] = cover end
    end
    if #covers > 0 then
        local x = cx - (#covers * w + (#covers - 1) * gap) / 2
        for __, cover in ipairs(covers) do
            local left = floor(x + (w - cover.w - cover.dx) / 2)
            paintBook(bb, cover, left, floor(box.y + px(33) + h - cover.h), cover.dx > 0 and cover.dy > 0 and self.grid.binding)
            x = x + w + gap
        end
        self.has_cover = true
    else
        paintCentered(bb, glyph(item.icon or "layers", px(92)), cx, box.y + px(94))
    end
    paintCentered(bb, lines(item.text, "serif", px(32), colors.ink, colors.paper, box.w - px(24), 3), cx,
        box.y + floor(box.h * 0.613))
    local count = label(item.detail, nil, px(27), colors.muted)
    local marks = item.marks or {}
    local x = cx - (#marks * px(36) + count:getSize().w) / 2
    for __, mark in ipairs(marks) do
        paintWidget(bb, glyph(mark, px(27)), x, box.y + box.h - px(38) - px(27) / 2)
        x = x + px(36)
    end
    paintWidget(bb, count, x, box.y + box.h - px(38) - count:getSize().h / 2)
    return box
end

function Shelf:firstBooks(item)
    if not item.books then item.books = item.firstBooks and item.firstBooks() or {} end
    return item.books
end

function Shelf:onKobo(item) return item.is_file and not item.remote and not item.missing end

-- A deleted book can be selected too: there is one thing to do with it, take it out.
function Shelf:selectable(item) return item.is_file and not item.remote end

-- Those of the selected books that are on the Kobo.
local function filesHere(files)
    local here = {}
    for file in pairs(files) do here[file] = isFile(file) or nil end
    return here
end

function Shelf:paintTile(bb, item, cell)
    if item.kind then
        item._fern_bounds = self:paintGroupTile(bb, item, cell)
        return
    end
    local box = item.missing and self:paintMissingTile(bb, item, cell) or self:paintBookTile(bb, item, cell)
    item._fern_bounds = box
    local tile = tilePainter()
    local rise = item._fern_ribbon_rise
    if self.selected then
        if item.inside or not self:selectable(item) then
            local up = rise or 0
            bb:lightenRect(box.x, box.y - up, box.w + (rise and self.grid.dx or 0), box.h + up, 0.55)
        end
        if item.inside then
            local text = label(_("Already in"), nil, px(32), self.colors.ink)
            local w, h = text:getSize().w + px(32), px(58)
            local x, y = box.x + floor((box.w - w) / 2), box.y + floor((box.h - h) / 2)
            fill(bb, x, y, w, h, self.colors.paper, px(12))
            outline(bb, x, y, w, h, px(3), self.colors.ink, px(12))
            paintCentered(bb, text, x + w / 2, y + h / 2)
        elseif self.selected[item.key] and tile and tile.paintSelection then
            tile.paintSelection({ _underline_container = {}, dimen = box }, bb)
        end
        return
    end
    if item.remote then
        if item.storyteller_book and tile and tile.paintBadge then
            tile.paintBadge({ entry = item, _storyteller_frame = { dimen = box }, _fern_ribbon_rise = rise },
                self.controller, bb)
        end
    elseif not item.missing then
        local progress = package.loaded.fern_home_progress
        if progress and progress.active() then
            progress.paint(bb, box, progress.tileProgress(item, item.file, function(tile_item)
                return function() self:refreshItem(tile_item) end
            end), rise and { hardcover_rise = rise })
        end
    end
    if self.view.star_mark and not item.missing and self:inCollections(item) then
        local size = px(58)
        local x, y = box.x + box.w - px(16) - size, box.y + box.h - px(18) - size
        fill(bb, x, y, size, size, self.colors.paper, floor(size / 2))
        outline(bb, x, y, size, size, px(3), self:edge(), floor(size / 2))
        paintCentered(bb, glyph("star-fill", px(34), "ink"), x + size / 2, y + size / 2)
    end
end

function Shelf:inCollections(item)
    if G_reader_settings:isFalse("collection_show_mark") then return false end
    if item.remote then
        local record = removedRecord(item.file)
        return record ~= nil and next(record.collections) ~= nil
    end
    return ReadCollection:isFileInCollections(item.file)
end

function Shelf:paintParts(bb, area)
    for __, part in ipairs(self.parts) do
        if not area or (part.x >= area.x and part.y >= area.y and part.y < area.y + area.h) then
            if part.widget then part.widget:paintTo(bb, part.x, part.y)
            elseif part.line then outline(bb, part.x, part.y, part.w, part.h, part.line, part.color, part.radius)
            else fill(bb, part.x, part.y, part.w, part.h, part.color, part.radius) end
        end
    end
end

function Shelf:paintTo(bb, x, y)
    if self.closed then return end
    if Screen:getWidth() ~= self.dimen.w or Screen:getHeight() ~= self.dimen.h then self:rotated() end
    self.paints = self.paints + 1
    self.has_cover = false
    self:takeDownloads()
    local g = self.grid
    bb:paintRect(0, 0, g.w, g.h, BB.COLOR_WHITE)
    local proxy, shelves = g.proxy, package.loaded.kobo_library_shelves
    if shelves then
        proxy._library_grid_top = g.top
        shelves.paint(proxy, bb, 0, 0)
    end
    local finder = self.view.finder
    if finder then
        -- The landscape controls overlap the ends of the ledges. Keep
        -- their backing with the field, before painting the ink over it.
        if g.side then
            local x = g.last - g.cw
            local w, h = g.w - x, max(1, g.h - g.bar - self:keyboardHeight())
            local bg = finder.side_background
            if not bg or bg:getWidth() ~= w or bg:getHeight() ~= h then
                if bg then bg:free() end
                bg = BB.new(w, h, bb:getType())
                finder.side_background = bg
            end
            bg:blitFrom(bb, 0, 0, x, g.bar, w, h)
        elseif finder.side_background then
            finder.side_background:free()
            finder.side_background = nil
        end
        self:paintField(bb)
    else self:paintBar(bb) end
    local first, last = self:pageItems()
    self.controller.badges = {}
    for index = first, last do
        local item, cell = self.view.items[index], self:cell(index - first + 1)
        local ok, problem = pcall(self.paintTile, self, bb, item, cell)
        if not ok then
            -- The place in the code only: the rest can name a book.
            logger.warn("Fern shelf list: a tile was left out:", tostring(problem):match("[^/]+%.lua:%d+"))
        end
    end
    self:paintParts(bb)
    if util.tableSize(self.cache) > 3 * self:perPage() then self:dropCovers(self.paints) end
    self.dithered = self.has_cover or nil
end

-- ── Refreshes ───────────────────────────────────────────────────────────
function Shelf:refreshAll()
    if not self.shown then return end
    UIManager:setDirty(self, function()
        return self.has_cover and "full" or "ui", self.dimen, self.has_cover
    end)
    self:queueCovers()
end

-- The shelves and the footer, with the title when it changes as well.
function Shelf:refreshPage(title)
    if not self.shown then return end
    local g = self.grid
    local top = title and g.bar or max(g.bar, g.top + g.ih - g.ch - g.dy)
    local area = Geom:new{ x = 0, y = top, w = g.w, h = g.h - top }
    UIManager:setDirty(self, function() return self.has_cover and "full" or "ui", area, self.has_cover end)
    self:queueCovers()
end

function Shelf:refreshItem(item)
    local slot = self.shown and self:slotOf(item)
    if not slot then return end
    local cell, g = self:cell(slot), self.grid
    cell.y, cell.h = cell.y - g.dy - px(8), cell.h + g.dy + px(8)
    UIManager:setDirty(self, function() return "ui", cell, self.has_cover end)
end

function Shelf:refreshFoot()
    if self.shown then UIManager:setDirty(self, "ui", self.foot) end
end

-- Books the Cover browser has not read yet: it reads them in the background, as
-- for Home's own page, and each tile repaints when its cover is in.
function Shelf:queueCovers()
    if self.reading_covers then UIManager:unschedule(self.reading_covers); self.reading_covers = nil end
    local ok, manager = pcall(require, "bookinfomanager")
    if not ok or type(manager) ~= "table" or not manager.extractInBackground then return end
    local waiting, wanted = {}, {}
    local first, last = self:pageItems()
    for index = first, last do
        local item = self.view.items[index]
        if item and self:onKobo(item) and DocumentRegistry:hasProvider(item.file) then
            local found, info = pcall(manager.getBookInfo, manager, item.file, false)
            if found and unfinished(info) then
                waiting[item.file] = item
                wanted[#wanted + 1] = { filepath = item.file,
                    cover_specs = { max_cover_w = self.base.iw, max_cover_h = self.base.ih } }
            end
        end
    end
    if #wanted == 0 then return end
    local asked = false
    local function step()
        self.reading_covers = nil
        if self.closed then return end
        for file, item in pairs(waiting) do
            local found, info = pcall(manager.getBookInfo, manager, file, false)
            if found and not unfinished(info) then
                waiting[file], item.props, self.known[file] = nil, nil, nil
                self:forget(file)
                self:refreshItem(item)
            end
        end
        if not next(waiting) then return end
        if not manager:isExtractingInBackground() then
            if asked then return end
            asked = true
            local started, result = pcall(manager.extractInBackground, manager, wanted)
            if not started or result == false then return end
        end
        self.reading_covers = step
        UIManager:scheduleIn(1, step)
    end
    self.reading_covers = step
    UIManager:nextTick(step)
end

-- ── Input ───────────────────────────────────────────────────────────────
function Shelf:handleEvent(event)
    local handler = event.handler
    if handler == "onGesture" then
        if self.closed then return false end
        local finder = self.view.finder
        local top = finder and finder.row or self.bar
        if top and top:handleEvent(event) then return true end
    elseif self.bar and handler ~= "onCloseWidget" and handler ~= "onShow" and handler ~= "onKeyPress"
            and handler ~= "onKeyRepeat" and handler ~= "onKeyRelease" and handler ~= "onSetDimensions" then
        self.bar:handleEvent(event)
    end
    return InputContainer.handleEvent(self, event)
end

function Shelf:targetAt(pos)
    for __, target in ipairs(self.targets) do
        if pos.x >= target.x and pos.x < target.x + target.w and pos.y >= target.y and pos.y < target.y + target.h then
            return target
        end
    end
end

function Shelf:itemAt(pos)
    local first, last = self:pageItems()
    for index = first, last do
        if self:cell(index - first + 1):contains(pos) then return self.view.items[index] end
    end
end

function Shelf:onTap(_arg, ges)
    local target = self:targetAt(ges.pos)
    if target then
        if target.run then target.run() end
        return true
    end
    local item = self:itemAt(ges.pos)
    if item then self:tapItem(item) end
    return true
end

function Shelf:onHold(_arg, ges)
    local target = self:targetAt(ges.pos)
    if target then
        if target.hold then target.hold() end
        return true
    end
    local item = self:itemAt(ges.pos)
    if item then self:holdItem(item) end
    return true
end

function Shelf:onSwipe(_arg, ges)
    local direction = ges.direction
    if direction == "west" or direction == "north" then return self:turn(1) end
    if direction == "east" or direction == "south" then return self:turn(-1) end
    return true
end

function Shelf:onNextPage() return self:turn(1) end
function Shelf:onPrevPage() return self:turn(-1) end
function Shelf:onClose() self:back(); return true end

function Shelf:back()
    if self.selected then return self:endSelection() end
    if self.view.back then return self.view:back(self) end
    self:pop()
end

function Shelf:tapItem(item)
    if item.kind then return self.view:enter(self, item) end
    if self.selected then return self:toggle(item) end
    if item.missing or item.remote and not item.storyteller_book then return self:goneSheet(item) end
    local actions = bookActions()
    if item.storyteller_book and actions then
        local chooser = self:sheetChooser()
        actions.tap(chooser, item, self.controller)
        return self:refreshItem(item)
    end
    self:open(item.file)
end

function Shelf:holdItem(item)
    if self.selected then return end
    if item.kind then
        if self.view.holdGroup then self.view:holdGroup(self, item) end
        return
    end
    if item.missing or item.remote and not item.storyteller_book then return self:goneSheet(item) end
    self:bookSheet(item)
end

function Shelf:open(file)
    filemanagerutil.openFile(self.manager, file, function() self:leave() end)
end

-- ── Selecting ───────────────────────────────────────────────────────────
function Shelf:startSelection(files)
    self.selected = files or {}
    self:layout()
    self:refreshPage(true)
end

function Shelf:endSelection()
    self.selected = nil
    if self.view.pick then return self.view:leavePick(self) end
    self:layout()
    self:refreshPage(true)
end

function Shelf:toggle(item)
    if item.inside or not self:selectable(item) then return end
    self.selected[item.key] = not self.selected[item.key] and true or nil
    self:layout()
    self:refreshItem(item)
    self:refreshFoot()
end

function Shelf:selectAll()
    for __, item in ipairs(self.view.items) do
        if self:selectable(item) and not item.inside then self.selected[item.key] = true end
    end
    self:layout()
    self:refreshPage()
end

-- Hands the selected books to Home's own Select books, with every file action it has.
function Shelf:selectInBrowser()
    local files, manager = filesHere(self.selected), self.manager
    self.selected = nil
    self:leave()
    if manager.document then
        local file = manager.document.file
        manager:onClose()
        manager:showFileManager(file, files)
        return
    end
    manager.selected_files = files
    manager.title_bar:setRightIcon("check")
    -- updateItems reuses these entries. Both the check and the next tap use dim.
    local chooser = manager.file_chooser
    for _, item in ipairs(chooser.item_table) do
        if item.is_file then item.dim = files[item.path] end
    end
    chooser:updateItems(1, true)
end

-- ── Opening and closing ─────────────────────────────────────────────────
function Shelf:onShow()
    self.shown = true
    self:refreshAll()
    return true
end

function Shelf:leave()
    if self.closed then return end
    UIManager:close(self)
end

function Shelf:onCloseWidget()
    if self.closed then return end
    self.closed, self.shown = true, false
    if self.reading_covers then UIManager:unschedule(self.reading_covers); self.reading_covers = nil end
    if self.sheet then self.sheet:close() end
    if self.view.finder then self:dropFinder() end
    for __, view in ipairs(self.stack) do
        if view.finder then self:dropFinder(view) end
    end
    self:releaseDownloads()
    self.bar:free()
    self:dropParts()
    self:dropCovers()
    self:dropBackground()
    if self.on_leave then self.on_leave(self) end
    UIManager:setDirty(nil, "ui")
end

-- Where each open page starts, counted in items, and back to it when a page holds more
-- or fewer: turning the Kobo keeps the first book of the page on the screen.
function Shelf:firsts()
    local found = { [self.view] = (self.view.page - 1) * self:perPage() + 1 }
    for __, view in ipairs(self.stack) do found[view] = (view.page - 1) * self.base.cols * self.base.rows + 1 end
    return found
end

function Shelf:rotated(firsts)
    local finder = self.view.finder
    firsts = firsts or self:firsts()
    self:makeBar()
    if finder then self:makeField(finder) end
    -- Replacing the field cancels its pending timer. Apply the captured
    -- text before restoring pages, using the new page size.
    if finder and self:setQuery(finder, finder.row.input:getText(), true) then
        firsts[self.view] = 1
    else
        self:layout()
    end
    for view, first in pairs(firsts) do
        view.page = math.ceil(first / (view == self.view and self:perPage() or self.base.cols * self.base.rows))
    end
    self:layout()
end

function Shelf:onSetDimensions()
    if self.closed or Screen:getWidth() == self.dimen.w and Screen:getHeight() == self.dimen.h then return end
    if self.sheet then self.sheet:close() end
    self:rotated()
    self:refreshAll()
end
Shelf.onScreenResize = Shelf.onSetDimensions

-- The device turned: the page below turns first, then this window over it.
function Shelf:onSetRotationMode(mode)
    if self.closed or mode == nil or mode == Screen:getRotationMode() then return end
    if self.sheet then self.sheet:close() end
    local page, firsts = self.manager.view or self.manager, self:firsts()
    page:onSetRotationMode(mode)
    self:reconnect()
    self:rotated(firsts)
    self:refreshAll()
    return true
end

-- ── Sheets ──────────────────────────────────────────────────────────────
-- Home's sheet with this folder's glyphs. win.sheet is the one that is open; what
-- it changed reaches the shelves when it closes, never under it.
local sheet_class
-- These sheets stand on their outline alone, without the shadow of Home's.
local function sheetPaint(self, bb, x, y)
    local popup = upvalue(self.base.paintTo, "Popup", 0)
    if popup and popup.paintTo then return popup.paintTo(self, bb, x, y) end
    return self.base.paintTo(self, bb, x, y)
end

local function sheetClass()
    local base = sheets().Sheet
    if not sheet_class or sheet_class.base ~= base then
        sheet_class = base:extend{ base = base }
        function sheet_class:icon(name, size, tone)
            if name == "flag" or name == "filter" or name == "star" or name == "star-fill" then
                return glyph(name, self:u(size), tone)
            end
            return base.icon(self, name, size, tone)
        end
        sheet_class.paintTo = sheetPaint
    end
    return sheet_class
end

local function openSheet(win, spec)
    if win.sheet then win.sheet:close() end
    local closed, sheet = spec.closed, nil
    spec.context = { ui = win.manager }
    spec.closed = function()
        if win.sheet == sheet then win.sheet = nil end
        if closed then closed() end
        if win.stale then
            win.stale = nil
            win:changed()
        end
    end
    sheet = sheetClass():new(spec)
    win.sheet = sheet
    UIManager:show(sheet)
    return sheet
end
M.openSheet = openSheet

-- A book or a collection changed: the shelves show it now, or when the sheet closes.
local function touched(win)
    if win.sheet then win.stale = true else win:changed() end
end
M.touched = touched

local Center = require("ui/widget/container/centercontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")

-- A row's check box: filled in the theme's accent when it is checked.
local CheckBox = require("ui/widget/widget"):extend{}
function CheckBox:getSize() return Geom:new{ x = 0, y = 0, w = self.size, h = self.size } end
function CheckBox:paintTo(bb, x, y)
    local rgb = toneColor(self.off and "off" or nil)
    local color = BB.isColor8(self.paper) and BB.Color8(rgb[1]) or BB.ColorRGB32(rgb[1], rgb[2], rgb[3], 0xFF)
    if not self.checked then return outline(bb, x, y, self.size, self.size, px(4), color, px(8)) end
    fill(bb, x, y, self.size, self.size, color, px(8))
    local room = px(6)
    paintWidget(bb, Theme.tintedIcon(patch_dir .. "../icons/lucide-fine/check.svg", self.size - 2 * room,
        { 255, 255, 255 }), x + room, y + room)
end

local function halfway(a, b)
    if BB.isColor8(a) or BB.isColor8(b) then
        return BB.Color8(floor((a:getColor8().a + b:getColor8().a) / 2))
    end
    return BB.ColorRGB32(floor((a.r + b.r) / 2), floor((a.g + b.g) / 2), floor((a.b + b.b) / 2), 0xFF)
end

-- A sheet row: label, sub, icon (or indent, its room), value, box (true, false), checked, arrow, bold, tint,
-- enabled, run, hold. Only what is given is drawn.
local function row(p, spec)
    local colors, width = p.colors, p.body_width
    local enabled = spec.enabled ~= false and (spec.run or spec.hold) and true or false
    local paper = spec.tint and halfway(colors.sage, colors.paper) or colors.paper
    local line, used = HorizontalGroup:new{ align = "center" }, p:u(4)
    if spec.icon then
        line[1] = p:icon(spec.icon, 18, enabled and "green" or "off")
        line[2] = HorizontalSpan:new{ width = p:u(10) }
        used = used + p:u(28)
    elseif spec.indent then
        line[1], used = HorizontalSpan:new{ width = p:u(28) }, used + p:u(28)
    end
    local tail = {}
    if spec.value then
        tail[#tail + 1] = p:text(spec.value, 15, floor(width * 0.45), spec.bold, enabled and colors.muted or colors.disabled)
    end
    if spec.box ~= nil then tail[#tail + 1] = CheckBox:new{ size = px(44), checked = spec.box, off = not enabled, paper = paper } end
    if spec.checked then tail[#tail + 1] = p:icon("check", 18, "check")
    elseif spec.checked == false then tail[#tail + 1] = HorizontalSpan:new{ width = p:u(18) } end -- the values stay in line
    if spec.arrow then tail[#tail + 1] = p:icon("arrow-right", 17) end
    for __, widget in ipairs(tail) do used = used + p:u(8) + widget:getSize().w end
    local text_width = width - used
    local text = VerticalGroup:new{ align = "left",
        p:box(spec.label, 15, text_width, spec.bold, not enabled and colors.disabled or nil, 2, paper) }
    if spec.sub then text[2] = p:box(spec.sub, 13, text_width, false, colors.muted, 1, paper) end
    local height = max(p:u(42), text:getSize().h + p:u(6))
    line[#line + 1] = Center:new{ dimen = Geom:new{ x = 0, y = 0, w = text_width, h = height }, text }
    for __, widget in ipairs(tail) do
        line[#line + 1] = HorizontalSpan:new{ width = p:u(8) }
        line[#line + 1] = widget
    end
    local button = p:control({ id = spec.id or spec.label, run = enabled and spec.run or nil, height = height,
        fill = paper }, width, "plain")
    button[1][1][1] = line
    button.disabled, button.row = not enabled, spec
    if enabled and spec.hold then
        button.ges_events.HoldActivate = { GestureRange:new{ ges = "hold", range = button.dimen } }
        button.onHoldActivate = function() spec.hold(); return true end
    end
    p:add(button, enabled and { button } or nil, 0)
    return button
end
M.row = row

-- A button at the foot of a sheet: { text | glyph, run, hold, enabled, filled }.
local function footButton(p, spec)
    local off = spec.enabled == false
    local width = spec.glyph and p:u(40) or widthOf(spec.text, "bold", p:u(15)) + p:u(28)
    local control = p:control({ id = spec.id or spec.text, text = spec.text or " ", height = p:u(36),
        run = not off and spec.run or nil, pressed = spec.filled and not off or nil }, width)
    control.disabled, control.row = off, spec
    if spec.glyph then
        control[1][1][1] = glyph(spec.glyph, p:u(18), off and "off" or "ink")
    else
        control[1][1][1] = p:text(spec.text, 15, width, true, off and p.colors.disabled
            or spec.filled and BB.COLOR_WHITE or p.colors.ink)
    end
    if spec.hold and not off then
        control.ges_events.HoldActivate = { GestureRange:new{ ges = "hold", range = control.dimen } }
        control.onHoldActivate = function() spec.hold(); return true end
    end
    return control
end

-- The buttons at the left, in the middle and at the right of a sheet's last line.
local function foot(p, left, middle, right)
    local line, targets, widths, groups = HorizontalGroup:new{ align = "center" }, {}, {}, {}
    for index, specs in ipairs({ left, middle, right }) do
        local group = HorizontalGroup:new{ align = "center" }
        for i, spec in ipairs(specs) do
            if i > 1 then group[#group + 1] = HorizontalSpan:new{ width = p:u(8) } end
            local control = footButton(p, spec)
            group[#group + 1] = control
            if not control.disabled then targets[#targets + 1] = control end
        end
        groups[index], widths[index] = group, #specs > 0 and group:getSize().w or 0
    end
    local width = p.body_width
    local before = max(0, floor((width - widths[2]) / 2) - widths[1])
    line[1], line[2] = groups[1], HorizontalSpan:new{ width = before }
    line[3] = groups[2]
    line[4] = HorizontalSpan:new{ width = max(0, width - widths[1] - before - widths[2] - widths[3]) }
    line[5] = groups[3]
    p:add(line, targets, 8)
end

-- "← 1 / 2 →" under the rows of a sheet with more than one page of them.
local function pager(p, page, pages, turn)
    if pages < 2 then return end
    local line, targets = HorizontalGroup:new{ align = "center" }, {}
    for i, delta in ipairs({ -1, 1 }) do
        local on = page + delta >= 1 and page + delta <= pages
        local control = p:control({ id = i == 1 and "prev" or "next", height = p:u(42),
            run = on and function() turn(page + delta) end or nil }, p:u(60), "plain")
        control[1][1][1] = glyph(i == 1 and "back" or "arrow", p:u(17), on and "ink" or "off")
        control.disabled = not on
        if on then targets[#targets + 1] = control end
        line[#line + 1] = control
        if i == 1 then
            line[2] = Center:new{ dimen = Geom:new{ x = 0, y = 0, w = p:u(60), h = p:u(42) },
                p:text(("%d / %d"):format(page, pages), 15, nil, false, p.colors.ink) }
        end
    end
    p:add(Center:new{ dimen = Geom:new{ x = 0, y = 0, w = p.body_width, h = p:u(42) }, line }, targets, 0)
end

-- How many rows fit between the heading and the foot of a sheet.
local function rowRoom(p, reserved, most)
    local room = p.band.h - p:u(8) - p:u(p.header_detail and 86 or 64) - p:u(reserved)
    return max(3, min(most, floor(room / (p:u(42) + p:hairline()))))
end

local function pageOf(count, per, page)
    local pages = max(1, math.ceil(count / per))
    return max(1, min(page, pages)), pages
end

-- ── Typing a name ───────────────────────────────────────────────────────
-- A small window over the keyboard: title, field, Cancel and Save. spec: title, text,
-- hint, check(text) (what is wrong with it, or nil), save(text).
function M.nameWindow(spec)
    local InputText = require("ui/widget/inputtext")
    local W = windows()
    local width = min(1072, min(Screen:getWidth(), Screen:getHeight()) - 64)
    local input, problem, win, screen
    local entered = spec.text or ""
    local function submit()
        local text = util.trim(input:getText())
        problem = spec.check and spec.check(text) or nil
        if problem then return win:refresh() end
        win:close("save")
        spec.save(text)
    end
    local function makeInput()
        local m = W.metrics()
        input = InputText:new{ text = entered, hint = spec.hint, face = face(nil, px(38)), parent = win or {},
            width = width - 2 * (m.edge + m.inset) - px(48), height = px(56), padding = 0, margin = 0, bordersize = 0,
            scroll = true, focused = true, enter_callback = submit }
        screen = Screen:getWidth()
    end
    makeInput() -- the window measures it while it is made
    win = W.frame{ width = width, onClose = function() W.closeInput(input) end,
        buildBody = function(self, x, y, inner, m)
            local top = y + px(30)
            local title = self:box(spec.title, 50, inner, { serif = true })
            self:place(title, x, top)
            top = top + title:getSize().h + px(18)
            local height = px(92)
            self:rect(x, top, inner, height, "ink", m.corner, m.line)
            -- The window lets go of its widgets at each layout; the field stays.
            self:place({ getSize = function() return input:getSize() end,
                paintTo = function(_, bb, left, down) paintInk(bb, input, left, down) end },
                x + px(24), top + floor((height - input.height) / 2))
            top = top + height
            if problem then
                local box = self:box(problem, 33, inner, { bold = true })
                self:place(box, x, top + px(14))
                top = top + px(14) + box:getSize().h
            end
            top = top + px(24)
            local each = floor((inner - m.gap) / 2)
            for i, button in ipairs({ { "cancel", _("Cancel"), function() win:onBack() end }, { "primary", _("Save"), submit } }) do
                local left = x + (i - 1) * (each + m.gap)
                self:rect(left, top, each, px(84), "edge", m.corner, m.line)
                local box = self:box(button[2], m.button, each - 36, { align = "center", bold = true })
                self:place(box, left + 18, top + (px(84) - box:getSize().h) / 2)
                self:target(button[1], left, top, each, px(84), button[3])
            end
            return top + px(84) + px(30) - y
        end }
    local function keyboardHeight()
        local size = input:isKeyboardVisible() and input:getKeyboardDimen()
        return size and size.h or 0
    end
    -- Above the keyboard, which can be open or closed.
    local layout = win.layout
    function win:layout()
        layout(self)
        self.dimen.y = max(16, floor((self.screen_h - keyboardHeight() - self.dimen.h) / 2))
    end
    function win:handleEvent(event)
        local gesture = event.handler == "onGesture" and event.args[1]
        if gesture then
            if input:handleEvent(event) then return true end
            if gesture.pos.y >= Screen:getHeight() - keyboardHeight() then return true end
        end
        return getmetatable(self).handleEvent(self, event)
    end
    local function reopen()
        if not win.closed then input:onShowKeyboard(); win:refresh() end
    end
    function win:onSuspend()
        UIManager:unschedule(reopen)
        input:onCloseKeyboard()
    end
    function win:onSetDimensions()
        if screen == Screen:getWidth() then return end
        entered = input:getText()
        W.closeInput(input)
        makeInput()
        self:refresh()
        UIManager:nextTick(reopen)
    end
    win.is_always_active, win.input = true, function() return input end
    input.parent = win
    input:initTextBox(input:getText())
    win:layout()
    UIManager:show(win)
    input:onShowKeyboard()
    win:refresh()
    return win
end

local function exists(name) return ReadCollection.coll[name] ~= nil end

-- Asks for the name of a new or renamed collection.
local function nameCollection(title, text, save, taken)
    return M.nameWindow{ title = title, text = text, save = save, check = function(name)
        if name == "" then return _("Type a name.") end
        if name ~= text or not exists(name) then
            if exists(name) or name == _("Favorites") or taken and taken[name] then
                return T(_("“%1” already exists."), name)
            end
        end
    end }
end

-- ── What a collection holds ─────────────────────────────────────────────
-- Writes the collections that changed. names: a list, or true for every one.
local function save(manager, names)
    local module = manager.collections
    local updated = module.updated_collections
    if names == true then updated[1] = true end
    for __, name in ipairs(type(names) == "table" and names or {}) do updated[name] = true end
    ReadCollection:write(updated)
    for name in pairs(updated) do updated[name] = nil end
    if module.show_mark then module.files_updated = true end
end
M.save = save

-- KOReader drops a book whose file is gone when it reads the collections. Fern puts
-- the entry back, so the book stays as Deleted until the reader takes it out.
local function restoreMissing()
    local file = DataStorage:getSettingsDir() .. "/collection.lua"
    local function read(path)
        local ok, saved = pcall(dofile, path)
        return ok and saved or nil
    end
    local function add(saved)
        for name, books in pairs(type(saved) == "table" and saved or {}) do
            local coll = ReadCollection.coll[name]
            for __, book in ipairs(coll and type(books) == "table" and books or {}) do
                local gone = type(book) == "table" and type(book.file) == "string" and book.file
                if gone and not coll[gone] and not isFile(gone) then
                    coll[gone] = { file = gone, text = gone:gsub(".*/", ""), order = tonumber(book.order) or 0,
                        attr = { size = 0, access = 0, modification = 0 }, missing = true }
                end
            end
        end
    end
    -- KOReader reads the copy it made before when the file is missing or cut short. That
    -- copy also has what KOReader dropped when it wrote the file while it read it (a
    -- connected folder had new books).
    local saved = read(file)
    add(saved)
    if not saved or lfs.attributes(file, "modification") > ReadCollection.last_read_time then add(read(file .. ".old")) end
end
M.restoreMissing = restoreMissing

-- The books of a collection that are on the Kobo, gone, or on the server only.
local function collectionBooks(win, name)
    local items, seen = {}, {}
    for file, entry in pairs(ReadCollection.coll[name] or {}) do
        if entry.missing and isFile(file) then entry.missing, entry.attr = nil, lfs.attributes(file) end
        if entry.missing and removedRecord(file) then
            ReadCollection.coll[name][file] = nil -- its note has it
        else
            local item = win:bookItem(file)
            item.order, item.attr, seen[file] = tonumber(entry.order) or 0, entry.attr, true
            items[#items + 1] = item
        end
    end
    for uuid, record in pairs(removedBooks()) do
        local order = record.collections[name]
        if order ~= nil and not seen[record.real] then
            local item = win:remoteItem(uuid, record)
            item.order = tonumber(order) or 0
            item.attr = { size = 0, access = tonumber(record.opened) or 0, modification = 0 }
            items[#items + 1] = item
        end
    end
    return items
end

local function collectionCount(name)
    local count, coll = 0, ReadCollection.coll[name] or {}
    for file, entry in pairs(coll) do
        if not (entry.missing and removedRecord(file)) then count = count + 1 end
    end
    for __, record in pairs(removedBooks()) do
        if record.collections[name] ~= nil and not coll[record.real] then count = count + 1 end
    end
    return count
end

local function collectionNames()
    local names = {}
    for name in pairs(ReadCollection.coll) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        local first, second = ReadCollection.coll_settings[a].order or 0, ReadCollection.coll_settings[b].order or 0
        if first ~= second then return first < second end
        return a < b
    end)
    return names
end

-- The marks of a collection, on its tile and beside its title: it opens first, it has
-- connected folders, only some books join it.
local function collectionMarks(settings)
    local marks = {}
    if settings.default then marks[1] = "flag" end
    if settings.folders then marks[#marks + 1] = "folder" end
    local joins = util.tableGetValue(settings, "filter", "add")
    if joins and (joins.filetype or joins.status) then marks[#marks + 1] = "filter" end
    return marks
end

-- The sorts of a collection: KOReader's own, under the names the sheet gives them.
local book_sorts = { { "authors", _("Authors") }, { "title", _("Title") }, { "keywords", _("Keywords") },
    { "series", _("Series") }, { "strcoll", _("Name") }, { "natural", _("Name (natural sorting)") },
    { "size", _("Size") }, { "access", _("Last read date") } }
local prop_sorts = { authors = true, title = true, keywords = true, series = true }

local function sortBooks(win, items, settings)
    local id = settings.collate
    local before
    if id then
        local collate = BookList.collates[id] or BookList.collates.strcoll
        if prop_sorts[id] then
            for __, item in ipairs(items) do
                local props = {}
                for key, value in pairs(win:props(item)) do props[key] = value end
                props[id == "title" and "display_title" or id] = props[id == "title" and "display_title" or id] or "\u{FFFF}"
                props.series_index = tonumber(props.series_index)
                item.doc_props = props
            end
        end
        local compare = collate.init_sort_func()
        before = settings.collate_reverse and function(a, b) return compare(b, a) end or compare
    else
        before = function(a, b)
            if a.order ~= b.order then return a.order < b.order end
            return a.key < b.key
        end
    end
    local ok = pcall(table.sort, items, before)
    if not ok then table.sort(items, function(a, b) return a.key < b.key end) end
end

-- ── Filters of a collection ─────────────────────────────────────────────
local statuses = { { "new", _("New") }, { "reading", _("Reading") }, { "abandoned", _("On hold") },
    { "complete", _("Finished") }, { "deleted", _("Deleted") } }
M.statuses = statuses
local filter_props = { { "authors", _("Author") }, { "series", _("Series") }, { "language", _("Language") },
    { "keywords", _("Keywords") } }
local no_value = Collection.empty_prop

local function shownValue(value) return (value:gsub("%z", "")) end

-- The values a book has for a filter: each author and keyword on its own.
local function propValues(win, item, prop)
    local value = win:props(item)[prop]
    if value == nil or value == "" then return { no_value } end
    if prop == "authors" or prop == "keywords" then return util.splitToArray(value, "\n") end
    return { prop == "language" and value:lower() or value }
end

local function hasValue(win, item, prop, value)
    for __, own in ipairs(propValues(win, item, prop)) do
        if own == value then return true end
    end
    return false
end

-- skip: "status" or a property whose own filter doesn't count.
local function matches(win, item, filter, skip)
    if skip ~= "status" and filter.status and not filter.status[win:status(item)] then return false end
    for prop, value in pairs(filter.props or {}) do
        if prop ~= skip and not hasValue(win, item, prop, value) then return false end
    end
    return true
end

-- What the title says about the filters that are on: the only one by its name while
-- that is short, else how many.
function M.filterNote(on)
    if #on == 0 then return end
    if #on == 1 and widthOf(on[1], nil, px(36)) <= px(330) then return on[1] end
    return T(N_("1 filter", "%1 filters", #on), #on)
end

local function filterNote(filter)
    local on = {}
    for __, status in ipairs(statuses) do
        if filter.status and filter.status[status[1]] then on[#on + 1] = status[2] end
    end
    for __, prop in ipairs(filter_props) do
        if filter.props and filter.props[prop[1]] then on[#on + 1] = shownValue(filter.props[prop[1]]) end
    end
    return M.filterNote(on)
end

-- A filter with nothing left to filter goes off: Deleted once no file is gone, and
-- every one of a list without books. Returns true when it changed.
local function dropIdle(view)
    local filter, status = view.filter, view.filter.status
    if #view.everything == 0 then
        view.filter = {}
        return next(filter) ~= nil
    end
    if not (status and status.deleted) then return false end
    for __, item in ipairs(view.everything) do if item.missing then return false end end
    status.deleted = nil
    if util.tableSize(status) % 4 == 0 then filter.status = nil end -- none, or every other one
    return true
end

-- ── Undo ────────────────────────────────────────────────────────────────
-- The Undo sits above the footer of the shelves.
local function offerUndo(win, text, undo)
    local bar = undoBar()
    if not bar then return end
    local manager = win.manager
    bar.show{ text = text, above = win.grid and Screen:getHeight() - win.bar_height - px(24) or nil, undo = function()
        undo()
        if not win.closed then return win:changed() end
        if manager.file_chooser then manager.file_chooser:refreshPath() end
    end }
end
M.offerUndo = offerUndo

-- Takes books out of a collection. Returns what puts each one back as it was.
local function takeOut(win, name, files, local_only)
    local taken, notes = {}, {}
    for file in pairs(files) do
        local coll = ReadCollection.coll[name]
        local real = coll[file] and file or ffiUtil.realpath(file) or file
        if coll[real] then
            taken[real] = coll[real]
            coll[real] = nil
        end
        local record = not local_only and not isFile(file) and removedRecord(file)
        if record and record.collections[name] ~= nil then
            notes[record] = record.collections[name]
            record.collections[name] = nil
        end
    end
    if next(notes) then saveRemovedBooks() end
    save(win.manager, { name })
    return function()
        local coll = ReadCollection.coll[name]
        if not coll then return end
        for file, entry in pairs(taken) do coll[file] = coll[file] or entry end
        for record, order in pairs(notes) do record.collections[name] = record.collections[name] or order end
        if next(notes) then saveRemovedBooks() end
        save(win.manager, { name })
        return true
    end
end

local function removeFromCollection(win, name, files)
    local count = util.tableSize(files)
    local undo = takeOut(win, name, files)
    touched(win)
    offerUndo(win, count == 1 and _("Removed from collection") or T(_("%1 books removed"), count), undo)
end

-- ── Choosing collections ────────────────────────────────────────────────
-- spec: title, selected (names checked at first), exclude (a name left out), some (at
-- least one is needed), filter (no new collection, Apply instead of Save),
-- detail, move, choose(names, wanted). A new collection is made only with Save.
function M.chooseCollections(win, spec)
    local selected, made, new_names, page = {}, {}, {}, nil
    for name in pairs(spec.selected or {}) do selected[name] = exists(name) or nil end
    local function names()
        local list = {}
        for __, name in ipairs(collectionNames()) do
            if name ~= spec.exclude then list[#list + 1] = name end
        end
        for __, name in ipairs(new_names) do list[#list + 1] = name end
        return list
    end
    return openSheet(win, { title = spec.title, header_icon = "layers", header_detail = spec.detail, build = function(p)
        local list = names()
        local per = rowRoom(p, 100, 9) - (spec.filter and 0 or 1)
        if not page then
            page = 1
            for index, name in ipairs(list) do
                if selected[name] then page = math.ceil(index / per); break end
            end
        end
        local pages
        page, pages = pageOf(#list, per, page)
        if not spec.filter then
            row(p, { label = _("New collection"), icon = "plus", run = function()
                nameCollection(_("New collection"), "", function(name)
                    made[name], selected[name], new_names[#new_names + 1], page = true, true, name, math.huge
                    p:refresh()
                end, made)
            end })
        end
        for index = (page - 1) * per + 1, min(#list, page * per) do
            local name = list[index]
            row(p, { id = name, label = collectionTitle(name),
                icon = name == ReadCollection.default_collection_name and "star" or "layers",
                box = selected[name] == true, run = function()
                    selected[name] = not selected[name] and true or nil
                    p:refresh()
                end })
        end
        pager(p, page, pages, function(to) page = to; p:refresh() end)
        local function all(on)
            return function()
                for __, name in ipairs(list) do selected[name] = on end
                p:refresh()
            end
        end
        foot(p, { { text = _("Select all"), run = all(true) }, { text = _("Deselect all"), run = all(nil) } }, {},
            { { text = spec.filter and _("Apply") or _("Save"), filled = true,
                enabled = not spec.some or next(selected) ~= nil, run = function()
                if spec.move then
                    if not exists(spec.exclude) then return p:close() end
                    for name in pairs(selected) do
                        if not (exists(name) or made[name]) then return p:close() end
                    end
                end
                -- One that is no longer checked would stay empty: it is not made.
                local wanted = {}
                for __, name in ipairs(new_names) do
                    if selected[name] then wanted[#wanted + 1] = name end
                end
                for __, name in ipairs(wanted) do
                    if not exists(name) then ReadCollection:addCollection(name) end
                end
                if #wanted > 0 and not spec.move then save(win.manager, wanted) end
                p:close()
                spec.choose(selected, wanted)
            end } })
    end })
end

-- Adds the selected books to the collections the reader checks.
function M.addSelected(win, spec)
    return M.chooseCollections(win, { title = spec.title, exclude = spec.exclude, some = true, move = spec.move, choose = function(names, wanted)
        local files = spec.files
        if spec.move then
            local source = ReadCollection.coll[spec.exclude]
            files = {}
            for file in pairs(spec.files) do
                local real = ffiUtil.realpath(file)
                if real and source[real] and isFile(real) then files[real] = true end
            end
        end
        local list, before = {}, {}
        for name in pairs(names) do
            list[#list + 1], before[name] = name, {}
            for file in pairs(files) do before[name][file] = ReadCollection:isFileInCollection(file, name) end
        end
        ReadCollection:addItemsMultiple(files, names)
        if spec.move then
            for file in pairs(files) do
                for _, name in ipairs(list) do
                    if not ReadCollection.coll[name][file] then
                        for destination, was in pairs(before) do
                            if not was[file] then ReadCollection.coll[destination][file] = nil end
                        end
                        files[file] = nil
                        break
                    end
                end
            end
        end
        local count = util.tableSize(files)
        if spec.move and count == 0 then
            if #wanted > 0 then save(win.manager, wanted) end
            return
        end
        -- Keep the source saved until all destination memberships have been saved.
        save(win.manager, list)
        local undo = spec.move and takeOut(win, spec.exclude, files, true)
        if win.selected then win:endSelection() end
        touched(win)
        local one = #list == 1
        local text = T(spec.move and (one and N_("1 book moved to “%2”", "%1 books moved to “%2”", count)
                or N_("1 book moved to %2 collections", "%1 books moved to %2 collections", count))
            or spec.copy and (one and N_("1 book copied to “%2”", "%1 books copied to “%2”", count)
                or N_("1 book copied to %2 collections", "%1 books copied to %2 collections", count))
            or one and N_("1 book added to “%2”", "%1 books added to “%2”", count)
                or N_("1 book added to %2 collections", "%1 books added to %2 collections", count),
            count, one and collectionTitle(list[1]) or #list)
        if not undo then return M.notify(text) end
        offerUndo(win, text, function()
            if not undo() then return end
            for name, was in pairs(before) do
                for file in pairs(files) do
                    if not was[file] and exists(name) then ReadCollection.coll[name][file] = nil end
                end
            end
            save(win.manager, list)
        end)
    end })
end

-- ── Manual sorting ──────────────────────────────────────────────────────
-- A tap lifts a row, the arrows move it, Done keeps the new order.
local function arrange(win, spec)
    local list, lifted, page = spec.items, nil, 1
    openSheet(win, { title = _("Manual sorting"), header_icon = "sort", header_detail = spec.detail, build = function(p)
        local per, pages = rowRoom(p, 100, 10), nil
        if lifted then page = math.ceil(lifted / per) end
        page, pages = pageOf(#list, per, page)
        for index = (page - 1) * per + 1, min(#list, page * per) do
            local up = index == lifted
            row(p, { id = list[index].key, label = list[index].text, bold = up, tint = up, value = up and _("Moving") or nil,
                run = function()
                    lifted = not up and index or nil
                    p:refresh()
                end })
        end
        pager(p, page, pages, function(to)
            lifted, page = nil, to
            p:refresh()
        end)
        local function move(delta, far)
            return function()
                local to = far and (delta < 0 and 1 or #list) or lifted + delta
                table.insert(list, to, table.remove(list, lifted))
                lifted = to
                p:refresh()
            end
        end
        foot(p, { { text = _("Cancel"), run = function() p:close() end } }, {
            { id = "up", glyph = "chevron-up", enabled = lifted ~= nil and lifted > 1, run = move(-1), hold = move(-1, true) },
            { id = "down", glyph = "chevron-down", enabled = lifted ~= nil and lifted < #list, run = move(1), hold = move(1, true) },
        }, { { text = _("Done"), filled = true, run = function()
            p:close()
            spec.done(list)
        end } })
    end })
end

-- ── A book's sheet ──────────────────────────────────────────────────────
-- Home's own book sheet, over this window. It works on a file chooser and its
-- manager: these two stand in for them, and hand everything else on.
function Shelf:sheetChooser()
    local win, real = self, self.manager
    local own = { selected_files = false, _fern_folder = false }
    local manager = setmetatable(own, {
        __index = function(_own, key)
            local value = real[key]
            if type(value) ~= "function" then return value end
            return function(first, ...) return value(first == own and real or first, ...) end
        end,
        __newindex = function(_own, key, value) real[key] = value end,
    })
    function own.onToggleSelectMode() own.selected_files = {} end
    -- Opening a book closes the list first, as the stock lists do.
    for __, name in ipairs({ "openFile", "switchDocument" }) do
        own[name] = real[name] and function(_own, ...)
            win:leave()
            return real[name](real, ...)
        end or nil
    end
    function own.showDeleteFileDialog(_own, ...)
        local FileManager = require("apps/filemanager/filemanager")
        return FileManager.showDeleteFileDialog(real.document and FileManager or real, ...)
    end
    own.file_dialog_added_buttons = real.collections and real.collections.file_dialog_added_buttons
        or real.file_dialog_added_buttons
    local chooser = { ui = manager, path = homePath(), item_table = self.view.items, fern_list = win }
    function chooser:refreshPath() touched(win) end
    function chooser:updateItems()
        if not own.selected_files then return win:reload() end
        win:showItem(next(own.selected_files)) -- another book of the series can be on another page
        win:startSelection(own.selected_files)
    end
    return chooser
end

local reader_hidden = { [_("Open with…")] = true, [_("Rename…")] = true, [_("Cut")] = true, [_("Copy")] = true,
    [_("Paste")] = true }
local reader_off = { [_("Delete local book…")] = true, [_("Reset document settings…")] = true,
    [_("Reset reading progress")] = true }

-- The list's own item of a book that Home's sheet names, or nil. shown: only among the
-- books that stand on the shelves now, not those a filter or a search leaves out.
function Shelf:listed(entry, shown)
    local path = bookActions().localPath(entry)
    local real = path and ffiUtil.realpath(path)
    for __, item in ipairs(shown and self.view.items or self.view.everything or self.view.items) do
        if item == entry then return item end
        if path then
            if item.file == path or item.file == real or real and ffiUtil.realpath(item.file) == real then return item end
        elseif item.remote and item.storyteller_uuid == entry.storyteller_uuid then
            return item
        end
    end
end

-- Runs `open` with the sheet these lists need: Show folder, and for a book of the list its
-- own last row and Select books, unless nothing can be done here with several. In a book,
-- what needs Home's file actions is left out, and the open book keeps what would close
-- or erase it.
function Shelf:withBookSheet(entry, open)
    local win, parts = self, sheets()
    local Base = parts.Sheet
    local Class = Base:extend{}
    local listed = self:listed(entry)
    local item = listed or entry
    local file, remove = item.file or item.path, listed and self.view.remove
    local is_open = self:isOpen({ file = file })
    -- The list's own row has the accent of the rows above it, unlike the close button.
    local own_row = false
    function Class:icon(name, size, tone) return Base.icon(self, name, size, own_row and "green" or tone) end
    function Class.new(class, spec)
        local build = spec.build
        function spec.build(p)
            local page = p.page
            local function showFolder()
                local show = filemanagerutil.genShowFolderButton(file, function()
                    p:close()
                    win:leave()
                end)
                Class.action(p, _("Show folder"), "folder", show.callback, false, { enabled = show.enabled ~= false })
            end
            function p.action(sheet, name, icon, run, arrow, options)
                if name == _("Select books") and not (win.view.actions and win:listed(item, true)) then return end
                if is_open and reader_off[name] then
                    options = setmetatable({ enabled = false }, { __index = options })
                end
                local button
                if not (win.reader and reader_hidden[name]) then
                    button = Class.action(sheet, name, icon, run, arrow, options)
                end
                if page == _("File actions") and name == _("Open with…") then showFolder() end -- second, as drawn
                return button
            end
            build(p)
            p.action = nil
            if page == "book" and remove then
                own_row = true
                p:action(remove.label, "x", function()
                    p:close()
                    remove.run(win, item)
                end, false)
                own_row = false
            end
        end
        return Base.new(class, spec)
    end
    parts.Sheet = Class
    local ok, result = pcall(open, item)
    parts.Sheet = Base
    if not ok then error(result, 0) end
    self.file_dialog = self.controller.book_popup
    return result
end

function Shelf:bookSheet(item)
    local actions = bookActions()
    if not actions then return end
    actions.open(self:sheetChooser(), item, self.controller)
end

-- A book whose file is gone, or a book of the server this sign-in does not list.
function Shelf:goneSheet(item)
    self:hideKeyboard()
    local props = self:props(item)
    local remove = self.view.remove
    openSheet(self, { title = props.display_title, header_detail = self:author(item), build = function(p)
        p:add(p:box(item.remote and _("Sign in to Storyteller to download it again.")
            or _("This file is no longer on the Kobo."), 15, p.body_width), nil, 9)
        if remove then
            row(p, { label = remove.label, icon = "x", run = function()
                p:close()
                remove.run(self, item)
            end })
        end
    end })
end

-- ── Search ──────────────────────────────────────────────────────────────
-- The field is Home's own, over the status bar, with a button that hides and shows
-- the keyboard. The books show as they match; what they say inside is read
-- only when asked for, one book at a time.
local search_module
local function searchModule()
    search_module = search_module or dofile(patch_dir .. "storyteller-home/StorytellerHomeSearch.lua")
    return search_module
end

-- Curly quotes, dashes and the ellipsis count as what the keyboard types, as in
-- Home's Search.
local marks = { ["‘"] = "'", ["’"] = "'", ["‛"] = "'", ["“"] = '"', ["”"] = '"', ["„"] = '"', ["‟"] = '"',
    ["‐"] = "-", ["‑"] = "-", ["‒"] = "-", ["–"] = "-", ["—"] = "-", ["―"] = "-", ["…"] = "..." }
local function plainMarks(text)
    return (util.fixUtf8(text, "?"):gsub("\226\128[\144-\166]", marks)) -- their bytes in UTF-8
end

local function lowered(text) return require("ffi/utf8proc").lowercase(plainMarks(text)) end

-- Name of the file and book information, as KOReader's search reads them.
function Shelf:haystack(item)
    if item.haystack then return item.haystack end
    local props, texts = self:props(item), { item.file:gsub(".*/", "") }
    texts[2] = item.text
    for __, key in ipairs({ "title", "authors", "series", "series_index", "language", "keywords", "description" }) do
        local value = props[key]
        if value then
            if key == "description" then value = util.htmlToPlainTextIfHtml(value) end
            texts[#texts + 1] = tostring(value)
        end
    end
    item.haystack = plainMarks(table.concat(texts, "\n"))
    return item.haystack
end

function Shelf:found(item, finder)
    if finder.text == "*" or finder.text == "" then return true end
    if finder.inside and finder.inside[item.key] then return true end
    if finder.case then return self:haystack(item):find(plainMarks(finder.text), 1, true) ~= nil end
    item.lowered = item.lowered or lowered(self:haystack(item))
    return item.lowered:find(finder.lowered, 1, true) ~= nil
end

-- What a page says, read in a process of its own so the reader can stop it (as
-- KOReader does: crengine must not write its cache from there).
local function readsInside(file, text, case)
    local provider = require("apps/reader/readerui"):extendProvider(file, DocumentRegistry:getProvider(file))
    local document = DocumentRegistry:openDocument(file, provider)
    if not document then return false end
    local loaded = true
    if document.loadDocument then
        require("document/credocument"):engineInit().initCache("", 0, true, 40)
        loaded = document:loadDocument()
    end
    local found = loaded and document:findText(text, 0, 0, not case, 1, false, 1)
    document:close()
    return found and true or false
end
M.readsInside = readsInside

-- spec: name, path, books(win) (all there is to search), content, save, remove,
-- star_mark, pick (the Add a book page it belongs to), note(win) (the filter in force),
-- actions (of selected books: without it nothing can be selected).
local function searchView(spec)
    local finder = { text = "", lowered = "", content = false, can_content = spec.content }
    local view = { name = spec.name, path = spec.path, remove = spec.remove, star_mark = spec.star_mark,
        pick = spec.pick and true or nil, finder = finder }
    function view:load(win)
        if not self.everything then self.everything = spec.books(win) end
        self.items = {}
        for __, item in ipairs(finder.busy and {} or self.everything) do
            if win:found(item, finder) then self.items[#self.items + 1] = item end
        end
    end
    function view:forget() self.everything = nil end
    function view:kept()
        local books = {}
        for __, item in ipairs(self.items) do
            if not item.missing then books[#books + 1] = item end
        end
        return books
    end
    function view:foot(win)
        if not spec.save or finder.busy or finder.text == "" or #self:kept() == 0 then return {} end
        return { word = _("Save as collection"), word_run = function() self:keep(win) end }
    end
    function view:empty()
        if finder.busy then
            return { title = T(_("Searching… %1 of %2 books"), finder.busy.at, finder.busy.count),
                text = _("You can stop and keep what was found."), button = _("Stop"), run = finder.busy.stop }
        end
        if finder.text ~= "" then
            return { title = _("No books found"), text = _("Check the spelling, or search from Home.") }
        end
    end
    -- Results stay on the screen only, until the reader gives them a name.
    function view:keep(win)
        local start = T(_("Search results: %1"), finder.text)
        local name, number = start, 1
        while exists(name) do
            number = number + 1
            name = start .. " " .. number
        end
        nameCollection(_("Save as collection"), name, function(chosen)
            local books, files, order, notes = self:kept(), {}, {}, false
            ReadCollection:addCollection(chosen)
            for index, item in ipairs(books) do
                if item.remote then
                    removedRecord(item.file).collections[chosen], notes = index, true
                else
                    files[item.file], order[#order + 1] = true, { file = ffiUtil.realpath(item.file) or item.file }
                end
            end
            ReadCollection:addItemsMultiple(files, { [chosen] = true })
            for index, item in ipairs(books) do
                local entry = not item.remote and ReadCollection.coll[chosen][ffiUtil.realpath(item.file) or item.file]
                if entry then entry.order = index end
            end
            if notes then saveRemovedBooks() end
            save(win.manager, { chosen })
            win.home_stale = true
            win:pop()
            win:push(M.collectionView(chosen))
        end)
    end
    if spec.pick then
        function view:add(win)
            win:pop()
            win.view:add(win)
        end
        function view:leavePick(win)
            win:pop()
            win.view:leavePick(win)
        end
    end
    if spec.actions then
        function view:actions(win) return spec.actions(win) end
    end
    if spec.note then
        function view:note(win) return spec.note(win) end
    end
    return view
end

function Shelf:startSearch()
    local spec = not self.view.finder and self.view.search and self.view:search(self)
    if not spec then return end
    if self.sheet then self.sheet:close() end
    if not spec.actions and self.view.actions then
        local view = self.view
        spec.actions = function(win) return view:actions(win) end
    end
    local view = searchView(spec)
    self:makeField(view.finder)
    self:push(view)
    searchModule().showKeyboard(view.finder.row)
end

-- InputText marks its parent dirty on every edit. Keep that parent
-- local to the field and restore only the strip under the changed ink.
function Shelf:paintSearchStrip(area)
    local input = self.view.finder.row.input
    local top = UIManager:getTopmostVisibleWidget()
    if top ~= self and top ~= input.keyboard then return end
    local height = min(area.h, self.grid.h - self:keyboardHeight() - area.y)
    if height <= 0 then return end
    area = Geom:new{ x=area.x, y=area.y, w=area.w, h=height }
    local bb, layer = Screen.bb, self.grid.proxy._library_background
    local bg = self.view.finder.side_background
    if self.grid.side and area.y == self.grid.bar and bg then
        bb:blitFrom(bg, area.x, area.y, 0, 0, area.w, height)
    elseif not (layer and layer:copy(bb, area.x, area.y, area.w, height)) then
        bb:paintRect(area.x, area.y, area.w, height, BB.COLOR_WHITE)
    end
    if area.y == 0 then self:paintField(bb) end
    self:paintParts(bb, area)
    UIManager:setDirty(nil, "ui", area)
end

function Shelf:makeField(finder)
    local Search = searchModule()
    local old = finder.row
    if old then
        finder.row = nil
        finder.typed = old.input:getText()
        Search.dispose(old)
    end
    local width, gap = Screen:getWidth(), px(118)
    local field = Search.new({ chooser = { ui = self }, query = finder.typed or finder.text,
        toggleSearch = function()
            if finder.busy then finder.busy.stop() end
            self:pop()
        end,
        setQuery = function(_field, text) self:setQuery(finder, text) end }, width - gap, self.bar_height)
    -- Room for the keyboard button, between the text and ×.
    table.insert(field[1], 3, HorizontalSpan:new{ width = gap })
    if field[1].resetLayout then field[1]:resetLayout() end
    field.dimen.w = width
    local edit = field.input.edit_callback
    field.input.parent = field
    field.onCloseDialog = function() self:back() end
    field.input.edit_callback = function(edited)
        edit(edited)
        if self.shown and self.view.finder == finder and finder.row == field and not field.disposed then
            self:paintSearchStrip(Geom:new{ x=0, y=0, w=width, h=self.bar_height })
        end
    end
    field.input.hint = _("File name and book information")
    field.input:initTextBox(field.input:getText())
    finder.row = field
    -- Enter runs the search in the books when that is what is still to do. Home's field
    -- hides the keyboard and hands over the last letters one tick later: this waits for them.
    local enter = field.input.enter_callback
    field.input.enter_callback = function()
        enter()
        UIManager:tickAfterNext(function()
            if self.closed or self.view.finder ~= finder or finder.row ~= field then return end
            if finder.content and not finder.inside and not finder.busy and finder.text ~= "" then self:searchInside() end
        end)
    end
    local keyboard = field.input.keyboard
    if not keyboard then return end
    local function moved()
        finder.moved = nil
        if self.closed or self.view.finder ~= finder or finder.row ~= field then return end
        self:layout()
        self:refreshPage(true)
    end
    local function soon()
        if finder.moved or field.disposed then return end
        finder.moved = moved
        UIManager:nextTick(moved)
    end
    for __, name in ipairs({ "onShow", "onCloseWidget" }) do
        local run = keyboard[name]
        keyboard[name] = function(...)
            local result = run(...)
            soon()
            return result
        end
    end
end

function Shelf:dropFinder(view)
    local finder = (view or self.view).finder
    if finder.busy then finder.busy.stop() end
    if finder.row then searchModule().dispose(finder.row) end
    if finder.side_background then finder.side_background:free(); finder.side_background = nil end
    finder.row = nil
end

function Shelf:hideKeyboard()
    local row_ = self.view.finder and self.view.finder.row
    if row_ and row_.input:isKeyboardVisible() then searchModule().hideKeyboard(row_) end
end

function Shelf:setQuery(finder, text, rotating)
    if self.closed or self.view.finder ~= finder or finder.busy then return end
    text = util.trim(text)
    if text == finder.text then return end
    local old, page, pages = self.view.items, self.view.page, self:pages()
    local controls = (finder.text == "") ~= (text == "") or finder.inside
    finder.text, finder.lowered, finder.inside, self.view.page = text, lowered(text), nil, 1
    self:load()
    if rotating then return true end -- rotation owns the redraw
    -- Search filters the original book objects in order. Matches off
    -- the page affect only the count and pager.
    if page == 1 and #old > 0 then
        local first, last = self:pageItems()
        if last ~= min(#old, self:perPage()) then return self:refreshPage(true) end
        for i = first, last do
            if old[i] ~= self.view.items[i] then return self:refreshPage(true) end
        end
        if self.shown and (controls or #old ~= #self.view.items) then
            local g = self.grid
            local x = g.side and g.last - g.cw or 0
            local h = g.side and g.h - g.bar or g.top + g.ih - g.ch - g.bar
            self:paintSearchStrip(Geom:new{ x=x, y=g.bar, w=g.w-x, h=h })
            if controls or pages ~= self:pages() then self:paintSearchStrip(self.foot) end
        end
        return
    end
    if #old == 0 and #self.view.items == 0 and not controls then return end
    self:refreshPage(true)
end

-- Reads the books that do not match yet, and shows how far it is.
function Shelf:searchInside()
    local view, finder = self.view, self.view.finder
    local field = finder.row
    if field and field.pending then
        -- The last letters still wait for the pause in the typing: they count now.
        UIManager:unschedule(field.apply_query)
        field.apply_query()
        if finder.text == "" then return end
    end
    local books = {}
    for __, item in ipairs(view.everything) do
        if self:onKobo(item) and DocumentRegistry:hasProvider(item.file) and not self:found(item, finder) then
            books[#books + 1] = item
        end
    end
    self:hideKeyboard()
    finder.inside = finder.inside or {}
    if #books == 0 then
        self:layout()
        return self:refreshPage(true)
    end
    local trap = {}
    finder.busy = { at = 1, count = #books, stop = function()
        finder.stopped = true
        if trap.dismiss_callback then trap.dismiss_callback() end
    end }
    finder.stopped = nil
    local function show(all)
        if self.closed or self.view ~= view then return end
        self:load()
        if all then return self:refreshPage(true) end
        UIManager:setDirty(self, "ui", self.card)
    end
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        show(true)
        for index, item in ipairs(books) do
            if finder.stopped then break end
            finder.busy.at = index
            if index > 1 then show() end
            local file, text, case = item.file, finder.text, finder.case
            local completed, found = Trapper:dismissableRunInSubprocess(function()
                return M.readsInside(file, text, case)
            end, trap)
            trap.dismiss_callback = nil
            if not completed then break end
            if found then finder.inside[item.key] = true end
        end
        finder.busy = nil
        show(true)
    end)
end

-- The options of the search: under the field, or beside the books when the keyboard
-- is open with the screen sideways.
function Shelf:layoutFinder()
    local g, view = self.grid, self.view
    local finder, colors = view.finder, self.colors
    local keyboard = self:keyboardHeight() > 0
    if finder.row and not finder.busy then
        local right = g.w - floor(42 * self.bar_height / 43) - px(118)
        self:putAt(glyph(keyboard and "keyboard-hide" or "keyboard-show", px(59), "black"), right + px(59),
            self.bar_height / 2, "center")
        self:target("keyboard", right, 0, px(118), self.bar_height, function()
            if keyboard then self:hideKeyboard() else searchModule().showKeyboard(finder.row) end
        end)
    end
    local top, bottom = g.bar, g.top + g.ih - g.ch
    local x, cy = g.first, min(px(154), floor((top + bottom) / 2))
    if g.side then x, cy = g.last - g.cw + px(56), px(175) end
    local function option(id, text, on, off, run)
        local box, ink = px(44), off and colors.disabled or BB.COLOR_BLACK
        local texts = { text }
        if g.side then
            texts = {}
            local rest = text
            while rest ~= "" do texts[#texts + 1], rest = wrapped(rest, nil, px(33), g.w - x - box - px(30)) end
        end
        local w, line = 0, px(44)
        local h = max(box, #texts * line)
        local middle = g.side and cy + (h - box) / 2 or cy
        self:shape(x, middle - box / 2, box, box, on and ink or colors.paper, px(6))
        self:shape(x, middle - box / 2, box, box, ink, px(6), px(4))
        if on then
            self:putAt(Theme.tintedIcon(patch_dir .. "../icons/lucide-fine/check.svg", px(34), { 255, 255, 255 }),
                x + box / 2, middle, "center")
        end
        for index, part in ipairs(texts) do
            w = max(w, self:putAt(label(part, nil, px(33), ink), x + box + px(13), middle + (index - (#texts + 1) / 2) * line))
        end
        w = w + box + px(13)
        if not off then
            self:target(id, x - px(12), g.side and middle - max(px(100), h) / 2 or top, w + px(24),
                g.side and max(px(100), h) or bottom - top, run)
        end
        if g.side then cy = middle + h / 2 + px(52) else x = x + w + px(26) end
    end
    local busy = finder.busy ~= nil
    option("case", _("Case sensitive"), finder.case, busy, function()
        finder.case, finder.inside = not finder.case, nil
        self:load()
        self:refreshPage(true)
    end)
    if finder.can_content then
        option("content", _("Also search in book content (slow)"), finder.content, busy or self.reader, function()
            finder.content, finder.inside = not finder.content, nil
            self:load()
            self:refreshPage(true)
        end)
    end
    if busy or finder.text == "" then return end
    if finder.content and not finder.inside then
        local text = label(_("Search"), nil, px(36))
        local w, h = text:getSize().w + px(52), px(65)
        local left = g.side and x or g.last - w
        self:shape(left, cy - h / 2, w, h, colors.paper, floor(h / 2))
        self:shape(left, cy - h / 2, w, h, BB.COLOR_BLACK, floor(h / 2), px(3))
        self:putAt(text, left + w / 2, cy, "center")
        self:target("search", left - px(10), cy - px(50), w + px(20), px(100), function() self:searchInside() end)
        return
    end
    local text, note = T(_("%1 found"), #view.items), not g.side and view.note and view:note(self)
    self:putAt(label(note and text .. " · " .. note or text, nil, px(36), colors.muted), g.side and x or g.last, cy,
        g.side and "left" or "right")
end

function Shelf:paintField(bb)
    local field = self.view.finder.row
    if field then paintInk(bb, field, 0, 0, self.grid.w, self.bar_height) end
end

-- ── One collection ──────────────────────────────────────────────────────
local function collectionSettings(name) return ReadCollection.coll_settings[name] end

local function removeRow(name)
    return { label = _("Remove from collection"), run = function(win, item)
        removeFromCollection(win, name, { [item.file] = true })
    end }
end

local function ask(title, text, button, run)
    windows().question{ title = title, consequence = text, primary = windows().primary(button, run) }
end

-- Takes the books whose files are gone out of a list, after a question.
function M.askRemoveDeleted(count, run)
    ask(T(N_("Remove 1 book whose file is gone?", "Remove %1 books whose files are gone?", count), count),
        _("No files are deleted."), _("Remove"), run)
end

local function missingFiles(items)
    local files = {}
    for __, item in ipairs(items) do
        if item.missing then files[item.file] = true end
    end
    return files
end

local function filterSheet(win, view)
    local function apply(p)
        local filter = view.filter
        for __, key in ipairs({ "status", "props" }) do
            if filter[key] and not next(filter[key]) then filter[key] = nil end
        end
        view:saveFilter(win)
        view.page = 1
        p:close()
        win:reload()
    end
    -- Each count is what a tap would show: the other filters in force count too.
    local counts, shown, gone = {}, {}, missingFiles(view.everything)
    for __, status in ipairs(statuses) do counts[status[1]] = 0 end
    for __, item in ipairs(view.everything) do
        if matches(win, item, view.filter, "status") then
            local status = win:status(item)
            counts[status] = (counts[status] or 0) + 1
        end
    end
    for __, status in ipairs(statuses) do
        if status[1] ~= "deleted" or next(gone) then shown[#shown + 1] = status end
    end
    local pages = { root = { title = _("Filter books"), icon = "filter", build = function(p, open)
        local checked = view.filter.status or {}
        for __, status in ipairs(shown) do
            row(p, { label = status[2], value = tostring(counts[status[1]]), box = checked[status[1]] == true, run = function()
                checked[status[1]] = not checked[status[1]] and true or nil
                -- With every status checked there is nothing left to filter.
                local all = true
                for __, other in ipairs(shown) do all = all and checked[other[1]] == true end
                view.filter.status = not all and checked or nil
                apply(p)
            end })
        end
        for __, prop in ipairs(filter_props) do
            local value = (view.filter.props or {})[prop[1]]
            row(p, { label = prop[2], value = value and shownValue(value) or _("Any"), arrow = true,
                run = function() open(prop[1]) end })
        end
        if next(gone) then
            row(p, { label = _("Remove deleted files…"), enabled = M.knowsRemoved(), run = function()
                p:close()
                M.askRemoveDeleted(util.tableSize(gone), function() removeFromCollection(win, view.path, gone) end)
            end })
        end
        row(p, { label = _("Reset all filters"), enabled = next(view.filter) ~= nil, run = function()
            view.filter = {}
            apply(p)
        end })
    end } }
    for __, prop in ipairs(filter_props) do
        local id, page, values = prop[1], 1, nil
        pages[id] = { title = prop[2], detail = collectionTitle(view.path), build = function(p)
            local now = (view.filter.props or {})[id]
            if not values then
                local count = { [now or no_value] = now and 0 or nil }
                for __, item in ipairs(view.everything) do
                    for __, value in ipairs(matches(win, item, view.filter, id) and propValues(win, item, id) or {}) do
                        count[value] = (count[value] or 0) + 1
                    end
                end
                values = {}
                for value, n in pairs(count) do values[#values + 1] = { value, n } end
                table.sort(values, function(a, b)
                    if a[1] == no_value or b[1] == no_value then return a[1] == no_value and b[1] ~= no_value end
                    return ffiUtil.strcoll(a[1], b[1])
                end)
                table.insert(values, 1, { false })
            end
            local function choose(value)
                view.filter.props = view.filter.props or {}
                view.filter.props[id] = value
                apply(p)
            end
            local per, pages_ = rowRoom(p, 50, 10), nil
            page, pages_ = pageOf(#values, per, page)
            for index = (page - 1) * per + 1, min(#values, page * per) do
                local value, n = values[index][1], values[index][2]
                row(p, { id = value or "any", label = value and shownValue(value) or _("Any"), value = n and tostring(n),
                    checked = (value or nil) == now, run = function() choose(value or nil) end })
            end
            pager(p, page, pages_, function(to) page = to; p:refresh() end)
        end }
    end
    openSheet(win, { build = sheets().pages(pages, "root") })
end

local function sortSheet(win, view)
    local name, settings = view.path, collectionSettings(view.path)
    local function apply(p)
        save(win.manager, { name })
        view.page = 1
        p:close()
        win:reload()
    end
    openSheet(win, { title = _("Sort books"), header_icon = "sort", build = function(p)
        for __, sort in ipairs(book_sorts) do
            row(p, { label = sort[2], checked = settings.collate == sort[1], run = function()
                settings.collate = sort[1]
                apply(p)
            end })
        end
        row(p, { label = _("Reverse sorting"), box = settings.collate_reverse == true, enabled = settings.collate ~= nil,
            run = function()
                settings.collate_reverse = not settings.collate_reverse or nil
                apply(p)
            end })
        row(p, { label = _("Manual sorting"), checked = settings.collate == nil, arrow = true, run = function()
            p:close()
            local items = {}
            for index, item in ipairs(view.items) do
                items[index] = { key = item.key, text = win:props(item).display_title, item = item }
            end
            arrange(win, { detail = collectionTitle(name), items = items, done = function(list)
                local coll, notes = ReadCollection.coll[name], false
                for index, moved in ipairs(list) do
                    local entry = coll[moved.item.file]
                    if entry then
                        entry.order = index
                    else
                        -- Its note can go while the sheet is open: downloaded again, or taken out.
                        local record = removedRecord(moved.item.file)
                        if record and record.collections[name] then record.collections[name], notes = index, true end
                    end
                end
                if notes then saveRemovedBooks() end
                settings.collate, settings.collate_reverse = nil, nil
                save(win.manager, { name })
                win:reload()
            end })
        end })
    end })
end

local function addFolder(win, name, subfolders)
    sheets().pickFolder(subfolders and _("Add all books from a folder and its subfolders") or _("Add all books from a folder"),
        homePath(), function(folder)
            local count = ReadCollection:updateCollectionFromFolder(name, { [folder] = { subfolders = subfolders } })
            if count > 0 then
                save(win.manager, { name })
                win:changed()
            end
            M.notify(count == 0 and _("No books added to collection")
                or T(N_("1 book added to collection", "%1 books added to collection", count), count))
        end)
end

-- What More has in a collection. Of an empty one, Add books opens only the ways to add.
local function moreSheet(win, view, adding)
    local name = view.path
    openSheet(win, { title = adding and _("Add books") or _("More"), header_icon = adding and "plus" or "ellipsis",
        build = function(p)
        local function choice(text, icon, run, enabled)
            row(p, { label = text, icon = icon, arrow = true, enabled = enabled, run = function()
                p:close()
                run()
            end })
        end
        if not adding then
            choice(_("Select books"), "list-checks", function() win:startSelection() end, #view.items > 0)
        end
        choice(_("Add a book"), "plus", function() win:addBook(name) end)
        choice(_("Add all books from a folder"), "folder", function() addFolder(win, name, false) end)
        choice(_("Add all books from a folder and its subfolders"), "folder", function() addFolder(win, name, true) end)
        local document = win.manager.document
        if not document then return end
        local inside = ReadCollection:isFileInCollection(document.file, name)
        row(p, { label = inside and _("Remove current book from collection") or _("Add current book to collection"),
            sub = win:props(win:bookItem(document.file)).display_title, icon = inside and "x" or "book", run = function()
                p:close()
                if inside then return removeFromCollection(win, name, { [document.file] = true }) end
                ReadCollection:addItem(document.file, name)
                save(win.manager, { name })
                win:changed()
                win:showItem(ffiUtil.realpath(document.file) or document.file)
                win:refreshPage(true)
            end })
    end })
end

local function booksSelected(count) return count == 0 and _("No books selected") or T(N_("1 book selected", "%1 books selected", count), count) end
M.booksSelected = booksSelected

-- Actions of the books selected in a collection.
local function collectionActions(win, view)
    local name, files = view.path, win.selected
    local count, here = util.tableSize(files), filesHere(files)
    local any = next(here) ~= nil
    openSheet(win, { title = booksSelected(count), header_icon = "list-checks", build = function(p)
        local function choice(text, icon, enabled, run, arrow)
            row(p, { label = text, icon = icon, indent = not icon, arrow = arrow, enabled = enabled, run = function()
                p:close()
                run()
            end })
        end
        choice(_("Copy to collection"), "copy", any, function()
            M.addSelected(win, { title = _("Copy to collection"), files = here, exclude = name, copy = true })
        end, true)
        choice(_("Move to collection"), "layers", any, function()
            M.addSelected(win, { title = _("Move to collection"), files = here, exclude = name, move = true })
        end, true)
        choice(_("Remove from collection…"), "x", count > 0, function()
            ask(T(_("Remove from “%1”?"), collectionTitle(name)),
                util.tableSize(here) < count and _("No files are deleted.") or count == 1 and _("The selected book stays on the Kobo.")
                    or T(_("The %1 selected books stay on the Kobo."), count),
                _("Remove"), function()
                    win:endSelection()
                    removeFromCollection(win, name, files)
                end)
        end)
        choice(_("Select all"), "list-checks", true, function() win:selectAll() end)
        choice(_("Deselect all"), nil, count > 0, function() win:startSelection() end)
        choice(_("Select in file browser"), "folder", any, function() win:selectInBrowser() end)
    end })
end

function M.collectionView(name)
    local view = { name = "collections", path = name, remove = removeRow(name) }
    function view:load(win)
        local settings = collectionSettings(self.path)
        if not settings then -- removed meanwhile
            self.everything, self.items, self.filter = {}, {}, {}
            return
        end
        self.filter = util.tableGetValue(settings, "filter", "show") or {}
        self.everything = collectionBooks(win, self.path)
        if dropIdle(self) then
            self.page = 1
            self:saveFilter(win)
        end
        self.items = {}
        for __, item in ipairs(self.everything) do
            if matches(win, item, self.filter) then self.items[#self.items + 1] = item end
        end
        sortBooks(win, self.items, settings)
    end
    function view:saveFilter(win)
        local settings = collectionSettings(self.path)
        if next(self.filter) then util.tableSetValue(settings, self.filter, "filter", "show")
        else util.tableRemoveValue(settings, "filter", "show") end
        save(win.manager, { self.path })
    end
    function view:reset(win)
        self.filter, self.page = {}, 1
        self:saveFilter(win)
        win:reload()
    end
    function view:head(win)
        local note = filterNote(self.filter)
        local settings = collectionSettings(self.path) or {}
        return { title = collectionTitle(self.path), star = self.path == ReadCollection.default_collection_name,
            marks = collectionMarks(settings), note = note,
            count = note and T(_("%1 of %2"), #self.items, #self.everything) or bookCount(#self.everything),
            clear = note and function() self:reset(win) end or nil, close = function() win:leave() end }
    end
    function view:foot(win)
        local empty, filtered = #self.everything == 0, next(self.filter) ~= nil
        return { more = function() moreSheet(win, self) end, right = {
            { id = "sort", icon = "sort-lines", off = filtered or #self.items < 2, run = function() sortSheet(win, self) end },
            { id = "filter", icon = "filter", off = empty, dot = filtered, run = function() filterSheet(win, self) end },
        } }
    end
    function view:empty(win)
        if next(self.filter) then
            return { title = _("No books here"), text = _("No book of this collection matches the filter.") }
        end
        return { title = _("This collection is empty"),
            text = _("Add a book here, or hold any book and tap Add to collection."), button = _("Add books"),
            run = function() moreSheet(win, self, true) end }
    end
    function view:search()
        return { name = "collections", path = self.path, content = true, save = true, remove = self.remove,
            books = function(win)
                local items = collectionBooks(win, self.path)
                sortBooks(win, items, collectionSettings(self.path))
                return items
            end }
    end
    function view:actions(win) collectionActions(win, self) end
    -- Back goes to the list of collections, also when this one opened first.
    function view:back(win)
        if #win.stack > 0 then return win:pop() end
        win:show(M.overview())
        win:showItem(self.path)
        win:refreshAll()
    end
    return view
end

-- ── The list of collections ─────────────────────────────────────────────
-- Both orders count numbers as numbers: 9 comes before 10.
local function sortedCollections(down)
    local compare = require("sort").natsort_cmp()
    local list = {}
    for index, name in ipairs(collectionNames()) do
        list[index] = { name = name, text = lowered(collectionTitle(name)) }
    end
    table.sort(list, function(a, b)
        if a.text == b.text then return a.name < b.name end
        if down then a, b = b, a end
        return compare(a.text, b.text)
    end)
    return list
end

-- 1 for A to Z, 2 for Z to A, nil for an order of the reader's own.
local function orderInForce()
    local now = collectionNames()
    for index = 1, 2 do
        local same = true
        for place, item in ipairs(sortedCollections(index == 2)) do same = same and item.name == now[place] end
        if same then return index end
    end
end

local function overviewSort(win)
    local order = orderInForce()
    openSheet(win, { title = _("Sort collections"), header_icon = "sort", build = function(p)
        for index, text in ipairs({ _("Sort A to Z"), _("Sort Z to A") }) do
            row(p, { label = text, checked = order == index, run = function()
                p:close()
                ReadCollection:updateCollectionListOrder(sortedCollections(index == 2))
                save(win.manager, true)
                win.view.page = 1
                win:reload()
            end })
        end
        row(p, { label = _("Manual sorting"), checked = order == nil, arrow = true, run = function()
            p:close()
            local items = {}
            for index, name in ipairs(collectionNames()) do
                items[index] = { key = name, text = collectionTitle(name), name = name }
            end
            arrange(win, { detail = _("Collections"), items = items, done = function(list)
                ReadCollection:updateCollectionListOrder(list)
                save(win.manager, true)
                win:reload()
            end })
        end })
    end })
end

local function showFolder(win, folder)
    local manager = win.manager
    win:leave()
    if manager.file_chooser then return manager.file_chooser:changeToPath(folder) end
    manager:onClose()
    manager:showFileManager(folder .. "/")
end

-- The folder's place as the reader knows it: from the Home folder's own name on.
local function shortPath(folder)
    local above = homePath():match("^(.*)/[^/]+$") or ""
    if above ~= "" and folder:sub(1, #above + 1) == above .. "/" then return folder:sub(#above + 2) end
    return folder
end

local collectionSheet
-- What the hold on a collection opens. first: the page it starts on.
function collectionSheet(win, name, first)
    local settings, module = collectionSettings(name), win.manager.collections
    local favorites = name == ReadCollection.default_collection_name
    local function changed()
        save(win.manager, { name })
        touched(win)
    end
    local function joins() return util.tableGetValue(settings, "filter", "add") or {} end
    local function joinStatus()
        local names, status = {}, joins().status or {}
        for index = 1, 4 do
            if status[statuses[index][1]] then names[#names + 1] = statuses[index][2] end
        end
        return #names > 0 and table.concat(names, ", ") or _("All")
    end
    local current
    local pages
    pages = {
        root = { title = collectionTitle(name), detail = bookCount(collectionCount(name)), build = function(p, open)
            local count = util.tableSize(settings.folders or {})
            row(p, { label = _("Connected folders"), icon = "folder", value = count > 0 and tostring(count) or _("None"),
                arrow = true, run = function() open("folders") end })
            local default = ReadCollection.coll_default == name
            row(p, { label = _("Open this collection first"), sub = _("Opens instead of the list of collections"),
                icon = "flag", box = default, run = function()
                    local other = ReadCollection.coll_default
                    if other and other ~= name then
                        ReadCollection.coll_settings[other].default = nil
                        module.updated_collections[other] = true
                    end
                    ReadCollection.coll_default = not default and name or nil
                    settings.default = not default or nil
                    changed()
                    p:refresh()
                end })
            if favorites then return end
            row(p, { label = _("Rename collection…"), icon = "pen", run = function()
                p:close()
                nameCollection(_("Rename collection"), name, function(chosen)
                    if chosen == name then return end
                    ReadCollection:renameCollection(name, chosen)
                    save(win.manager, { chosen })
                    win:changed()
                end)
            end })
            row(p, { label = _("Remove collection…"), icon = "trash", run = function()
                p:close()
                ask(T(_("Remove “%1”?"), name), _("The books stay on the Kobo."), _("Remove"), function()
                    ReadCollection:removeCollection(name)
                    save(win.manager, { name })
                    win:changed()
                end)
            end })
        end },
        folders = { title = _("Connected folders"), detail = collectionTitle(name), build = function(p, open)
            local folders = {}
            for folder in pairs(settings.folders or {}) do folders[#folders + 1] = folder end
            table.sort(folders, function(a, b) return ffiUtil.strcoll(a, b) end)
            for __, folder in ipairs(folders) do
                row(p, { id = folder, label = folder:match("([^/]+)/*$") or folder, sub = shortPath(folder), icon = "folder",
                    arrow = true, run = function()
                        current = folder
                        pages.folder.title, pages.folder.detail = folder:match("([^/]+)/*$") or folder, shortPath(folder)
                        open("folder")
                    end })
            end
            row(p, { label = _("Connect folder"), icon = "plus", arrow = true, run = function()
                p:close()
                sheets().pickFolder(_("Connect folder"), homePath(), function(folder)
                    settings.folders = settings.folders or {}
                    if settings.folders[folder] == nil then
                        settings.folders[folder] = { subfolders = false }
                        ReadCollection:updateCollectionFromFolder(name)
                        changed()
                    end
                    collectionSheet(win, name, "folders")
                end)
            end })
            row(p, { label = _("Join by file type"), sub = _("Which new books come in"), icon = "book",
                value = joins().filetype or _("All"), arrow = true, run = function()
                    M.nameWindow{ title = _("Join by file type"), text = joins().filetype,
                        hint = _("For example: epub, pdf. Leave empty for all."), save = function(text)
                            if text == "" then util.tableRemoveValue(settings, "filter", "add", "filetype")
                            else util.tableSetValue(settings, lowered(text), "filter", "add", "filetype") end
                            changed()
                            p:refresh()
                        end }
                end })
            row(p, { label = _("Join by status"), sub = _("Which new books come in"), icon = "book-check",
                value = joinStatus(), arrow = true, run = function() open("status") end })
        end },
        status = { title = _("Join by status"), detail = collectionTitle(name), build = function(p)
            for index = 1, 4 do
                local id = statuses[index][1]
                local on = (joins().status or {})[id] == true
                row(p, { label = statuses[index][2], box = on, run = function()
                    if on then util.tableRemoveValue(settings, "filter", "add", "status", id)
                    else util.tableSetValue(settings, true, "filter", "add", "status", id) end
                    changed()
                    p:refresh()
                end })
            end
        end },
        folder = { build = function(p)
            local options = settings.folders and settings.folders[current]
            if not options then return end
            row(p, { label = _("Show folder"), icon = "folder", run = function()
                p:close()
                showFolder(win, current)
            end })
            row(p, { label = _("Scan folder when showing collection"), icon = "refresh", box = options.scan_on_show == true,
                run = function()
                    options.scan_on_show = not options.scan_on_show
                    changed()
                    p:refresh()
                end })
            row(p, { label = _("Include subfolders"), icon = "layers", box = options.subfolders == true, run = function()
                options.subfolders = not options.subfolders
                if options.subfolders then ReadCollection:updateCollectionFromFolder(name) end
                changed()
                p:refresh()
            end })
            row(p, { label = _("Disconnect folder"), icon = "x", run = function()
                settings.folders[current] = nil
                if next(settings.folders) == nil then settings.folders = nil end
                changed()
                p.back()
            end })
        end },
    }
    if first then pages[first].back = function() collectionSheet(win, name) end end
    openSheet(win, { build = sheets().pages(pages, first or "root") })
end

function M.overview()
    local view = { name = "collections" }
    function view:load(win)
        self.items = {}
        for index, name in ipairs(collectionNames()) do
            local settings = collectionSettings(name)
            local marks = collectionMarks(settings)
            if name == ReadCollection.default_collection_name then table.insert(marks, 1, "star") end
            self.items[index] = { key = name, kind = "collection", text = collectionTitle(name), icon = "layers",
                detail = bookCount(collectionCount(name)), marks = marks, firstBooks = function()
                    local books, first = collectionBooks(win, name), {}
                    sortBooks(win, books, settings)
                    for i = 1, min(12, #books) do first[i] = books[i] end
                    return first
                end }
        end
    end
    function view:head()
        local count = #self.items
        return { title = _("Collections & favorites"), count = T(N_("1 collection", "%1 collections", count), count) }
    end
    function view:foot(win)
        return { right = {
            { id = "sort", icon = "sort-lines", off = #self.items < 2, run = function() overviewSort(win) end },
            { id = "plus", icon = "plus", run = function()
                nameCollection(_("New collection"), "", function(name)
                    ReadCollection:addCollection(name)
                    save(win.manager, { name })
                    win:load()
                    win:showItem(name)
                    win:push(M.collectionView(name))
                end)
            end },
        } }
    end
    function view:enter(win, item)
        ReadCollection:updateCollectionFromFolder(item.key, nil, true)
        win:push(M.collectionView(item.key))
    end
    function view:holdGroup(win, item) collectionSheet(win, item.key) end
    function view:search()
        return { name = "collections", content = true, save = true, books = function(win)
            local books, seen = {}, {}
            for __, name in ipairs(collectionNames()) do
                local own = collectionBooks(win, name)
                sortBooks(win, own, collectionSettings(name))
                for __, item in ipairs(own) do
                    if not seen[item.key] then seen[item.key], books[#books + 1] = true, item end
                end
            end
            return books
        end }
    end
    return view
end

-- ── Add a book ──────────────────────────────────────────────────────────
local other_files = { log = true, py = true, sh = true }
local function isBook(path)
    return DocumentRegistry:hasProvider(path) and not DocumentRegistry:isImageFile(path)
        and not other_files[(path:match("%.([^.]+)$") or ""):lower()]
end

local function booksUnder(folder)
    local files = {}
    util.findFiles(folder, function(path, name)
        if name:sub(1, 1) ~= "." and isBook(path) then files[#files + 1] = path end
    end, true)
    table.sort(files, function(a, b) return ffiUtil.strcoll(displayName(a), displayName(b)) end)
    return files
end

local function pickView(name)
    local home = homePath()
    local view = { name = "collections", path = name, pick = true, folder = home }
    local function bookItem(win, file)
        local item = win:bookItem(file)
        item.inside = ReadCollection:isFileInCollection(file, name)
        return item
    end
    function view:load(win)
        local chooser = setmetatable({ ui = win.manager, name = "collections", path = self.folder }, { __index = FileChooser })
        local dirs, files = chooser:getList(self.folder, chooser:getCollate())
        self.items = {}
        for __, found in ipairs(chooser:genItemTable(dirs, files)) do
            if found.is_file then
                if isBook(found.path) then self.items[#self.items + 1] = bookItem(win, found.path) end
            elseif isFile(found.path) == false and found.path ~= self.folder then
                local books = booksUnder(found.path)
                self.items[#self.items + 1] = { key = found.path, kind = "folder", icon = "folder", marks = { "folder" },
                    text = found.path:match("([^/]+)$"), detail = bookCount(#books), firstBooks = function()
                        local first = {}
                        for i = 1, min(12, #books) do first[i] = win:bookItem(books[i]) end
                        return first
                    end }
            end
        end
        self.count = 0
        for __, item in ipairs(self.items) do if item.is_file then self.count = self.count + 1 end end
    end
    function view:head(win)
        local title, pages = T(_("Add to %1"), collectionTitle(name)), win:pages()
        local place = pages > 1 and T(_("%1 of %2"), self.page, pages) or ""
        if self.folder == home then return { title = title, count = place } end
        return { title = self.folder:match("([^/]+)$"), note = title, count = place ~= "" and place or bookCount(self.count),
            up = function()
                local from = self.folder
                self.folder = from:match("^(.*)/[^/]+$")
                win:load()
                win:showItem(from)
                win:refreshPage(true)
            end }
    end
    function view:foot() return {} end
    function view:empty() return { title = _("No books here"), text = _("This folder has no books.") } end
    function view:enter(win, item)
        self.folder, self.page = item.key, 1
        win:load()
        win:refreshPage(true)
    end
    function view:search()
        return { name = "collections", path = name, pick = self, books = function(win)
            local items = {}
            for index, file in ipairs(booksUnder(home)) do items[index] = bookItem(win, file) end
            return items
        end }
    end
    function view:leavePick(win) win:pop() end
    function view:add(win)
        local files = win.selected
        win.selected = nil
        local count = ReadCollection:addItemsMultiple(files, { [name] = true })
        save(win.manager, { name })
        win.home_stale = true
        win:pop()
        for __, item in ipairs(win.view.items) do
            if files[item.key] then win:showItem(item.key); break end
        end
        M.notify(T(N_("1 book added to collection", "%1 books added to collection", count), count))
    end
    return view
end

function Shelf:addBook(name)
    self.selected = {}
    self:push(pickView(name))
end

-- Actions of selected books in a list that is not one collection.
function M.fileActions(win, extra)
    local files = win.selected
    openSheet(win, { build = sheets().pages(M.filePages(win, files, extra), "root") })
end

-- The pages of that sheet. extra(p, files): the list's own last row.
function M.filePages(win, files, extra)
    local collections, count, here = win.manager.collections, util.tableSize(files), filesHere(files)
    local any = next(here) ~= nil
    local function finish()
        if win.selected then win:endSelection() end
        touched(win)
    end
    return {
        root = { title = booksSelected(count), icon = "list-checks", build = function(p, open)
            row(p, { label = _("Add to collection"), icon = "plus", arrow = true, enabled = any, run = function()
                p:close()
                M.addSelected(win, { title = _("Add to collection"), files = here })
            end })
            row(p, { label = _("Reading status"), icon = "book-check", arrow = true, enabled = any,
                run = function() open("status") end })
            row(p, { label = _("View selected books"), icon = "list", arrow = true, enabled = count > 0,
                run = function() open("books") end })
            row(p, { label = _("Selection & file options"), icon = "ellipsis", arrow = true, run = function() open("options") end })
            if extra then extra(p, files) end
        end },
        status = { title = _("Reading status"), detail = booksSelected(count), build = function(p)
            for index = 2, 4 do
                local id = statuses[index][1]
                local same = true
                for file in pairs(here) do same = same and win:status({ file = file }) == id end
                row(p, { label = statuses[index][2], checked = same, run = function()
                    p:close()
                    M.setStatus(win, here, id)
                    finish()
                end })
            end
        end },
        books = { title = booksSelected(count), build = function(p)
            local list = {}
            for file in pairs(files) do list[#list + 1] = win:props(win:bookItem(file)).display_title end
            table.sort(list, function(a, b) return ffiUtil.strcoll(a, b) end)
            for index, title in ipairs(list) do
                row(p, { id = title .. index, label = title, icon = "book", run = function() end })
            end
        end },
        options = { title = _("Selection & file options"), detail = booksSelected(count), build = function(p)
            local function choice(text, icon, run, enabled)
                row(p, { label = text, icon = icon, indent = not icon, enabled = enabled, run = function()
                    p:close()
                    run()
                end })
            end
            choice(_("Select all"), "list-checks", function() win:selectAll() end)
            choice(_("Deselect all"), nil, function() win:startSelection() end, count > 0)
            choice(_("Select in file browser"), "folder", function() win:selectInBrowser() end, any)
            local export = collections:genExportHighlightsButton(here)
            choice(_("Browse bookmarks"), "mark", collections:genBookmarkBrowserButton(here).callback, any)
            choice(_("Export highlights"), "download", export.callback, any and export.enabled ~= false)
        end },
    }
end

-- One status for several books, as KOReader's own button sets it, with an Undo.
function M.setStatus(win, files, status)
    local before = {}
    local open = win.manager.document and win.manager.document.file
    for file in pairs(files) do
        local settings = file == open and win.manager.doc_settings or BookList.getDocSettings(file)
        local old, summary = settings:readSetting("summary"), {}
        before[file] = { summary = old, new = not settings.source_candidate and file ~= open }
        for key, value in pairs(old or {}) do summary[key] = value end
        summary.status = status
        filemanagerutil.saveSummary(settings, summary)
        BookList.setBookInfoCacheProperty(file, "status", status)
        BookList.setBookInfoCacheProperty(file, "been_opened", true)
    end
    offerUndo(win, _("Reading status changed"), function()
        for file, was in pairs(before) do
            local settings = file == open and win.manager.doc_settings or BookList.getDocSettings(file)
            if was.summary then settings:saveSetting("summary", was.summary) else settings:delSetting("summary") end
            -- A book that had never been opened gets no settings file from this.
            local key = next(settings.data)
            if was.new and (key == nil or key == "doc_path" and next(settings.data, key) == nil) then
                settings:purge(nil, { doc_settings = true })
            else
                settings:flush()
            end
            if file ~= open then BookList.resetBookInfoCache(file) end
        end
    end)
end

-- ── Installing ──────────────────────────────────────────────────────────
-- Shows a view in the list a module keeps. Without a shelf to draw on (no cover
-- grid, no Home sheets) it returns nothing and the stock list opens.
function M.openList(module, view)
    local open = module.booklist_menu
    if open and open.view and not open.closed and UIManager:isWidgetShown(open) then
        if open.sheet then open.sheet:close() end
        open:push(view)
        return open
    end
    if not (sheets() and chrome()) then return end
    local win
    local ok, problem = pcall(function()
        win = Shelf:new{ manager = module.ui, module = module, view = view, on_leave = function(left)
            if module.booklist_menu == left then module.booklist_menu = nil end
            local home = module.ui.file_chooser
            if home and (left.home_stale or module.files_updated) then home:refreshPath() end
            module.files_updated = nil
        end }
    end)
    if not ok then
        logger.warn("Fern shelf list: stock list instead:", tostring(problem):match("[^/]+%.lua:%d+"))
        return
    end
    module.booklist_menu = win
    UIManager:show(win)
    return win
end

local function openLists()
    local lists = {}
    for __, ui in ipairs({ package.loaded["apps/filemanager/filemanager"], package.loaded["apps/reader/readerui"] }) do
        local instance = type(ui) == "table" and ui.instance
        for __, name in ipairs({ "collections", "history" }) do
            local win = instance and instance[name] and instance[name].booklist_menu
            if win and win.view and not win.closed then lists[#lists + 1] = win end
        end
    end
    return lists
end

local stock = { list = Collection.onShowCollList, one = Collection.onShowColl,
    search = Collection.onShowCollectionsSearchDialog, metadata = Collection.onBookMetadataChanged }

-- Without arguments: Collections & favorites, or the collection that opens first.
-- With a book or the collections already chosen: the sheet that asks for them.
function Collection:onShowCollList(wanted, choose, no_new)
    if not sheets() then return stock.list(self, wanted, choose, no_new) end
    if wanted == nil then
        local first = ReadCollection.coll_default
        if first and not self.booklist_menu then return self:onShowColl(first) end
        return M.openList(self, M.overview()) ~= nil or stock.list(self)
    end
    local win = openLists()[1] or { manager = self.ui, closed = true, changed = function() end }
    local book = type(wanted) == "string"
    M.chooseCollections(win, {
        title = no_new and _("Filter by collection") or _("Add to collection"), filter = no_new,
        selected = book and ReadCollection:getCollectionsWithFile(wanted) or wanted, some = not book and not no_new,
        choose = function(names)
            choose(names)
            if not no_new then save(self.ui, true) end
        end })
    return true
end

function Collection:onShowColl(name)
    name = name or ReadCollection.default_collection_name
    if not ReadCollection.coll[name] then return end
    ReadCollection:updateCollectionFromFolder(name, nil, true)
    return M.openList(self, M.collectionView(name)) ~= nil or stock.one(self, name)
end

-- Search in the collections, from a gesture: the list with its search open.
function Collection:onShowCollectionsSearchDialog(text, name)
    local win = M.openList(self, name and M.collectionView(name) or M.overview())
    if not win then return stock.search(self, text, name) end
    win:startSearch()
    return true
end

function Collection:onBookMetadataChanged(changed)
    if self.booklist_menu and self.booklist_menu.view then
        self.booklist_menu:resetBookInfoCache()
        self.booklist_menu:dropCovers()
        self.booklist_menu:changed()
        return
    end
    return stock.metadata(self, changed)
end

-- These lists have an Undo and Fern's names of their own.
Collection._fern_undo, Collection._fern_names = true, true

-- A folder that was renamed or moved takes its deleted books along.
local updateItem = ReadCollection._updateItem
function ReadCollection:_updateItem(name, file, new_file, new_folder)
    local item = self.coll[name][file]
    if not (item and item.missing) then return updateItem(self, name, file, new_file, new_folder) end
    item.file = new_file or new_folder .. "/" .. item.text
    self.coll[name][file], self.coll[name][item.file] = nil, item
    return item.file
end

-- A book renamed or moved from its sheet: the open list has its new name.
local ReadHistory = require("readhistory")
for __, name in ipairs({ "updateItem", "updateItems", "updateItemsByPath" }) do
    local run = ReadHistory[name]
    if run then
        ReadHistory[name] = function(...)
            local result = run(...)
            UIManager:nextTick(function()
                for __, win in ipairs(openLists()) do touched(win) end
            end)
            return result
        end
    end
end

-- The open book keeps its settings in memory: a sheet over it changes those.
local getDocSettings = BookList.getDocSettings
function BookList.getDocSettings(file)
    local win = openLists()[1]
    if win and win.reader and win.manager.document.file == file and win.manager.doc_settings then
        return win.manager.doc_settings
    end
    return getDocSettings(file)
end

restoreMissing()
M.openLists = openLists
package.loaded.fern_shelf_list = M
return M
