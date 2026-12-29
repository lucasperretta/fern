-- Reading progress on made-up covers at device size. Exercise the ribbon,
-- finished seal and download badges in both orientations, grayscale, Night
-- mode and several palettes, plus the Home folder view and the Home grid
-- with Hardcover, shelves and the current book.
-- For real Home tiles, stage plugins/coverbrowser.koplugin under KOBO_PATCHES
-- and set KOBO_RENDER_SHELVES to the repo's assets/home-backgrounds/.
-- Private covers: PNGs staged as <KOBO_PATCHES>/private-covers/own-N.png add
-- "private-*" pages; run those only with a private KOBO_RENDER_OUT.
-- Run with KOBO_RENDER_SCRIPT=scene-home-progress.lua and a private
-- KOBO_RENDER_OUT; KOBO_RENDER_ASSETS needs any shelf.jpg and cover.jpg.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.isColorEnabled = function() return KOBO_COLOR end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, isKobo = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = {}, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local Theme = dofile("/patches/KoboTheme.lua")
local Tile = dofile("/patches/storyteller-home/StorytellerHomeTile.lua")
local Progress = dofile("/patches/2-fern-home-progress.lua")
step("modules")

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local bad = 0
local function expect(cond, msg)
    if not cond then bad = bad + 1; print("KOBO_BAD " .. msg) end
end

