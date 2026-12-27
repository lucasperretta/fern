-- Render scene: the Home cover download badge (R67, Tile.paintBadge in
-- patches/storyteller-home/StorytellerHomeTile.lua) on a Home grid of made-up
-- covers, at device size (1264 x 1680). The harness has no CoverBrowser, so the
-- grid is laid out here (the 5 x 4 Home: 212 x 318 covers, 30 px gaps; the
-- code-default 4 x 3: 286 x 429) and each cover's real Tile.paintBadge paints
-- its badge from a stub controller's download state. Covers are drawn from
-- flat colors, gradients and patterns with made-up titles: no real book art.
-- Pages: each state (available, queued, downloading, local), a mixed page in color,
-- grayscale (an 8-bit screen) and night, the 4 x 3 size and three other Fern
-- palettes. It checks that a download percentage differs from Reading progress
-- and that progress repaints change pixels only within the recorded box.
-- Run with KOBO_RENDER_SCRIPT=scene-home-badge.lua and a private KOBO_RENDER_OUT.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local ffi = require("ffi")
ffi.cdef "int memcmp(const void*, const void*, size_t);"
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
local TITLES = {
    "Paper Lanterns", "The Long Night", "Green Ledger", "Grey Harbour", "Red Weather",
    "Dusk Road", "Halftone", "Busy Streets", "Blue Hours", "Ochre Fields",
    "Chequered", "Moss and Stone", "Pale Petals", "Night Navy", "Fog Bank",
    "Tidewater", "Etchings", "Orange Grove", "Violet Hour", "Beige Rooms",
}
local function title(bb, w, h, n, light)
    local fg = light and BB.COLOR_WHITE or BB.COLOR_BLACK
    local name = TextWidget:new{ text = TITLES[n], face = Font:getFace("cfont", math.floor(w / 16)), bold = true,
        fgcolor = fg, max_width = w - 24 }
    local top = math.floor(h * 0.62)
    name:paintTo(bb, 12, top)
    TextWidget:new{ text = "A. N. Author", face = Font:getFace("cfont", math.floor(w / 22)), fgcolor = fg }
        :paintTo(bb, 12, top + name:getSize().h + 4)
end
-- BB:fill() and paintRect() take only a gray: color covers paint with paintRectRGB32.
local function fill(bb, c) bb:paintRectRGB32(0, 0, bb:getWidth(), bb:getHeight(), c) end
local painters = {
    function(bb, w, h) fill(bb, rgb(0xF6F3EC)); bb:paintRectRGB32(12, 30, w - 24, 3, BB.COLOR_BLACK); return false end,
    function(bb) fill(bb, rgb(0x161616)); return true end,
    function(bb, w) fill(bb, rgb(0x1F5A3C)); bb:paintRectRGB32(0, 0, w, 60, rgb(0x1B4F35)); return true end,
    function(bb) fill(bb, rgb(0x7A7A7A)); return true end,              -- mid gray, the hardest case for white
    function(bb) fill(bb, rgb(0xB8322A)); return true end,
    function(bb, w, h)
        for y = 0, h - 1 do local v = math.floor(235 - 215 * y / h); bb:paintRectRGB32(0, y, w, 1, BB.ColorRGB32(v, math.max(0, v - 10), math.max(0, v - 25), 255)) end
        return false
    end,
    function(bb, w, h)
        fill(bb, BB.COLOR_WHITE)
        for y = 0, h, 8 do for x = (y / 8) % 2 * 4, w, 8 do bb:paintCircle(x, y, 2 + math.floor(3 * y / h), BB.COLOR_BLACK) end end
        return false
    end,
    function(bb, w, h)
        fill(bb, rgb(0xE9D9B0))
        for x = -h, w, 10 do for y = 0, h - 1 do local px = x + y; if px >= 0 and px < w then bb:paintRectRGB32(px, y, 4, 1, rgb(0x2B2B2B)) end end end
        return true
    end,
    function(bb) fill(bb, rgb(0x6FA8DC)); return false end,
    function(bb) fill(bb, rgb(0xC89B3C)); return false end,
    function(bb, w, h)
        for y = 0, h - 1, 4 do for x = 0, w - 1, 4 do
            bb:paintRectRGB32(x, y, 4, 4, ((x + y) / 4) % 2 == 0 and BB.COLOR_BLACK or BB.COLOR_WHITE)
        end end
        bb:paintRectRGB32(0, math.floor(h * 0.58), w, math.floor(h * 0.3), BB.COLOR_WHITE)
        return false
    end,
    function(bb) fill(bb, rgb(0x5D7D6E)); return true end,             -- close to the Sage accent
    function(bb) fill(bb, rgb(0xF3D3DA)); return false end,
    function(bb) fill(bb, rgb(0x1C2A4A)); return true end,
    function(bb) fill(bb, rgb(0xC8C8C8)); return false end,
    function(bb) fill(bb, rgb(0x2A8C8C)); return true end,
    function(bb, w, h)
        fill(bb, rgb(0xF0EDE4))
        for y = 0, h - 1, 4 do bb:paintRectRGB32(0, y, w, 2, rgb(0x303030)) end
        bb:paintRectRGB32(0, math.floor(h * 0.58), w, math.floor(h * 0.3), rgb(0xF0EDE4))
        return false
    end,
    function(bb) fill(bb, rgb(0xE07B24)); return false end,
    function(bb) fill(bb, rgb(0x5B3B7A)); return true end,
    function(bb) fill(bb, rgb(0xDCCFB8)); return false end,
}
local cover_cache = {}
local function cover(n, w, h)
    local key = n .. ":" .. w
    if not cover_cache[key] then
        local bb = BB.new(w, h, BB.TYPE_BBRGB32)
        local light = painters[n](bb, w, h)
        title(bb, w, h, n, light)
        cover_cache[key] = bb
    end
    return cover_cache[key]
