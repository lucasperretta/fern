-- run-host: {patches} {stock}
-- LuaJIT <test> <patches directory> <KOReader directory>
-- Battery mark of the shared Status Bar: state mapping, settings, colors,
-- transparency, failure fallbacks and repaint-on-change, painted with
-- KOReader's own Lua blitter. Real glyphs are checked by the render harness
-- (tests/menu-render/scene-battery.lua).
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. package.path
-- The blitter only scales with ffi/util, which needs device libraries.
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")

-- ── Environment ─────────────────────────────────────────────────────────
local color_enabled = true
local screen = {
    getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    scaleBySize = function(_, n) return math.ceil(n * 1264 / 600) end,
    isColorEnabled = function() return color_enabled end,
}
local level, charging, charged, power_reads = 72, false, false, 0
local power = {
    getCapacity = function() power_reads = power_reads + 1; return level end,
    isCharging = function() return charging end,
    isCharged = function() return charged end,
}
package.loaded.device = { screen = screen, getPowerDevice = function() return power end,
    hasGSensor = function() return true end }
local settings = {}
G_reader_settings = {
    readSetting = function(_, key) return settings[key] end,
    isTrue = function(_, key) return settings[key] == true end,
}

local base = {}
function base:extend(o) self.__index = self; return setmetatable(o or {}, self) end
function base:new(o) local w = self:extend(o); if w.init then w:init() end; return w end
function base:free() end
function base:handleEvent() end

