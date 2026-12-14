-- run-host: {patches}
-- LuaJIT tests/fern-library-folder.lua <patches directory>
-- Host checks for the floating Home folder (2-fern-library-folder.lua):
-- opening and paging queue one regional update, a late cover repaints its
-- own tile with "ui" and never a "full",
-- and tile text keeps the 22 px (name) and 20 px (count) floors. Widgets,
-- covers and files are stubs.
local patches = assert(arg[1], "usage: luajit tests/fern-library-folder.lua patches")
local mods = package.loaded
local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then error("FAIL " .. message, 2) end
end

local class = {}
function class:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
function class:new(o)
    o = self:extend(o)
    if o.init then o:init() end
    return o
end

local Geom = class:extend{}
function Geom:contains(other)
    if other.w then
        return other.x >= self.x and other.y >= self.y and other.x + other.w <= self.x + self.w
            and other.y + other.h <= self.y + self.h
    end
    return other.x >= self.x and other.y >= self.y and other.x < self.x + self.w and other.y < self.y + self.h
end

mods.gettext = setmetatable({ ngettext = function(one, many, n) return n == 1 and one or many end },
    { __call = function(_, s) return s end })
mods["ffi/util"] = { template = function(s, a, b) return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end }
mods["ffi/blitbuffer"] = { isColor8 = function(c) return c.color8 == true end }
mods.device = { hasKeys = function() return false end, input = { group = {} },
    screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end,
        scaleBySize = function(_, n) return n end } }
