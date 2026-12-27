--[[
Battery mark for the shared Status Bar (approved December 9; see "Battery
indicator" in docs/menu-redesign/theme-notes.md).

The mark is painted with Blitbuffer at the slot's pixel size. Its geometry is
the 40×18 grid of docs/menu-redesign/tools/battery-proposal.py: a rounded body
with a terminal nub and a fill that follows the real level.

Settings, both in G_reader_settings (the Theme & colors menu will add their rows):
  kobo_battery_style     "inside" (default): percentage inside the body
                         "icon": no number
  kobo_battery_contrast  for "inside" only:
                         "split" (default): ink digits over the empty part,
                             paper digits over the fill, split at the fill edge
                         "soft": a light tint as the fill, ink digits
                         "outline": ink digits with a paper outline, solid fill
Unknown or missing values fall back to the defaults.

Fill: red below 15%, green with a bolt while charging or charged on the
charger, ink otherwise; "?" and no fill when the level is unknown.

The mark is composed with transparency: paper is whatever the bar painted
under it, so a tinted bar shows no white box.

The mark never breaks its bar. `Battery.create(height)` returns the mark, or
nil when it cannot be built. A mark's update, restyle, paintTo and free never
raise: a mark that cannot be composed is painted as a plain outline and fill
without text until its state changes, and the cause is logged once.
]]
-- Loading the file again returns the module already loaded, so the Status
-- Bar, the theme hook and the tests share one table.
local loaded = package.loaded.kobo_battery_icon
if type(loaded) == "table" and type(loaded.lookFor) == "function" then return loaded end

local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")

local Screen = Device.screen
local floor, max, min, sqrt, abs = math.floor, math.max, math.min, math.sqrt, math.abs

local Battery = {}
Battery.__index = Battery

Battery.LOW = 15 -- below this level the fill is red
Battery.STYLES = { inside = true, icon = true }
Battery.CONTRASTS = { split = true, soft = true, outline = true }

-- Colors as they should look on screen. Red and green are the preview's
-- #c0392b and #3f8f4e with more saturation, because the Kaleido filter mutes
-- UI colors. `soft` is the Soft fill tint (sage) and `soft_night` its night tone.
local DEFAULTS = {
    red = { 0xCC, 0x2B, 0x1C },
    green = { 0x2A, 0x96, 0x44 },
    soft = { 0xC9, 0xD8, 0xC2 },
    soft_night = { 0x4D, 0x5E, 0x49 },
}
Battery.palette = {}
for name, color in pairs(DEFAULTS) do Battery.palette[name] = { color[1], color[2], color[3] } end
-- Theme hook: the Theme & colors build sets this to a function that returns
-- the day and night tints of Soft fill as { r, g, b }. It is asked on each
-- paint of a Soft fill mark, and a changed tint repaints the mark then.
-- A hook that fails, or a tint that is not three numbers, means the palette's.
Battery.softTint = nil

local INK = { 0, 0, 0 }

-- Grid coordinates of the preview's SVG.
local GRID_H = 17.6 -- body height including its stroke
local BOLT_CENTER = { 19.6, 3.2, 14.6, 9.6, 18.2, 9.6, 16.6, 14.8, 21.6, 8.4, 18, 8.4 }
local BOLT_LEAD = { 8.9, 4.2, 5.6, 9.4, 8.1, 9.4, 7.2, 13.8, 10.5, 8.6, 8, 8.6 }
local BOLT_STROKE = 0.3 -- half of the 0.6 stroke that rounds the bolt
local TEXT_CENTER, TEXT_CENTER_LEAD = 18, 21.6
local TEXT_LEFT, TEXT_LEFT_LEAD, TEXT_RIGHT = 4.2, 11.6, 31.8
local FONT_SHORT, FONT_LONG = 10.4, 9.4 -- one or two characters, three characters
local HALO = 1.2 -- half of the 2.4 outline stroke
local CLOSE = 0.9 -- Outlined number: pockets of fill narrower than twice this become paper

local function round(n) return floor(n + 0.5) end

-- The first failure of each kind goes to the log; the last one is kept for inspection.
local reported = {}
local function report(kind, err)
    Battery.last_error = kind .. ": " .. tostring(err)
    if reported[kind] then return end
    reported[kind] = true
    local ok, logger = pcall(require, "logger")
    if ok and type(logger) == "table" and type(logger.warn) == "function" then
        pcall(logger.warn, "Battery mark:", Battery.last_error)
    end
end

-- A color as three whole numbers from 0 to 255, or nil for anything else.
local function triple(value)
    if type(value) ~= "table" or value[4] ~= nil then return nil end
    local color = {}
    for i = 1, 3 do
        local n = value[i]
        if type(n) ~= "number" or n ~= n then return nil end
        color[i] = round(max(0, min(255, n)))
    end
    return color
end

local function paletteColor(name)
    local palette = Battery.palette
    return triple(type(palette) == "table" and palette[name]) or DEFAULTS[name]
end

local function softTints()
    local day, night
    local hook = Battery.softTint
    if hook ~= nil then
        local ok, first, second = pcall(hook)
        if ok then day, night = first, second else report("theme tint", first) end
    end
    return triple(day) or paletteColor("soft"), triple(night) or paletteColor("soft_night")
end

local function luma(c)
    return round(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3])
