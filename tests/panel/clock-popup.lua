-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/KoboBatteryIcon.lua
-- covers: patches/KoboClockPopup.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- A tap on the status bar's clock opens the calendar, at Home in portrait and in a book in landscape: its place,
-- the month laid out from Monday, the date in the language's order, the colors by day, in gray and at night, the
-- minute tick and waking from sleep on another day, and every way it closes. Stock's own date functions run on
-- a clock the test sets; stand-in letters check geometry and color, not the look of the device's fonts.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local CLOCK = 5

local function exercise(reader)
    local kind = reader and "book: " or "Home: "
    local w, h = reader and 1680 or 1264, reader and 1264 or 1680
    local k = T.koreader({ width = w, height = h })
    local bar = T.use("status-bar")
    bar.clock = nil
    package.loaded["ui/widget/container/scrollablecontainer"] = require("ui/widget/container/widgetcontainer")
    local BB, Event, datetime = require("ffi/blitbuffer"), require("ui/event"), require("datetime")
    local manager, screen, settings = k.ui.manager, k.screen, k.settings
    local Theme, Sign = package.loaded.kobo_theme, bar.StatusBar.Sign
    local now, realTime = nil, os.time
    os.time = function(t) return t and realTime(t) or now end
    local function setDate(year, month, day, hour, min)
        now = realTime{ year = year, month = month, day = day, hour = hour or 17, min = min or 20 }
    end
    local function tasks() return #manager._task_queue end

    setDate(2026, 12, 13)
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    local current = false
    local status = bar.open(reader)
    status.is_current = function() return current end
    status:paintTo(bb, 0, 0)
    local function tapClock() check(bar.gesture(status, "tap", w / 2, 30), kind .. "the bar takes the tap on its clock") end
    local function tick()
        manager:unschedule(status.poll)
        status.poll()
    end
    local sign = { text = "Sync", kind = "sync" }
    Sign.persistent = sign
    tapClock()
    check(not status.date_sign and not status.clock_popup, kind .. "a bar that is not the current one opens nothing")
    current = true
    status:paintTo(bb, 0, 0)
    tapClock()
    local p = status.clock_popup
    check(p, kind .. "a clock tap shows the calendar")
    check(p.visible and p.modal and manager:getTopmostVisibleWidget() == p, kind .. "the calendar is on top")
    eq(tasks(), 1, kind .. "only the bar's minute tick is scheduled")
    check(not status.date_sign and Sign.persistent == sign, kind .. "the date sign stays away, a waiting sign stays")

    -- Its place and the month.
    local b = p:bounds()
    check(b.y > status.dimen.h and b.y + b.h < h and math.abs(2 * b.x + b.w - w) <= 1, kind .. "below the bar, centered")
    eq(b.w, math.floor(1264 * 0.72 + 0.5), kind .. "its width follows the screen's short side")
    check(p.time.text == "17:20" and p.weekday.text == "Sunday" and p.date.text == "December 13, 2026",
        kind .. "the time, the weekday and the date")
    check(p.cells[3].text == "Mon" and p.cells[9].text == "Sun", kind .. "the week starts on Monday")
    check(p.cells[10].cx == p.cells[4].cx and p.cells[22].cx == p.cells[9].cx, kind .. "days sit under their weekday")
    local today = p.cells[22]
    check(today.today and today.text == "13", kind .. "today is marked")

    -- Its colors.
    local function colors(message)
        p:paintTo(bb, 0, 0)
        local t = Theme.resolved()
        local rgb = screen:isColorEnabled() and (not t.night or t.hues)
        local function sample(x, y, color, part)
            color = Theme.color(color, rgb):getColorRGB32()
            check(bar.is(bb, b.x + x, b.y + y, { color.r, color.g, color.b }), kind .. message .. ": " .. part)
        end
        sample(today.cx, today.cy - math.floor(p.row / 3), Theme.primaryFill(t.accent), "today's fill")
        sample(p.date_x + 2, p:px(6.42), t.label, "the weekday")
    end
    colors("day")
    settings.color_rendering = false
    colors("gray")
    settings.color_rendering, screen.night_mode = nil, true
    bb:setInverse(1)
    colors("night")
    screen.night_mode = false
    bb:setInverse(0)
    check(bar.gesture(p, "tap", b.x + today.cx, b.y + today.cy) and p.visible, kind .. "a tap on a day keeps it open")

    -- The minute tick, sleep and another month.
    setDate(2026, 12, 13, 17, 21)
    settings.twelve_hour_clock = true
    tick()
    eq(p.time.text, "5:21 PM", kind .. "the tick updates the calendar's time")
    check(p.date_x + p.date:getSize().w <= p.close_x, kind .. "the date ends before the close button")
    local clock = status.slots[CLOCK]
    check(clock.label.text == "5:21" and clock.period.text == "PM", kind .. "the bar's clock too")
    check(clock.period.face.orig_size < clock.label.face.orig_size
        and clock.period_y + clock.period:getBaseline() == clock.label:getBaseline(), kind .. "PM is smaller, on the same baseline")
    check(not p.time.truncated and not p.date.truncated, kind .. "full time and date fit")
    status:handleEvent(Event:new("Suspend"))
    eq(tasks(), 0, kind .. "nothing runs during sleep")
    setDate(2028, 2, 29, 0, 0)
    status:handleEvent(Event:new("Resume"))
    k.ui.tick()
    check(p.time.text == "12:00 AM" and p.cells[#p.cells].text == "29" and p.cells[#p.cells].today,
        kind .. "waking on another day shows that day, a leap day")
    setDate(2026, 3, 1)
    tick()
    local last = p.cells[#p.cells]
    check(last.text == "31" and last.cy - p.cells[10].cy == p.row * 5, kind .. "a month over six weeks")
    check(last.cy + p.row / 2 < p.area.h and p.area.y + p.area.h < h, kind .. "six weeks fit the calendar")
    setDate(2027, 2, 1)
    bar.settle()
    tick()
    check(#p.cells == 9 + 28 and p.cells[10].cx == p.cells[3].cx and p.cells[10].today, kind .. "a month of four weeks")
    local all = 0
    for _, refresh in ipairs(bar.refreshes) do if refresh.widget == "all" then all = all + 1 end end
    check(all > 0, kind .. "a smaller calendar repaints what was behind it")
    local own = 0
    for _, refresh in ipairs(bar.refreshes) do
        if refresh.widget == p and tostring(refresh.region) == tostring(p.area) then own = own + 1 end
    end
    eq(own, 1, kind .. "and is refreshed whole itself")

    -- The ways it closes.
    p:paintTo(bb, 0, 0)
    local x, y = p[1].dimen.x + 20, p[1].dimen.y + 20
    bar.settle()
    bar.gesture(p, "touch", x, y)
    p:paintTo(bb, 0, 0)
    eq(#bar.refreshes, 0, kind .. "touching the close button refreshes nothing")
    check(bar.gesture(p, "tap", x, y) and not p.visible and not status.clock_popup, kind .. "the close button closes it")
    eq(tasks(), 1, kind .. "only the bar's minute tick is left")
    -- Another language: its own order of the date, and longer names.
    local gettext = require("gettext")
    gettext.pgettext = function() return "%1 %3 %2 %4" end
    datetime.longMonthTranslation.September = "septiembre"
    datetime.shortDayOfWeekToLongTranslation.Wed = "miércoles"
    setDate(2026, 9, 30, 23, 59)
    tapClock()
    p = status.clock_popup
    check(p.date.text == "30 septiembre 2026" and p.weekday.text == "miércoles", kind .. "the date in the language's order")
    check(p.date_x + p.date:getSize().w <= p.close_x, kind .. "a longer date ends before the close button")
    check(not p.time.truncated and not p.date.truncated, kind .. "full translated date fits")
    check(bar.gesture(p, "tap", 10, 20) and not status.clock_popup, kind .. "a tap outside closes it")
    tapClock()
    status.clock_popup:onSetDimensions()
    check(not status.clock_popup, kind .. "a rotation closes it")
    tapClock()
    check(status.clock_popup, kind .. "and it opens again")
    current = false
    tick()
    check(not status.clock_popup and not status.active, kind .. "a bar that left closes it")
    check(tasks() == 0 and #manager._window_stack == 1, kind .. "nothing stays behind")
    eq(#bar.opened, 0, kind .. "no other control of the bar acted")
    status:free()
    bb:free()
end
exercise(false)
exercise(true)
T.finish()