-- ── Made-up covers ──────────────────────────────────────────────────────
local function rgb(hex) return BB.ColorRGB32(math.floor(hex / 65536) % 256, math.floor(hex / 256) % 256, hex % 256, 255) end
local function fill(bb, c) bb:paintRectRGB32(0, 0, bb:getWidth(), bb:getHeight(), c) end
local KINDS = {
    stripes = { title = "Red Weather", light = false, paint = function(bb, w, h)
        fill(bb, rgb(0xD62228))
        for i = -h, w, 24 do
            for y = 0, h - 1 do
                local x = i + (h - y)
                if x >= 0 and x < w then bb:paintRectRGB32(x, y, math.min(12, w - x), 1, rgb(0xFAD014)) end
            end
        end
        bb:paintRectRGB32(0, h - math.floor(h * 0.16), w, math.floor(h * 0.16), rgb(0xFAD014))
    end },
    navy = { title = "Night Navy", light = true, paint = function(bb) fill(bb, rgb(0x121A38)) end },
    paper = { title = "Paper Lantern", light = false, paint = function(bb) fill(bb, rgb(0xF6F4EE)) end },
    busy = { title = "Busy Streets", light = true, paint = function(bb, w, h)
        local seed = 7
        local function rand(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n end
        for y = 0, h - 1, 2 do
            for x = 0, w - 1, 2 do
                bb:paintRectRGB32(x, y, 2, 2, BB.ColorRGB32(60 + rand(150), 60 + rand(150), 60 + rand(150), 255))
            end
        end
        for _ = 1, 30 do
            local c = BB.ColorRGB32(rand(256), rand(256), rand(256), 255)
            local cx, cy, r = rand(w), rand(h), 6 + rand(24)
            for dy = -r, r do
                local dx = math.floor(math.sqrt(r * r - dy * dy))
                local y = cy + dy
                if y >= 0 and y < h then
                    local x0, x1 = math.max(0, cx - dx), math.min(w - 1, cx + dx)
                    if x1 >= x0 then bb:paintRectRGB32(x0, y, x1 - x0 + 1, 1, c) end
                end
            end
        end
    end },
    green = { title = "Moss and Stone", light = true, paint = function(bb) fill(bb, rgb(0x1E5F44)) end },
    mint = { title = "Pale Mint", light = false, paint = function(bb) fill(bb, rgb(0xCFE3D6)) end },
    rainbow = { title = "Spectrum", light = false, paint = function(bb, w, h)
        local bands = { 0xE53935, 0xFB8C00, 0xFDD835, 0x43A047, 0x1E88E5, 0x8E24AA }
        local bh = math.ceil(h / #bands)
        for i, c in ipairs(bands) do bb:paintRectRGB32(0, (i - 1) * bh, w, bh, rgb(c)) end
    end },
    gray = { title = "Grey Harbour", light = true, paint = function(bb) fill(bb, rgb(0x808080)) end },
}
local SET1 = { "stripes", "navy", "paper", "busy" }
local SET2 = { "green", "mint", "rainbow", "gray" }
local function title(bb, w, h, kind)
    local fg = kind.light and BB.COLOR_WHITE or BB.COLOR_BLACK
    local name = TextWidget:new{ text = kind.title, face = Font:getFace("cfont", math.floor(w / 16)), bold = true,
        fgcolor = fg, max_width = w - 24 }
    local top = math.floor(h * 0.55)
    name:paintTo(bb, 12, top)
    TextWidget:new{ text = "A. N. Author", face = Font:getFace("cfont", math.floor(w / 22)), fgcolor = fg }
        :paintTo(bb, 12, top + name:getSize().h + 4)
end
local cover_cache = {}
local function cover(id, w, h)
    local key = id .. ":" .. w .. "x" .. h
    if not cover_cache[key] then
        local bb = BB.new(w, h, BB.TYPE_BBRGB32)
        KINDS[id].paint(bb, w, h)
        title(bb, w, h, KINDS[id])
        cover_cache[key] = bb
    end
    return cover_cache[key]
end

-- ── Settings ────────────────────────────────────────────────────────────
local function use(enabled)
    G_reader_settings:saveSetting(Progress.SETTING, enabled)
end
local RADIUS = screen:scaleBySize(4)
step("Home corner radius scaleBySize(4) = " .. RADIUS)
-- The cover grid patch's roundCover: paper into each corner, row by row.
local function roundCorners(bb, x, y, w, h, r, paper)
    r = math.min(r, math.floor(math.min(w, h) / 2))
    for row = 0, r - 1 do
        local dy = r - row - 0.5
        local inset = math.floor(r - math.sqrt(r * r - dy * dy) + 0.5)
        if inset > 0 then
            bb:paintRect(x, y + row, inset, 1, paper)
            bb:paintRect(x + w - inset, y + row, inset, 1, paper)
            bb:paintRect(x, y + h - row - 1, inset, 1, paper)
            bb:paintRect(x + w - inset, y + h - row - 1, inset, 1, paper)
        end
    end
end
local LEVELS = {
    { part = 0, done = false }, { part = 0.05, done = false }, { part = 0.5, done = false },
    { part = 0.95, done = false }, { part = 1, done = true },
}
local LEVEL_TEXT = "columns: 0 %, 5 %, 50 %, 95 %, finished"

-- ── Pages ───────────────────────────────────────────────────────────────
local GRIDS = {
    ["5x4"] = { cols = 5, rows = 4, w = 212, h = 318, left = 42, gap = 30, top = 144, pitch = 358 },
    ["4x3"] = { cols = 4, rows = 3, w = 286, h = 429, left = 34, gap = 17, top = 144, pitch = 469 },
    ["land"] = { cols = 5, rows = 2, w = 308, h = 462, left = 34, gap = 17, top = 144, pitch = 512 },
}
local function header(g, label)
    TextWidget:new{ text = "Home", face = Font:getFace("cfont", 26), bold = true }:paintTo(screen.bb, g.left, 14)
    TextWidget:new{ text = label, face = Font:getFace("cfont", 15), max_width = W - 2 * g.left }
        :paintTo(screen.bb, g.left, 74)
    screen.bb:paintRect(0, 118, W, 2, BB.COLOR_GRAY)
end
local function checkMarks(name, box, bounds, progress, radius, lift)
    if not Progress.active() then
        expect(not box, name .. " drew a ribbon while off")
        return
    end
    local inset = box and bounds.x + bounds.w - box.x - box.w
    expect(box and box.x >= bounds.x and box.y == bounds.y - (lift or 0)
        and inset >= 0 and inset <= (radius or 0) and box.h <= bounds.h, name .. " ribbon must fit at the top right")
    expect(box and box.text == Progress.label(progress) and (not not box.check) == progress.done,
        name .. " must show the percentage or finished seal")
end
-- cells(i) returns the cover id, the progress (nil: none) and the badge state (nil: none).
-- radius: the covers' corner rounding (default Home's, 0 for square covers).
local function page(name, label, grid_id, cells, radius)
    local g = GRIDS[grid_id]
    radius = radius or RADIUS
    local night = screen.night_mode
    if night then screen.bb:setInverse(1) end
    screen.bb:fill(BB.COLOR_WHITE)
    header(g, label)
    for i = 1, g.cols * g.rows do
        local id, progress, badge = cells(i)
        if id then
            local col, row = (i - 1) % g.cols, math.floor((i - 1) / g.cols)
            local x, y = g.left + col * (g.w + g.gap), g.top + row * g.pitch
            local art = type(id) == "string" and cover(id, g.w, g.h) or id
            screen.bb:blitFrom(art, x, y, 0, 0, g.w, g.h)
            -- ImageWidget keeps a cover's own colors at night (original_in_nightmode).
            if night then screen.bb:invertRect(x, y, g.w, g.h) end
            if radius > 0 then roundCorners(screen.bb, x, y, g.w, g.h, radius, BB.COLOR_WHITE) end
            local bounds = { x = x, y = y, w = g.w, h = g.h }
            if badge then
                local box
                Tile.paintBadge({ entry = { storyteller_book = {}, storyteller_uuid = "b" .. i },
                    _storyteller_frame = { dimen = bounds } },
                    { downloadBadge = function() return badge ~= "idle" and badge or nil end,
                      recordBadge = function(_, _, b) box = b end }, screen.bb)
                expect(box ~= nil, name .. ": badge painted on cover " .. i)
            end
            if progress then
                local drawn = Progress.paint(screen.bb, bounds, progress, { radius = radius })
                checkMarks(name .. " cover " .. i, drawn, bounds, progress, radius)
            end
        end
    end
    if night then screen.bb:setInverse(0) end
    emit(name)
end
local function grid(set)
    return function(i)
        local row, col = math.floor((i - 1) / 5) + 1, (i - 1) % 5 + 1
        return set[row], LEVELS[col]
    end
end
use(false)
page("progress-off", "Reading progress off", "5x4", grid(SET1))
use(true)
for i, set in ipairs({ SET1, SET2 }) do
    page("progress-set" .. i, "Reading progress · " .. LEVEL_TEXT, "5x4", grid(set))
    page("progress-set" .. i .. "-r0", "Square covers · " .. LEVEL_TEXT, "5x4", grid(set), 0)
end
page("progress-r18", "Corner rounding 18 · " .. LEVEL_TEXT, "5x4", grid(SET1), screen:scaleBySize(18))

-- Grayscale: an 8-bit screen, color rendering off.
KOBO_COLOR = false
local color_bb = screen.bb
screen.bb = BB.new(W, H, BB.TYPE_BB8)
page("progress-gray", "Grayscale", "5x4", grid(SET1))
screen.bb:free()
screen.bb = color_bb
KOBO_COLOR = true

-- Night: painted inverted, saved with the inverse flag cleared (what the screen shows).
screen.night_mode = true
Theme.invalidate()
page("progress-night", "Night mode", "5x4", grid(SET2))
KOBO_COLOR = false
screen.bb = BB.new(W, H, BB.TYPE_BB8)
page("progress-night-gray", "Night mode in grayscale", "5x4", grid(SET1))
screen.bb:free()
screen.bb = color_bb
KOBO_COLOR = true
screen.night_mode = false
Theme.invalidate()

-- The code-default 4 x 3 grid.
local FOUR = { { part = 0, done = false }, { part = 0.05, done = false }, { part = 0.5, done = false }, { part = 1, done = true } }
local function four(set)
    return function(i)
        local row, col = math.floor((i - 1) / 4) + 1, (i - 1) % 4 + 1
        return set[row], FOUR[col]
    end
end
page("progress-4x3", "4 × 3 · 0 %, 5 %, 50 %, finished", "4x3", four({ "stripes", "paper", "green" }))

-- Landscape: a 1680 x 1264 screen, the 5 x 2 grid.
W, H = 1680, 1264
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
step("landscape scaleBySize(16) = " .. screen:scaleBySize(16))
page("progress-landscape", "Landscape · " .. LEVEL_TEXT, "land",
    function(i) return ({ "stripes", "paper" })[math.floor((i - 1) / 5) + 1], LEVELS[(i - 1) % 5 + 1] end)
screen.night_mode = true
Theme.invalidate()
page("progress-landscape-night", "Landscape in Night mode · " .. LEVEL_TEXT, "land",
    function(i) return ({ "navy", "rainbow" })[math.floor((i - 1) / 5) + 1], LEVELS[(i - 1) % 5 + 1] end)
screen.night_mode = false
Theme.invalidate()
screen.bb:free()
screen.bb = color_bb
W, H = 1264, 1680

-- Next to download badges: remote books (idle, queued, 40 %) beside opened local books.
local MIXED = {
    { "stripes", nil, "idle" }, { "navy", LEVELS[3] }, { "paper", nil, true }, { "busy", LEVELS[4] }, { "green", nil, "40%" },
    { "mint", LEVELS[2] }, { "rainbow", nil, "75%" }, { "gray", LEVELS[5] }, { "stripes", LEVELS[3] }, { "navy", nil, "idle" },
    { "paper", LEVELS[4] }, { "busy", nil, "12M" }, { "green", LEVELS[3] }, { "mint", nil, "idle" }, { "rainbow", LEVELS[1] },
    { "gray", nil, "8%" }, { "stripes", nil, "idle" }, { "navy", LEVELS[5] }, { "paper", nil, true }, { "busy", LEVELS[2] },
}
local function mixed(i) local c = MIXED[i]; return c[1], c[2], c[3] end
page("progress-with-badges", "Reading progress next to download badges", "5x4", mixed)
for _, palette in ipairs({ "sage", "berry", "sky", "ochre" }) do
    Theme.set("palette", palette)
    Theme.invalidate()
    page("progress-palette-" .. palette, "Reading progress · " .. palette, "5x4", grid(SET1))
end
Theme.set("palette", "berry")
screen.night_mode = true
Theme.invalidate()
page("progress-palette-berry-night", "Berry in Night mode", "5x4", grid(SET1))
screen.night_mode = false
Theme.reset()
Theme.invalidate()

-- Home folder view through the folder patch's Grid.
local covers_by_path = {}
package.loaded.bookinfomanager = {
    getBookInfo = function(_, path) return { cover_bb = covers_by_path[path] } end,
}
local loaded, Folder = pcall(dofile, "/patches/2-fern-library-folder.lua")
local Grid = loaded and type(Folder) == "table" and Folder.open and Progress._upvalue(Folder.open, "Grid", 1)
expect(Grid ~= nil, "the folder patch's Grid is reachable: " .. tostring(loaded and "" or Folder))
if Grid then
    Progress.hookGrid(Grid)
    local s = 0.7
    local home = { cols = 5, rows = 4, iw = 212, ih = 318, gap = 30, row_gap = 40, left = 42, top = 20,
        w = W, h = 4 * 358 + 20, radius = 9, tolerance = 12 }
    local function folderPage(name, label, ids)
        local items = {}
        for i = 1, 20 do
            local id = ids[math.floor((i - 1) / 5) + 1]
            local path = "/tmp/folder-book-" .. i .. ".epub"
            covers_by_path[path] = cover(id, 212, 318)
            items[i] = { is_file = true, path = path, text = KINDS[id].title, _fern_progress = LEVELS[(i - 1) % 5 + 1] }
        end
        local view = Grid:new{
            width = W, height = math.floor(home.h * s), pager_h = 0, grid = home, s = s,
            ox = math.floor((W - W * s) / 2), oy = 0,
            tw = math.floor(home.iw * s), th = math.floor(home.ih * s), radius = math.floor(home.radius * s + 0.5),
            unit = 2, items = items, page = 1, pages = 1, manager = {},
            colors = { paper = BB.COLOR_WHITE, edge = BB.Color8(0x99), ink = BB.COLOR_BLACK, muted = BB.Color8(0x66) },
        }
        screen.bb:fill(BB.COLOR_WHITE)
        header({ left = 42 }, label)
        view:paintTo(screen.bb, 0, 150)
        view:free()
        emit(name)
    end
    folderPage("progress-folder", "Home folder view · " .. LEVEL_TEXT, SET1)
end

-- ── Home through the real tile hook ────────────────────────────────────
-- The stock MosaicMenuItem with the cover grid patch's update and paint
-- (fitted, rounded covers sitting on the shelf's ledges) and this patch's
-- hook on its paintTo; the marks' bounds come from the tile's own widgets.
local function realHome()
    local source = io.open("/patches/coverbrowser.koplugin/mosaicmenu.lua", "r")
    if not source then
        step("home-real skipped: stage plugins/coverbrowser.koplugin under KOBO_PATCHES")
        return
    end
    source:close()
    package.path = "/patches/coverbrowser.koplugin/?.lua;" .. package.path
    local Geom = require("ui/geometry")
    local BookList = require("ui/widget/booklist")
    local userpatch = require("userpatch")
    G_reader_settings:saveSetting("home_dir", "/home")
    local art_by_path = {}
    package.loaded.bookinfomanager = {
        getBookInfo = function(_, path)
            local art = art_by_path[path]
            if not art then return nil end
            return { cover_fetched = true, has_cover = true, cover_bb = art:copy(), cover_w = art:getWidth(),
                cover_h = art:getHeight(), title = path }
        end,
        getCachedCoverSize = function(w, h, max_w, max_h)
            local s = math.min(max_w / w, max_h / h)
            return math.floor(w * s + 0.5), math.floor(h * s + 0.5), s
        end,
        isCachedCoverInvalid = function() return false end,
        getSetting = function() return nil end,
        saveSetting = function() end,
        isExtractingInBackground = function() return false end,
        extractInBackground = function() return false end,
    }
    -- The cover grid patch's plugin hook first, then this patch's, as at startup.
    local hooks, register = {}, userpatch.registerPatchPluginFunc
    userpatch.registerPatchPluginFunc = function(name, fn) if name == "coverbrowser" then hooks[#hooks + 1] = fn end end
    local grid_ok, grid_err = pcall(dofile, "/patches/2-clean-library-grid.lua")
    userpatch.registerPatchPluginFunc = register
    expect(grid_ok, "home-real: the cover grid patch loads: " .. tostring(grid_err))
    if not grid_ok then return end
    local plugin = { name = "coverbrowser", addToMainMenu = function() end }
    for _, fn in ipairs(hooks) do
        local ok, e = pcall(fn, plugin)
        expect(ok, "home-real: the cover grid patch's hook runs: " .. tostring(e))
    end
    Progress.install(plugin)
    local CoverGrid = require("mosaicmenu")
    local Item = Progress._upvalue(CoverGrid._updateItemsBuildUI, "MosaicMenuItem", 3)
    expect(Item and Item._fern_progress_hooked, "home-real: the tile class carries the progress hook")
    if not Item then return end
    local Shelves = package.loaded.kobo_library_shelves
    local last
    local paint = Progress.paint
    Progress.paint = function(bb, bounds, progress, options)
        local drawn = paint(bb, bounds, progress, options)
        last = { bounds = bounds, drawn = drawn, radius = options and options.radius,
            square_bottom_right = options and options.square_bottom_right,
            rise = options and options.hardcover_rise }
        return drawn
    end
    local TOP, FOOT = 120, 110
    local KINDS4 = { "stripes", "navy", "paper", "busy", "green", "mint", "rainbow", "gray" }
    local function home(name, label, opts)
        G_reader_settings:saveSetting("library_home_background", "off")
        G_reader_settings:saveSetting("library_show_shelves", opts.shelf == true)
        G_reader_settings:saveSetting("library_shelf_style", "shelf-wood")
        G_reader_settings:saveSetting("library_hardcover", opts.hardcover == true)
        G_reader_settings:saveSetting("library_grid_radius", opts.radius)
        G_reader_settings:saveSetting("library_grid_gap", opts.gap or 8)
        local cols, rows = opts.current and 4 or 5, opts.current and 3 or 4
        local chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/home",
            inner_dimen = Geom:new{ w = W, h = H - TOP - FOOT },
            nb_cols_portrait = cols, nb_rows_portrait = rows, item_table = {},
            getBookInfo = BookList.getBookInfo, ui = {}, show_parent = {}, page = 1 }
        local count = opts.current and 1 + cols * (rows - 1) or cols * rows
        for tile = 1, count do
            local i = opts.current and tile > 1 and tile + cols - 1 or tile
            chooser.item_table[tile] = { is_file = true, path = "/home/book-" .. i .. ".epub", text = "Book " .. i }
        end
        CoverGrid._recalculateDimen(chooser)
        if opts.current then
            chooser._fern_current_entry = chooser.item_table[1]
            chooser._fern_current_entry.title, chooser._fern_current_entry.author = "The River", "A. Reader"
        end
        local binding = chooser._fern_hardcover
        expect((binding ~= nil) == (opts.hardcover == true), name .. ": Hardcover matches the setting")
        local front, spine
        if binding then
            front = binding.front
            binding.front = function(bb, x, y, w, h, dx, dy, ...)
                spine = { x = x, y = y, w = w, h = h, dx = dx, dy = dy }
                return front(bb, x, y, w, h, dx, dy, ...)
            end
        end
        screen.bb:fill(BB.COLOR_WHITE)
        header({ left = 42 }, label)
        if Shelves then Shelves.paint(chooser, screen.bb, 0, TOP) end
        local layer = chooser._library_background
        if opts.shelf then expect(layer and layer.ledge, name .. ": the shelf art loaded") end
        local iw, ih, row_gap = chooser.item_width, chooser.item_height, chooser._library_row_gap
        local gap = chooser.item_margin
        local top = TOP + (opts.current and chooser._fern_current_top or chooser._library_grid_top)
        for tile = 1, count do
            local current = opts.current and tile == 1
            local i = opts.current and not current and tile + cols - 1 or tile
            local row, col = math.floor((i - 1) / cols), (i - 1) % cols
            local tw, th = iw, ih
            local x = chooser._library_grid_left + col * (iw + gap)
            local y = top + row * (ih + row_gap)
            if current then
                x = chooser._fern_current_left
                tw, th = W - 2 * x, chooser._fern_current_height
            elseif opts.current then
                y = y + chooser._fern_current_height - ih
            end
            local path = "/home/book-" .. i .. ".epub"
            -- opts.kinds: one cover kind per row, opts.col_kinds per column (else
            -- the eight kinds in turn); opts.palettes: one Fern palette per row.
            local kind = (opts.kinds and opts.kinds[row + 1]) or (opts.col_kinds and opts.col_kinds[col + 1])
                or KINDS4[(i - 1) % #KINDS4 + 1]
            if opts.palettes then
                Theme.set("palette", opts.palettes[row + 1])
                Theme.invalidate()
            end
            art_by_path[path] = cover(kind, 212, 318)
            local level = current and LEVELS[3] or LEVELS[(i - 1) % 5 + 1]
            BookList.book_info_cache[path] = { been_opened = true, percent_finished = level.part,
                status = level.done and "complete" or "reading" }
            local entry = chooser.item_table[tile]
            local item = Item:new{ entry = entry, text = entry.text,
                menu = chooser, dimen = Geom:new{ w = tw, h = th }, width = tw, height = th, do_cover_image = true }
            last, spine = nil, nil
            item:paintTo(screen.bb, x, y)
            if current then expect(item._fern_current_painted, name .. " current book must paint") end
            local d = last and last.drawn
            expect(d ~= nil, name .. " tile " .. i .. ": the hook painted marks")
            if d then
                local b = last.bounds
                expect(b.x >= x and b.x + b.w <= x + tw and b.y >= y and b.y + b.h <= y + th,
                    name .. " tile " .. i .. ": the marks' bounds are the tile's cover")
                expect(last.radius == nil and last.square_bottom_right == nil,
                    name .. ": the Home tile passes no corner options to the ribbon")
                if binding then
                    expect(spine and spine.x == b.x and spine.y == b.y and spine.w == b.w and spine.h == b.h
                        and spine.dx > 0 and spine.dy > 0, name .. ": the spine and ribbon use the same cover")
                end
                local rise = spine and spine.dy
                expect(last.rise == rise, name .. ": the ribbon uses the Hardcover rise")
                local lift = rise and math.min(b.y, rise, math.floor(screen:scaleBySize(1000) * 3 / 2107 + 0.5))
                checkMarks(name .. " tile " .. i, d, b, level, 0, lift)
            end
            item:free()
        end
        step(name .. ": row gap " .. row_gap .. ", tile " .. iw .. " x " .. ih)
        if binding then binding.front = front end
        if layer then
            if layer.image then layer.image:free() end
            if layer.ledge then layer.ledge:free() end
        end
        emit(name)
    end
    G_reader_settings:delSetting(Progress.SETTING)
    home("progress-home-current", "Current book and rounded Hardcover covers",
        { current = true, hardcover = true, shelf = true, radius = 18 })
    for _, radius in ipairs({ 0, 4, 18 }) do
        home("progress-home-real-shelf-r" .. radius, "Wood shelves · " .. LEVEL_TEXT,
            { shelf = true, radius = radius, kinds = { "navy", "paper", "gray", "green" } })
        home("progress-home-real-r" .. radius, "Plain · " .. LEVEL_TEXT, { radius = radius })
    end
    local MIX5 = { "navy", "paper", "gray", "busy", "mint" }
    home("progress-home-real-shelf-palettes-1", "Wood shelves · ink per palette · sage, cherry, "
        .. "walnut, terracotta; covers: navy, paper, gray, busy, mint at " .. LEVEL_TEXT,
        { shelf = true, radius = 4, col_kinds = MIX5, palettes = { "sage", "cherry", "walnut", "terracotta" } })
    home("progress-home-real-shelf-palettes-2", "Wood shelves · ink per palette · oak, indigo, "
        .. "ochre, berry; covers: navy, paper, gray, busy, mint at " .. LEVEL_TEXT,
        { shelf = true, radius = 4, col_kinds = MIX5, palettes = { "oak", "indigo", "ochre", "berry" } })
    Theme.reset()
    Theme.invalidate()
    home("progress-home-real-gap0", "Real tiles with zero cover spacing", { radius = 4, gap = 0 })
    Progress.paint = paint
    G_reader_settings:delSetting("library_home_background")
    G_reader_settings:delSetting("library_show_shelves")
    G_reader_settings:delSetting("library_shelf_style")
    G_reader_settings:delSetting("library_hardcover")
    G_reader_settings:delSetting("library_grid_gap")
    G_reader_settings:delSetting("library_grid_radius")
end
local real_ok, real_err = pcall(realHome)
expect(real_ok, "home-real: " .. tostring(real_err))

-- ── Private covers (only with a private KOBO_RENDER_OUT) ────────────────
local own = {}
for i = 1, 7 do
    local f = io.open("/patches/private-covers/own-" .. i .. ".png", "rb")
    if f then
        f:close()
        local ok, img = pcall(function()
            return require("ui/renderimage"):renderImageFile("/patches/private-covers/own-" .. i .. ".png", false)
        end)
        if ok and img then own[#own + 1] = img end
    end
end
if #own > 0 then
    step("private covers: " .. #own)
    local OWN_LEVELS = { { part = 0.5, done = false }, { part = 1, done = true }, { part = 0.05, done = false } }
    local function ownCells(i)
        local c = own[(i - 1) % #own + 1]
        local level = OWN_LEVELS[math.floor((i - 1) / #own) + 1]
        if not level then return end
        local art = BB.new(212, 318, BB.TYPE_BBRGB32)
        art:blitFrom(c, 0, 0, 0, 0, math.min(212, c:getWidth()), math.min(318, c:getHeight()))
        return art, level
    end
    local function privatePages(suffix, label)
        page("private-ribbon" .. suffix, label, "5x4", ownCells)
    end
    privatePages("", "own covers, colour")
    for _, palette in ipairs({ "berry", "indigo", "ochre" }) do
        Theme.set("palette", palette)
        Theme.invalidate()
        privatePages("-palette-" .. palette, "Own covers · " .. palette)
    end
    Theme.reset()
    Theme.invalidate()
    KOBO_COLOR = false
    screen.bb = BB.new(W, H, BB.TYPE_BB8)
    privatePages("-gray", "own covers, grayscale")
    screen.bb:free()
    screen.bb = color_bb
    KOBO_COLOR = true
    screen.night_mode = true
    Theme.invalidate()
    privatePages("-night", "own covers, night")
    screen.night_mode = false
    Theme.invalidate()
end

step("KOBO_BAD count " .. bad)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
