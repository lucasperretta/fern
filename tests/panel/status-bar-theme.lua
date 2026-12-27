-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- tier: everyday
-- The status bar's background uses the palette by default, paper with colored bars off, the Home background
-- at Home, the panel's own fill while the panel is open. Then where the USB sign can be offered, and the bar
-- beside a battery or theme file that is missing or broken: it still loads, with the plain percentage or the
-- default look.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local WHITE, DIVIDER = { 255, 255, 255 }, { 0xaa, 0xaa, 0xaa }
local BATTERY, WIFI = 2, 3
local k = T.koreader()
local bar = T.use("status-bar")
local BB = require("ffi/blitbuffer")
local StatusBar, is = bar.StatusBar, bar.is
local height = StatusBar.height()
local canvas = BB.new(1264, height, BB.TYPE_BBRGB32)
-- The blank space beside the clock, and the bar's last row.
local probe_x, last = 500, height - 1

local Theme = package.loaded.kobo_theme
check(Theme, "the status bar loads the shared theme")
check(StatusBar.Battery and StatusBar.Battery.new, "the status bar exports its battery module")

-- ── Where the USB sign can be offered ───────────────────────────────────
do
    local sign, manager = StatusBar.Sign, k.ui.manager
    local status = bar.open(false)
    check(not sign.canShow(), "an unpainted status bar is not reachable")
    status:paintTo(canvas, 0, 0)
    check(sign.canShow(), "the visible Home status bar can offer the USB sign")
    local overlay = {}
    manager:show(overlay)
    check(not sign.canShow(), "an overlay can block the sign on a mounted bar")
    status.host._kobo_panel = { show_parent = overlay, forward_outside = function() end }
    check(sign.canShow(), "the Home menu forwards taps to the bar")
    manager:close(overlay)
    status.date_sign = { text = "date" }
    check(not sign.canShow(), "the date sign hides the USB sign")
    status.date_sign = nil
    status.suspended = true
    check(not sign.canShow(), "a suspended status bar is not reachable")
    status:free()
    check(not sign.canShow(), "a freed status bar is not reachable")

    status = bar.open(true)
    status:paintTo(canvas, 0, 0)
    check(sign.canShow(), "the reader menu can offer the USB sign")
    bar.hide()
    check(not sign.canShow(), "reading with the menu closed has no reachable USB sign")
    status:free()
end

-- ── The background ──────────────────────────────────────────────────────
local function paint(reader, Bar)
    canvas:fill(BB.Color8(0x40))
    local status = bar.open(reader, Bar)
    status:paintTo(canvas, 0, 0)
    status:free()
end
local function expect(reader, background, message)
    paint(reader)
    check(is(canvas, probe_x, 4, background) and is(canvas, 3, height - 1 - math.max(1, StatusBar.pixels(1)), background)
        and is(canvas, 1260, 2, background), message .. ": background")
    check(is(canvas, probe_x, last, background) and is(canvas, 0, last, background) and is(canvas, 1263, last, background),
        message .. ": no divider")
end
-- The folder panel's divider is a separate helper.
local function expectDivider(line, message)
    canvas:fill(BB.COLOR_WHITE)
    StatusBar.paintDivider(canvas, 0, 0, 1264, height)
    local top = height - math.max(1, StatusBar.pixels(1))
    check(is(canvas, probe_x, last, line) and is(canvas, probe_x, top, line) and is(canvas, 1263, last, line)
        and is(canvas, probe_x, top - 1, WHITE), message)
end
-- Marks painted across the middle row, darker than any bar color.
local function darkPixels()
    local dark = 0
    for x = 0, 1263 do
        local r, g, b = bar.rgb(canvas, x, math.floor(height / 2))
        if r + g + b < 120 then dark = dark + 1 end
    end
    return dark
end

expect(true, Theme.resolved().bar, "default look, reader")
Theme.set("bars", false)
expect(true, WHITE, "opt-out, reader")
expect(false, WHITE, "opt-out, Home")
expectDivider(DIVIDER, "folder panel: the plain divider")

-- A palette alone changes nothing: the bars are a separate switch.
Theme.set("palette", "rose")
Theme.set("intensity", "strong")
expect(true, WHITE, "palette without colored bars")