mods["ui/font"] = { getFace = function(_, name, px) return { name = name, size = px } end }
mods["ui/geometry"] = Geom
mods["ui/gesturerange"] = class:extend{}
mods["ui/widget/container/inputcontainer"] = class:extend{}
mods["libs/libkoreader-lfs"] = { attributes = function() return "directory" end }
-- Text: 12 px of width per character at its face size / 20.
local painted_text = {}
local function textWidget(o)
    local w = math.floor(#(o.text or "") * o.face.size * 0.6)
    o.getSize = function() return { w = w, h = math.floor(o.face.size * 1.2) } end
    o.paintTo = function() painted_text[#painted_text + 1] = o end
    o.free = function() end
    return o
end
mods["ui/widget/textwidget"] = { new = function(_, o) return textWidget(o) end }
mods["ui/widget/textboxwidget"] = { new = function(_, o) return textWidget(o) end }
mods["ui/renderimage"] = { scaleBlitBuffer = function(_, _img, w, h)
    return { getWidth = function() return w end, getHeight = function() return h end, free = function() end }
end }
mods["document/documentregistry"] = { hasProvider = function() return true end }
local FileChooser = { onMenuSelect = function() end, refreshPath = function() end }
function FileChooser:selectAllFilesInFolder(select)
    for _, item in ipairs(self.item_table) do
        if item.is_file and select then self.ui.selected_files[item.path] = true end
    end
end
mods["ui/widget/filechooser"] = FileChooser

local dirty, scheduled = {}, {}
mods["ui/uimanager"] = {
    setDirty = function(_, widget, kind, region, dither)
        dirty[#dirty + 1] = { widget = widget, kind = kind, region = region, dither = dither }
    end,
    scheduleIn = function(_, _s, fn) scheduled[#scheduled + 1] = fn end,
    unschedule = function() end,
    show = function() end,
    -- A pass boundary: what was queued before it reaches the screen apart.
    forceRePaint = function() dirty[#dirty + 1] = { pass = true } end,
}

-- Covers: "Tides" has one now; "Late" gets one from the background job.
local extracting, infos = false, {}
local cover = { getWidth = function() return 600 end, getHeight = function() return 900 end }
infos["/Books/Sea/Tides.epub"] = { cover_bb = cover, has_cover = "Y" }
mods.bookinfomanager = {
    getBookInfo = function(_, path, with_cover)
        local info = infos[path]
        if not info then return nil end
        if not with_cover then return { has_cover = info.has_cover } end
        return info
    end,
    extractInBackground = function(_, list) extracting = list; return true end,
    isExtractingInBackground = function() return extracting ~= false end,
    -- The book sheet's Ignore cover / Unignore cover (coverbrowser's file dialog buttons).
    setBookInfoProperties = function(_, path, props)
        for key, value in pairs(props) do infos[path][key] = value or nil end
    end,
}

-- The Home sheet, as far as the folder builds on it.
local BOUNDS = { x = 100, y = 100, w = 1064, h = 1400 }
local Sheet = class:extend{}
function Sheet:bounds() return Geom:new{ x = BOUNDS.x, y = BOUNDS.y, w = BOUNDS.w, h = BOUNDS.h } end
function Sheet:refresh() self.build(self) end
function Sheet:u(n) return n end
function Sheet:hairline() return 1 end
function Sheet:box() return textWidget({ text = "Sea", face = { size = 21 } }) end
function Sheet:add(widget) self.view = widget end
mods.kobo_home_sheets = {
    serifFile = function() return "serif" end,
    rowGlyph = function() return nil end,
    Sheet = { new = function(_, o)
        local p = Sheet:new(o)
        p.key_events = {}
        p.dimen = { w = 1264, h = 1680 }
        p.band = { h = 1400 }
        p.body_width = 1000
        p.colors = { paper = { color8 = true }, edge = {}, ink = "ink", muted = "muted" }
        o.build(p)
        return p
    end },
}

local settings = { library_hardcover = false }
G_reader_settings = {
    readSetting = function(_, key, default)
        if settings[key] == nil then settings[key] = default end
        return settings[key]
    end,
    nilOrTrue = function(_, key) return settings[key] ~= false end,
} -- luacheck: ignore
dofile(patches .. "/2-fern-library-folder.lua")
local Folder = assert(mods.fern_library_folder, "module published")

-- A Home grid of 4 × 3 tiles of 280 × 420.
local items = {
    { text = "Tides.epub", path = "/Books/Sea/Tides.epub", is_file = true },
    { text = "Late.epub", path = "/Books/Sea/Late.epub", is_file = true },
    { text = "Short pieces/", path = "/Books/Sea/Short pieces" },
}
local chooser = {
    name = "filemanager", display_mode_type = "mosaic", path = "/Books",
    inner_dimen = { w = 1264, h = 1680 }, nb_cols = 4, nb_rows = 3, item_width = 280, item_height = 420,
    item_margin = 16, ui = {},
    genItemTableFromPath = function() return items end,
    getList = function() return { 1, 2, 3 }, { 1, 2, 3, 4, 5, 6, 7, 8 } end,
}
check(Folder.open(chooser, { path = "/Books/Sea" }), "the folder opens")
local panel = chooser.ui._fern_folder
check(panel and not panel.dithered, "the panel is not dithered as a whole")
check(extracting and #extracting == 1 and extracting[1].filepath == "/Books/Sea/Late.epub",
    "the book without a cover is extracted")

-- The open queues one regional refresh, resolved after the grid is painted.
dirty = {}
panel:onShow()
local view = panel.view
local bb = setmetatable({}, { __index = function() return function() end end })
local cover_blit, corner_fills
function bb:blitFrom(_, x, y, _, _, w, h)
    cover_blit = { x = x, y = y, w = w, h = h }
end
local function countCornerFill()
    corner_fills = (corner_fills or 0) + 1
end
bb.paintRect, bb.paintRectRGB32 = countCornerFill, countCornerFill
painted_text = {}
view:paintTo(bb, 132, 200)
check(view.has_cover, "the page shows a cover")
local cover_bounds = view.items[1]._fern_bounds
check(cover_blit and cover_blit.x == cover_bounds.x and cover_blit.y == cover_bounds.y
    and cover_blit.w == cover_bounds.w and cover_blit.h == cover_bounds.h and not corner_fills,
    "the Home folder view draws the full cover without corner cutouts")
check(#dirty == 1 and dirty[1].widget == panel and type(dirty[1].kind) == "function",
    "open queues one update without a synchronous drain")
local kind, region, dither = dirty[1].kind()
check(kind == "full" and dither and region.x == BOUNDS.x and region.y == BOUNDS.y
    and region.w == BOUNDS.w and region.h == BOUNDS.h, "one full dithered update covers the panel")

-- Tile text floors.
local name_size, count_painted
for _i, t in ipairs(painted_text) do
    if t.text == "Short pieces" then name_size = t.face.size end
    if t.text == "3 folders · 8 books" then count_painted = true end
end
check(name_size and name_size >= 22, "a folder name is at least 22 px: " .. tostring(name_size))
check(not count_painted, "a count that does not fit one line at 20 px is left out")
items[3].text = "Short/"
chooser.getList = function() return {}, { 1 } end

-- A late cover: its own tile, "ui", dithered; never a full.
infos["/Books/Sea/Late.epub"] = { cover_bb = cover, has_cover = "Y" }
extracting = false
dirty = {}
local check_fn = scheduled[#scheduled]
check_fn()
check(#dirty == 1, "one refresh for the one late cover")
local kind, region, dither = dirty[1].kind()
local tile = view:screenTile(2)
check(kind == "ui" and dither == true and region.x == tile.x and region.w == tile.w and region.h == tile.h,
    "the late cover repaints its tile alone with ui")
check(view.cache["/Books/Sea/Late.epub"] == nil, "the next paint reads the new cover")

-- A page turn: the grid and the pager only.
panel.visible = true
dirty = {}
panel:repaintGrid()
check(#dirty == 1 and dirty[1].widget == panel, "a page turn queues one update")
local _, page_region = dirty[1].kind()
check(page_region.y == view:gridRect().y and page_region.y + page_region.h == BOUNDS.y + BOUNDS.h,
    "the update covers the grid and pager")

-- Ignore cover from a book's sheet while its folder is open: the tile drops its scaled cover and
-- repaints alone ("ui"); the stock action only updates Home's own list under the panel.
local tides = "/Books/Sea/Tides.epub"
view.cache = {}
view:paintTo(bb, 132, 200)
check(view.cache[tides] and view.cache[tides].bb, "the cover is cached")
dirty = {}
mods.bookinfomanager:setBookInfoProperties(tides, { ignore_cover = "Y" })
check(view.cache[tides] == nil, "an ignored cover leaves the tile's cache")
check(#dirty == 1 and dirty[1].widget == panel, "one refresh for the tile")
view:paintTo(bb, 132, 200)
local kind, region, dither = dirty[1].kind()
local tile = view:screenTile(1)
check(kind == "ui" and not dither and region.x == tile.x and region.y == tile.y and region.w == tile.w,
    "the tile repaints alone with ui, without dithering the placeholder")
check(view.cache[tides] and view.cache[tides].none, "the placeholder shows")
dirty = {}
mods.bookinfomanager:setBookInfoProperties(tides, { ignore_meta = "Y" })
check(#dirty == 0 and view.cache[tides].none, "other properties change nothing")
mods.bookinfomanager:setBookInfoProperties(tides, { ignore_cover = false, ignore_meta = false })
check(view.cache[tides] == nil and #dirty == 1, "Unignore cover brings the cover back")
view:paintTo(bb, 132, 200)
local _, _, dither_back = dirty[1].kind()
check(dither_back == true, "a cover repaints dithered, as a late cover")
-- Closed: nothing is watched any more.
panel.visible = false
dirty = {}
mods.bookinfomanager:setBookInfoProperties(tides, { ignore_cover = false })
check(#dirty == 0, "no refresh for a closed folder")
panel.visible = true

local screen = mods.device.screen
screen.getWidth, screen.getHeight = screen.getHeight, screen.getWidth
settings.library_grid_radius = 11
settings.library_grid_radius_landscape = 6
check(Folder.homeGrid(chooser).radius == 0, "legacy radius values leave book faces square")

local hidden = infos["/Books/Sea/Tides.epub"]
hidden.ignore_cover = "Y"
view.cache = {}
local book_radius, folder_radius
function bb:paintBorder(x, y, _, _, _, _, radius)
    local tile = view:screenTile(1)
    if x == tile.x and y == tile.y then book_radius = radius end
    tile = view:screenTile(3)
    if x == tile.x and y == tile.y then folder_radius = radius end
end
view:paintTo(bb, 132, 200)
local cached = view.cache["/Books/Sea/Tides.epub"]
local placeholder = cached and cached.none
check(placeholder, "an ignored cover uses a placeholder")
check(book_radius == 0 and folder_radius == view.radius and folder_radius > 0,
    "an ignored cover uses a square placeholder and the folder keeps its rounded corners")
bb.paintBorder = nil
hidden.ignore_cover = nil
panel:closed()
settings.library_hardcover = true
check(Folder.open(chooser, { path = "/Books/Sea" }), "the folder opens with Hardcover enabled")
panel = chooser.ui._fern_folder
view = panel.view
local face, board = {}, {}
function bb:blitFrom(_, x, y, _, _, w, h)
    face[#face + 1] = Geom:new{ x = x, y = y, w = w, h = h }
end
function bb:paintRectRGB32(x, y, w, h)
    board[#board + 1] = Geom:new{ x = x, y = y, w = w, h = h }
end
view:paintTo(bb, 132, 200)
local tile = view:screenTile(1)
check(#board > 0 and tile:contains(face[1]), "the first book draws its face and binding")
local owns_board = false
for _, part in ipairs(board) do
    if tile:contains(part) then
        owns_board = true
        check(part.y < face[1].y or part.x >= face[1].x + face[1].w,
            "the binding occupies the reserved space above and beside the face")
    end
end
check(owns_board and face[1].y + face[1].h == tile.y + tile.h,
    "the complete binding fits the tile with the cover resting at the bottom")

-- The native selection action uses the chooser's current list. When a floating
-- folder is up, its complete list is the one the user is acting on.
panel:closed()
for index = 1, 12 do
    items[#items + 1] = { path = "/Books/Sea/Extra" .. index .. ".epub", is_file = true }
end
setmetatable(chooser, { __index = FileChooser })
chooser.item_table = { { path = "/Books/Home.epub", is_file = true } }
local selected = { ["/Books/Already selected.epub"] = true }
chooser.ui.selected_files = selected
check(Folder.open(chooser, { path = "/Books/Sea" }), "a folder opens during selection")
panel = chooser.ui._fern_folder
panel:onShow()
check(panel.view.pages > 1, "the fixture spans multiple pages")
chooser:selectAllFilesInFolder(true)
check(not selected["/Books/Home.epub"], "Select all in a floating folder does not select Home's files")
check(selected["/Books/Already selected.epub"], "Select all keeps existing selections")
for _, item in ipairs(items) do
    check(selected[item.path] == item.is_file, "Select all uses every page and skips subfolders: " .. item.path)
end
panel:closed()
chooser:selectAllFilesInFolder(true)
check(selected["/Books/Home.epub"], "Select all on Home still uses the native chooser")

print(("PASS Fern floating folder: one regional update, late covers per tile,"
    .. " tile text floors (%d checks)"):format(checks))