-- Sizes are requested so that scaleBySize gives a whole pixel size back.
package.loaded["ui/font"] = { getFace = function(_, name, size)
    return { name = name, size = size, pixels = screen:scaleBySize(size) }
end }
-- Each character is a solid block as tall as a digit: enough to see where
-- the number sits and which color it takes. `hollow` gives the block a
-- counter, as 0, 6, 8 and 9 have.
local text_widgets, hollow = {}, false
local Text = base:extend{}
function Text:init()
    local size = self.face.pixels or screen:scaleBySize(self.face.size)
    self.block = math.floor(size * 0.5)
    self.dimen = { w = #self.text * math.floor(size * 0.57), h = math.floor(size * 1.36) }
    text_widgets[#text_widgets + 1] = self
end
function Text:getSize() return self.dimen end
function Text:paintTo(bb, x, y)
    local top = y + math.floor(self.dimen.h * 0.3)
    bb:paintRect(x, top, self.dimen.w, self.block, BB.COLOR_BLACK)
    if hollow then bb:paintRect(x + 4, top + 4, self.dimen.w - 8, self.block - 8, BB.COLOR_WHITE) end
end
package.loaded["ui/widget/textwidget"] = Text
local warnings = {}
package.loaded.logger = { warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end }
local function warned(kind)
    local n = 0
    for _, line in ipairs(warnings) do
        if line:find("Battery mark: " .. kind .. ":", 1, true) then n = n + 1 end
    end
    return n
end

local Battery = dofile(patches .. "/KoboBatteryIcon.lua")
assert(package.loaded.kobo_battery_icon == Battery, "exported for the theme build")
assert(dofile(patches .. "/KoboBatteryIcon.lua") == Battery and package.loaded.kobo_battery_icon == Battery,
    "loading the file again returns the module already loaded")

-- ── Settings: defaults and fallbacks ────────────────────────────────────
local function styleAndContrast() return table.concat({ Battery.settings() }, "/") end
assert(styleAndContrast() == "inside/split", "defaults are Percentage inside and Split color")
for _, bad in ipairs({ "", "Inside", "halo", 3, true, {} }) do
    settings.kobo_battery_style, settings.kobo_battery_contrast = bad, bad
    assert(styleAndContrast() == "inside/split", "an unknown value falls back to the default")
end
for _, style in ipairs({ "inside", "icon" }) do
    for _, contrast in ipairs({ "split", "soft", "outline" }) do
        settings.kobo_battery_style, settings.kobo_battery_contrast = style, contrast
        assert(styleAndContrast() == style .. "/" .. contrast)
    end
end
settings = {}

-- ── State mapping ───────────────────────────────────────────────────────
local function mode(...) local state = Battery.state(...); return state.mode, state.level end
for _, unknown in ipairs({ "72", -1, 101, 0 / 0, true }) do
    local m, l = mode(unknown, true, true)
    assert(m == "unknown" and l == nil, "an invalid level is unknown, whatever the charger says")
end
assert(mode(nil) == "unknown")
assert(Battery.LOW == 15)
local m, l = mode(14); assert(m == "low" and l == 14, "14% is low")
m, l = mode(15); assert(m == "normal" and l == 15, "15% is not low")
m, l = mode(14.4); assert(m == "low" and l == 14)
m, l = mode(14.5); assert(m == "normal" and l == 15, "the threshold applies to the level shown")
assert(mode(0) == "low" and mode(1) == "low" and mode(100) == "normal")
m, l = mode(63, true, false); assert(m == "charging" and l == 63)
m, l = mode(5, true, false); assert(m == "charging", "charging wins over low")
m, l = mode(100, true, true); assert(m == "charged" and l == 100)
m, l = mode(100, false, true); assert(m == "charged", "charged is full and still on the charger")
m, l = mode(97, true, true); assert(m == "charged" and l == 97, "charged wins over charging and keeps the real level")

-- ── What is drawn ───────────────────────────────────────────────────────
local function look(style, contrast, ...) return Battery.lookFor(Battery.state(...), style, contrast) end
local a = look("inside", "split", 72)
assert(a.tone == "ink" and a.label == "72" and not a.bolt and a.digits == "split" and a.fill == 0.72)
assert(look("inside", "split", 14).tone == "red" and look("inside", "split", 15).tone == "ink")
assert(look("icon", "split", 14).tone == "red" and look("icon", "split", 15).tone == "ink")
a = look("inside", "soft", 72); assert(a.tone == "soft" and a.digits == "ink")
assert(look("inside", "soft", 14).tone == "red" and look("inside", "soft", 63, true).tone == "green",
    "Soft fill keeps red and green")
a = look("inside", "outline", 72); assert(a.tone == "ink" and a.digits == "outline")
a = look("inside", "split", 63, true); assert(a.tone == "green" and a.bolt == "lead" and a.label == "63")
a = look("inside", "split", 100, true, true); assert(a.tone == "green" and a.bolt == "lead" and a.label == "100")
a = look("icon", "split", 63, true); assert(a.tone == "green" and a.bolt == "center" and a.label == nil)
a = look("icon", "split", 100, false, true); assert(a.tone == "green" and a.bolt == "center")
assert(look("icon", "split", 72).label == nil and not look("icon", "split", 72).bolt)
for _, style in ipairs({ "inside", "icon" }) do
    a = look(style, "split", nil, true, true)
    assert(a.label == "?" and a.fill == 0 and not a.bolt and not a.tone, "unknown shows ? and no fill")
end
a = look("inside", "split", 0); assert(a.fill == 0 and a.label == "0")
-- Number contrast is for the percentage: Icon only ignores it.
assert(look("icon", "soft", 72).key == look("icon", "split", 72).key and look("icon", "outline", 72).tone == "ink")
assert(look("inside", "soft", 72).key ~= look("inside", "split", 72).key)
assert(look("bogus", "bogus", 72).key == look("inside", "split", 72).key)
-- The key changes with the level, being on the charger and the settings only.
local keys = {}
for _, args in ipairs({ { "inside", "split", 72 }, { "inside", "split", 71 }, { "inside", "split", 72, true },
        { "inside", "split", 14 }, { "inside", "split", 14, true }, { "icon", "split", 72 },
        { "inside", "soft", 72 }, { "inside", "outline", 72 }, { "inside", "split" } }) do
    local key = look(unpack(args, 1, 5)).key
    assert(not keys[key], "distinct states have distinct keys"); keys[key] = true
end
-- Charging and charged paint the same mark, so flapping between them at full repaints nothing.
for _, style in ipairs({ "inside", "icon" }) do
    assert(look(style, "split", 100, true, false).key == look(style, "split", 100, true, true).key
        and look(style, "split", 100, false, true).key == look(style, "split", 100, true, true).key,
        "charging and charged share a key")
    assert(look(style, "split", 100, true, true).key ~= look(style, "split", 100).key
        and look(style, "split", 99, true, true).key ~= look(style, "split", 100, true, true).key)
end
assert(look("inside", "split", 72).key == look("inside", "split", 72.3).key, "the same shown level is no change")

-- ── Fill width ──────────────────────────────────────────────────────────
local H = 60
local g = Battery.geometry(H)
local reference = Battery.geometry(54)
assert(reference.w == 118 and reference.body_w == 109 and reference.stroke == 5 and reference.inset == 9)
assert(reference.fill_w == 91 and reference.fill_h == 36 and reference.nub_h == 18)
assert(g.h == H and g.w > g.body_w and g.body_w > 1.9 * H, "a wide body with a terminal nub")
assert(Battery.fillWidth(g, 0) == 0, "0% has no fill")
assert(Battery.fillWidth(g, 0.01) == g.fill_min and g.fill_min >= 2, "any level above 0 shows a sliver")
assert(Battery.fillWidth(g, 1) == g.fill_w, "100% fills the box")
local previous, steps = 0, 0
for percent = 1, 100 do
    local width = Battery.fillWidth(g, percent / 100)
    assert(width >= previous, "the fill never shrinks as the level rises")
    if width > previous then steps = steps + 1 end
    previous = width
end
assert(steps >= 60, "the fill is continuous, not a few steps")

-- ── Pixels ──────────────────────────────────────────────────────────────
local function rgb(bb, x, y)
    local c = bb:getPixel(x, y):getColorRGB32()
    return c.r, c.g, c.b
end
local function is(bb, x, y, r, gr, b, slack)
    local pr, pg, pb = rgb(bb, x, y)
    slack = slack or 0
    return math.abs(pr - r) <= slack and math.abs(pg - gr) <= slack and math.abs(pb - b) <= slack
end
local function painted(style, contrast, opts, ...)
    opts = opts or {}
    settings.kobo_battery_style, settings.kobo_battery_contrast = style, contrast
    color_enabled = opts.color ~= false
    screen.night_mode = opts.night or nil
    level, charging, charged = ...
    local mark = Battery:new{ height = H }
    mark:update(power)
    local bb = BB.new(mark.width, H, opts.gray8 and BB.TYPE_BB8 or BB.TYPE_BBRGB32)
    -- The mark is transparent: the bar paints its background first, through the same inversion.
    if opts.inverted then bb:setInverse(1) end
    local back = opts.background
    if back then
        bb:paintRectRGB32(0, 0, mark.width, H, BB.ColorRGB32(back[1], back[2], back[3], 0xFF))
    else
        bb:fill(BB.COLOR_WHITE)
    end
    mark:paintTo(bb, 0, 0)
    bb:setInverse(0)
    if opts.hardware then bb:invertRect(0, 0, mark.width, H) end
    settings, color_enabled, screen.night_mode = {}, true, nil
    return bb, mark
end
local mid = math.floor(H / 2)
local row_fill = g.inset + math.ceil(g.fill_r) + 1 -- in the fill box: below its round corners, above the digits
local function fillX(percent) return g.inset + math.floor(g.fill_w * percent / 100) end
local red, green, soft, soft_night = Battery.palette.red, Battery.palette.green, Battery.palette.soft,
    Battery.palette.soft_night
assert(red[1] > 2 * red[2] and red[1] > 2 * red[3] and green[2] > 2 * green[1] and green[2] > 2 * green[3])
local function gray(c) return math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5) end

local bb, mark = painted("inside", "split", nil, 72)
assert(mark.image:getType() == BB.TYPE_BBRGB32 and mark.width == g.w)
assert(is(bb, math.floor(g.body_w / 2), 1, 0, 0, 0) and is(bb, 1, mid, 0, 0, 0), "body outline in ink")
assert(is(bb, g.nub_x + 1, mid, 0, 0, 0) and is(bb, g.nub_x + 1, 2, 255, 255, 255), "terminal nub")
assert(is(bb, g.body_w, mid, 255, 255, 255), "a gap separates the nub from the body")
assert(is(bb, fillX(30), row_fill, 0, 0, 0) and is(bb, fillX(90), row_fill, 255, 255, 255), "ink fill to 72%")
assert(is(bb, fillX(71) - 1, row_fill, 0, 0, 0) and is(bb, fillX(73) + 1, row_fill, 255, 255, 255),
    "the fill ends at the level")
-- Split color: the stub digits are solid, so they flip exactly at the fill edge.
local text_left, text_right = (18 - 0.2) * g.kx - 12, (18 - 0.2) * g.kx + 12
bb = painted("inside", "split", nil, 50)
local edge = g.inset + Battery.fillWidth(g, 0.5)
assert(edge > text_left and edge < text_right, "the 50% edge crosses the number")
assert(is(bb, edge - 2, mid, 255, 255, 255) and is(bb, edge - 2, row_fill, 0, 0, 0),
    "digits are paper over the fill")
assert(is(bb, edge + 1, mid, 0, 0, 0) and is(bb, edge + 1, row_fill, 255, 255, 255),
    "digits are ink over the empty part")
-- Soft fill: a tint, with ink digits on both sides of the edge.
bb = painted("inside", "soft", nil, 50)
assert(is(bb, edge - 2, row_fill, soft[1], soft[2], soft[3]) and is(bb, edge - 2, mid, 0, 0, 0)
    and is(bb, edge + 1, mid, 0, 0, 0), "Soft fill: tint and ink digits")
-- Outlined number: ink digits, a paper ring around them inside the solid fill.
bb = painted("inside", "outline", nil, 100)
local block_left
for x = g.inset, g.body_w do
    if is(bb, x, mid, 0, 0, 0) and is(bb, x - 1, mid, 255, 255, 255) then block_left = x; break end
end
assert(block_left and is(bb, block_left - 2, mid, 255, 255, 255) and is(bb, g.inset + 2, mid, 0, 0, 0)
    and is(bb, block_left + 3, mid, 0, 0, 0), "Outlined number: ink digits, paper outline, solid fill")
-- The outline fully separates the digits from the fill: no fill inside a
-- counter, and no sliver between a digit and the end of the fill. Green fill
-- (on the charger) tells fill from ink.
local function greenish(target, x, y)
    local pr, pg, pb = rgb(target, x, y)
    return pg > pr + 40 and pg > pb + 40
end
local function tinged(target, x, y) -- any trace of the fill, however pale
    local pr, pg = rgb(target, x, y)
    return pg > pr + 8
end
hollow = true
local sliver, strip
for percent = 1, 100 do
    bb, mark = painted("inside", "outline", nil, percent, true, false)
    local box = mark.label_box
    for y = box.top, box.bottom - 1 do
        for x = box.left, box.right - 1 do
            assert(not tinged(bb, x, y), "no fill inside the counters at " .. percent .. "%")
        end
    end
    -- The outline reaches 4 px past the ink; `gap` is the fill left beyond it.
    local fill_end = g.inset + Battery.fillWidth(g, percent / 100)
    local gap = fill_end - (box.right + 4)
    if gap >= 2 and gap <= 4 then
        sliver = true
        for x = box.right, fill_end + 1 do
            assert(not tinged(bb, x, mid), "a sliver of fill past the outline becomes paper at " .. percent .. "%")
        end
    elseif gap >= 9 then
        strip = true
        assert(greenish(bb, fill_end - 3, mid), "a wide strip of fill past the outline stays at " .. percent .. "%")
    end
    assert(greenish(bb, g.inset + 2, mid), "the fill before the number stays at " .. percent .. "%")
    if fill_end >= box.right then
        assert(greenish(bb, box.left + 6, g.inset + 1) and greenish(bb, box.left + 6, H - g.inset - 2),
            "the bands of fill over and under the number stay at " .. percent .. "%")
    end
end
assert(sliver and strip, "both cases were met")
hollow = false

-- Transparency: paper is the bar's background, so a tinted bar shows no white box.
local tint = { 0xE2, 0xD3, 0xC0 }
local function isTint(target, x, y) return is(target, x, y, tint[1], tint[2], tint[3]) end
for _, contrast in ipairs({ "split", "soft", "outline" }) do
    for _, style in ipairs({ "inside", "icon" }) do
        for _, reading in ipairs({ { 100 }, { 72 }, { 50 }, { 14 }, { 0 }, { 63, true, false }, { 100, true, true }, {} }) do
            bb, mark = painted(style, contrast, { background = tint }, reading[1], reading[2], reading[3])
            for y = 0, H - 1 do
                for x = 0, mark.width - 1 do
                    local pr, pg, pb = rgb(bb, x, y)
                    assert(pr < 0xF0 or pg < 0xF0 or pb < 0xF0, "no white on a tinted bar")
                end
            end
            assert(isTint(bb, 0, 0) and isTint(bb, mark.width - 1, mid) == false and isTint(bb, g.body_w, mid)
                and isTint(bb, g.nub_x + 1, 2), "around the body the bar shows through")
            assert(is(bb, 1, mid, 0, 0, 0) and is(bb, g.nub_x + 1, mid, 0, 0, 0), "the outline stays ink")
        end
    end
end
bb = painted("inside", "split", { background = tint }, 50)
assert(isTint(bb, fillX(90), row_fill) and isTint(bb, edge - 2, mid) and is(bb, edge - 2, row_fill, 0, 0, 0)
    and is(bb, edge + 1, mid, 0, 0, 0), "the empty part and the paper digits are the bar's tint")
bb = painted("inside", "outline", { background = tint }, 100)
assert(isTint(bb, block_left - 2, mid) and is(bb, block_left, mid, 0, 0, 0), "the paper outline is the bar's tint")
bb = painted("inside", "split", { background = tint }, 63, true, false)
assert(isTint(bb, math.floor((8.1 - 0.2) * g.kx), math.floor((8.9 - 0.2) * g.k)), "the paper bolt is the bar's tint")
-- Night, inverted buffer: the tint the bar painted is what shows in the paper parts.
bb = painted("inside", "split", { background = tint, night = true, inverted = true }, 50)
local back_r, back_g, back_b = rgb(bb, 0, 0)
assert(back_r == 255 - tint[1] and back_g == 255 - tint[2] and back_b == 255 - tint[3])
assert(is(bb, fillX(90), row_fill, back_r, back_g, back_b) and is(bb, edge - 2, mid, back_r, back_g, back_b)
    and is(bb, 1, mid, 255, 255, 255), "night: paper is the bar's background, ink is light")
-- Antialiased edges blend with the background: on the corner of the body, between ink and tint.
bb, mark = painted("inside", "split", { background = tint }, 72)
local blended
for x = 0, math.ceil(g.radius) do
    local pr, pg, pb = rgb(bb, x, 1)
    if pr > 0 and pr < tint[1] then
        blended = true
        assert(math.abs(pr / tint[1] - pg / tint[2]) < 0.03 and math.abs(pr / tint[1] - pb / tint[3]) < 0.03,
            "an edge pixel is the tint darkened, not white mixed in")
    end
end
assert(blended)

-- The threshold: 14 is red, 15 is not.
bb = painted("inside", "split", nil, 14)
assert(is(bb, g.inset + 3, row_fill, red[1], red[2], red[3]), "14% fills red")
bb = painted("inside", "split", nil, 15)
assert(is(bb, g.inset + 3, row_fill, 0, 0, 0), "15% fills ink")
bb = painted("icon", "split", nil, 5)
assert(is(bb, g.inset + 1, mid, red[1], red[2], red[3]) and is(bb, fillX(50), mid, 255, 255, 255),
    "Icon only: a red sliver and no number")
bb = painted("inside", "split", nil, 0)
assert(is(bb, g.inset + 1, row_fill, 255, 255, 255), "0% has no fill")

-- Charging and charged: green with a bolt.
local lead_x, bolt_y = math.floor((8.1 - 0.2) * g.kx), math.floor((8.9 - 0.2) * g.k)
bb = painted("inside", "split", nil, 63, true, false)
assert(is(bb, fillX(40), row_fill, green[1], green[2], green[3]) and is(bb, fillX(90), row_fill, 255, 255, 255))
assert(is(bb, lead_x, bolt_y, 255, 255, 255) and is(bb, lead_x, g.h - g.inset - 2, green[1], green[2], green[3]),
    "a small paper bolt sits on the green fill before the number")
bb = painted("inside", "split", nil, 63)
assert(is(bb, lead_x, bolt_y, 0, 0, 0), "no bolt off the charger")
bb = painted("inside", "split", nil, 100, true, true)
assert(is(bb, fillX(97), row_fill, green[1], green[2], green[3]) and is(bb, lead_x, bolt_y, 255, 255, 255),
    "charged on the charger stays green with the bolt")
bb = painted("inside", "soft", nil, 63, true, false)
assert(is(bb, lead_x, bolt_y, 0, 0, 0) and is(bb, fillX(40), row_fill, green[1], green[2], green[3]),
    "Soft fill keeps an ink bolt")
-- Icon only: the centered bolt is split where the fill passes under it.
local center_x = math.floor((18.3 - 0.2) * g.kx)
bb = painted("icon", "split", nil, 63, true, false)
assert(is(bb, center_x, bolt_y, 255, 255, 255) and is(bb, fillX(20), row_fill, green[1], green[2], green[3]))
bb = painted("icon", "split", nil, 40, true, false)
assert(fillX(40) < center_x and is(bb, center_x, bolt_y, 0, 0, 0) and is(bb, fillX(90), row_fill, 255, 255, 255),
    "the bolt is ink beyond the fill")
local under = math.floor((15.6 - 0.2) * g.kx)
bb = painted("icon", "split", nil, 50, true, false)
assert(is(bb, under, math.floor((9.2 - 0.2) * g.k), 255, 255, 255)
    and is(bb, math.floor((20.6 - 0.2) * g.kx), math.floor((8.7 - 0.2) * g.k), 0, 0, 0),
    "one bolt: paper over the fill, ink past it")

-- Unknown: "?" and no fill, in both styles.
for _, style in ipairs({ "inside", "icon" }) do
    bb, mark = painted(style, "split", nil, nil, true, true)
    assert(mark.look.label == "?" and is(bb, g.inset + 3, row_fill, 255, 255, 255)
        and is(bb, math.floor((18 - 0.2) * g.kx), mid, 0, 0, 0), "unknown paints ? and no fill")
end

-- Grayscale: the same shapes in gray.
bb, mark = painted("inside", "split", { color = false }, 14)
assert(mark.image:getType() == BB.TYPE_BB8A, "without color the mark is composed in 8-bit gray with alpha")
local v = gray(red); assert(is(bb, g.inset + 3, row_fill, v, v, v))
bb = painted("inside", "split", { color = false }, 63, true, false)
v = gray(green); assert(is(bb, fillX(40), row_fill, v, v, v) and is(bb, lead_x, bolt_y, 255, 255, 255))
bb = painted("inside", "soft", { color = false }, 72)
v = gray(soft); assert(is(bb, fillX(30), row_fill, v, v, v))
-- An 8-bit framebuffer never gets color, whatever the setting says.
bb, mark = painted("inside", "split", { gray8 = true }, 14)
assert(mark.image:getType() == BB.TYPE_BB8A and bb:getPixel(g.inset + 3, row_fill):getColor8().a == gray(red))

-- Night: hues are painted as complements so the inversion shows them true.
for _, path in ipairs({ "inverted", "hardware" }) do
    local opts = { night = true, [path] = true }
    bb = painted("inside", "split", opts, 14)
    assert(is(bb, g.inset + 3, row_fill, red[1], red[2], red[3]), "night keeps red (" .. path .. ")")
    assert(is(bb, 1, mid, 255, 255, 255) and is(bb, fillX(90), row_fill, 0, 0, 0), "night: light ink on dark paper")
    bb = painted("inside", "split", opts, 63, true, false)
    assert(is(bb, fillX(40), row_fill, green[1], green[2], green[3]), "night keeps green (" .. path .. ")")
    assert(is(bb, lead_x, bolt_y, 0, 0, 0), "night: the bolt over the fill takes the paper color")
    bb = painted("inside", "split", opts, 72)
    assert(is(bb, fillX(30), row_fill, 255, 255, 255), "night: the ink fill is light")
    bb = painted("inside", "soft", opts, 72)
    assert(is(bb, fillX(30), row_fill, soft_night[1], soft_night[2], soft_night[3]), "night uses the night tint")
    -- Grays invert as they are.
    opts.color = false
    bb = painted("inside", "split", opts, 14)
    v = 255 - gray(red); assert(is(bb, g.inset + 3, row_fill, v, v, v))
end
-- Day and night images are cached apart; a theme tint change repaints.
level, charging, charged = 72, false, false
settings.kobo_battery_contrast = "soft"
mark = Battery:new{ height = H }
mark:update(power)
local target = BB.new(mark.width, H, BB.TYPE_BBRGB32)
mark:paintTo(target, 0, 0)
local image = mark.image
mark:paintTo(target, 0, 0); assert(mark.image == image, "an unchanged mark reuses its image")
screen.night_mode = true; mark:paintTo(target, 0, 0); assert(mark.image ~= image)
screen.night_mode = nil; mark:paintTo(target, 0, 0)
image = mark.image
local sage = Battery.palette.soft
Battery.palette.soft = { 0xD9, 0xC8, 0xE2 }
mark:paintTo(target, 0, 0)
assert(mark.image ~= image and is(target, fillX(30), row_fill, 0xD9, 0xC8, 0xE2), "the theme hook changes the tint")
Battery.palette.soft = sage
-- The theme build's function hook supplies both tints and is asked on each paint.
local theme_day, theme_night, asked = { 0xE2, 0xD3, 0xC0 }, { 0x5E, 0x4F, 0x3C }, 0
Battery.softTint = function() asked = asked + 1; return theme_day, theme_night end
mark:paintTo(target, 0, 0)
assert(asked > 0 and is(target, fillX(30), row_fill, 0xE2, 0xD3, 0xC0), "Soft fill takes the theme tint")
image = mark.image
mark:paintTo(target, 0, 0); assert(mark.image == image)
theme_day = { 0xC0, 0xD3, 0xE2 }
mark:paintTo(target, 0, 0); assert(mark.image ~= image and is(target, fillX(30), row_fill, 0xC0, 0xD3, 0xE2))
screen.night_mode = true
target:setInverse(1); mark:paintTo(target, 0, 0); target:setInverse(0)
assert(is(target, fillX(30), row_fill, 0x5E, 0x4F, 0x3C), "and the theme's night tint in night mode")
screen.night_mode = nil
Battery.softTint = function() end
mark:paintTo(target, 0, 0); assert(is(target, fillX(30), row_fill, sage[1], sage[2], sage[3]), "no theme tint: sage")
Battery.softTint = nil
-- Other looks never ask the theme.
asked = 0
Battery.softTint = function() asked = asked + 1; return theme_day, theme_night end
settings.kobo_battery_contrast = "split"
mark:restyle(); mark:paintTo(target, 0, 0); assert(asked == 0)
Battery.softTint = nil
mark:free(); assert(mark.image == nil)

-- ── The theme hook cannot break the mark ────────────────────────────────
-- Only three numbers are a tint, clamped to 0–255; anything else is the palette's.
settings.kobo_battery_contrast = "soft"
mark = Battery:new{ height = H }
mark:update(power)
local function softFill(hook, night)
    Battery.softTint = hook
    screen.night_mode = night or nil
    if night then target:setInverse(1) end
    local ok, err = pcall(mark.paintTo, mark, target, 0, 0)
    target:setInverse(0)
    screen.night_mode, Battery.softTint = nil, nil
    assert(ok, err)
    return rgb(target, fillX(30), row_fill)
end
local function same(c, pr, pg, pb) return c[1] == pr and c[2] == pg and c[3] == pb end
local nan = 0 / 0
for name, hook in pairs({
    ["raises"] = function() error("theme not ready") end,
    ["returns strings"] = function() return "#c9d8c2", "#4d5e49" end,
    ["returns short tables"] = function() return { 1, 2 }, { 3 } end,
    ["returns four numbers"] = function() return { 1, 2, 3, 4 }, { 1, 2, 3, 4 } end,
    ["returns numerals"] = function() return { "1", "2", "3" }, { "1", "2", "3" } end,
    ["returns NaN"] = function() return { 1, nan, 3 }, { nan, 2, 3 } end,
    ["returns nothing"] = function() end,
    ["returns a number"] = function() return 7, 8 end,
}) do
    assert(same(sage, softFill(hook)), "a hook that " .. name .. " means the palette's sage")
    assert(same(soft_night, softFill(hook, true)), "a hook that " .. name .. " means the palette's night tone")
end
assert(Battery.last_error:find("theme tint: ", 1, true) and Battery.last_error:find("theme not ready", 1, true)
    and warned("theme tint") == 1, "a failing hook is logged once")
assert(same({ 255, 0, 12 }, softFill(function() return { 300.5, -4, 12.25 }, { 1, 2, 3 } end)),
    "a tint is clamped to 0–255 and rounded")
assert(same({ 0, 255, 255 }, softFill(function() return { -math.huge, math.huge, 254.5 } end)))
assert(same({ 10, 20, 30 }, softFill(function() return { 10, 20, 30 } end)), "a valid day tint is used")
assert(same(soft_night, softFill(function() return { 10, 20, 30 } end, true)), "with the palette's night tone")
assert(same({ 1, 2, 3 }, softFill(function() return "day", { 1, 2, 3 } end, true)), "each tint is checked on its own")
-- The palette is checked the same way.
Battery.palette.soft, Battery.palette.soft_night = "sage", { 1, 2 }
assert(same(sage, softFill()) and same(soft_night, softFill(nil, true)), "a broken palette entry means the default")
Battery.palette.soft, Battery.palette.soft_night = sage, soft_night
local palette = Battery.palette
Battery.palette = nil
assert(same(sage, softFill()), "and so does a missing palette")
Battery.palette = palette
Battery.palette.red = { 300, "x", 0 }
bb = painted("inside", "split", nil, 14)
assert(is(bb, g.inset + 3, row_fill, red[1], red[2], red[3]), "a broken red means the default red")
Battery.palette.red = red
mark:free()
settings = {}

-- ── A mark that cannot be composed never breaks its bar ─────────────────
local function plain(target_bb, where)
    -- Outline and fill at 30%, and nothing where the number would be.
    assert(is(target_bb, 1, mid, 0, 0, 0) and is(target_bb, g.nub_x + 1, mid, 0, 0, 0)
        and is(target_bb, g.inset + 3, mid, 0, 0, 0) and is(target_bb, fillX(29) - 1, mid, 0, 0, 0), where)
    for x = fillX(31) + 1, g.inset + g.fill_w - 1 do
        assert(is(target_bb, x, mid, 255, 255, 255), where .. ": no text")
    end
end
local function fresh() target:fill(BB.COLOR_WHITE); return target end
level, charging, charged = 30, false, false
local real_paint, real_face, real_new = Text.paintTo, package.loaded["ui/font"].getFace, BB.new
for name, fault in pairs({
    ["a glyph cannot be rendered"] = function() Text.paintTo = function() error("glyph render failed") end end,
    ["the font has no face"] = function() package.loaded["ui/font"].getFace = function() return nil end end,
}) do
    local before = warned("compose")
    mark = Battery:new{ height = H }
    mark:update(power)
    fault()
    local ok, err = pcall(mark.paintTo, mark, fresh(), 0, 0)
    assert(ok, name .. ": " .. tostring(err))
    plain(target, name)
    assert(mark.failed and mark.image and not mark.label_box and not mark.font_size, name)
    assert(Battery.last_error:find("compose: ", 1, true))
    -- The failing key is remembered: nothing is composed again on the next paints.
    local composed, widgets = mark.image, #text_widgets
    for _ = 1, 3 do mark:paintTo(fresh(), 0, 0) end
    plain(target, name)
    assert(mark.image == composed and #text_widgets == widgets, name .. ": not retried on every paint")
    assert(not mark:update(power) and mark.image == composed, "an unchanged reading keeps the plain mark")
    -- A new level is a new key and is tried once more.
    level = 31
    assert(mark:update(power))
    mark:paintTo(fresh(), 0, 0)
    assert(mark.failed and mark.image ~= composed, name .. ": a new key is tried")
    assert(warned("compose") <= math.max(before, 1), "logged once")
    -- Once the fault clears, the next change shows the number again.
    Text.paintTo, package.loaded["ui/font"].getFace = real_paint, real_face
    widgets = #text_widgets
    mark:paintTo(fresh(), 0, 0)
    assert(mark.failed and #text_widgets == widgets, "the same key is still not retried")
    level = 30
    mark:update(power)
    mark:paintTo(fresh(), 0, 0)
    assert(not mark.failed and mark.label_box and mark.font_size and is(target, edge + 1, mid, 0, 0, 0),
        name .. ": recovers")
    mark:free()
    assert(not mark.failed and not mark.image)
end
assert(warned("compose") == 1, "a failing mark is logged once")
-- Not even the plain mark can be composed: nothing is painted and nothing raises.
mark = Battery:new{ height = H }
mark:update(power)
BB.new = function() error("out of memory") end
local ok, err = pcall(mark.paintTo, mark, fresh(), 0, 0)
BB.new = real_new
assert(ok, err)
assert(mark.failed and mark.image == nil)
for y = 0, H - 1 do
    for x = 0, mark.width - 1 do assert(is(target, x, y, 255, 255, 255), "nothing painted") end
end
mark:paintTo(target, 0, 0); assert(mark.image == nil, "and not retried")
level = 31; mark:update(power); mark:paintTo(fresh(), 0, 0)
assert(not mark.failed and mark.image and is(target, 1, mid, 0, 0, 0), "recovers on the next change")
-- A target that cannot be painted on, and a mark without a look.
ok, err = pcall(mark.paintTo, mark, { getType = function() return BB.TYPE_BBRGB32 end }, 0, 0)
assert(ok, err); assert(Battery.last_error:find("paint: ", 1, true))
ok, err = pcall(mark.paintTo, mark, nil, 0, 0); assert(ok, err)
ok, err = pcall(Battery.paintTo, { height = H, width = 1 }, target, 0, 0); assert(ok, err)
mark:free(); mark:free()
-- A power device or settings store that raises: "?" and the defaults.
mark = Battery:new{ height = H }
level = 30; mark:update(power)
ok, err = pcall(mark.update, mark, { getCapacity = function() error("no gauge") end })
assert(ok and err == true and mark.look.label == "?" and mark.look.mode == "unknown", "a failed read shows ?")
ok, err = pcall(mark.update, mark, nil); assert(ok and err == false)
mark:update(power); assert(mark.look.label == "30")
settings.kobo_battery_style = "icon"; mark:restyle(); assert(mark.look.style == "icon")
local read_setting = G_reader_settings.readSetting
G_reader_settings.readSetting = function() error("settings closed") end
ok, err = pcall(mark.restyle, mark)
G_reader_settings.readSetting = read_setting
assert(ok and err == true and mark.look.style == "inside" and mark.look.contrast == "split",
    "unreadable settings mean the defaults")
settings = {}
mark:free()
-- The bar's entry point: the mark, or nil and the reason.
mark, err = Battery.create(H)
assert(mark and err == nil and mark.width == g.w and mark.look.label == "?" and getmetatable(mark) == Battery)
for _, bad in ipairs({ "60", {}, false, 0, 0 / 0, math.huge }) do
    mark, err = Battery.create(bad)
    assert(mark == nil and err ~= nil, "create returns nil for a height it cannot use")
end
mark, err = Battery.create(); assert(mark == nil and err ~= nil)
level, charging, charged = 72, false, false

-- ── In the Status Bar: layout, taps and repaint only on change ──────────
local dirty, scheduled, host_events, popup_opens = {}, {}, {}, 0
local shown_window
package.loaded["ui/uimanager"] = {
    setDirty = function(_, window, kind, region) dirty[#dirty + 1] = { window = window, kind = kind, region = region } end,
    scheduleIn = function(_, _, fn) scheduled[fn] = true end,
    unschedule = function(_, fn) scheduled[fn] = nil end,
    isWidgetShown = function(_, window) return window == shown_window end,
    nextTick = function() end,
    show = function() end,
}
local Geom = { new = function(_, o) function o:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
    return o end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/event"] = { new = function(_, name) return { name = name } end }
package.loaded.gettext = function(text) return text end
package.loaded["ui/gesturerange"] = base:extend{}
package.loaded["ui/widget/container/inputcontainer"] = base:extend{}
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
package.loaded["ui/widget/infomessage"] = base:extend{}
package.loaded.datetime = { secondsToHour = function() return "19:42" end,
    secondsToDateTime = function() return "date" end }
local Icon = base:extend{}
function Icon:getSize() return { w = self.width, h = self.height } end
function Icon:paintTo(bb, x, y)
    bb:paintRect(x + 6, y + 6, self.width - 12, self.height - 12, BB.COLOR_BLACK)
end
package.loaded["ui/widget/iconwidget"] = Icon
local StatusBar = dofile(patches .. "/kobo-status-bar.lua")
assert(StatusBar.Battery == Battery and package.loaded.kobo_battery_icon == Battery,
    "the Status Bar exports the one battery module")
local BATTERY, WIFI, BLUETOOTH = 2, 3, 4

local function bar(reader)
    local window = { handleEvent = function(_, event) host_events[#host_events + 1] = event.name end }
    local status = StatusBar:new{ width = 1264, host = window, show_parent = window, reader = reader,
        popups = { status = function() return {} end, open = function() popup_opens = popup_opens + 1 end },
        back = function() end, search = function() end }
    return status, window
end
local canvas = BB.new(1264, StatusBar.height(), BB.TYPE_BBRGB32)
level, charging, charged = 72, false, false
for _, reader in ipairs({ false, true }) do
    local status, window = bar(reader)
    shown_window = window
    local slot = status.slots[BATTERY]
    assert(not slot.label and not slot.label_ink and not slot.icon_name, "no percentage label beside the battery")
    assert(slot.icon.height == StatusBar.pixels(18) and slot.icon_size == slot.icon.height)
    assert(slot.icon.width <= StatusBar.pixels(62), "the battery stays within the old icon-and-label budget")
    status:paintTo(canvas, 0, 0)
    assert(status.active and slot.icon.look.label == "72" and slot.icon.look.tone == "ink")
    local first = reader and 1 or BATTERY
    assert(status.first_slot == first)
    local left = reader and status.slots[1].region.x + status.slots[1].region.w or 0
    assert(slot.region.x == left and slot.icon_x >= left and slot.icon_x + slot.icon.width <= slot.region.x + slot.region.w)
    assert(slot.region.x + slot.region.w == status.slots[WIFI].region.x, "touch regions still tile")
    assert(slot.region.w >= StatusBar.pixels(24))
    -- The mark is vertically centered in the bar and painted where the slot says.
    local top = math.floor((slot.region.h - slot.icon_size) / 2)
    assert(is(canvas, slot.icon_x + math.floor(slot.icon.width / 3), top + 1, 0, 0, 0)
        and is(canvas, slot.icon_x + math.floor(slot.icon.width / 3), top - 2, 255, 255, 255))
    -- Tap still opens the battery statistics; a hold is not taken by the battery.
    local center = { x = slot.region.x + math.floor(slot.region.w / 2), y = 40 }
    assert(status:onStatusTap(nil, { pos = center }) and host_events[#host_events] == "ShowBatteryStatistics")
    assert(popup_opens == 0)
    if reader then assert(not status:onStatusHold(nil, { pos = center })) end

    -- Repaint only when the level, the charging state or a setting changes.
    local function refreshes(change)
        local n, reads = #dirty, power_reads
        if change then change() end
        status:refresh(true)
        assert(power_reads == reads + 1, "one capacity read per refresh, as before")
        return #dirty - n
    end
    assert(refreshes() == 0, "an unchanged reading repaints nothing")
    assert(refreshes(function() level = 72.4 end) == 0, "the same shown level repaints nothing")
    local wifi_x, bluetooth_x = status.slots[WIFI].icon_x, status.slots[BLUETOOTH].icon_x
    assert(refreshes(function() level = 71 end) == 1, "a new level repaints")
    local last = dirty[#dirty]
    assert(last.window == window and last.kind == "ui" and last.region.x == slot.region.x
        and last.region.w == slot.region.w and last.region.h == StatusBar.height() - 1,
        "a level change refreshes the battery region only")
    assert(refreshes() == 0)
    assert(refreshes(function() charging = true end) == 1 and slot.icon.look.bolt == "lead")
    assert(refreshes() == 0)
    assert(refreshes(function() charged = true end) == 0 and slot.icon.look.mode == "charged"
        and slot.icon.look.bolt == "lead", "charging to charged at the same level repaints nothing")
    for _ = 1, 4 do
        assert(refreshes(function() charged = not charged end) == 0, "flapping at full repaints nothing")
    end
    assert(refreshes(function() charging, charged = false, true end) == 0, "still on the charger")
    assert(refreshes(function() charging, charged = false, false end) == 1 and not slot.icon.look.bolt)
    assert(refreshes(function() level = 14 end) == 1 and slot.icon.look.tone == "red")
    assert(refreshes(function() level = 15 end) == 1 and slot.icon.look.tone == "ink")
    assert(refreshes(function() level = nil end) == 1 and slot.icon.look.label == "?")
    assert(refreshes() == 0)
    assert(refreshes(function() level = 100 end) == 1 and slot.icon.look.label == "100")
    assert(refreshes(function() settings.kobo_battery_contrast = "soft" end) == 1 and slot.icon.look.tone == "soft")
    assert(refreshes(function() settings.kobo_battery_contrast = "outline" end) == 1)
    assert(refreshes(function() settings.kobo_battery_style = "icon" end) == 1 and slot.icon.look.label == nil)
    assert(refreshes(function() settings.kobo_battery_contrast = "split" end) == 0,
        "Number contrast changes nothing in Icon only")
    assert(refreshes(function() settings.kobo_battery_style = "bogus" end) == 1 and slot.icon.look.style == "inside")
    assert(refreshes(function() settings = {} end) == 0, "the defaults equal the fallback")
    assert(status.slots[WIFI].icon_x == wifi_x and status.slots[BLUETOOTH].icon_x == bluetooth_x,
        "no level, state or style moves the radio marks")
    -- The Status Bar events still reach the battery.
    charging = true
    local n = #dirty; status:onCharging(); assert(#dirty == n + 1 and slot.icon.look.bolt == "lead")
    charging = false
    n = #dirty; status:onNotCharging(); assert(#dirty == n + 1 and not slot.icon.look.bolt)
    -- The Kobo can still report charging right after an unplug: a recheck
    -- a few seconds later shows the new state without waiting for the minute.
    charging = true; status:onCharging()
    n = #dirty; status:onNotCharging(); assert(#dirty == n and slot.icon.look.bolt, "the state is still stale")
    assert(scheduled[status.charge_recheck], "a charge event schedules a recheck")
    charging = false; scheduled[status.charge_recheck] = nil; status.charge_recheck()
    assert(#dirty == n + 1 and not slot.icon.look.bolt, "the recheck shows the unplugged battery")
    assert(scheduled[status.charge_recheck], "a second recheck follows")
    scheduled[status.charge_recheck] = nil; status.charge_recheck()
    assert(#dirty == n + 1 and not scheduled[status.charge_recheck], "two rechecks, then the minute tick")
    -- A setting changed elsewhere shows on the next paint and refreshes its region once.
    settings.kobo_battery_style = "icon"
    n, power_reads = #dirty, 0
    status:paintTo(canvas, 0, 0)
    assert(slot.icon.look.style == "icon" and power_reads == 0 and #dirty == n + 1
        and dirty[#dirty].region.x == slot.region.x and dirty[#dirty].region.w == slot.region.w)
    status:paintTo(canvas, 0, 0); assert(#dirty == n + 1, "a plain repaint queues nothing")
    image = slot.icon.image
    status:paintTo(canvas, 0, 0); assert(slot.icon.image == image, "repaints reuse the composed mark")
    settings = {}
    status:refresh(true)
    -- A number that cannot be rendered leaves the bar working, with a plain battery.
    Text.paintTo = function(widget, ...)
        if #widget.text == 1 then error("glyph render failed") end
        return real_paint(widget, ...)
    end
    level = 30
    status:refresh(true)
    local painted_ok, paint_err = pcall(status.paintTo, status, canvas, 0, 0)
    Text.paintTo = real_paint
    assert(painted_ok, paint_err)
    assert(slot.icon.failed and is(canvas, slot.icon_x + 1, top + mid, 0, 0, 0)
        and is(canvas, slot.icon_x + g.inset + 3, top + mid, 0, 0, 0)
        and is(canvas, slot.icon_x + fillX(60), top + mid, 255, 255, 255), "the bar shows outline and fill")
    level = 72
    status:refresh(true)
    status:paintTo(canvas, 0, 0)
    assert(not slot.icon.failed and slot.icon.look.label == "72")
    -- A hidden bar reads nothing and frees its image with the bar.
    shown_window = nil
    n = #dirty; charging = true; status:onCharging(); assert(#dirty == n, "a hidden bar is not refreshed")
    charging = false
    status:free(); assert(slot.icon.image == nil)
    for fn in pairs(scheduled) do scheduled[fn] = nil end
    level = 72
end
-- Both sets of digits use the bundled bold serif.
local digits = 0
for _, widget in ipairs(text_widgets) do
    assert(widget.face.name == "noto/NotoSerif-Bold.ttf")
    if #widget.text == 1 then
        assert(not widget.bold and widget.padding == 0)
        digits = digits + 1
    else
        assert(widget.text == "19:42" and widget.bold)
    end
end
assert(digits > 0)

print("Verified the Status Bar battery: settings defaults and fallbacks, state mapping, the 15% threshold, "
    .. "charging, charged and unknown, continuous fill, split/soft/outline digits, the outline's separation, "
    .. "transparency on a tinted bar, grayscale, both night paths, theme hook validation, compose and paint "
    .. "failures, layout, taps and repaint only on change.")
