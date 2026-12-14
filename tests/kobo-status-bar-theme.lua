-- run-host: {patches} {stock} {tmp}
-- LuaJIT <test> <patches directory> <KOReader directory> <empty directory>
-- The shared Status Bar and the theme: the reader's bar takes the palette color
-- when Theme & colors asks for colored bars, and the bar still works when the
-- battery mark's file cannot load. Painted with KOReader's own Lua blitter.
local patches, stock, tmp = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.path = stock .. "/?.lua;" .. package.path
-- The blitter only scales with ffi/util, which needs device libraries.
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")

-- ── Environment ─────────────────────────────────────────────────────────
local screen = {
    night_mode = false, color = true,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    scaleBySize = function(_, n) return math.ceil(n * 1264 / 600) end,
}
function screen:isColorEnabled() return self.color end
local level = 72
local power = {
    getCapacity = function() return level end,
    isCharging = function() return false end, isCharged = function() return false end,
}
package.loaded.device = { screen = screen, getPowerDevice = function() return power end,
    hasGSensor = function() return true end }
local settings = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    saveSetting = function(_, key, value) settings[key] = value end,
    delSetting = function(_, key) settings[key] = nil end,
    isTrue = function(_, key) return settings[key] == true end,
}

local base = {}
function base:extend(o) self.__index = self; return setmetatable(o or {}, self) end
function base:new(o) local w = self:extend(o); if w.init then w:init() end; return w end
function base:free() end
function base:handleEvent() end