end

function Battery.settings()
    local style = G_reader_settings:readSetting("kobo_battery_style")
    local contrast = G_reader_settings:readSetting("kobo_battery_contrast")
    return Battery.STYLES[style] and style or "inside", Battery.CONTRASTS[contrast] and contrast or "split"
end

-- Map a power reading to the state the mark shows.
-- `charged` means full and still on the charger; it wins over `charging`.
function Battery.state(level, charging, charged)
    if type(level) ~= "number" or level ~= level or level < 0 or level > 100 then
        return { mode = "unknown" }
    end
    level = floor(level + 0.5)
    local mode = charged and "charged" or charging and "charging" or level < Battery.LOW and "low" or "normal"
    return { level = level, mode = mode }
end

-- What to draw for a state under the two settings.
--   fill   0..1 of the fill box
--   tone   "ink", "red", "green" or "soft"
--   label  digits or "?", nil for none
--   bolt   "center" (icon style), "lead" (before the number) or nil
--   digits "split", "ink" or "outline"
--   key    changes exactly when the mark must be repainted. Charging and
--          charged paint the same mark, so the key says "powered" for both.
function Battery.lookFor(state, style, contrast)
    if not Battery.STYLES[style] then style = "inside" end
    -- Number contrast applies to the percentage only.
    if style == "icon" or not Battery.CONTRASTS[contrast] then contrast = "split" end
    local look = { style = style, contrast = contrast, mode = state.mode, level = state.level, fill = 0 }
    if state.mode == "unknown" then
        look.label = "?"
    else
        local powered = state.mode == "charging" or state.mode == "charged"
        look.fill = state.level / 100
        look.tone = powered and "green" or state.mode == "low" and "red" or contrast == "soft" and "soft" or "ink"
        if powered then look.bolt = style == "icon" and "center" or "lead" end
        if style == "inside" then look.label = tostring(state.level) end
    end
    look.digits = contrast == "soft" and "ink" or contrast
    look.key = table.concat({ tostring(state.level), look.bolt and "powered" or state.mode, style, contrast }, ":")
    return look
end

-- ── Geometry ────────────────────────────────────────────────────────────
-- Straight edges are snapped to whole pixels so they stay crisp on e-ink.
local function geometry(height)
    local k = height / GRID_H
    local g = { h = height, k = k }
    g.stroke = max(2, round(1.63 * k))
    g.body_w = round(35.6 * k)
    g.radius = 4.73 * k
    g.inset = g.stroke + max(1, round(1.3 * k))
    g.fill_w, g.fill_h = g.body_w - 2 * g.inset, height - 2 * g.inset
    g.fill_r = 2 * k
    g.fill_min = max(2, round(1.6 * k))
    g.nub_x = g.body_w + max(1, round(0.4 * k))
    g.nub_w = max(2, round(2.6 * k))
    g.nub_h = round(6 * k)
    if (height - g.nub_h) % 2 == 1 then g.nub_h = g.nub_h + 1 end
    g.nub_r = 0.98 * k
    g.w = g.nub_x + g.nub_w
    g.kx = g.body_w / 35.6
    return g
