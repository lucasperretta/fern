-- Render scene: Home's reading-progress marks (R70, patches/2-fern-home-progress.lua)
-- on made-up covers at device size (1264 x 1680). Most pages lay Home's grid
-- out here (5 x 4: 212 x 318 covers; the code-default 4 x 3: 286 x 429;
-- landscape 5 x 2: 308 x 462), round the covers' corners as Home does
-- (library_grid_radius 4, or 0 on the "-r0" pages) and give each cover the
-- patch's real M.paint, as the Home tile hook calls it. The "home-real"
-- pages go through the real thing: the stock cover browser's MosaicMenuItem
-- (stage plugins/coverbrowser.koplugin under KOBO_PATCHES) with the cover
-- grid patch and this patch's hook on it, over the real shelf painter
-- (library_home_background = "shelf-wood-roomy"; set KOBO_RENDER_SHELVES to
-- the repo's assets/home-backgrounds/). The floating Home folder's tiles are
-- drawn by the folder patch's real Grid at a folder scale of 0.7, with the
-- progress hook installed on it. The "home-real-A-shelf" pages show bar A
-- alone on the wood shelf over dark, light and mid covers, and with the
-- fill following eight Fern palettes (one per row).
-- Private covers: PNGs staged as <KOBO_PATCHES>/private-covers/own-N.png add
-- "private-*" pages; run those only with a private KOBO_RENDER_OUT.
-- Each page shows four kinds of cover (rows) at 0 %, 5 %, 50 %, 95 % and
-- finished (columns): colourful, dark, near-white and busy covers on one
-- set, green, pale mint, rainbow and mid gray on the other. Pages: bar A,
-- bar B, the percentage alone and with each bar, in color, grayscale
-- (8-bit screen) and night, landscape, the 4 x 3 grid, folder tiles, next
-- to download badges, and with the colors following other Fern palettes.
-- Covers are flat colors, stripes, bands and noise with made-up titles: no
-- real book art. It checks every mark stays inside its cover (bar A in the
-- gap under it) and away from the badge, and prints KOBO_BAD for a failure.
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
local function use(bar, bubble, colors)
    G_reader_settings:saveSetting(Progress.BAR_SETTING, bar or "off")
    G_reader_settings:saveSetting(Progress.BUBBLE_SETTING, bubble and true or false)
    -- The default follows the palette (Sage by default: the badge greens).
    if colors then G_reader_settings:saveSetting(Progress.COLORS_SETTING, colors)
    else G_reader_settings:delSetting(Progress.COLORS_SETTING) end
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
local function checkMarks(name, drawn, b, g)
    if not drawn then return end
    if drawn.under then
        local u = drawn.under
        expect(u.x == b.x and u.w == b.w and u.y == b.y + b.h, name .. ": bar A touches the cover's bottom edge")
        expect(u.y + u.h <= b.y + b.h + (g.pitch - g.h), name .. ": bar A stays in the gap under its cover")
        expect(u.r >= 0 and u.y - u.r >= b.y, name .. ": bar A's corner work stays on the cover's corners")
    end
    for _, key in ipairs({ "inside", "bubble" }) do
        local l = drawn[key]
        if l then
            expect(l.x >= b.x and l.y >= b.y and l.x + l.w <= b.x + b.w and l.y + l.h <= b.y + b.h,
                name .. ": " .. key .. " inside its cover")
        end
    end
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
                local drawn = Progress.paint(screen.bb, bounds, progress, { room = g.pitch - g.h, radius = radius })
                checkMarks(name .. " cover " .. i, drawn, bounds, g)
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
local STYLES = {
    { id = "A", bar = "under", label = "bar A, under the cover" },
    { id = "B", bar = "inside", label = "bar B, inside the cover" },
    { id = "pct", bubble = true, label = "percentage alone" },
    { id = "A-pct", bar = "under", bubble = true, label = "bar A with the percentage" },
    { id = "B-pct", bar = "inside", bubble = true, label = "bar B with the percentage" },
}

-- Settings off: nothing at all.
use("off", false)
page("progress-off", "both settings off (the default): no marks; " .. LEVEL_TEXT, "5x4", grid(SET1))

for _, s in ipairs(STYLES) do
    use(s.bar, s.bubble)
    page("progress-" .. s.id .. "-set1", s.label .. "; " .. LEVEL_TEXT, "5x4", grid(SET1))
    page("progress-" .. s.id .. "-set2", s.label .. "; " .. LEVEL_TEXT, "5x4", grid(SET2))
end
-- Square covers (library_grid_radius 0).
use("under", true)
page("progress-A-pct-set1-r0", "square covers (radius 0): bar A with the percentage; " .. LEVEL_TEXT, "5x4", grid(SET1), 0)
page("progress-A-pct-set2-r0", "square covers (radius 0): bar A with the percentage; " .. LEVEL_TEXT, "5x4", grid(SET2), 0)


-- Grayscale: an 8-bit screen, color rendering off.
KOBO_COLOR = false
local color_bb = screen.bb
screen.bb = BB.new(W, H, BB.TYPE_BB8)
for _, s in ipairs({ STYLES[1], STYLES[5] }) do
    use(s.bar, s.bubble)
    page("progress-" .. s.id .. "-set1-gray", "grayscale (8-bit screen): " .. s.label, "5x4", grid(SET1))
    page("progress-" .. s.id .. "-set2-gray", "grayscale (8-bit screen): " .. s.label, "5x4", grid(SET2))
end
screen.bb:free()
screen.bb = color_bb
KOBO_COLOR = true

-- Night: painted inverted, saved with the inverse flag cleared (what the screen shows).
screen.night_mode = true
Theme.invalidate()
for _, s in ipairs({ STYLES[1], STYLES[5] }) do
    use(s.bar, s.bubble)
    page("progress-" .. s.id .. "-set1-night", "night mode: " .. s.label, "5x4", grid(SET1))
    page("progress-" .. s.id .. "-set2-night", "night mode: " .. s.label, "5x4", grid(SET2))
end
KOBO_COLOR = false
screen.bb = BB.new(W, H, BB.TYPE_BB8)
use("inside", true)
page("progress-B-pct-set1-night-gray", "night mode, grayscale: bar B with the percentage", "5x4", grid(SET1))
use("under", true)
page("progress-A-pct-set1-night-gray", "night mode, grayscale: bar A with the percentage", "5x4", grid(SET1))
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
use("under", true)
page("progress-A-pct-4x3", "4 x 3 grid: bar A with the percentage; columns: 0 %, 5 %, 50 %, finished", "4x3",
    four({ "stripes", "paper", "green" }))
use("inside", true)
page("progress-B-pct-4x3", "4 x 3 grid: bar B with the percentage; columns: 0 %, 5 %, 50 %, finished", "4x3",
    four({ "busy", "navy", "mint" }))

-- Landscape: a 1680 x 1264 screen, the 5 x 2 grid.
W, H = 1680, 1264
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
step("landscape scaleBySize(16) = " .. screen:scaleBySize(16))
use("under", true)
page("progress-A-pct-landscape", "landscape 5 x 2: bar A with the percentage; " .. LEVEL_TEXT, "land",
    function(i) return ({ "stripes", "paper" })[math.floor((i - 1) / 5) + 1], LEVELS[(i - 1) % 5 + 1] end)
use("inside", true)
page("progress-B-pct-landscape", "landscape 5 x 2: bar B with the percentage; " .. LEVEL_TEXT, "land",
    function(i) return ({ "busy", "green" })[math.floor((i - 1) / 5) + 1], LEVELS[(i - 1) % 5 + 1] end)
screen.night_mode = true
Theme.invalidate()
page("progress-B-pct-landscape-night", "landscape, night: bar B with the percentage; " .. LEVEL_TEXT, "land",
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
use("inside", true)
page("progress-B-pct-with-badges", "bar B with the percentage next to download badges (remote books)", "5x4", mixed)
use("under", true)
page("progress-A-pct-with-badges", "bar A with the percentage next to download badges (remote books)", "5x4", mixed)

-- Colors following the Fern palette (fern_home_progress_colors = "palette").
for _, palette in ipairs({ "sage", "berry", "sky", "ochre" }) do
    Theme.set("palette", palette)
    Theme.invalidate()
    use("inside", true, "palette")
    page("progress-B-pct-palette-" .. palette, "colors follow the palette (" .. palette .. "): bar B with the percentage", "5x4", grid(SET1))
    use("under", true, "palette")
    page("progress-A-pct-palette-" .. palette, "colors follow the palette (" .. palette .. "): bar A with the percentage", "5x4", grid(SET2))
end
Theme.set("palette", "berry")
screen.night_mode = true
Theme.invalidate()
use("inside", true, "palette")
page("progress-B-pct-palette-berry-night", "colors follow the palette (berry), night: bar B with the percentage", "5x4", grid(SET1))
screen.night_mode = false
Theme.reset()
Theme.invalidate()

-- The floating Home folder's tiles: the folder patch's real Grid, hooked.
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
    use("under", true)
    folderPage("progress-A-pct-folder", "floating Home folder tiles (scale 0.7): bar A with the percentage; " .. LEVEL_TEXT, SET1)
    use("inside", true)
    folderPage("progress-B-pct-folder", "floating Home folder tiles (scale 0.7): bar B with the percentage; " .. LEVEL_TEXT, SET2)
end

-- ── Home through the real tile hook ────────────────────────────────────
-- The stock MosaicMenuItem with the cover grid patch's update and paint
-- (fitted, rounded covers sitting on the shelf's ledges) and this patch's
-- hook on its paintTo; the marks' bounds come from the tile's own widgets.
local function realHome()
    if not io.open("/patches/coverbrowser.koplugin/mosaicmenu.lua", "r") then
        step("home-real skipped: stage plugins/coverbrowser.koplugin under KOBO_PATCHES")
        return
    end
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
    local mosaic = require("mosaicmenu")
    local Item = Progress._upvalue(mosaic._updateItemsBuildUI, "MosaicMenuItem", 3)
    expect(Item and Item._fern_progress_hooked, "home-real: the tile class carries the progress hook")
    if not Item then return end
    local Shelves = package.loaded.kobo_library_shelves
    local last
    local paint = Progress.paint
    Progress.paint = function(bb, bounds, progress, opts)
        local drawn = paint(bb, bounds, progress, opts)
        last = { bounds = bounds, drawn = drawn, opts = opts }
        return drawn
    end
    local TOP, FOOT = 120, 110
    local KINDS4 = { "stripes", "navy", "paper", "busy", "green", "mint", "rainbow", "gray" }
    local function home(name, label, opts)
        G_reader_settings:saveSetting("library_home_background", opts.shelf or "off")
        G_reader_settings:saveSetting("library_grid_radius", opts.radius)
        local chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/home",
            inner_dimen = Geom:new{ w = W, h = H - TOP - FOOT }, others_height = 0, nb_cols = 5, nb_rows = 4,
            getBookInfo = BookList.getBookInfo, ui = {}, show_parent = {}, page = 1 }
        -- 2-clean-library-grid.lua _recalculateDimen's arithmetic, then the
        -- progress patch's wrapper (room for bar A under every row).
        local cols, rows = 5, 4
        local gap = screen:scaleBySize(opts.gap or 8)
        local margin, clear = screen:scaleBySize(16), screen:scaleBySize(12)
        local width, height = chooser.inner_dimen.w, chooser.inner_dimen.h
        local ledge
        if opts.shelf then
            local available = math.floor((height - 2 * clear - rows) / (2 * rows - 1))
            ledge = math.max(0, math.min(screen:scaleBySize(12), gap + 2, available))
        end
        chooser._library_shelf_ledge_height = ledge
        chooser.item_margin, chooser._library_row_gap = gap, ledge and 2 * ledge or gap
        chooser.item_width = math.floor((width - 2 * margin - (cols - 1) * gap) / cols)
        local fit = math.floor((height - 2 * clear - (rows - 1) * chooser._library_row_gap - (ledge or 0)) / rows)
        chooser.item_height = math.min(fit, math.floor(chooser.item_width * 3 / 2))
        chooser.item_dimen = Geom:new{ w = chooser.item_width, h = chooser.item_height }
        chooser._library_grid_left = math.floor((width - cols * chooser.item_width - (cols - 1) * gap) / 2)
        chooser._library_grid_top = math.max(0, math.floor((height - rows * chooser.item_height
            - (rows - 1) * chooser._library_row_gap - (ledge or 0)) / 2))
        local gap_before = chooser._library_row_gap
        if Progress.barStyle() == "under" then Progress.reserveRoom(chooser) end
        screen.bb:fill(BB.COLOR_WHITE)
        header({ left = 42 }, label)
        if Shelves then Shelves.paint(chooser, screen.bb, 0, TOP) end
        local iw, ih, row_gap = chooser.item_width, chooser.item_height, chooser._library_row_gap
        for i = 1, cols * rows do
            local row, col = math.floor((i - 1) / cols), (i - 1) % cols
            local x = chooser._library_grid_left + col * (iw + gap)
            local y = TOP + chooser._library_grid_top + row * (ih + row_gap)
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
            local level = LEVELS[(i - 1) % 5 + 1]
            BookList.book_info_cache[path] = { been_opened = true, percent_finished = level.part,
                status = level.done and "complete" or "reading" }
            local item = Item:new{ entry = { is_file = true, path = path, text = "Book " .. i }, text = "Book " .. i,
                menu = chooser, dimen = Geom:new{ w = iw, h = ih }, width = iw, height = ih, do_cover_image = true }
            last = nil
            item:paintTo(screen.bb, x, y)
            local d = last and last.drawn
            expect(d ~= nil, name .. " tile " .. i .. ": the hook painted marks")
            if d then
                local b = last.bounds
                expect(b.x >= x and b.x + b.w <= x + iw and b.y >= y and b.y + b.h <= y + ih,
                    name .. " tile " .. i .. ": the marks' bounds are the tile's cover")
                expect(last.opts.radius == (opts.radius > 0 and screen:scaleBySize(opts.radius) or 0),
                    name .. " tile " .. i .. ": bar A rounds with the cover (" .. tostring(last.opts.radius) .. ")")
                if d.under then
                    local u = d.under
                    expect(u.y == b.y + b.h and u.x == b.x and u.w == b.w, name .. " tile " .. i .. ": bar A under the cover")
                    expect(u.y + u.h <= y + ih + row_gap, name .. " tile " .. i .. ": bar A clear of the next row")
                    local rd = item.refresh_dimen
                    expect(rd and rd.y + rd.h >= u.y + u.h, name .. " tile " .. i .. ": the tile's refresh covers bar A")
                end
                if d.inside then
                    local l = d.inside
                    expect(l.x >= b.x and l.y >= b.y and l.x + l.w <= b.x + b.w and l.y + l.h <= b.y + b.h,
                        name .. " tile " .. i .. ": bar B inside its cover")
                end
            end
            item:free()
        end
        step(name .. ": row gap " .. gap_before .. " -> " .. row_gap .. ", tile " .. iw .. " x " .. ih)
        local layer = chooser._library_background
        if layer then
            if layer.image then layer.image:free() end
            if layer.ledge then layer.ledge:free() end
        end
        emit(name)
    end
    use("under", true)
    home("progress-home-real-A-pct-shelf-r4", "real tiles, wood shelves (inset ledges), radius 4: bar A with the percentage; "
        .. "columns: 0 %, 5 %, 50 %, 95 %, finished", { shelf = "shelf-wood-roomy", radius = 4 })
    use("under", false)
    home("progress-home-real-A-shelf-covers", "real tiles, wood shelves, radius 4: bar A alone; rows: dark (navy), light "
        .. "(paper), mid (gray), dark green; " .. LEVEL_TEXT, { shelf = "shelf-wood-roomy", radius = 4,
        kinds = { "navy", "paper", "gray", "green" } })
    home("progress-home-real-A-shelf-covers-r0", "real tiles, wood shelves, radius 0: bar A alone; rows: navy, paper, "
        .. "gray, dark green; " .. LEVEL_TEXT, { shelf = "shelf-wood-roomy", radius = 0,
        kinds = { "navy", "paper", "gray", "green" } })
    local MIX5 = { "navy", "paper", "gray", "busy", "mint" }
    home("progress-home-real-A-shelf-palettes-1", "wood shelves, bar A alone, fill per palette (rows): sage, cherry, "
        .. "walnut, terracotta; covers: navy, paper, gray, busy, mint at " .. LEVEL_TEXT,
        { shelf = "shelf-wood-roomy", radius = 4, col_kinds = MIX5, palettes = { "sage", "cherry", "walnut", "terracotta" } })
    home("progress-home-real-A-shelf-palettes-2", "wood shelves, bar A alone, fill per palette (rows): oak, indigo, "
        .. "ochre, berry; covers: navy, paper, gray, busy, mint at " .. LEVEL_TEXT,
        { shelf = "shelf-wood-roomy", radius = 4, col_kinds = MIX5, palettes = { "oak", "indigo", "ochre", "berry" } })
    Theme.reset()
    Theme.invalidate()
    use("under", true)
    home("progress-home-real-A-pct-shelf-r0", "real tiles, wood shelves (inset ledges), radius 0: bar A with the percentage",
        { shelf = "shelf-wood-roomy", radius = 0 })
    home("progress-home-real-A-pct-r4", "real tiles, no background, radius 4: bar A with the percentage", { radius = 4 })
    home("progress-home-real-A-pct-r0", "real tiles, no background, radius 0: bar A with the percentage", { radius = 0 })
    home("progress-home-real-A-pct-gap0", "real tiles, cover spacing 0: room kept for bar A under every row",
        { radius = 4, gap = 0 })
    use("inside", true)
    home("progress-home-real-B-pct-shelf-r4", "real tiles, wood shelves (inset ledges), radius 4: bar B with the percentage",
        { shelf = "shelf-wood-roomy", radius = 4 })
    Progress.paint = paint
    G_reader_settings:delSetting("library_home_background")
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
        use("under", false)
        page("private-A" .. suffix, label .. ": bar A", "5x4", ownCells)
        use("under", true)
        page("private-A-pct" .. suffix, label .. ": bar A (final) with the percentage", "5x4", ownCells)
        use("inside", true)
        page("private-B-pct" .. suffix, label .. ": bar B with the percentage", "5x4", ownCells)
    end
    privatePages("", "own covers, colour")
    for _, palette in ipairs({ "berry", "indigo", "ochre" }) do
        Theme.set("palette", palette)
        Theme.invalidate()
        use("under", true)
        page("private-A-pct-palette-" .. palette, "own covers, palette " .. palette .. ": bar A", "5x4", ownCells)
        use("inside", true)
        page("private-B-pct-palette-" .. palette, "own covers, palette " .. palette .. ": bar B", "5x4", ownCells)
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
