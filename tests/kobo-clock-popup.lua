-- run-host: {repo} {stock}
-- Stock event dispatch, date translations and Lua blitter. Block glyphs
-- check geometry and color, not the appearance of the device fonts.
local root, stock = assert(arg[1]), assert(arg[2])
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, screen, Geom = env.UI, env.screen, env.Geom
package.loaded.datetime, package.loaded["ffi/blitbuffer"] = nil, nil
local datetime, BB = require("datetime"), require("ffi/blitbuffer")
local device = require("device")
function device:hasKeys() return true end
function device:getPowerDevice() return { getCapacity = function() return 80 end } end
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(size) return math.ceil(size * 1264 / 600) end
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
package.loaded["ui/widget/container/scrollablecontainer"] = env.WidgetContainer
local Text = require("ui/widget/textwidget")
function Text:getSize()
    local px = screen:scaleBySize(self.face.orig_size)
    local width = math.ceil(px * #self.text * 0.56)
    self.truncated = self.max_width and width > self.max_width
    return { w = math.min(width, self.max_width or math.huge), h = math.ceil(px * 1.35) }
end
function Text:getBaseline() return math.floor(self:getSize().h * 0.7) end
function Text:paintTo(bb, x, y)
    local s = self:getSize()
    bb:paintRect(x, y + math.floor(s.h / 3), s.w, math.floor(s.h / 3), self.fgcolor or BB.COLOR_BLACK)
end
local now, realTime = nil, os.time
os.time = function(t) if t then return realTime(t) end return now end
local function setDate(year, month, day, hour, min)
    now = realTime{ year = year, month = month, day = day, hour = hour or 17, min = min or 20 }
end

local patches = root .. "/patches/"
local Status = dofile(patches .. "kobo-status-bar.lua")
local Theme = assert(package.loaded.kobo_theme)
local function gesture(widget, x, y, name)
    local pos = Geom:new{ x = x, y = y, w = 1, h = 1 }
    return widget:handleEvent(env.Event:new("Gesture", { ges = name or "tap", pos = pos }))
end
local function exercise(reader)
    UI:reset()
    setDate(2026, 12, 13)
    env.settings.twelve_hour_clock = false
    local w, h = reader and 1680 or 1264, reader and 1264 or 1680
    screen.resize(w, h)
    screen.color, screen.night_mode = true, false
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    local host, current = env.WidgetContainer:new{}, true
    UI:show(host)
    local bar = Status:new{ host = host, show_parent = host, reader = reader, width = w,
        back = function() error("Back") end, search = function() error("Search") end,
        is_current = function() return current end, popups = { status = function() return {} end,
            open = function() error("radio control") end } }
    bar.slots[2].icon = nil
    bar:paintTo(bb, 0, 0)
    local function tapClock() assert(gesture(bar, w / 2, 30)) end
    local function tick()
        UI:unschedule(bar.poll)
        bar.poll()
    end
    local sign = { text = "Sync", kind = "sync" }
    Status.Sign.persistent = sign
    current = false
    tapClock()
    assert(not bar.date_sign and not bar.clock_popup)
    current = true
    tapClock()
    local p = assert(bar.clock_popup, "clock tap should show calendar")
    assert(p.visible and p.modal and UI:getTopmostVisibleWidget() == p and #UI.scheduled == 1)
    assert(not bar.date_sign and Status.Sign.persistent == sign)
    local b = p:bounds()
    assert(b.y > bar.dimen.h and b.y + b.h < h and math.abs(2 * b.x + b.w - w) <= 1)
    assert(b.w == math.floor(1264 * 0.72 + 0.5))
    assert(p.time.text == "17:20" and p.weekday.text == "Sunday" and p.date.text == "December 13, 2026")
    assert(p.cells[3].text == "Mon" and p.cells[9].text == "Sun")
    assert(p.cells[10].cx == p.cells[4].cx and p.cells[22].cx == p.cells[9].cx)
    local today = p.cells[22]
    assert(today.today and today.text == "13")
    local function paint()
        p:paintTo(bb, 0, 0)
        local function sample(x, y, expected)
            local color = bb:getPixel(b.x + x, b.y + y):getColorRGB32()
            assert(color.r == expected.r and color.g == expected.g and color.b == expected.b)
        end
        local t = Theme.resolved()
        local rgb = screen.color and (not t.night or t.hues)
        sample(today.cx, today.cy - math.floor(p.row / 3), Theme.color(Theme.primaryFill(t.accent), rgb):getColorRGB32())
        sample(p.date_x + 2, p:px(6.42), Theme.color(t.label, rgb):getColorRGB32())
    end
    paint()
    screen.color = false
    paint()
    screen.color, screen.night_mode = true, true
    bb:setInverse(1)
    paint()
    Theme.set("night_hues", true)
    paint()
    Theme.set("night_hues", false)
    screen.night_mode = false
    bb:setInverse(0)
    assert(gesture(p, b.x + today.cx, b.y + today.cy) and p.visible)
    setDate(2026, 12, 13, 17, 21)
    env.settings.twelve_hour_clock = true
    tick()
    assert(p.time.text == "5:21 PM" and p.date_x + p.date:getSize().w <= p.close_x)
    local clock = bar.slots[5]
    assert(clock.label.text == "5:21" and clock.period.text == " PM")
    assert(clock.period.face.orig_size < clock.label.face.orig_size
        and clock.period_y + clock.period:getBaseline() == clock.label:getBaseline())
    assert(not p.time.truncated and not p.date.truncated, "full time and date fit")
    bar:onSuspend()
    assert(#UI.scheduled == 0)
    setDate(2028, 2, 29, 0, 0)
    bar:onResume()
    UI:runTicks()
    assert(p.time.text == "12:00 AM" and p.cells[#p.cells].text == "29" and p.cells[#p.cells].today)
    setDate(2026, 3, 1)
    tick()
    local last = p.cells[#p.cells]
    assert(last.text == "31" and last.cy - p.cells[10].cy == p.row * 5)
    assert(last.cy + p.row / 2 < p.area.h and p.area.y + p.area.h < h)
    setDate(2027, 2, 1)
    tick()
    assert(#p.cells == 9 + 28 and p.cells[10].cx == p.cells[3].cx and p.cells[10].today)
    assert(UI.dirty[#UI.dirty - 1].widget == "all" or UI.dirty[#UI.dirty - 2].widget == "all")
    p:paintTo(bb, 0, 0)
    local x, y = p[1].dimen.x + 20, p[1].dimen.y + 20
    gesture(p, x, y, "touch")
    assert(p._button_press)
    assert(gesture(p, x, y) and not p.visible and not bar.clock_popup and #UI.scheduled == 1)
    local gettext = require("gettext")
    local original = gettext.pgettext
    gettext.pgettext = function() return "%1 %3 %2 %4" end
    datetime.longMonthTranslation.September = "septiembre"
    datetime.shortDayOfWeekToLongTranslation.Wed = "miércoles"
    setDate(2026, 9, 30, 23, 59)
    tapClock()
    local translated = assert(bar.clock_popup)
    assert(translated.date.text == "30 septiembre 2026" and translated.weekday.text == "miércoles")
    assert(translated.date_x + translated.date:getSize().w <= translated.close_x)
    assert(not translated.time.truncated and not translated.date.truncated, "full translated date fits")
    assert(gesture(translated, 10, 20) and not bar.clock_popup)
    gettext.pgettext = original
    datetime.longMonthTranslation.September = "September"
    datetime.shortDayOfWeekToLongTranslation.Wed = "Wednesday"
    tapClock()
    bar.clock_popup:onSetDimensions()
    assert(not bar.clock_popup)
    tapClock()
    current = false
    tick()
    assert(not bar.clock_popup and not bar.active and #UI.scheduled == 0 and #UI.stack == 1)
    bar:free()
    Status.Sign.persistent = nil
    bb:free()
end
exercise(false)
exercise(true)
print("Verified Home and book clock taps, calendar layout, color, grayscale, Night mode, time, wake and dismissal.")