end

-- Filled width in pixels: proportional, with a visible sliver above 0%.
local function fillWidth(g, fraction)
    if fraction <= 0 then return 0 end
    return min(g.fill_w, max(g.fill_min, round(g.fill_w * fraction)))
end

-- Antialiased coverage (0..1) of a rounded rectangle at a pixel center.
local function roundRect(px, py, x, y, w, h, r)
    if w <= 0 or h <= 0 then return 0 end
    r = max(0, min(r, w / 2, h / 2))
    local qx, qy = abs(px - x - w / 2) - (w / 2 - r), abs(py - y - h / 2) - (h / 2 - r)
    local ox, oy = max(qx, 0), max(qy, 0)
    local d = sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0) - r
    return max(0, min(1, 0.5 - d))
end

-- Signed distance to a polygon (negative inside); points are x1, y1, x2, y2…
local function polygonDistance(points, px, py)
    local n = #points / 2
    local best, inside = math.huge, false
    local jx, jy = points[2 * n - 1], points[2 * n]
    for i = 1, n do
        local ix, iy = points[2 * i - 1], points[2 * i]
        local ex, ey = jx - ix, jy - iy
        local wx, wy = px - ix, py - iy
        local t = max(0, min(1, (wx * ex + wy * ey) / (ex * ex + ey * ey)))
        local dx, dy = wx - ex * t, wy - ey * t
        best = min(best, dx * dx + dy * dy)
        if (iy > py) ~= (jy > py) and px < (jx - ix) * (py - iy) / (jy - iy) + ix then
            inside = not inside
        end
        jx, jy = ix, iy
    end
    best = sqrt(best)
    return inside and -best or best
end

-- ── Text ────────────────────────────────────────────────────────────────
-- Use the same bold serif as the clock, at the battery indicator's pixel size.
local function face(pixel_size)
    local unit = Screen:scaleBySize(1000) / 1000
    return Font:getFace("noto/NotoSerif-Bold.ttf", max(1, (pixel_size - 0.5) / unit))
end