end

-- ── Home page ───────────────────────────────────────────────────────────
local states = {}
local boxes = {}
local controller = {
    downloadBadge = function(_, uuid) local s = states[uuid]; if s ~= "local" then return s end end,
    recordBadge = function(_, uuid, box) boxes[uuid] = box end,
}
local GRIDS = {
    ["5x4"] = { cols = 5, rows = 4, w = 212, h = 318, left = 42, gap = 30, top = 144, pitch = 358 },
    ["4x3"] = { cols = 4, rows = 3, w = 286, h = 429, left = 34, gap = 17, top = 144, pitch = 469 },
}
local function page(name, label, grid_id)
    local g = GRIDS[grid_id or "5x4"]
    local night = screen.night_mode
    boxes = {}
    if night then screen.bb:setInverse(1) end
    screen.bb:fill(BB.COLOR_WHITE)
    TextWidget:new{ text = "Home", face = Font:getFace("cfont", 26), bold = true }:paintTo(screen.bb, g.left, 14)
    TextWidget:new{ text = label, face = Font:getFace("cfont", 15), max_width = W - 2 * g.left }
        :paintTo(screen.bb, g.left, 74)
    screen.bb:paintRect(0, 118, W, 2, BB.COLOR_GRAY)
    for i = 1, g.cols * g.rows do
        local col, row = (i - 1) % g.cols, math.floor((i - 1) / g.cols)
        local x, y = g.left + col * (g.w + g.gap), g.top + row * g.pitch
        -- ImageWidget keeps a cover's colors at night. Copy those pixels
        -- directly, then restore inversion for the ribbon painter.
        if night then screen.bb:setInverse(0) end
        screen.bb:blitFrom(cover(i, g.w, g.h), x, y, 0, 0, g.w, g.h)
        if night then screen.bb:setInverse(1) end
        local uuid = "book-" .. i
        local item = {
            entry = { storyteller_book = { title = TITLES[i] }, storyteller_uuid = uuid,
                storyteller_local = states[uuid] == "local" or nil },
            _storyteller_frame = { dimen = { x = x, y = y, w = g.w, h = g.h } },
        }
        Tile.paintBadge(item, controller, screen.bb)
        local box = boxes[uuid]
        if states[uuid] == "local" then
            expect(box == nil, name .. ": a local book records no badge box")
        else
            expect(box and box.x >= x and box.y >= y and box.x + box.w <= x + g.w and box.y + box.h <= y + g.h,
                name .. ": badge box inside cover " .. i)
            expect(box and box.w == box.h and box.y == y, name .. ": badge box starts at the top edge")
        end
    end
    if night then screen.bb:setInverse(0) end
    emit(name)
end
local function set(all, overrides)
    states = {}
    for i = 1, 20 do states["book-" .. i] = all end
    for i, s in pairs(overrides or {}) do states["book-" .. i] = s end
