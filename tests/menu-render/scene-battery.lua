-- Render scene: the Status Bar battery (patches/KoboBatteryIcon.lua) in the real
-- Home and reader top bars. Run with KOBO_RENDER_SCRIPT=scene-battery.lua and
-- KOBO_RENDER_ICONS=<repo>/icons, so the bar's own icons are in the image.
-- Each battery-<bar>-<mode> PNG stacks 32 bars: Icon only, then Percentage
-- inside with Split color, Soft fill and Outlined number, each at 100, 72, 40,
-- 14, 5, charging 63, charged and unknown. Modes: color, gray, night (inverted
-- buffer), night-hw (the display inverts; the PNG is inverted after painting)
-- and night-gray. The clock is fixed, so the same code renders the same PNGs.
--
-- Then the checks that need real glyphs, for every level from 0 to 100, on and
-- off the charger: the number fits the body at 35 px (32 px for 100), Split
-- color flips exactly at the fill edge, and Outlined number leaves no fill in
-- a counter and no sliver at the end of the fill. Also: no white on a tinted
-- bar, and a bar whose number cannot be rendered. battery-sweep.png shows every
-- level (columns: Icon only, Split color, Soft fill, Outlined number, each off
-- and on the charger); battery-tinted.png the marks on a tint, day and night;
-- battery-fallback.png the bar without its number. A failed check ends the
-- scene with KOBO_ERROR.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local level, charging, charged = 100, false, false
local power = { getCapacity = function() return level end, isCharging = function() return charging end,
    isCharged = function() return charged end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
step("uimanager")

-- The bar only observes these; no radio is read or changed here.
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
-- A fixed clock: the bars do not depend on when the scene runs.
require("datetime").secondsToHour = function() return "19:42" end
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local Battery = StatusBar.Battery
assert(Battery and package.loaded.kobo_battery_icon == Battery, "the Status Bar loaded the battery module")
step("status bar module")
print("KOBO_GEOM blitter c=" .. tostring(BB:getUseCBB()))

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
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end

local STATES = {
    { "100%", 100 }, { "72%", 72 }, { "40%", 40 }, { "14% low", 14 }, { "5% low", 5 },
    { "Charging 63%", 63, true, false }, { "Charged", 100, true, true }, { "Unknown", nil },
}
local VARIANTS = {
    { "Icon only", "icon", "split" }, { "Percentage inside, Split color", "inside", "split" },
    { "Percentage inside, Soft fill", "inside", "soft" }, { "Percentage inside, Outlined number", "inside", "outline" },
}
local BAR_H, CAPTION_H = StatusBar.height(), 44
local ROW_H = BAR_H + CAPTION_H
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end, open = function() end }

local function bar(reader)
    local window = { handleEvent = function() end }
    return StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = reader,
        back = function() end, search = function() end }
end