package.loaded["ui/font"] = { getFace = function(_, name, size)
    return { name = name, size = size, pixels = screen:scaleBySize(size) }
end }
-- Each character is a solid block: enough to see where a label sits.
local Text = base:extend{}
function Text:init()
    local size = self.face.pixels or screen:scaleBySize(self.face.size)
    self.block = math.floor(size * 0.5)
    self.dimen = { w = #self.text * math.floor(size * 0.57), h = math.floor(size * 1.36) }
end
function Text:getSize() return self.dimen end
function Text:paintTo(bb, x, y)
    bb:paintRect(x, y + math.floor(self.dimen.h * 0.3), self.dimen.w, self.block, BB.COLOR_BLACK)
end
package.loaded["ui/widget/textwidget"] = Text

local dirty, shown_window, overlay = {}, nil, nil
package.loaded["ui/uimanager"] = {
    setDirty = function(_, _, _, region) dirty[#dirty + 1] = region end,
    scheduleIn = function() end, unschedule = function() end,
    isWidgetShown = function(_, window) return window == shown_window end,
    getTopmostVisibleWidget = function() return overlay or shown_window end,
    nextTick = function() end, show = function() end,
}
local Geom = {}
function Geom:new(o)
    function o:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
    return o
end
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

local function rgb(bb, x, y)
    local c = bb:getPixel(x, y):getColorRGB32()
    return c.r, c.g, c.b
end
local function is(bb, x, y, want)
    local r, g, b = rgb(bb, x, y)
    return r == want[1] and g == want[2] and b == want[3]
end
local function newBar(StatusBar, reader)
    local window = { handleEvent = function() end }
    shown_window = window
    return StatusBar:new{ width = 1264, host = window, show_parent = window, reader = reader,
        popups = { status = function() return {} end, open = function() end },
        back = function() end, search = function() end }
end

-- ── The bar's color ─────────────────────────────────────────────────────
local StatusBar = dofile(patches .. "/kobo-status-bar.lua")
local Theme = assert(package.loaded.kobo_theme, "the Status Bar loads the shared theme")
assert(StatusBar.Battery and StatusBar.Battery.new, "the Status Bar exports its battery module")
local height = StatusBar.height()
local canvas = BB.new(1264, height, BB.TYPE_BBRGB32)
local sign = assert(StatusBar.Sign)
local status = newBar(StatusBar, false)
assert(not sign.canShow(), "an unpainted status bar is not reachable")
status:paintTo(canvas, 0, 0)
assert(sign.canShow(), "the visible Home status bar can offer the USB sign")
overlay = {}
assert(not sign.canShow(), "an overlay can block the sign on a mounted bar")
status.host._kobo_panel = { show_parent = overlay, forward_outside = function() end }
assert(sign.canShow(), "the Home menu forwards taps to the bar")
overlay = nil
status.date_sign = { text = "date" }
assert(not sign.canShow(), "the date sign hides the USB sign")
status.date_sign = nil
status.suspended = true
assert(not sign.canShow(), "a suspended status bar is not reachable")
status:free()
assert(not sign.canShow(), "a freed status bar is not reachable")

local reader_status = newBar(StatusBar, true)
reader_status:paintTo(canvas, 0, 0)
assert(sign.canShow(), "the reader menu can offer the USB sign")
shown_window = nil
assert(not sign.canShow(), "reading with the menu closed has no reachable USB sign")
reader_status:free()
-- The folder header retains its own divider.
local WHITE, DIVIDER = { 255, 255, 255 }, { 0xaa, 0xaa, 0xaa }
-- Probe the blank space beside the clock through the last row.
local probe_x, last = 500, height - 1

local function paint(reader)
    canvas:fill(BB.Color8(0x40))
    local status = newBar(StatusBar, reader)
    status:paintTo(canvas, 0, 0)
    status:free()
end
local function expect(reader, background, message)
    paint(reader)
    assert(is(canvas, probe_x, 4, background) and is(canvas, 3, height - 1 - math.max(1, StatusBar.pixels(1)), background)
        and is(canvas, 1260, 2, background), message .. ": background")
    assert(is(canvas, probe_x, last, background) and is(canvas, 0, last, background) and is(canvas, 1263, last, background),
        message .. ": unexpected divider")
end

-- Keep the separate divider helper for the folder panel.
local function expectDivider(line, message)
    canvas:fill(BB.COLOR_WHITE)
    StatusBar.paintDivider(canvas, 0, 0, 1264, height)
    local top = height - math.max(1, StatusBar.pixels(1))
    assert(is(canvas, probe_x, last, line) and is(canvas, probe_x, top, line) and is(canvas, 1263, last, line)
        and is(canvas, probe_x, top - 1, WHITE), message)
end

-- Plain paper to the edge in a book and at Home.
expect(true, WHITE, "default look, reader")
expect(false, WHITE, "default look, Home")
expectDivider(DIVIDER, "folder panel: the plain divider")

-- A palette alone changes nothing: the bars are a separate switch.
Theme.set("palette", "rose")
Theme.set("intensity", "strong")
expect(true, WHITE, "palette without colored bars")

-- Without the Home background, both bars use the palette.
Theme.set("bars", true)
local look = Theme.resolved()
local bar, line = Theme.display(look.bar), Theme.display(look.bar_line)
assert(not (bar[1] == 255 and bar[2] == 255 and bar[3] == 255), "the rose bar is not white")
expect(true, bar, "colored bars, reader")
expect(false, bar, "colored bars, Home")
expectDivider(line, "folder panel: the colored bars divider")

-- Home restores its background on every paint. Books keep the theme even
-- when the Home module is also loaded. A missing strip falls back to the theme.
local calls = 0
package.loaded.kobo_home_background = { paintStrip = function(bb, x, y, w, h, bottom)
    assert(x == 0 and y == 0 and w == 1264 and h == height and bottom == false)
    calls = calls + 1
    bb:paintRect(x, y, w, h, BB.Color8(0xcc))
    return true
end }
expect(false, { 204, 204, 204 }, "Home background")
expect(true, bar, "stock book menu")
assert(calls == 1)
for _, reader in ipairs{ false, true } do
    local attached = newBar(StatusBar, reader)
    local rail, rule = Theme.display(look.rail), Theme.display(look.rail_line)
    attached.host._kobo_panel = { visible = true, show_parent = attached.show_parent, rail_w = 136, rail_line_w = 2 }
    attached:paintTo(canvas, 0, 0)
    assert(is(canvas, probe_x, 4, rail) and is(canvas, probe_x, last - 2, rail),
        "the open panel uses the rail fill through the whole status bar")
    assert(is(canvas, 0, last - 1, rule) and is(canvas, 1263, last, rule),
        "the open panel has a two-pixel full-width separator")
    assert(is(canvas, 134, 4, reader and rule or rail), "the book divider joins the rail")
    assert(attached.slots[1].icon_name == (reader and "fern-return" or nil))
    attached.host._kobo_panel = nil
    attached:paintTo(canvas, 0, 0)
    assert(is(canvas, probe_x, last, reader and bar or { 204, 204, 204 }),
        "the closed panel restores the ordinary status bar")
    assert(attached.slots[1].icon_name == (reader and "home" or nil))
    attached:free()
end
assert(calls == 2, "only the closed Home status bar paints the Home background")
package.loaded.kobo_home_background.paintStrip = function() return false end
expect(false, bar, "strip unavailable")
package.loaded.kobo_home_background = nil

-- A new palette shows on the next paint, with no restart.
Theme.set("palette", "teal")
local teal = Theme.display(Theme.resolved().bar)
assert(teal[1] ~= bar[1] or teal[2] ~= bar[2] or teal[3] ~= bar[3])
expect(true, teal, "live palette change")

-- With color rendering off the bar takes the tint's gray.
screen.color = false
local gray = Theme.luma(Theme.resolved().bar)
expect(true, { gray, gray, gray }, "grayscale")
screen.color = true

-- Night without "Keep palette hues": gray too, so inversion cannot change the hue.
screen.night_mode = true
Theme.invalidate()
gray = Theme.luma(Theme.resolved().bar)
expect(true, { gray, gray, gray }, "night")
screen.night_mode = false
Theme.invalidate()

-- The marks are still painted over a colored bar.
do
    canvas:fill(BB.COLOR_WHITE)
    local status = newBar(StatusBar, true)
    status:paintTo(canvas, 0, 0)
    local dark = 0
    for x = 0, 1263 do
        local r, g, b = rgb(canvas, x, math.floor(height / 2))
        if r + g + b < 120 then dark = dark + 1 end
    end
    assert(dark > 60, "icons, battery and clock are painted on the colored bar")
    status:free()
end

Theme.reset()
expect(true, WHITE, "restored defaults")

-- ── Without the battery mark ────────────────────────────────────────────
-- A copy of the bar beside a battery file that fails: the bar loads anyway
-- and shows the plain percentage.
local function copy(name, content)
    if not content then
        local source = assert(io.open(patches .. "/" .. name, "rb"))
        content = source:read("*a")
        source:close()
    end
    local target = assert(io.open(tmp .. "/" .. name, "wb"))
    target:write(content)
    target:close()
end
copy("kobo-status-bar.lua")
copy("KoboPressFeedback.lua")
copy("KoboTheme.lua")
copy("KoboThemeLoad.lua")
local BATTERY, WIFI = 2, 3
local function fallback(message, loads)
    package.loaded.kobo_battery_icon = nil
    local Plain = dofile(tmp .. "/kobo-status-bar.lua")
    assert((Plain.Battery ~= nil) == (loads == true), message .. ": battery module")
    for _, reader in ipairs({ false, true }) do
        level = 72
        canvas:fill(BB.COLOR_WHITE)
        local status = newBar(Plain, reader)
        local slot = status.slots[BATTERY]
        assert(slot.icon == nil, message .. ": no mark")
        status:paintTo(canvas, 0, 0)
        assert(slot.label and slot.label.text == "72%", message .. ": the percentage as text")
        assert(slot.region.w >= Plain.pixels(24) and slot.region.x + slot.region.w == status.slots[WIFI].region.x,
            message .. ": touch regions still tile")
        local label_y = math.floor((slot.region.h - slot.label:getSize().h) / 2)
            + math.floor(slot.label:getSize().h * 0.3) + 1
        assert(is(canvas, slot.label_x + 2, label_y, { 0, 0, 0 }), message .. ": the label is painted")
        -- A new level redraws the label; an unchanged one does not.
        local n = #dirty
        status:refresh(true)
        assert(#dirty == n, message .. ": no redraw without a change")
        level = 9
        status:refresh(true)
        assert(slot.label.text == "9%" and #dirty > n, message .. ": a new level redraws the label")
        status:paintTo(canvas, 0, 0)
        assert(status:onStatusTap(nil, { pos = { x = slot.region.x + 2, y = 10 } }), message .. ": taps still work")
        status:free()
    end
end
fallback("missing battery file")
copy("KoboBatteryIcon.lua", "error('broken battery file')\n")
fallback("battery file that raises")
copy("KoboBatteryIcon.lua", "return 42\n")
fallback("battery file that returns no module")
copy("KoboBatteryIcon.lua", "local syntax error here\n")
fallback("battery file that does not parse")
copy("KoboBatteryIcon.lua", "return { new = function() error('no mark') end }\n")
fallback("battery mark that cannot be made", true)
copy("KoboBatteryIcon.lua", "return { new = function() return 7 end }\n")
fallback("battery mark that is no widget", true)

-- ── Without the theme ───────────────────────────────────────────────────
-- A copy of the bar beside a theme file that is missing or fails: the bar
-- loads anyway and paints the default look (white) with its
-- marks, in the reader and at Home.
copy("KoboBatteryIcon.lua")
local real_theme = package.loaded.kobo_theme
local warnings = {}
package.loaded.logger = { warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end }
for _, case in ipairs({
    { "missing theme file" },
    { "theme file that raises", "error('broken theme')\n" },
    { "theme file that does not parse", "local x = = 1\n" },
    { "theme file that returns no module", "return 42\n" },
    { "theme file without the painting API", "return { resolved = function() return {} end }\n" },
}) do
    local message = case[1]
    os.remove(tmp .. "/KoboTheme.lua")
    if case[2] then copy("KoboTheme.lua", case[2]) end
    package.loaded.kobo_theme, package.loaded.kobo_theme_fallback, package.loaded.kobo_battery_icon = nil, nil, nil
    warnings = {}
    local loaded, Bar = pcall(dofile, tmp .. "/kobo-status-bar.lua")
    assert(loaded, message .. ": the Status Bar loads: " .. tostring(Bar))
    local fallback = package.loaded.kobo_theme_fallback
    assert(fallback and fallback.fallback, message .. ": the bar paints with the stand-in theme")
    assert(package.loaded.kobo_theme == nil, message .. ": the stand-in is not registered as the theme")
    assert(#warnings == 1 and warnings[1]:find("KoboTheme.lua", 1, true), message .. ": logged once")
    for _, reader in ipairs({ true, false }) do
        local where = message .. (reader and ", reader" or ", Home")
        canvas:fill(BB.Color8(0x40))
        local status = newBar(Bar, reader)
        status:paintTo(canvas, 0, 0)
        assert(is(canvas, probe_x, 4, WHITE) and is(canvas, 1260, 2, WHITE), where .. ": white background")
        assert(is(canvas, probe_x, last, WHITE), where .. ": white to the edge")
        local dark = 0
        for x = 0, 1263 do
            local r, g, b = rgb(canvas, x, math.floor(height / 2))
            if r + g + b < 120 then dark = dark + 1 end
        end
        assert(dark > 60, where .. ": icons, battery and clock are painted")
        status:free()
    end
    screen.night_mode = true
    canvas:fill(BB.Color8(0x40))
    local status = newBar(Bar, true)
    status:paintTo(canvas, 0, 0)
    status:free()
    screen.night_mode = false
    assert(#warnings == 1, message .. ": still logged once")
end
package.loaded.kobo_theme, package.loaded.kobo_theme_fallback = real_theme, nil

canvas:free()
print("PASS kobo-status-bar-theme: colored reader bar (palette, live change, grayscale, night, reader and Home), "
    .. "battery fallback to the plain percentage, default look without the theme file")