end
local MIXED = { [4] = true, [7] = "40%", [12] = "75%", [3] = "8%", [5] = "local", [14] = "local", [16] = "12M" }

set(nil)
page("home-badge-available", "Available to download")
set(true)
page("home-badge-queued", "every book queued (no byte count yet)")
set(nil)
for i = 1, 20 do states["book-" .. i] = ((i - 1) * 5) .. "%" end
page("home-badge-progress", "progress 0 % to 95 %, left to right, top to bottom")
set(nil, MIXED)
page("home-badge-mixed", "mixed: available, queued (4, 16), 8 % (3), 40 % (7), 75 % (12), local (5, 14)")
set(nil, MIXED)
states["book-7"] = "local"
page("home-badge-done", "book 7 finished: the normal repaint draws it with no badge")

-- Grayscale: an 8-bit screen, color rendering off.
KOBO_COLOR = false
local color_bb = screen.bb
screen.bb = BB.new(W, H, BB.TYPE_BB8)
set(nil, MIXED)
page("home-badge-mixed-gray", "grayscale (8-bit screen): mixed")
screen.bb:free()
screen.bb = color_bb
KOBO_COLOR = true

-- Night: painted inverted, saved with the inverse flag cleared (what the screen shows).
screen.night_mode = true
Theme.invalidate()
set(nil, MIXED)
page("home-badge-mixed-night", "night mode: mixed")
KOBO_COLOR = false
page("home-badge-mixed-night-gray", "night mode, grayscale: mixed")
KOBO_COLOR = true
screen.night_mode = false
Theme.invalidate()

-- The code-default 4 x 3 grid.
set(nil, { [2] = true, [6] = "40%", [7] = "local", [11] = "75%" })
page("home-badge-4x3", "code-default 4 x 3 grid: available, queued (2), 40 % (6), 75 % (11), local (7)", "4x3")

-- Other Fern palettes: the ink follows the accent.
for _, palette in ipairs({ "berry", "sky", "ochre" }) do
    Theme.set("palette", palette)
    set(nil, MIXED)
    page("home-badge-mixed-" .. palette, "palette " .. palette .. ": mixed")
end
Theme.reset()
Theme.invalidate()

-- Progress repaints touch only the badge box: paint one cover at each state
-- into its own buffer and compare.
for _, n in ipairs({ 2, 4, 7, 11 }) do
    local g = GRIDS["5x4"]
    local previous, previous_box
    for _, s in ipairs({ "available", true, "0%", "1%", "40%", "41%", "99%" }) do
        local bb = BB.new(g.w, g.h, BB.TYPE_BBRGB32)
        bb:blitFrom(cover(n, g.w, g.h), 0, 0, 0, 0, g.w, g.h)
        states = { ["book-" .. n] = s ~= "available" and s or nil }
        boxes = {}
        Tile.paintBadge({ entry = { storyteller_book = {}, storyteller_uuid = "book-" .. n },
            _storyteller_frame = { dimen = { x = 0, y = 0, w = g.w, h = g.h } } }, controller, bb)
        local box = boxes["book-" .. n]
        if s == "40%" then
            local reading = BB.new(g.w, g.h, BB.TYPE_BBRGB32)
            reading:blitFrom(cover(n, g.w, g.h), 0, 0, 0, 0, g.w, g.h)
            Progress.paint(reading, { x = 0, y = 0, w = g.w, h = g.h }, { part = 0.4 })
            expect(ffi.C.memcmp(bb.data, reading.data, bb.stride * bb.h) ~= 0,
                "download and Reading progress look identical")
            reading:free()
        end
        if previous then
            expect(box.x == previous_box.x and box.y == previous_box.y and box.w == previous_box.w,
                "the badge box does not move between states")
            local repainted = previous:copy()
            repainted:blitFrom(bb, box.x, box.y, box.x, box.y, box.w, box.h)
            expect(ffi.C.memcmp(bb.data, repainted.data, bb.stride * bb.h) == 0,
                ("cover %d, state %s changes pixels outside the badge box"):format(n, tostring(s)))
            expect(ffi.C.memcmp(bb.data, previous.data, bb.stride * bb.h) ~= 0,
                ("cover %d, state %s leaves the badge unchanged"):format(n, tostring(s)))
            repainted:free()
            previous:free()
        end
        previous, previous_box = bb, box
    end
    previous:free()
end
step("KOBO_BAD count " .. bad)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