local reported = {}
local function sheet(name, reader, opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night or false
    local canvas = BB.new(W, ROW_H * #STATES * #VARIANTS, BB.TYPE_BBRGB32)
    if opts.night and not opts.hardware then canvas:setInverse(1) end
    canvas:fill(BB.COLOR_WHITE)
    local row = 0
    for _, variant in ipairs(VARIANTS) do
        G_reader_settings:saveSetting("kobo_battery_style", variant[2])
        G_reader_settings:saveSetting("kobo_battery_contrast", variant[3])
        for _, state in ipairs(STATES) do
            level, charging, charged = state[2], state[3] or false, state[4] or false
            local y = row * ROW_H
            local caption = TextWidget:new{ text = variant[1] .. " · " .. state[1], face = Font:getFace("cfont", 12) }
            caption:paintTo(canvas, 33, y + 4)
            caption:free()
            local status = bar(reader)
            status:paintTo(canvas, 0, y + CAPTION_H)
            local mark = status.slots[2].icon
            local label = mark.look.label or "-"
            local key = table.concat({ variant[2], #label, mark.look.bolt or "" }, "/")
            if not reported[key] then
                reported[key] = true
                local g, box = mark.geometry, mark.label_box
                print(string.format("KOBO_GEOM battery %s label=%s mark=%dx%d body=%d stroke=%d fill=%d..%d font=%s ink=%s",
                    key, label, mark.width, mark.height, g.body_w, g.stroke, g.inset, g.inset + g.fill_w,
                    tostring(mark.font_size), box and string.format("%d..%d,%d..%d", box.left, box.right, box.top, box.bottom) or "-"))
                if box and (box.left < g.inset + 2 or box.right > g.inset + g.fill_w - 2
                        or box.top < g.inset + 2 or box.bottom > g.h - g.inset - 2) then
                    error(name .. ": " .. label .. " does not fit the body")
                end
            end
            if row == 0 then
                local slots = status.slots
                print(string.format("KOBO_GEOM %s battery=%d..%d wifi=%d bluetooth=%d region=%d", name,
                    slots[2].icon_x, slots[2].icon_x + mark.width, slots[3].icon_x, slots[4].icon_x, slots[2].region.w))
            end
            status:free()
            row = row + 1
        end
    end
    canvas:setInverse(0)
    if opts.hardware then canvas:invertRect(0, 0, W, canvas:getHeight()) end
    emit(name, canvas)
    canvas:free()
    step("rendered " .. name)
end

for _, kind in ipairs({ "home", "reader" }) do
    local reader = kind == "reader"
    sheet("battery-" .. kind .. "-color", reader, {})
    sheet("battery-" .. kind .. "-gray", reader, { color = false })
    sheet("battery-" .. kind .. "-night", reader, { night = true })
    sheet("battery-" .. kind .. "-night-hw", reader, { night = true, hardware = true })
    sheet("battery-" .. kind .. "-night-gray", reader, { night = true, color = false })
end
assert(next(reported), "no battery was painted")

-- ── Checks with real glyphs ─────────────────────────────────────────────
local bad = {}
local function check(ok, message)
    if ok then return end
    bad[#bad + 1] = message
    if #bad <= 80 then print("KOBO_BAD " .. message) end
end
KOBO_COLOR = true
screen.night_mode = false
local MARK_H = StatusBar.pixels(18)
assert(MARK_H == 54, "the Libra Colour's battery is 54 px tall")
local probe = Battery:new{ height = MARK_H }
local g, MARK_W = probe.geometry, probe.width
local fill_left, fill_right, fill_top, fill_bottom = g.inset, g.inset + g.fill_w, g.inset, g.inset + g.fill_h
-- Rows where the fill's ends are straight: a row counts as curved only when
-- more than half of it lies in the corner zone (the measured radius, 6.14 px
-- at 54 px, rounds to 6), not when any sliver does (rounding up to 7 counted
-- a row the curve leaves by about 0.01 px).
local corner_rows = math.floor(g.fill_r + 0.5)
local straight_top, straight_bottom = fill_top + corner_rows, fill_bottom - corner_rows - 1
-- Right edge of the bolt that leads the number on the charger (10.5 on the preview's grid, 0.3 of stroke).
local lead_bolt_right = (10.5 - 0.2) * g.kx + 0.3 * g.k

local function pixels(bb)
    local out = {}
    for y = 0, MARK_H - 1 do
        for x = 0, MARK_W - 1 do
            local c = bb:getPixel(x, y):getColorRGB32()
            out[y * MARK_W + x] = c.r * 65536 + c.g * 256 + c.b
        end
    end
    return out
end
local function parts(value) return math.floor(value / 65536), math.floor(value / 256) % 256, value % 256 end
local scratch_bb = BB.new(MARK_W, MARK_H, BB.TYPE_BBRGB32)
local function render(mark, look)
    if look then mark.look = look end
    scratch_bb:fill(BB.COLOR_WHITE)
    mark:paintTo(scratch_bb, 0, 0)
    return pixels(scratch_bb)
end
local function with(look, changes, tag)
    local copy = {}
    for k, v in pairs(look) do copy[k] = v end
    for k, v in pairs(changes) do copy[k] = v end
    copy.key = look.key .. ":" .. tag
    return copy
end

-- Split color: left of the fill edge the mark equals the same mark with a full
-- fill, right of it the same mark with no fill. Exact, pixel for pixel.
local function checkSplit(mark, where)
    local look, box = mark.look, mark.label_box
    local edge = fill_left + Battery.fillWidth(g, look.fill)
    local shown = render(mark)
    local full = render(mark, with(look, { fill = 1 }, "full"))
    local empty = render(mark, with(look, { fill = 0 }, "empty"))
    mark.look = look
    check(box.top >= straight_top and box.bottom - 1 <= straight_bottom, where .. ": digits leave the straight rows")
    local misses, first = 0, nil
    for y = straight_top, straight_bottom do
        for x = fill_left, fill_right - 1 do
            local i = y * MARK_W + x
            if shown[i] ~= (x < edge and full[i] or empty[i]) then
                misses = misses + 1
                first = first or (x .. "," .. y)
            end
        end
    end
    check(misses == 0, string.format("%s: %d pixels off the split at edge %d, first %s", where, misses, edge, tostring(first)))
    -- The digits are paper over the fill and ink past it.
    local paper_ink, dark_ink = 0, 0
    for y = box.top, box.bottom - 1 do
        for x = box.left, box.right - 1 do
            local r, gr, b = parts(empty[y * MARK_W + x])
            if r < 64 and gr < 64 and b < 64 then
                local sr, sg, sb = parts(shown[y * MARK_W + x])
                if x < edge then
                    if sr > 191 and sg > 191 and sb > 191 then paper_ink = paper_ink + 1 else dark_ink = dark_ink + 1 end
                elseif not (sr < 64 and sg < 64 and sb < 64) then
                    dark_ink = dark_ink + 1
                end
            end
        end
    end
    check(dark_ink == 0, where .. ": " .. dark_ink .. " digit pixels have the wrong split color")
    return paper_ink
end

-- Outlined number, painted with a green fill so fill, ink and paper differ.
-- A pixel is `fill` from about 40% of fill and `tinged` from about 10%;
-- `strength` is its share of fill from 0 to 1.
local function checkOutline(mark, where)
    local look, box = mark.look, mark.label_box
    local shown = render(mark, look.tone ~= "green" and with(look, { tone = "green" }, "green") or nil)
    mark.look = look
    local x0, x1 = box.left - 8, math.min(box.right + 12, fill_right)
    local function class(x, y)
        local r, gr, b = parts(shown[y * MARK_W + x])
        if gr > r + 40 and gr > b + 40 then return "fill" end
        if gr > r + 12 or gr > b + 12 then return "tinged" end
        return r < 96 and "ink" or "paper"
    end
    local kind, strength = {}, {}
    for y = fill_top, fill_bottom - 1 do
        for x = x0 - 3, x1 + 2 do
            if x >= 0 and x < MARK_W then
                kind[y * MARK_W + x] = class(x, y)
                local r, gr = parts(shown[y * MARK_W + x])
                strength[y * MARK_W + x] = (gr - r) / 108 -- green is 42,150,68
            end
        end
    end
    local function green(x, y)
        local k = kind[y * MARK_W + x]
        return k == "fill" or k == "tinged"
    end
    -- 1. The outline: no fill within 2 px of a digit.
    local touching = 0
    for y = box.top, box.bottom - 1 do
        for x = box.left, box.right - 1 do
            if kind[y * MARK_W + x] == "ink" then
                for dy = -2, 2 do
                    for dx = -2, 2 do
                        if green(x + dx, y + dy) then touching = touching + 1 end
                    end
                end
            end
        end
    end
    check(touching == 0, where .. ": fill touches a digit")
    -- 2. No speck: every patch of fill near the number joins the fill outside
    --    this window, or is at least a strip as tall as the fill and 3 px wide.
    local seen = {}
    for y = fill_top, fill_bottom - 1 do
        for x = x0, x1 - 1 do
            local i = y * MARK_W + x
            if green(x, y) and not seen[i] then
                local stack, area, joins = { i }, 0, false
                seen[i] = true
                while #stack > 0 do
                    local at = table.remove(stack)
                    local ax, ay = at % MARK_W, math.floor(at / MARK_W)
                    area = area + 1
                    if ax == x0 or ax == x1 - 1 and x1 < fill_right then joins = true end
                    for _, step_to in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        local nx, ny = ax + step_to[1], ay + step_to[2]
                        local n = ny * MARK_W + nx
                        if nx >= x0 and nx < x1 and ny >= fill_top and ny < fill_bottom and not seen[n] and green(nx, ny) then
                            seen[n] = true
                            stack[#stack + 1] = n
                        end
                    end
                end
                check(joins or area >= 3 * g.fill_h, string.format("%s: a %d px speck of fill at %d,%d", where, area, x, y))
            end
        end
    end
    -- 3. No sliver: every solid fill pixel sits in a 3×3 block of fill. Rows
    --    above and below the fill box and columns before it count, as the fill
    --    has no paper pocket there; columns past its end do not.
    local slivers, first = 0, nil
    for y = fill_top, fill_bottom - 1 do
        for x = x0, x1 - 1 do
            if strength[y * MARK_W + x] >= 0.85 then
                local found = false
                for by = y - 2, y do
                    for bx = x - 2, x do
                        local whole = true
                        for qy = by, by + 2 do
                            for qx = bx, bx + 2 do
                                if qy >= fill_top and qy < fill_bottom and qx >= fill_left and not green(qx, qy) then
                                    whole = false
                                end
                            end
                        end
                        if whole then found = true end
                    end
                end
                if not found then
                    slivers = slivers + 1
                    first = first or (x .. "," .. y)
                end
            end
        end
    end
    check(slivers == 0, string.format("%s: %d px of fill thinner than 3 px, first %s", where, slivers, tostring(first)))
    -- 4. No pale remnant: a pixel that is partly fill is the antialiased edge of
    --    solid fill, so solid fill lies within 2 px of it.
    local pale, first_pale = 0, nil
    for y = fill_top, fill_bottom - 1 do
        for x = x0, x1 - 1 do
            local share = strength[y * MARK_W + x]
            if share > 0.08 and share < 0.85 then
                local edge = false
                for dy = -2, 2 do
                    for dx = -2, 2 do
                        if (strength[(y + dy) * MARK_W + x + dx] or 0) >= 0.85 then edge = true end
                    end
                end
                if not edge then
                    pale = pale + 1
                    first_pale = first_pale or (x .. "," .. y)
                end
            end
        end
    end
    check(pale == 0, string.format("%s: %d px of pale fill away from solid fill, first %s", where, pale, tostring(first_pale)))
end

local CONTRASTS = { "split", "soft", "outline" }
local CELL_W, CELL_H = MARK_W + 8, MARK_H + 8
local sweep = BB.new(CELL_W * 8, CELL_H * 101, BB.TYPE_BBRGB32)
sweep:fill(BB.COLOR_WHITE)
local sizes, tops, split_cases, paper_digits = {}, {}, 0, 0
local function styled(style, contrast)
    G_reader_settings:saveSetting("kobo_battery_style", style)
    G_reader_settings:saveSetting("kobo_battery_contrast", contrast)
end
for percent = 0, 100 do
    for powered = 0, 1 do
        level, charging, charged = percent, powered == 1, false
        styled("icon", "split")
        local mark = Battery:new{ height = MARK_H }
        mark:update(power)
        mark:paintTo(sweep, powered * CELL_W + 4, percent * CELL_H + 4)
        check(mark.label_box == nil and not mark.failed, "Icon only paints no number at " .. percent)
        mark:free()
        for column, contrast in ipairs(CONTRASTS) do
            styled("inside", contrast)
            mark = Battery:new{ height = MARK_H }
            mark:update(power)
            mark:paintTo(sweep, (column * 2 + powered) * CELL_W + 4, percent * CELL_H + 4)
            local where = string.format("%d%% %s%s", percent, contrast, powered == 1 and " charging" or "")
            local box = mark.label_box
            check(not mark.failed and box ~= nil, where .. ": no number")
            if box then
                local label = tostring(percent)
                -- Fit: inside the fill box with 2 px to spare, and clear of the leading bolt.
                check(box.left >= fill_left + 2 and box.right <= fill_right - 2 and box.top >= fill_top + 2
                    and box.bottom <= fill_bottom - 2, string.format("%s: %d..%d,%d..%d does not fit the body", where,
                        box.left, box.right, box.top, box.bottom))
                check(powered == 0 or box.left >= lead_bolt_right + 2, where .. ": the number touches the bolt")
                -- Size: 35 px for one or two digits, 32 px for 100.
                check(mark.font_size == (#label == 3 and 29 or 32), where .. ": font size " .. tostring(mark.font_size))
                sizes[mark.font_size] = (sizes[mark.font_size] or 0) + 1
                local line = box.top .. ".." .. box.bottom
                tops[mark.font_size .. " px"] = tops[mark.font_size .. " px"] or {}
                tops[mark.font_size .. " px"][line] = true
                if contrast == "split" and percent > 0 then
                    paper_digits = paper_digits + checkSplit(mark, where)
                    split_cases = split_cases + 1
                elseif contrast == "outline" and percent > 0 then
                    checkOutline(mark, where)
                end
            end
            mark:free()
        end
    end
    if percent % 25 == 0 then step("checked level " .. percent) end
end
for size, lines in pairs(tops) do
    local list = {}
    for line in pairs(lines) do list[#list + 1] = line end
    table.sort(list)
    print("KOBO_GEOM battery digits " .. size .. " rows " .. table.concat(list, " "))
end
print(string.format("KOBO_GEOM battery sweep 35px=%d 32px=%d split=%d paper-digit-pixels=%d bad=%d",
    sizes[35] or 0, sizes[32] or 0, split_cases, paper_digits, #bad))
check(sizes[32] == 600 and sizes[29] == 6, "every level was measured at its size")
check(split_cases == 200 and paper_digits > 0, "every level's split was compared")
emit("battery-sweep", sweep)
sweep:free()
step("swept every level")

-- A tinted bar: the mark is transparent, so no white box and no white digit.
local TINT = BB.ColorRGB32(0xE2, 0xD3, 0xC0, 0xFF)
local VARIANT_STYLES = { { "icon", "split" }, { "inside", "split" }, { "inside", "soft" }, { "inside", "outline" } }
local tinted = BB.new(CELL_W * #STATES, CELL_H * #VARIANT_STYLES * 2, BB.TYPE_BBRGB32)
for pass, night in ipairs({ false, true }) do
    screen.night_mode = night
    if night then tinted:setInverse(1) end
    local top = (pass - 1) * CELL_H * #VARIANT_STYLES
    tinted:paintRectRGB32(0, top, tinted:getWidth(), CELL_H * #VARIANT_STYLES, TINT)
    for row, variant in ipairs(VARIANT_STYLES) do
        styled(variant[1], variant[2])
        for column, state in ipairs(STATES) do
            level, charging, charged = state[2], state[3] or false, state[4] or false
            local mark = Battery:new{ height = MARK_H }
            mark:update(power)
            local x, y = (column - 1) * CELL_W + 4, top + (row - 1) * CELL_H + 4
            mark:paintTo(tinted, x, y)
            local white, clear = 0, 0
            for py = 0, MARK_H - 1 do
                for px = 0, MARK_W - 1 do
                    local c = tinted:getPixel(x + px, y + py):getColorRGB32()
                    if c.r >= 0xF0 and c.g >= 0xF0 and c.b >= 0xF0 then white = white + 1 end
                    if c.r == 0xE2 and c.g == 0xD3 and c.b == 0xC0 then clear = clear + 1 end
                end
            end
            local where = string.format("tinted %s %s %s %s", night and "night" or "day", variant[1], variant[2], state[1])
            -- At night the fill of a full ink battery is light, as the bar's ink is.
            check(night or white == 0, where .. ": " .. white .. " white pixels")
            check(clear > MARK_W * MARK_H / 8, where .. ": the bar does not show through")
            mark:free()
        end
    end
    tinted:setInverse(0)
end
screen.night_mode = false
emit("battery-tinted", tinted)
tinted:free()
step("checked a tinted bar")

-- A number that cannot be rendered: the bar still paints, with outline and fill.
styled("inside", "split")
level, charging, charged = 40, false, false
local fallback = BB.new(W, BAR_H * 2, BB.TYPE_BBRGB32)
fallback:fill(BB.COLOR_WHITE)
local paintText = TextWidget.paintTo
TextWidget.paintTo = function(widget, ...)
    -- Fail only the battery's own digits (the number is regular weight now).
    if debug.traceback():find("KoboBatteryIcon", 1, true) then error("glyph render failed") end
    return paintText(widget, ...)
end
local status = bar(false)
local painted, why = pcall(status.paintTo, status, fallback, 0, 0)
TextWidget.paintTo = paintText
check(painted, "the bar raised: " .. tostring(why))
local mark = status.slots[2].icon
check(mark.failed ~= nil and mark.image ~= nil and mark.label_box == nil, "the plain mark replaces the number")
local mark_x, mark_y = status.slots[2].icon_x, math.floor((BAR_H - MARK_H) / 2)
local function dark(x, y)
    local c = fallback:getPixel(mark_x + x, mark_y + y):getColorRGB32()
    return c.r < 64 and c.g < 64 and c.b < 64
end
check(dark(1, 30) and dark(fill_left + 3, 30) and dark(g.nub_x + 1, 30), "the plain mark has outline and fill")
local stray = 0
for x = fill_left + Battery.fillWidth(g, 0.4) + 1, fill_right - 1 do
    if dark(x, 30) then stray = stray + 1 end
end
check(stray == 0, "the plain mark has no text")
-- The next level is a new key: the number is back.
level = 41
status:refresh(false)
status:paintTo(fallback, 0, BAR_H)
check(not mark.failed and mark.label_box ~= nil and mark.look.label == "41", "the number returns on the next change")
status:free()
emit("battery-fallback", fallback)
fallback:free()
scratch_bb:free()
step("checked a failing number")

G_reader_settings:delSetting("kobo_battery_style")
G_reader_settings:delSetting("kobo_battery_contrast")
assert(Battery.settings() == "inside", "defaults")
-- Every failure, counted by kind (the message after the case, numbers as N),
-- since only the first 80 are printed one by one. Nothing is printed when all
-- is well: any line that starts with KOBO_BAD fails the render test.
if #bad > 0 then
    local kinds, order = {}, {}
    for _, message in ipairs(bad) do
        local kind = (message:match(":%s*(.*)$") or message):gsub(",.*$", ""):gsub("%d+", "N")
        if not kinds[kind] then kinds[kind] = 0; order[#order + 1] = kind end
        kinds[kind] = kinds[kind] + 1
    end
    table.sort(order, function(x, y) return kinds[x] > kinds[y] end)
    for _, kind in ipairs(order) do print(string.format("KOBO_BAD_KIND %d %s", kinds[kind], kind)) end
    print("KOBO_BAD_TOTAL " .. #bad)
end
assert(#bad == 0, #bad .. " battery checks failed; first: " .. tostring(bad[1]))
-- The harness prints KOBO_TEST_EXIT=0 for any script that ends, so runners look for this line.
step("battery checks passed")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