-- Without the Home background, both bars use the palette.
Theme.set("bars", true)
local look = Theme.resolved()
local rose, line = Theme.display(look.bar), Theme.display(look.bar_line)
check(not (rose[1] == 255 and rose[2] == 255 and rose[3] == 255), "the rose bar is not white")
expect(true, rose, "colored bars, reader")
expect(false, rose, "colored bars, Home")
expectDivider(line, "folder panel: the colored bars divider")

-- Home restores its background on every paint. Books keep the theme even when the Home module is also loaded.
-- A missing strip falls back to the theme.
local calls = 0
package.loaded.kobo_home_background = { paintStrip = function(bb, x, y, w, h, bottom)
    check(x == 0 and y == 0 and w == 1264 and h == height and bottom == false, "the strip asked for is the whole bar")
    calls = calls + 1
    bb:paintRect(x, y, w, h, BB.Color8(0xcc))
    return true
end }
expect(false, { 204, 204, 204 }, "Home background")
expect(true, rose, "stock book menu")
eq(calls, 1, "only Home asks for its background")
for _, reader in ipairs{ false, true } do
    local where = reader and "reader" or "Home"
    local status = bar.open(reader)
    local rail, rule = Theme.display(look.rail), Theme.display(look.rail_line)
    status.host._kobo_panel = { visible = true, show_parent = status.show_parent, rail_w = 136, rail_line_w = 2 }
    status:paintTo(canvas, 0, 0)
    check(is(canvas, probe_x, 4, rail) and is(canvas, probe_x, last - 2, rail),
        where .. ": the open panel uses the rail fill through the whole status bar")
    check(is(canvas, 0, last - 1, rule) and is(canvas, 1263, last, rule),
        where .. ": the open panel has a two-pixel full-width separator")
    check(is(canvas, 134, 4, reader and rule or rail), where .. ": the book divider joins the rail")
    eq(status.slots[1].icon_name, reader and "home" or nil, where .. ": the first mark while the panel is open")
    status.host._kobo_panel = nil
    status:paintTo(canvas, 0, 0)
    check(is(canvas, probe_x, last, reader and rose or { 204, 204, 204 }),
        where .. ": the closed panel restores the ordinary status bar")
    eq(status.slots[1].icon_name, reader and "home" or nil, where .. ": the first mark after the panel closed")
    status:free()
end
eq(calls, 2, "only the closed Home status bar paints the Home background")
package.loaded.kobo_home_background.paintStrip = function() return false end
expect(false, rose, "strip unavailable")
package.loaded.kobo_home_background = nil

-- A new palette shows on the next paint, with no restart.
Theme.set("palette", "teal")
local teal = Theme.display(Theme.resolved().bar)
check(teal[1] ~= rose[1] or teal[2] ~= rose[2] or teal[3] ~= rose[3], "the teal bar is not the rose one")
expect(true, teal, "live palette change")

-- With color rendering off the bar takes the tint's gray.
k.settings.color_rendering = false
local gray = Theme.luma(Theme.resolved().bar)
expect(true, { gray, gray, gray }, "grayscale")
k.settings.color_rendering = nil

-- Night mode keeps the hue on a color screen.
k.screen.night_mode = true
Theme.invalidate()
expect(true, Theme.rotate(Theme.resolved().bar), "night")
k.screen.night_mode = false
Theme.invalidate()

paint(true)
check(darkPixels() > 60, "icons, battery and clock are painted on the colored bar")

Theme.reset()
expect(true, Theme.resolved().bar, "restored defaults")

-- ── Beside a broken battery or theme file ───────────────────────────────
-- A folder of links to what the bar loads, except for the file under test.
local folder = T.folder() .. "/"
for _, name in ipairs({ "kobo-status-bar.lua", "KoboPressFeedback.lua", "KoboThemeLoad.lua" }) do
    assert(T.run(("ln -s %s/patches/%s %s"):format(T.quote(T.repo), name, T.quote(folder))))
end
local function write(name, content)
    os.remove(folder .. name)
    if not content then return end
    local file = assert(io.open(folder .. name, "wb"))
    file:write(content)
    file:close()
