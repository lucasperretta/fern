-- run-host:
-- covers: patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- The battery mark of the status bar (KoboBatteryIcon.lua): its settings and their defaults, the state a power
-- reading maps to, what each state draws, the fill's width, and the painted result by day, in gray and at night,
-- on white and on a tinted bar (the outlined number at every level is in battery-outline.lua). Then what cannot break it: a theme hook that fails, text that cannot be
-- rendered, no memory, no power reading. Real glyphs are checked by the render harness (scene-battery.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local bar = T.use("status-bar")
local BB = require("ffi/blitbuffer")
local settings, screen, powerd, power, rgb = k.settings, k.screen, k.device.powerd, bar.power, bar.rgb
local Text = bar.widgets.TextWidget
local warnings, text_widgets = {}, 0
package.loaded.logger.warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end
function Text:init() text_widgets = text_widgets + 1 end
-- How often a failure of this kind was logged.
local function warned(kind)
    local n = 0
    for _, line in ipairs(warnings) do
        if line:find("Battery mark: " .. kind .. ":", 1, true) then n = n + 1 end
    end
    return n
end
local function choose(style, contrast)
    settings.kobo_battery_style, settings.kobo_battery_contrast = style, contrast
end
local function read(level, charging, charged)
    power.level, power.charging, power.charged = level, charging, charged
end

local Battery = package.loaded.kobo_battery_icon
check(type(Battery) == "table", "exported for the theme build")
check(T.patch("KoboBatteryIcon") == Battery and package.loaded.kobo_battery_icon == Battery,
    "loading the file again returns the module already loaded")

-- ── Settings: defaults and fallbacks ────────────────────────────────────
local function chosen() return table.concat({ Battery.settings() }, "/") end
eq(chosen(), "inside/split", "defaults are Percentage inside and Split color")
for i, bad in ipairs({ "", "Inside", "halo", 3, true, {} }) do
    choose(bad, bad)
    eq(chosen(), "inside/split", "an unknown value falls back to the default, value " .. i)
end
for _, style in ipairs({ "inside", "icon" }) do
    for _, contrast in ipairs({ "split", "soft", "outline" }) do
        choose(style, contrast)
        eq(chosen(), style .. "/" .. contrast, "a known style and contrast are kept")
    end
end
choose()

-- ── State mapping ───────────────────────────────────────────────────────
eq(Battery.LOW, 15, "the low battery threshold")
for _, case in ipairs({
    { "unknown", nil, message = "no level" },
    { "unknown", "72", true, true }, { "unknown", -1, true, true }, { "unknown", 101, true, true },
    { "unknown", 0 / 0, true, true }, { "unknown", true, true, true },
    { "low 14", 14 }, { "normal 15", 15 },
    { "low 14", 14.4 }, { "normal 15", 14.5, message = "the threshold applies to the level shown" },
    { "low 0", 0 }, { "low 1", 1 }, { "normal 100", 100 },
    { "charging 63", 63, true, false }, { "charging 5", 5, true, false, message = "charging wins over low" },
    { "charged 100", 100, true, true }, { "charged 100", 100, false, true, message = "full and still on the charger" },
    { "charged 97", 97, true, true, message = "charged wins over charging and keeps the real level" },
}) do
    local state = Battery.state(case[2], case[3], case[4])
    eq(state.mode .. (state.level and " " .. state.level or ""), case[1], case.message
        or ("level %s, charging %s, charged %s"):format(tostring(case[2]), tostring(case[3]), tostring(case[4])))
end

-- ── What is drawn ───────────────────────────────────────────────────────
local function look(style, contrast, ...) return Battery.lookFor(Battery.state(...), style, contrast) end
-- tone, label, bolt, digits, fill
for _, case in ipairs({
    { "ink 72 - split 0.72", "inside", "split", 72 }, { "red 0 - split 0", "inside", "split", 0 },
    { "red 14 - split 0.14", "inside", "split", 14 }, { "ink 15 - split 0.15", "inside", "split", 15 },
    { "red - - split 0.14", "icon", "split", 14 }, { "ink - - split 0.15", "icon", "split", 15 },
    { "ink - - split 0.72", "icon", "split", 72 },
    { "soft 72 - ink 0.72", "inside", "soft", 72 }, { "red 14 - ink 0.14", "inside", "soft", 14 },
    { "green 63 lead ink 0.63", "inside", "soft", 63, true }, { "ink 72 - outline 0.72", "inside", "outline", 72 },
    { "green 63 lead split 0.63", "inside", "split", 63, true },
    { "green 100 lead split 1", "inside", "split", 100, true, true },
    { "green - center split 0.63", "icon", "split", 63, true },
    { "green - center split 1", "icon", "split", 100, false, true },
    { "- ? - split 0", "inside", "split", nil, true, true }, { "- ? - split 0", "icon", "split", nil, true, true },
    -- Number contrast is for the percentage: Icon only ignores it.
    { "ink - - split 0.72", "icon", "soft", 72 }, { "ink - - split 0.72", "icon", "outline", 72 },
}) do
    local a = look(case[2], case[3], case[4], case[5], case[6])
    eq(("%s %s %s %s %s"):format(a.tone or "-", a.label or "-", a.bolt or "-", a.digits, a.fill),
        case[1], ("%s, %s at %s%s"):format(case[2], case[3], tostring(case[4]), (case[5] or case[6]) and " on the charger" or ""))
end
eq(look("icon", "soft", 72).key, look("icon", "split", 72).key, "Icon only: the contrast is no change")
check(look("inside", "soft", 72).key ~= look("inside", "split", 72).key, "with the percentage it is one")
eq(look("bogus", "bogus", 72).key, look("inside", "split", 72).key, "unknown choices draw the default")
eq(look("inside", "split", 72).key, look("inside", "split", 72.3).key, "the same shown level is no change")
-- The key changes with the level, being on the charger and the settings only.
local keys = {}
for _, args in ipairs({ { "inside", "split", 72 }, { "inside", "split", 71 }, { "inside", "split", 72, true },
        { "inside", "split", 14 }, { "inside", "split", 14, true }, { "icon", "split", 72 },
        { "inside", "soft", 72 }, { "inside", "outline", 72 }, { "inside", "split" } }) do
    local key = look(unpack(args, 1, 5)).key
    check(not keys[key], "distinct states have distinct keys: " .. key)
    keys[key] = true
end
-- Charging and charged paint the same mark, so flapping between them at full repaints nothing.
for _, style in ipairs({ "inside", "icon" }) do
    local charged = look(style, "split", 100, true, true).key
    check(look(style, "split", 100, true, false).key == charged and look(style, "split", 100, false, true).key == charged,
        style .. ": charging and charged share a key")
    check(charged ~= look(style, "split", 100).key and charged ~= look(style, "split", 99, true, true).key,
        style .. ": off the charger, or at another level, the key differs")
end

-- ── Fill width ──────────────────────────────────────────────────────────
local H = 60
local g = Battery.geometry(H)
local reference = Battery.geometry(54)
check(reference.w == 118 and reference.body_w == 109 and reference.stroke == 5 and reference.inset == 9,
    "the approved body at 54 px")
check(reference.fill_w == 91 and reference.fill_h == 36 and reference.nub_h == 18, "the approved fill box and nub at 54 px")
check(g.h == H and g.w > g.body_w and g.body_w > 1.9 * H, "a wide body with a terminal nub")
eq(Battery.fillWidth(g, 0), 0, "0% has no fill")
check(Battery.fillWidth(g, 0.01) == g.fill_min and g.fill_min >= 2, "any level above 0 shows a sliver")
eq(Battery.fillWidth(g, 1), g.fill_w, "100% fills the box")
local previous, steps, shrinks = 0, 0, nil
for percent = 1, 100 do
    local width = Battery.fillWidth(g, percent / 100)
    if width < previous then shrinks = shrinks or percent end
    if width > previous then steps = steps + 1 end
    previous = width
end
eq(shrinks, nil, "the fill never shrinks as the level rises")
check(steps >= 60, "the fill is continuous, not a few steps")

-- ── Pixels ──────────────────────────────────────────────────────────────
local WHITE, INK = { 255, 255, 255 }, { 0, 0, 0 }
local is = bar.is
-- The first pixel of an area, right and bottom edge excluded, that fails; nil when all pass.
local function first(bb, x0, y0, x1, y1, bad)
    for y = y0, y1 - 1 do
        for x = x0, x1 - 1 do
            if bad(rgb(bb, x, y)) then return x .. "," .. y end
        end
    end
end
local function painted(style, contrast, opts, ...)
    opts = opts or {}
    choose(style, contrast)
    settings.color_rendering = opts.color
    screen.night_mode = opts.night or false
    read(...)
    local mark = Battery:new{ height = H }
    mark:update(powerd)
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
    choose()
    settings.color_rendering, screen.night_mode = nil, false
    return bb, mark
end
local mid = math.floor(H / 2)
local row_fill = g.inset + math.ceil(g.fill_r) + 1 -- in the fill box: below its round corners, above the digits
local function fillX(percent) return g.inset + math.floor(g.fill_w * percent / 100) end
local palette = Battery.palette
local red, green, soft, soft_night = palette.red, palette.green, palette.soft, palette.soft_night
check(red[1] > 2 * red[2] and red[1] > 2 * red[3] and green[2] > 2 * green[1] and green[2] > 2 * green[3],
    "red and green are strong enough for the color filter")
local function gray(c)
    local v = math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
    return { v, v, v }
end

local bb, mark = painted("inside", "split", nil, 72)
check(mark.image:getType() == BB.TYPE_BBRGB32 and mark.width == g.w, "composed in color, as wide as the geometry says")
check(is(bb, math.floor(g.body_w / 2), 1, INK) and is(bb, 1, mid, INK), "body outline in ink")
check(is(bb, g.nub_x + 1, mid, INK) and is(bb, g.nub_x + 1, 2, WHITE), "terminal nub")
check(is(bb, g.body_w, mid, WHITE), "a gap separates the nub from the body")
check(is(bb, fillX(30), row_fill, INK) and is(bb, fillX(90), row_fill, WHITE), "ink fill to 72%")
check(is(bb, fillX(71) - 1, row_fill, INK) and is(bb, fillX(73) + 1, row_fill, WHITE), "the fill ends at the level")
-- Split color: the stand-in digits are solid, so they flip exactly at the fill edge.
local text_left, text_right = (18 - 0.2) * g.kx - 12, (18 - 0.2) * g.kx + 12
bb = painted("inside", "split", nil, 50)
local edge = g.inset + Battery.fillWidth(g, 0.5)
check(edge > text_left and edge < text_right, "the 50% edge crosses the number")
check(is(bb, edge - 2, mid, WHITE) and is(bb, edge - 2, row_fill, INK), "digits are paper over the fill")
check(is(bb, edge + 1, mid, INK) and is(bb, edge + 1, row_fill, WHITE), "digits are ink over the empty part")
-- Soft fill: a tint, with ink digits on both sides of the edge.
bb = painted("inside", "soft", nil, 50)
check(is(bb, edge - 2, row_fill, soft) and is(bb, edge - 2, mid, INK) and is(bb, edge + 1, mid, INK),
    "Soft fill: tint and ink digits")
-- Outlined number: ink digits, a paper ring around them inside the solid fill.
bb = painted("inside", "outline", nil, 100)
local block_left
for x = g.inset, g.body_w do
    if is(bb, x, mid, INK) and is(bb, x - 1, mid, WHITE) then block_left = x; break end
end
check(block_left and is(bb, block_left - 2, mid, WHITE) and is(bb, g.inset + 2, mid, INK)
    and is(bb, block_left + 3, mid, INK), "Outlined number: ink digits, paper outline, solid fill")

-- Transparency: paper is the bar's background, so a tinted bar shows no white box.
local tint = { 0xE2, 0xD3, 0xC0 }
local function whitish(r, gr, b) return r >= 0xF0 and gr >= 0xF0 and b >= 0xF0 end
for _, contrast in ipairs({ "split", "soft", "outline" }) do
    for _, style in ipairs({ "inside", "icon" }) do
        for _, reading in ipairs({ { 100 }, { 72 }, { 50 }, { 14 }, { 0 }, { 63, true, false }, { 100, true, true }, {} }) do
            local where = ("%s, %s at %s%s: "):format(style, contrast, tostring(reading[1]), reading[2] and " charging" or "")
            bb, mark = painted(style, contrast, { background = tint }, reading[1], reading[2], reading[3])
            eq(first(bb, 0, 0, mark.width, H, whitish), nil, where .. "no white on a tinted bar")
            check(is(bb, 0, 0, tint) and not is(bb, mark.width - 1, mid, tint) and is(bb, g.body_w, mid, tint)
                and is(bb, g.nub_x + 1, 2, tint), where .. "around the body the bar shows through")
            check(is(bb, 1, mid, INK) and is(bb, g.nub_x + 1, mid, INK), where .. "the outline stays ink")
        end
    end
end
bb = painted("inside", "split", { background = tint }, 50)
check(is(bb, fillX(90), row_fill, tint) and is(bb, edge - 2, mid, tint) and is(bb, edge - 2, row_fill, INK)
    and is(bb, edge + 1, mid, INK), "the empty part and the paper digits are the bar's tint")
bb = painted("inside", "outline", { background = tint }, 100)
check(is(bb, block_left - 2, mid, tint) and is(bb, block_left, mid, INK), "the paper outline is the bar's tint")
local lead_x, bolt_y = math.floor((8.1 - 0.2) * g.kx), math.floor((8.9 - 0.2) * g.k)
bb = painted("inside", "split", { background = tint }, 63, true, false)
check(is(bb, lead_x, bolt_y, tint), "the paper bolt is the bar's tint")
-- Night, inverted buffer: the tint the bar painted is what shows in the paper parts.
bb = painted("inside", "split", { background = tint, night = true, inverted = true }, 50)
local back = { rgb(bb, 0, 0) }
check(back[1] == 255 - tint[1] and back[2] == 255 - tint[2] and back[3] == 255 - tint[3], "night inverts the bar's tint")
check(is(bb, fillX(90), row_fill, back) and is(bb, edge - 2, mid, back) and is(bb, 1, mid, WHITE),
    "night: paper is the bar's background, ink is light")
-- Antialiased edges blend with the background: on the corner of the body, between ink and tint.
bb = painted("inside", "split", { background = tint }, 72)
local blended, mixed = 0, nil
for x = 0, math.ceil(g.radius) do
    local r, gr, b = rgb(bb, x, 1)
    if r > 0 and r < tint[1] then
        blended = blended + 1
        if math.abs(r / tint[1] - gr / tint[2]) >= 0.03 or math.abs(r / tint[1] - b / tint[3]) >= 0.03 then mixed = x end
    end
end
check(blended > 0, "the corner has edge pixels")
eq(mixed, nil, "an edge pixel is the tint darkened, not white mixed in")

bb = painted("inside", "split", nil, 14)
check(is(bb, g.inset + 3, row_fill, red), "14% fills red")
bb = painted("inside", "split", nil, 15)
check(is(bb, g.inset + 3, row_fill, INK), "15% fills ink")
bb = painted("icon", "split", nil, 5)
check(is(bb, g.inset + 1, mid, red) and is(bb, fillX(50), mid, WHITE), "Icon only: a red sliver and no number")
bb = painted("inside", "split", nil, 0)
check(is(bb, g.inset + 1, row_fill, WHITE), "0% has no fill")

-- Charging and charged: green with a bolt.
bb = painted("inside", "split", nil, 63, true, false)
check(is(bb, fillX(40), row_fill, green) and is(bb, fillX(90), row_fill, WHITE), "charging fills green to the level")
check(is(bb, lead_x, bolt_y, WHITE) and is(bb, lead_x, g.h - g.inset - 2, green),
    "a small paper bolt sits on the green fill before the number")
bb = painted("inside", "split", nil, 63)
check(is(bb, lead_x, bolt_y, INK), "no bolt off the charger")
bb = painted("inside", "split", nil, 100, true, true)
check(is(bb, fillX(97), row_fill, green) and is(bb, lead_x, bolt_y, WHITE),
    "charged on the charger stays green with the bolt")
bb = painted("inside", "soft", nil, 63, true, false)
check(is(bb, lead_x, bolt_y, INK) and is(bb, fillX(40), row_fill, green), "Soft fill keeps an ink bolt")
-- Icon only: the centered bolt is split where the fill passes under it.
local center_x = math.floor((18.3 - 0.2) * g.kx)
bb = painted("icon", "split", nil, 63, true, false)
check(is(bb, center_x, bolt_y, WHITE) and is(bb, fillX(20), row_fill, green), "Icon only: a paper bolt over the green fill")
bb = painted("icon", "split", nil, 40, true, false)
check(fillX(40) < center_x and is(bb, center_x, bolt_y, INK) and is(bb, fillX(90), row_fill, WHITE),
    "the bolt is ink beyond the fill")
bb = painted("icon", "split", nil, 50, true, false)
check(is(bb, math.floor((15.6 - 0.2) * g.kx), math.floor((9.2 - 0.2) * g.k), WHITE)
    and is(bb, math.floor((20.6 - 0.2) * g.kx), math.floor((8.7 - 0.2) * g.k), INK),
    "one bolt: paper over the fill, ink past it")

for _, style in ipairs({ "inside", "icon" }) do
    bb, mark = painted(style, "split", nil, nil, true, true)
    check(mark.look.label == "?" and is(bb, g.inset + 3, row_fill, WHITE)
        and is(bb, math.floor((18 - 0.2) * g.kx), mid, INK), style .. ": unknown paints ? and no fill")
end

-- Without a fill the number, "?" and the bolt still show, at the height the Libra Colour's bar uses: there the
-- column before the fill box rounds to a trace of a fill that has no color (at 60 px it does not).
do
    local low, readings = reference, { { 0 }, { 0, true }, {}, { 1 }, { 1, true } }
    local row, bolt_row = math.floor(low.h / 2), math.floor((8.9 - 0.2) * low.k)
    local function shows(style, contrast, night, count)
        for i = 1, count do
            local percent, charging = readings[i][1], readings[i][2]
            local where = ("54 px, %s, %s at %s%s%s: "):format(style, contrast, tostring(percent),
                charging and " charging" or "", night and ", night" or "")
            choose(style, contrast)
            screen.night_mode = night
            read(percent, charging, false)
            local small = Battery:new{ height = low.h }
            small:update(powerd)
            local canvas = BB.new(small.width, low.h, BB.TYPE_BBRGB32)
            canvas:fill(BB.COLOR_WHITE)
            small:paintTo(canvas, 0, 0)
            check(not small.failed, where .. "composed")
            local box, label, bolt = small.label_box, small.look.label, small.look.bolt
            if label then
                check(box and is(canvas, math.floor((box.left + box.right) / 2), row, INK), where .. "the number is ink")
            end
            if bolt then
                local x = math.floor(((bolt == "center" and 18.3 or 8.1) - 0.2) * low.kx)
                check(is(canvas, x, bolt_row, INK), where .. "the bolt is ink")
            end
            eq(is(canvas, low.inset + 1, row, WHITE), percent ~= 1, where .. "a sliver of fill at 1% only")
            small:free()
        end
    end
    shows("inside", "split", false, 5)
    shows("inside", "split", true, 5)
    shows("inside", "soft", false, 3)
    shows("inside", "outline", false, 3)
    for _, contrast in ipairs({ "split", "soft", "outline" }) do shows("icon", contrast, false, 3) end
    choose()
    screen.night_mode = false
end

-- Grayscale: the same shapes in gray.
bb, mark = painted("inside", "split", { color = false }, 14)
eq(mark.image:getType(), BB.TYPE_BB8A, "without color the mark is composed in 8-bit gray with alpha")
check(is(bb, g.inset + 3, row_fill, gray(red)), "gray: the low fill")
bb = painted("inside", "split", { color = false }, 63, true, false)
check(is(bb, fillX(40), row_fill, gray(green)) and is(bb, lead_x, bolt_y, WHITE), "gray: the charging fill and its bolt")
bb = painted("inside", "soft", { color = false }, 72)
check(is(bb, fillX(30), row_fill, gray(soft)), "gray: the soft fill")
bb, mark = painted("inside", "split", { gray8 = true }, 14)
check(mark.image:getType() == BB.TYPE_BB8A and bb:getPixel(g.inset + 3, row_fill):getColor8().a == gray(red)[1],
    "an 8-bit framebuffer never gets color, whatever the setting says")

-- Night: hues are painted as complements so the inversion shows them true.
for _, path in ipairs({ "inverted", "hardware" }) do
    local opts, where = { night = true, [path] = true }, " (" .. path .. ")"
    bb = painted("inside", "split", opts, 14)
    check(is(bb, g.inset + 3, row_fill, red), "night keeps red" .. where)
    check(is(bb, 1, mid, WHITE) and is(bb, fillX(90), row_fill, INK), "night: light ink on dark paper" .. where)
    bb = painted("inside", "split", opts, 63, true, false)
    check(is(bb, fillX(40), row_fill, green), "night keeps green" .. where)
    check(is(bb, lead_x, bolt_y, INK), "night: the bolt over the fill takes the paper color" .. where)
    bb = painted("inside", "split", opts, 72)
    check(is(bb, fillX(30), row_fill, WHITE), "night: the ink fill is light" .. where)
    bb = painted("inside", "soft", opts, 72)
    check(is(bb, fillX(30), row_fill, soft_night), "night uses the night tint" .. where)
    opts.color = false
    bb = painted("inside", "split", opts, 14)
    local v = 255 - gray(red)[1]
    check(is(bb, g.inset + 3, row_fill, { v, v, v }), "night without color: grays invert as they are" .. where)
end

-- ── The composed image is reused until something changes ────────────────
read(72, false, false)
choose(nil, "soft")
mark = Battery:new{ height = H }
mark:update(powerd)
local target = BB.new(mark.width, H, BB.TYPE_BBRGB32)
local function repaint() mark:paintTo(target, 0, 0); return mark.image end
local image = repaint()
eq(repaint(), image, "an unchanged mark reuses its image")
screen.night_mode = true
check(repaint() ~= image, "night has its own image")
screen.night_mode = false
image = repaint()
palette.soft = { 0xD9, 0xC8, 0xE2 }
check(repaint() ~= image and is(target, fillX(30), row_fill, { 0xD9, 0xC8, 0xE2 }), "the theme's palette changes the tint")
palette.soft = soft
-- The theme's function hook supplies both tints and is asked on each paint.
local theme_day, theme_night, asked = { 0xE2, 0xD3, 0xC0 }, { 0x5E, 0x4F, 0x3C }, 0
Battery.softTint = function() asked = asked + 1; return theme_day, theme_night end
image = repaint()
check(asked > 0 and is(target, fillX(30), row_fill, theme_day), "Soft fill takes the theme tint")
eq(repaint(), image, "the same theme tint reuses the image")
theme_day = { 0xC0, 0xD3, 0xE2 }
check(repaint() ~= image and is(target, fillX(30), row_fill, theme_day), "a new theme tint repaints")
screen.night_mode = true
target:setInverse(1); repaint(); target:setInverse(0)
check(is(target, fillX(30), row_fill, theme_night), "and the theme's night tint in night mode")
screen.night_mode = false
Battery.softTint = function() end
repaint()
check(is(target, fillX(30), row_fill, soft), "no theme tint: sage")
asked = 0
Battery.softTint = function() asked = asked + 1; return theme_day, theme_night end
choose(nil, "split")
mark:restyle(); repaint()
eq(asked, 0, "other looks never ask the theme")
Battery.softTint = nil
mark:free()
eq(mark.image, nil, "a freed mark drops its image")

-- ── The theme hook cannot break the mark ────────────────────────────────
-- Only three numbers are a tint, clamped to 0–255; anything else is the palette's.
choose(nil, "soft")
mark = Battery:new{ height = H }
mark:update(powerd)
-- Paints with this hook; the soft fill's color as "r g b".
local function fill(hook, night)
    Battery.softTint = hook
    screen.night_mode = night or false
    if night then target:setInverse(1) end
    local ok, err = pcall(mark.paintTo, mark, target, 0, 0)
    target:setInverse(0)
    screen.night_mode, Battery.softTint = false, nil
    assert(ok, err)
    return table.concat({ rgb(target, fillX(30), row_fill) }, " ")
end
local sage, sage_night, nan = table.concat(soft, " "), table.concat(soft_night, " "), 0 / 0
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
    eq(fill(hook), sage, "a hook that " .. name .. " means the palette's sage")
    eq(fill(hook, true), sage_night, "a hook that " .. name .. " means the palette's night tone")
end
check(Battery.last_error:find("theme tint: ", 1, true) and Battery.last_error:find("theme not ready", 1, true)
    and warned("theme tint") == 1, "a failing hook is logged once")
eq(fill(function() return { 300.5, -4, 12.25 }, { 1, 2, 3 } end), "255 0 12", "a tint is clamped to 0–255 and rounded")
eq(fill(function() return { -math.huge, math.huge, 254.5 } end), "0 255 255", "infinite numbers are clamped too")
eq(fill(function() return { 10, 20, 30 } end), "10 20 30", "a valid day tint is used")
eq(fill(function() return { 10, 20, 30 } end, true), sage_night, "with the palette's night tone")
eq(fill(function() return "day", { 1, 2, 3 } end, true), "1 2 3", "each tint is checked on its own")
-- The palette is checked the same way.
palette.soft, palette.soft_night = "sage", { 1, 2 }
eq(fill(), sage, "a broken palette entry means the default")
eq(fill(nil, true), sage_night, "a broken night entry means the default")
palette.soft, palette.soft_night = soft, soft_night
Battery.palette = nil
eq(fill(), sage, "and so does a missing palette")
Battery.palette = palette
palette.red = { 300, "x", 0 }
bb = painted("inside", "split", nil, 14)
check(is(bb, g.inset + 3, row_fill, red), "a broken red means the default red")
palette.red = red
mark:free()
choose()

-- ── A mark that cannot be composed never breaks its bar ─────────────────
local function colored(r) return r ~= 255 end
local function plain(message) -- outline and fill at 30%, and nothing where the number would be
    check(is(target, 1, mid, INK) and is(target, g.nub_x + 1, mid, INK) and is(target, g.inset + 3, mid, INK)
        and is(target, fillX(29) - 1, mid, INK), message .. ": outline and fill")
    eq(first(target, fillX(31) + 1, mid, g.inset + g.fill_w, mid + 1, colored), nil, message .. ": no text")
end
local function attempt() target:fill(BB.COLOR_WHITE); return pcall(mark.paintTo, mark, target, 0, 0) end
read(30, false, false)
local Font = bar.widgets.Font
local real_paint, real_face, real_new = Text.paintTo, Font.getFace, BB.new
for name, fault in pairs({
    ["a glyph cannot be rendered"] = function() Text.paintTo = function() error("glyph render failed") end end,
    ["the font has no face"] = function() Font.getFace = function() return nil end end,
}) do
    mark = Battery:new{ height = H }
    mark:update(powerd)
    fault()
    local ok, err = attempt()
    check(ok, name .. ": nothing raises: " .. tostring(err))
    plain(name)
    check(mark.failed and mark.image and not mark.label_box and not mark.font_size, name .. ": the plain mark")
    check(Battery.last_error:find("compose: ", 1, true), name .. ": the cause is kept")
    -- The failing key is remembered: nothing is composed again on the next paints.
    local composed, made = mark.image, text_widgets
    for _ = 1, 3 do attempt() end
    plain(name .. ", again")
    check(mark.image == composed and text_widgets == made, name .. ": not retried on every paint")
    check(not mark:update(powerd) and mark.image == composed, name .. ": an unchanged reading keeps the plain mark")
    power.level = 31
    check(mark:update(powerd), name .. ": a new level is a change")
    attempt()
    check(mark.failed and mark.image ~= composed, name .. ": a new key is tried")
    -- Once the fault clears, the next change shows the number again.
    Text.paintTo, Font.getFace = real_paint, real_face
    made = text_widgets
    attempt()
    check(mark.failed and text_widgets == made, name .. ": the same key is still not retried")
    power.level = 30
    mark:update(powerd)
    attempt()
    check(not mark.failed and mark.label_box and mark.font_size and is(target, edge + 1, mid, INK), name .. ": recovers")
    mark:free()
    check(not mark.failed and not mark.image, name .. ": freed")
end
eq(warned("compose"), 1, "a failing mark is logged once")
-- Not even the plain mark can be composed: nothing is painted and nothing raises.
mark = Battery:new{ height = H }
mark:update(powerd)
target:fill(BB.COLOR_WHITE)
BB.new = function() error("out of memory") end
local ok, err = pcall(mark.paintTo, mark, target, 0, 0)
BB.new = real_new
check(ok, "out of memory: nothing raises: " .. tostring(err))
check(mark.failed and mark.image == nil, "out of memory: no image")
eq(first(target, 0, 0, mark.width, H, function(r, gr, b) return r + gr + b ~= 765 end), nil, "out of memory: nothing painted")
repaint()
eq(mark.image, nil, "out of memory: not retried")
power.level = 31; mark:update(powerd); attempt()
check(not mark.failed and mark.image and is(target, 1, mid, INK), "out of memory: recovers on the next change")
-- A target that cannot be painted on, and a mark without a look.
ok, err = pcall(mark.paintTo, mark, { getType = function() return BB.TYPE_BBRGB32 end }, 0, 0)
check(ok, "a target that cannot be painted on: " .. tostring(err))
check(Battery.last_error:find("paint: ", 1, true), "the failed paint is kept as the cause")
ok, err = pcall(mark.paintTo, mark, nil, 0, 0)
check(ok, "no target: " .. tostring(err))
ok, err = pcall(Battery.paintTo, { height = H, width = 1 }, target, 0, 0)
check(ok, "a mark without a look: " .. tostring(err))
mark:free(); mark:free() -- twice raises nothing
-- A power device or settings store that raises: "?" and the defaults.
mark = Battery:new{ height = H }
power.level = 30; mark:update(powerd)
ok, err = pcall(mark.update, mark, { getCapacity = function() error("no gauge") end })
check(ok and err == true and mark.look.label == "?" and mark.look.mode == "unknown", "a failed read shows ?")
ok, err = pcall(mark.update, mark, nil)
check(ok and err == false, "no power device is the same reading")
mark:update(powerd)
eq(mark.look.label, "30", "the next reading shows again")
choose("icon"); mark:restyle()
eq(mark.look.style, "icon", "restyle takes the chosen style")
G_reader_settings.readSetting = function() error("settings closed") end
ok, err = pcall(mark.restyle, mark)
G_reader_settings.readSetting = nil -- back to the class's own
check(ok and err == true and mark.look.style == "inside" and mark.look.contrast == "split",
    "unreadable settings mean the defaults")
choose()
mark:free()
-- The bar's entry point: the mark, or nil and the reason.
mark, err = Battery.create(H)
check(mark and err == nil and mark.width == g.w and mark.look.label == "?" and getmetatable(mark) == Battery,
    "create returns a mark that has not read the battery yet")
for i, bad in ipairs({ "60", {}, false, 0, nan, math.huge }) do
    mark, err = Battery.create(bad)
    check(mark == nil and err ~= nil, "create returns nil for a height it cannot use, " .. i)
end
mark, err = Battery.create()
check(mark == nil and err ~= nil, "create returns nil without a height")
T.finish()