-- Coverage of `text` in a strip as tall as the font's line. The strip starts
-- `pad` pixels before the first advance, so overhanging ink is kept.
local function textMask(text, pixel_size)
    local font = face(pixel_size)
    local pad = 4
    local widgets, pen, height = {}, 0, 0
    for char in text:gmatch(".") do
        local widget = TextWidget:new{ text = char, face = font, padding = 0 }
        local size = widget:getSize()
        widgets[#widgets + 1] = { widget = widget, x = pen }
        pen = pen + size.w
        height = max(height, size.h)
    end
    local advance = max(1, round(pen))
    local w = advance + 2 * pad
    local mask = { w = w, h = height, pad = pad, advance = advance, left = w, right = 0, top = height, bottom = 0 }
    if height > 0 then
        local canvas = BB.new(w, height, BB.TYPE_BB8)
        canvas:fill(BB.COLOR_WHITE)
        for _, item in ipairs(widgets) do
            item.widget:paintTo(canvas, pad + round(item.x), 0)
        end
        for y = 0, height - 1 do
            for x = 0, w - 1 do
                local a = canvas:getPixel(x, y).a
                if a < 255 then
                    mask[y * w + x] = (255 - a) / 255
                    if a < 160 then
                        mask.left, mask.right = min(mask.left, x), max(mask.right, x + 1)
                        mask.top, mask.bottom = min(mask.top, y), max(mask.bottom, y + 1)
                    end
                end
            end
        end
        canvas:free()
    end
    for _, item in ipairs(widgets) do item.widget:free() end
    if mask.left >= mask.right then -- nothing measurable: treat the strip as the ink
        mask.left, mask.right, mask.top, mask.bottom = pad, pad + advance, 0, height
    end
    return mask
end

-- Lining digits share one height. Centering every label on the "0" ink box
-- keeps the number from shifting by a pixel between levels.
local digit_lines = {}
local function digitLine(pixel_size)
    local line = digit_lines[pixel_size]
    if not line then
        local mask = textMask("0", pixel_size)
        line = { top = mask.top, bottom = mask.bottom }
        digit_lines[pixel_size] = line
    end
    return line
end

-- Largest label that fits its span of the body, placed in pixel coordinates.
local function placeLabel(g, look)
    local lead = look.bolt == "lead"
    local center = ((lead and TEXT_CENTER_LEAD or TEXT_CENTER) - 0.2) * g.kx
    local left = ((lead and TEXT_LEFT_LEAD or TEXT_LEFT) - 0.2) * g.kx
    local right = (TEXT_RIGHT - 0.2) * g.kx
    local size = max(6, round((#look.label >= 3 and FONT_LONG or FONT_SHORT) * g.k))
    while true do
        local mask = textMask(look.label, size)
        local line = digitLine(size)
        mask.x = round(center - mask.advance / 2) - mask.pad
        mask.y = round(g.h / 2 - (line.top + line.bottom) / 2)
        local fits = mask.x + mask.left >= left and mask.x + mask.right <= right
            and line.bottom - line.top <= g.fill_h - 2
        if fits or size <= 6 then
            mask.size = size
            return mask
        end
        size = size - 1
    end
end

-- Paper outline around the digits: the mask grown by `radius` pixels.
local function halo(mask, radius)
    local reach = floor(radius + 0.5)
    local disc = {}
    for dy = -reach, reach do
        for dx = -reach, reach do
            local weight = min(1, radius + 0.5 - sqrt(dx * dx + dy * dy))
            if weight > 0 then disc[#disc + 1] = { dx, dy, weight } end
        end
    end
    local grown = { reach = reach }
    for y = -reach, mask.h - 1 + reach do
        for x = -reach, mask.w - 1 + reach do
            local best = 0
            for _, offset in ipairs(disc) do
                local sx, sy = x + offset[1], y + offset[2]
                if sx >= 0 and sx < mask.w and sy >= 0 and sy < mask.h then
                    local value = mask[sy * mask.w + sx]
                    if value and value * offset[3] > best then best = value * offset[3] end
                end
            end
            if best > 0 then grown[y * (mask.w + 2 * reach) + x + reach] = best end
        end
    end
    function grown.at(x, y)
        if x < -reach or x >= mask.w + reach then return 0 end
        return grown[y * (mask.w + 2 * reach) + x + reach] or 0
    end
    return grown
end

-- Outlined number: the paper that separates the digits from the fill, as a
-- function of mark pixels. The outline alone leaves specks of fill inside the
-- counters of 0, 6, 8 and 9 and slivers between a digit and the round end of
-- the fill. Closing the paper (grow it, then shrink it back) finds every
-- pocket of fill narrower than twice CLOSE; those become paper too.
local function paperAround(g, label, fill_w)
    local ring = halo(label, HALO * g.k)
    local close = max(1, round(CLOSE * g.k))
    local disc = {}
    for dy = -close, close do
        for dx = -close, close do
            if dx * dx + dy * dy <= (close + 0.5) ^ 2 then disc[#disc + 1] = { dx, dy } end
        end
    end
    -- The paper to close: the outline, and the empty part from the fill's round
    -- end on. The gaps above, below and before the fill are left out, so the
    -- bands of fill over and under the digits stay.
    local cap = g.inset + fill_w - min(g.fill_r, fill_w / 2, g.fill_h / 2)
    local function paper(x, y)
        if ring.at(x - label.x, y - label.y) >= 0.5 then return true end
        return x + 0.5 > cap and roundRect(x + 0.5, y + 0.5, g.inset, g.inset, fill_w, g.fill_h, g.fill_r) < 0.5
    end
    local function table_of(x0, y0, x1, y1, value)
        local w, cells = x1 - x0, {}
        for y = y0, y1 - 1 do
            for x = x0, x1 - 1 do cells[(y - y0) * w + x - x0] = value(x, y) end
        end
        return function(x, y) return cells[(y - y0) * w + x - x0] end
    end
    -- True where every pixel of the disc around a pixel is `want` in `source`.
    local function all(source, want)
        return function(x, y)
            for i = 1, #disc do
                if source(x + disc[i][1], y + disc[i][2]) ~= want then return false end
            end
            return true
        end
    end
    -- Closing only adds paper within 2 × close of the outline, inside the fill box.
    local x0, x1 = label.x - ring.reach - 2 * close, label.x + label.w + ring.reach + 2 * close
    local y0, y1 = g.inset, g.inset + g.fill_h
    local far = 2 * close + 1
    local given = table_of(x0 - far, y0 - far, x1 + far, y1 + far, paper)
    -- `apart`: the disc around this pixel touches no paper. `open`: some such
    -- disc holds this pixel, so it is not closed.
    local apart = table_of(x0 - close - 1, y0 - close - 1, x1 + close + 1, y1 + close + 1, all(given, false))
    local none_apart = all(apart, false)
    local open = table_of(x0 - 1, y0 - 1, x1 + 1, y1 + 1, function(x, y) return not none_apart(x, y) end)
    -- A patch of fill that the paper cuts off from the rest, smaller than a
    -- strip of fill as tall as the box, is a stray dot: paper as well.
    local width, stray = x1 - x0, {}
    local function fill_at(x, y)
        return x >= x0 and x < x1 and y >= y0 and y < y1 and open(x, y) and not given(x, y)
            and not stray[(y - y0) * width + x - x0]
    end
    local seen = {}
    for y = y0, y1 - 1 do
        for x = x0, x1 - 1 do
            if fill_at(x, y) and not seen[(y - y0) * width + x - x0] then
                local patch, joined = { { x, y } }, false
                seen[(y - y0) * width + x - x0] = true
                local i = 1
                while i <= #patch do
                    local px, py = patch[i][1], patch[i][2]
                    if px == x0 or px == x1 - 1 then joined = true end -- the fill goes on outside
                    for _, to in ipairs({ { px + 1, py }, { px - 1, py }, { px, py + 1 }, { px, py - 1 } }) do
                        local at = (to[2] - y0) * width + to[1] - x0
                        if fill_at(to[1], to[2]) and not seen[at] then
                            seen[at] = true
                            patch[#patch + 1] = to
                        end
                    end
                    i = i + 1
                end
                if not joined and #patch < g.fill_h * close then
                    for _, at in ipairs(patch) do stray[(at[2] - y0) * width + at[1] - x0] = true end
                end
            end
        end
    end
    -- The outline grows each digit pixel by its own coverage, so beside a
    -- partly covered edge pixel (more ink than paper) it is only partly
    -- paper, and a faint tinge of fill shows 2 px out on the diagonal. Any
    -- pixel within `square` px (2 at the Libra's 54 px) of such a pixel, in
    -- both directions, is paper: no fill touches a digit.
    local square = max(1, round(HALO * g.k * 0.55))
    local function inkNear(x, y)
        local lx, ly = x - label.x, y - label.y
        for dy = -square, square do
            local sy = ly + dy
            if sy >= 0 and sy < label.h then
                for dx = -square, square do
                    local sx = lx + dx
                    if sx >= 0 and sx < label.w then
                        local v = label[sy * label.w + sx]
                        if v and v >= 0.5 then return true end
                    end
                end
            end
        end
        return false
    end
    return function(x, y)
        if x >= x0 and x < x1 and y >= y0 and y < y1 and not fill_at(x, y) then
            -- A pocket or a stray dot is paper. So is the soft edge of the
            -- outline, and of the fill's round end, where it faces one. An edge
            -- with fill beside it keeps its antialiasing.
            if not given(x, y) then return 1 end
            if not (fill_at(x - 1, y) or fill_at(x + 1, y) or fill_at(x, y - 1) or fill_at(x, y + 1)) then return 1 end
        end
        local value = ring.at(x - label.x, y - label.y)
        if value < 1 and inkNear(x, y) then return 1 end
        return value
    end
end

-- ── Color ───────────────────────────────────────────────────────────────
-- Everything is composed in day space: night mode inverts what is painted,
-- in the buffer or in the display hardware. Ink and paper invert into each
-- other. A hue would invert into its complement, so in night mode red, green
-- and the tint are painted as complements and come out true, as stock
-- highlights do. Without color the mark uses their gray, which inverts as is.
-- Returns the fill's color as painted, or nil when nothing is filled.
local function fillTone(look, rgb, night)
    local name = look.tone
    if not name or look.fill <= 0 then return nil end
    if name == "ink" then return INK end
    local c, night_c
    if name == "soft" then c, night_c = softTints() else c = paletteColor(name) end
    if not rgb then
        local gray = luma(c)
        return { gray, gray, gray }
    end
    if night then
        c = night_c or c
        return { 255 - c[1], 255 - c[2], 255 - c[3] }
    end
    return c
end

-- ── Composition ─────────────────────────────────────────────────────────
-- The image carries alpha: ink and fill are opaque and paper is transparent,
-- so paper digits, the outline and the empty part show the bar's background.
local function compose(g, look, fill_tone, rgb)
    local w, h = g.w, g.h
    local fill_w = fill_tone and fillWidth(g, look.fill) or 0
    -- Where the fill passes under them, split digits and the bolt turn to paper.
    local split_digits = look.digits == "split"
    local split_bolt = look.contrast ~= "soft"
    local fill_shape_w = split_digits and g.fill_w or fill_w

    local label = look.label and placeLabel(g, look)
    local paper = label and fill_w > 0 and look.digits == "outline" and paperAround(g, label, fill_w)
    local bolt
    if look.bolt then
        bolt = {}
        for i, value in ipairs(look.bolt == "center" and BOLT_CENTER or BOLT_LEAD) do
            bolt[i] = (value - 0.2) * (i % 2 == 1 and g.kx or g.k)
        end
        bolt.left, bolt.right = bolt[1], bolt[1]
        for i = 1, #bolt, 2 do
            bolt.left, bolt.right = min(bolt.left, bolt[i]), max(bolt.right, bolt[i])
        end
        bolt.grow = BOLT_STROKE * g.k
        -- The centered bolt is a hair taller than the fill box. Keep it inside,
        -- or its tips show as ink specks in the gap above and below the fill.
        bolt.top, bolt.bottom = g.inset, h - g.inset
    end

    -- A new buffer is zeroed: transparent until something is painted.
    local image = BB.new(w, h, rgb and BB.TYPE_BBRGB32 or BB.TYPE_BB8A)
    for y = 0, h - 1 do
        local py = y + 0.5
        for x = 0, w - 1 do
            local px = x + 0.5
            -- Color multiplied by its coverage, and the coverage.
            local r, gr, b, a = 0, 0, 0, 0
            -- Without a fill there is no color: the column before the box can round to a trace above 0.
            local filled = fill_w > 0 and px < g.inset + fill_w
                and roundRect(px, py, g.inset, g.inset, fill_shape_w, g.fill_h, g.fill_r) or 0
            if filled > 0 then
                a = paper and filled * (1 - paper(x, y)) or filled
                r, gr, b = fill_tone[1] * a, fill_tone[2] * a, fill_tone[3] * a
            end
            if label then
                local lx, ly = x - label.x, y - label.y
                if lx >= 0 and lx < label.w and ly >= 0 and ly < label.h then
                    local amount = label[ly * label.w + lx]
                    if amount then
                        local keep = 1 - amount
                        r, gr, b = r * keep, gr * keep, b * keep
                        a = a * keep + amount * (split_digits and 1 - filled or 1)
                    end
                end
            end
            if bolt and px > bolt.left - bolt.grow - 1 and px < bolt.right + bolt.grow + 1
                    and y >= bolt.top and y < bolt.bottom then
                local amount = max(0, min(1, 0.5 - (polygonDistance(bolt, px, py) - bolt.grow)))
                if amount > 0 then
                    local keep = 1 - amount
                    r, gr, b = r * keep, gr * keep, b * keep
                    a = a * keep + amount * (split_bolt and 1 - filled or 1)
                end
            end
            local line
            if x < g.body_w then
                line = roundRect(px, py, 0, 0, g.body_w, h, g.radius)
                    - roundRect(px, py, g.stroke, g.stroke, g.body_w - 2 * g.stroke, h - 2 * g.stroke,
                        g.radius - g.stroke)
            else
                line = roundRect(px, py, g.nub_x, (h - g.nub_h) / 2, g.nub_w, g.nub_h, g.nub_r)
            end
            if line > 0 then
                local keep = 1 - line
                r, gr, b = r * keep, gr * keep, b * keep
                a = a * keep + line
            end
            local alpha = round(min(1, a) * 255)
            if alpha > 0 then
                if rgb then
                    image:setPixel(x, y, BB.ColorRGB32(round(r / a), round(gr / a), round(b / a), alpha))
                else
                    image:setPixel(x, y, BB.Color8A(round(r / a), alpha))
                end
            end
        end
    end
    -- Where the number landed, for tests and render checks.
    local box = label and { size = label.size, left = label.x + label.left, right = label.x + label.right,
        top = label.y + label.top, bottom = label.y + label.bottom }
    return image, box
end

-- ── Widget ──────────────────────────────────────────────────────────────
function Battery:new(o)
    o = setmetatable(o or {}, self)
    assert(type(o.height) == "number" and o.height >= 1 and o.height < math.huge, "height: a number of pixels")
    o.geometry = geometry(o.height)
    o.width = o.geometry.w
    o.reading = Battery.state()
    o:restyle()
    return o
end

-- The Status Bar's entry point: the mark, or nil and the error when it cannot be built.
function Battery.create(height)
    local ok, mark = pcall(Battery.new, Battery, { height = height })
    if ok then return mark end
    report("create", mark)
    return nil, mark
end

function Battery:getSize()
    return { w = self.width, h = self.height }
end

-- Re-read the settings for the last power reading. True when the mark changed.
function Battery:restyle()
    local ok, style, contrast = pcall(Battery.settings)
    if not ok then
        report("settings", style)
        style, contrast = nil, nil
    end
    local look = Battery.lookFor(self.reading, style, contrast)
    local changed = not self.look or self.look.key ~= look.key
    self.look = look
    return changed
end

local function read(power)
    local level = power:getCapacity()
    local reading = Battery.state(level)
    if reading.mode ~= "unknown" then
        local charged = power:isCharged() and true or false
        reading = Battery.state(level, power:isCharging() and true or false, charged)
    end
    return reading
end

-- Read the power device. True when the mark changed. A failed read shows "?".
function Battery:update(power)
    local ok, reading = pcall(read, power)
    if not ok then
        report("power", reading)
        reading = Battery.state()
    end
    self.reading = reading
    return self:restyle()
end

local function paint(self, bb, x, y)
    local look = self.look
    local rgb = Screen.isColorEnabled and Screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32 or false
    local night = Screen.night_mode == true
    local fill_tone = fillTone(look, rgb, night)
    local key = table.concat({ look.key, tostring(rgb), tostring(night),
        fill_tone and table.concat(fill_tone, ",") or "" }, "|")
    if self.image_key ~= key then
        self:free()
        -- The key is kept on failure too, so a mark that cannot be composed is
        -- not composed again on every paint: only when its key changes.
        self.image_key = key
        local ok, image, box = pcall(compose, self.geometry, look, fill_tone, rgb)
        if not ok then
            report("compose", image)
            self.failed = key
            -- Outline and fill only: no text, so no font or glyph is needed.
            ok, image = pcall(compose, self.geometry, { fill = look.fill }, fill_tone, rgb)
            if not ok then image = nil end
            box = nil
        end
        self.image, self.label_box = image, box
        self.font_size = box and box.size
    end
    if self.image then bb:alphablitFrom(self.image, x, y, 0, 0, self.width, self.height) end
end

-- Never raises: a mark that cannot be painted leaves the rest of the bar alone.
function Battery:paintTo(bb, x, y)
    local ok, err = pcall(paint, self, bb, x, y)
    if not ok then report("paint", err) end
end

function Battery:free()
    if self.image then pcall(self.image.free, self.image) end
    self.image, self.image_key, self.failed, self.label_box, self.font_size = nil, nil, nil, nil, nil
end

Battery.geometry = geometry
Battery.fillWidth = fillWidth

package.loaded.kobo_battery_icon = Battery

return Battery