end
local function whole(name) return ("return dofile(%q)\n"):format(T.repo .. "/patches/" .. name) end
local loaded, warnings = package.loaded, {}
loaded.logger.warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end
-- What the bar loads after a start with these files beside it.
local function start(battery, theme)
    write("KoboBatteryIcon.lua", battery)
    write("KoboTheme.lua", theme)
    loaded.kobo_theme, loaded.kobo_theme_fallback, loaded.kobo_battery_icon, warnings = nil, nil, nil, {}
    return pcall(dofile, folder .. "kobo-status-bar.lua")
end

-- exports: the file is a module, only its marks fail.
for _, case in ipairs({
    { "missing battery file" },
    { "battery file that raises", "error('broken battery file')\n" },
    { "battery file that returns no module", "return 42\n" },
    { "battery file that does not parse", "local syntax error here\n" },
    { "battery mark that cannot be made", "return { new = function() error('no mark') end }\n", exports = true },
    { "battery mark that is no widget", "return { new = function() return 7 end }\n", exports = true },
}) do
    local message = case[1]
    local ok, Bar = start(case[2], whole("KoboTheme.lua"))
    check(ok, message .. ": the status bar loads: " .. tostring(Bar))
    eq(Bar.Battery ~= nil, case.exports == true, message .. ": battery module")
    for _, reader in ipairs({ false, true }) do
        local where = message .. (reader and ", reader" or ", Home")
        bar.power.level = 72
        canvas:fill(BB.COLOR_WHITE)
        local status = bar.open(reader, Bar)
        local slot = status.slots[BATTERY]
        eq(slot.icon, nil, where .. ": no mark")
        status:paintTo(canvas, 0, 0)
        check(slot.label and slot.label.text == "72%", where .. ": the percentage as text")
        check(slot.region.w >= Bar.pixels(24) and slot.region.x + slot.region.w == status.slots[WIFI].region.x,
            where .. ": touch regions still tile")
        local size = slot.label:getSize()
        check(is(canvas, slot.label_x + 2, math.floor((slot.region.h - size.h) / 2) + math.floor(size.h * 0.3) + 1, { 0, 0, 0 }),
            where .. ": the label is painted")
        -- A new level redraws the label; an unchanged one does not.
        bar.settle()
        status:refresh(true)
        eq(#bar.refreshes, 0, where .. ": no redraw without a change")
        bar.power.level = 9
        status:refresh(true)
        check(slot.label.text == "9%" and #bar.refreshes > 0, where .. ": a new level redraws the label")
        status:paintTo(canvas, 0, 0)
        bar.settle()
        check(bar.gesture(status, "tap", slot.region.x + 2, 10) and bar.events[1] == "ShowBatteryStatistics", where .. ": taps still work")
        status:free()
    end
end
bar.power.level = 72

for _, case in ipairs({
    { "missing theme file" },
    { "theme file that raises", "error('broken theme')\n" },
    { "theme file that does not parse", "local x = = 1\n" },
    { "theme file that returns no module", "return 42\n" },
    { "theme file without the painting API", "return { resolved = function() return {} end }\n" },
}) do
    local message = case[1]
    local ok, Bar = start(whole("KoboBatteryIcon.lua"), case[2])
    check(ok, message .. ": the status bar loads: " .. tostring(Bar))
    local fallback = loaded.kobo_theme_fallback
    check(fallback and fallback.fallback, message .. ": the bar paints with the stand-in theme")
    eq(loaded.kobo_theme, nil, message .. ": the stand-in is not registered as the theme")
    check(#warnings == 1 and warnings[1]:find("KoboTheme.lua", 1, true), message .. ": logged once")
    for _, reader in ipairs({ true, false }) do
        local where = message .. (reader and ", reader" or ", Home")
        paint(reader, Bar)
        check(is(canvas, probe_x, 4, WHITE) and is(canvas, 1260, 2, WHITE), where .. ": white background")
        check(is(canvas, probe_x, last, WHITE), where .. ": white to the edge")
        check(darkPixels() > 60, where .. ": icons, battery and clock are painted")
    end
    k.screen.night_mode = true
    paint(true, Bar)
    k.screen.night_mode = false
    eq(#warnings, 1, message .. ": still logged once")
end
canvas:free()
T.finish()
