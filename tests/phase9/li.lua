-- run-host:
-- covers: patches/FernLightWindow.lua patches/FernWindow.lua patches/FernNumber.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, ui = T.check, T.eq, k.ui.manager
T.patch("KoboTheme")
local Light = T.patch("FernLightWindow")
local writes, changes, route, closes = 0, 0, nil, 0
local power = require("device/generic/powerd"):new{
    device = k.device, fl_max = 100, fl_warmth_max = 10,
    frontlightIntensityHW = function() return 40 end,
    frontlightWarmthHW = function() return 50 end,
    setIntensityHW = function(self, v) self.is_fl_on = v > 0 end,
    stateChanged = function() writes = writes+1 end,
}
k.device.getPowerDevice = function() return power end
local host = {}
local function open()
    return Light.open({ ui = host, onChanged = function() changes = changes+1 end },
        function(win, id) route = id; win:handOff() end, function() closes = closes+1 end)
end
local function touch(win, name, frac, kind, origin)
    local c = assert(win:control(name) or win.tracks[name:match("^(%a+)%-track$")])
    local x = win.dimen.x+c.x
    local pos = { x = x+frac*c.w, y = win.dimen.y+c.y+c.h/2 }
    win:onGesture{ ges = kind or "tap", pos = pos, direction = "east",
        relative = origin and { x = (frac-origin)*c.w, y = 0 } }
end
local win = open()
eq(win.dimen.w, 1120)
eq(writes, 0)
check(not win:control("schedule"))
local b, w = win.tracks.brightness, win.tracks.warmth
eq(b.w, w.w)
eq(b.x, w.x)
check(b.h >= 132 and b.w >= 720)
win:onNext()
eq(win.focus, "close")
touch(win, "brightness-minus", 0.5, "hold")
eq(writes, 0)
touch(win, "brightness-track", 0.01)
eq(power:frontlightIntensity(), 0)
eq(power.fl_intensity, 40)
eq(power.fl_was_on, false)
win:activate("brightness-minus")
eq(writes, 1)
win:activate("warmth-plus")
eq(power:frontlightWarmth(), 60)
eq(power:frontlightIntensity(), 0)
eq(power.fl_was_on, false)
-- The first step up from Off brings the last Brightness back, with one write. From there each step is 1.
win:activate("brightness-plus")
eq(power:frontlightIntensity(), 40, "back on at the last level")
eq(power.fl_was_on, true)
eq(writes, 3, "with one write")
win:activate("brightness-plus")
eq(power:frontlightIntensity(), 41, "then steps of 1")
win:activate("brightness-minus")
eq(power:frontlightIntensity(), 40)
win:activate("brightness-minus")
eq(power:frontlightIntensity(), 39)
-- The ruler and the exact value still go where they are told, also from Off.
touch(win, "brightness-track", 0.01)
eq(power:frontlightIntensity(), 0)
win:activate("brightness")
do
    local exact = k.ui.windows()[2]
    exact:activate("5")
    exact:activate("primary")
end
eq(power:frontlightIntensity(), 5, "an exact value from Off")
-- No level kept: the lowest one.
touch(win, "brightness-track", 0.01)
power.fl_intensity = 0
win:activate("brightness-plus")
eq(power:frontlightIntensity(), 1, "without a last level, the lowest")
writes, changes = 3, 3
touch(win, "brightness-track", 0.5, "pan", -0.2)
eq(power:frontlightIntensity(), 1)
touch(win, "brightness-track", 0.5, "pan", 0.2)
eq(power:frontlightIntensity(), 50)
touch(win, "brightness-track", 1.2, "pan_release")
eq(power:frontlightIntensity(), 100)
win:activate("brightness-plus")
eq(writes, 5)
touch(win, "warmth-track", 0.51)
eq(power:frontlightWarmth(), 50)
win:activate("warmth")
local keypad = k.ui.windows()[2]
keypad:activate("7")
keypad:activate("primary")
check(not keypad.closed)
keypad:activate("0")
keypad:activate("cancel")
eq(power:frontlightWarmth(), 50)
win:activate("warmth")
keypad = k.ui.windows()[2]
keypad:activate("7")
keypad:activate("0")
keypad:activate("primary")
eq(power:frontlightWarmth(), 70)
eq(changes, writes)
-- A slanted drag crosses the other ruler. Only the original one changes.
local function point(track, fraction)
    return { x = win.dimen.x+track.x+track.w*fraction, y = win.dimen.y+track.y+track.h/2 }
end
local start = point(b, 0.2)
win:onGesture{ ges = "touch", pos = start }
eq(power:frontlightIntensity(), 100)
win:onGesture{ ges = "pan", pos = point(b, 0.5), start_pos = start, direction = "east" }
eq(power:frontlightIntensity(), 50)
win:onGesture{ ges = "pan", pos = point(w, 0.75), start_pos = start, direction = "southeast" }
check(power:frontlightIntensity() > 50 and power:frontlightIntensity() < 100, "slanted pan still changes Brightness")
win:onGesture{ ges = "pan_release", pos = point(w, 1) }
eq(power:frontlightIntensity(), 100, "Brightness follows the lift")
eq(power:frontlightWarmth(), 70)
win:onGesture{ ges = "touch", pos = point(w, 0.7) }
win:onGesture{ ges = "pan", pos = point(b, 0.5), direction = "north" }
eq(power:frontlightWarmth(), 50, "capture Warmth on touch even when the first pan leaves it")
win:onGesture{ ges = "multiswipe", pos = point(w, 0.7), end_pos = point(b, 0), direction = "northwest" }
eq(power:frontlightWarmth(), 0)
eq(power:frontlightIntensity(), 100)
win:onGesture{ ges = "pan_release", pos = point(w, 1) }
eq(power:frontlightWarmth(), 0, "release clears the captured ruler")
local beforeDrag = writes
win:onGesture{ ges = "touch", pos = point(b, -0.1) }
win:onGesture{ ges = "pan", pos = point(b, 0.4), direction = "east" }
win:onGesture{ ges = "pan_release", pos = point(b, 0.2) }
eq(writes, beforeDrag, "a drag that starts off the track stays off")
win:onGesture{ ges = "touch", pos = start }
win:onGesture{ ges = "hold", pos = start }
win:onGesture{ ges = "hold_release", pos = start }
eq(writes, beforeDrag, "holding without moving does not change the level")
win:onGesture{ ges = "touch", pos = start }
win:onGesture{ ges = "hold", pos = start }
win:onGesture{ ges = "hold_pan", pos = point(w, 0.5), direction = "southeast" }
eq(power:frontlightIntensity(), 50)
win:onGesture{ ges = "hold_release", pos = point(w, 1) }
eq(power:frontlightIntensity(), 100)
eq(power:frontlightWarmth(), 0)
power:setWarmth(51)
win:refresh()
win:activate("warmth")
keypad = k.ui.windows()[2]
check(keypad.parent == win)
keypad:activate("6")
keypad:activate("0")
keypad:activate("primary")
eq(power:frontlightWarmth(), 60)
w = win.tracks.warmth
win:onGesture{ ges = "swipe", direction = "west",
    pos = { x = win.dimen.x+w.x+w.w/2, y = win.dimen.y+w.y+10 },
    end_pos = { x = win.dimen.x+w.x-80, y = win.dimen.y+w.y+10 } }
eq(power:frontlightWarmth(), 0)
win:activate("warmth-minus")
eq(power:frontlightWarmth(), 0)
touch(win, "warmth-track", 0.99)
eq(power:frontlightWarmth(), 100)
win:activate("warmth-plus")
eq(power:frontlightWarmth(), 100)
win:activate("brightness")
keypad = k.ui.windows()[2]
keypad:activate("4")
power:setIntensity(20)
keypad:activate("primary")
eq(power:frontlightIntensity(), 20)
keypad:onBack()
local saved = ui.broadcastEvent
function ui:broadcastEvent(event)
    if event.handler == "onSetNightMode" then k.settings.night_mode = event.args[1]
    else return saved(self, event) end
end
win:activate("night")
eq(k.settings.night_mode, true)
win:activate("night")
eq(k.settings.night_mode, false)
ui.broadcastEvent = saved
local a = { activate = 2, control_warmth = true, sched_warmth_index = 2,
    sched_warmths = { 30, 1100 }, sched_times_s = { 1, 20*3600 } }
host.autowarmth = a
win:onResume()
k.ui.advance(0.1)
check(win:control("schedule"))
local schedule = T.upvalue(win.spec.buildBody, "schedule")
local time, value = schedule(host)
eq(value, 100)
eq(time, "20:00")
eq(a.sched_warmth_index, 2)
-- Count actual redraw requests, including notifications from the same step.
local function notices(count, reason)
    local before = #k.ui.refreshes
    win:onAutoWarmthActivated()
    win:onAutoNightModeActivated()
    win:onFrontlightStateChanged()
    k.ui.advance(0.1)
    eq(#k.ui.refreshes-before, count, reason)
end
local beforeNotice = #k.ui.refreshes
win:onAutoWarmthActivated()
k.ui.advance(0.1)
eq(#k.ui.refreshes, beforeNotice, "an unchanged Warmth notice alone skips the redraw")
notices(0, "unchanged schedule")
a.sched_warmths[2] = 100
a.sched_times_s[2] = 20*3600+15
notices(0, "same displayed percentage and minute")
a.sched_times_s[2] = 21*3600
notices(1, "changed time")
a.sched_warmths[2] = 80
notices(1, "changed scheduled Warmth")
power:setWarmth(80)
notices(1, "changed current Warmth")
power:setIntensity(21)
notices(1, "changed Brightness")
k.settings.night_mode = true
notices(1, "changed Night mode")
notices(0, "already redrawn")
power:setIntensity(20)
k.settings.night_mode = false
notices(1, "one redraw for several changes")
a.sched_warmth_index = 3
notices(1, "schedule disappears")
notices(0, "schedule remains hidden")
check(not win:control("schedule"))
a.sched_warmth_index = 2
a.control_warmth = false
win:onAutoWarmthActivated()
k.ui.advance(0.1)
check(not win:control("schedule"))
a.control_warmth, a.activate = true, 0
win:refresh()
check(not win:control("schedule"))
a.activate = 2
k.screen:setRotationMode(1)
win:onSetDimensions()
check(win.dimen.h <= k.screen:getHeight())
eq(win.dimen.w, 1120)
win:activate("schedule")
eq(route, "autowarmth")
eq(closes, 1)
win:activate("brightness-plus")
eq(power:frontlightIntensity(), 20)
win = open()
win:activate("advanced")
eq(route, "screen")
win = open()
win:onGesture{ ges = "tap", pos = { x = 1, y = 1 } }
check(win.closed)
win = open()
win:activate("brightness")
keypad = k.ui.windows()[2]
keypad:activate("1")
win:handOff()
keypad:activate("primary")
eq(power:frontlightIntensity(), 20)
check(keypad.closed)
win = open()
win:onPageBack()
eq(closes, 5)
eq(#k.ui.windows(), 0)
-- The lower edge of a percentage must never set a level or wake the light.
local gettext = require("gettext")
local oldOff = gettext.translation.Off
gettext.translation.Off = "Apagado"
for _, rotation in ipairs({ 0, 1 }) do
    k.screen:setRotationMode(rotation)
    for _, level in ipairs({ 0, 40, 100 }) do
        power.is_fl_on, power.fl_intensity, power.fl_warmth = level > 0, level, level
        win = open()
        for _, key in ipairs({ "brightness", "warmth" }) do
            local target, track = win:control(key), win.tracks[key]
            local name = key.." at "..level.."% rotation "..rotation
            local bottom = target.y+target.h
            check(bottom <= track.y and bottom <= win:control(key.."-plus").y, name.." has separate targets")
            local expected = key == "brightness" and level == 0 and "Apagado · 0%" or level.."%"
            local found = false
            for _, item in ipairs(win.items) do
                local text = item.widget
                if text and text.text == expected and item.y >= target.y and item.y < bottom then
                    found = text:getAllLineCount() == 1 and item.y+text:getSize().h <= bottom
                end
            end
            check(found, name.." has the full value on one line")
            local before = writes
            for _, dx in ipairs({ 24, target.w/2, target.w-1 }) do
                local pos = { x = win.dimen.x+target.x+dx, y = win.dimen.y+bottom-1 }
                win:onGesture{ ges = "touch", pos = pos }
                win:onGesture{ ges = "tap", pos = pos }
                local editor = k.ui.windows()[2]
                check(editor and editor.spec.title == win.spec[key].label, name.." opens its editor")
                if editor then editor:onBack() end
            end
            eq(writes, before, name.." does not write")
            eq(power:frontlightIntensity(), level)
            eq(power:frontlightWarmth(), level)
        end
        win:close()
    end
end
gettext.translation.Off = oldOff
-- Both halves share one centerline, also for a retained off-step value.
for _, rotation in ipairs({ 0, 1 }) do
    k.screen:setRotationMode(rotation)
    for _, night in ipairs({ false, true }) do
        k.settings.night_mode = night
        for _, level in ipairs({ 0, 40, 51, 100 }) do
            power.is_fl_on, power.fl_intensity, power.fl_warmth = level > 0, level, level
            local before = writes
            win = open()
            for _, track in pairs(win.tracks) do
                local halves, thumb = {}, nil
                for _, item in ipairs(win.items) do
                    if item.y >= track.y and item.y < track.y+track.h then
                        if item.h == 21 then table.insert(halves, item) end
                        if item.h == 69 and item.w == 69 then thumb = item end
                    end
                end
                eq(#halves, 2)
                local left, right = halves[1], halves[2]
                eq(left.y, right.y)
                eq(left.x+left.w, right.x)
                eq(left.w+right.w, track.w)
                -- The painted halves align with the thumb, independently of the touch padding.
                check(thumb and math.abs(left.y+left.h/2-(thumb.y+thumb.h/2)) <= 1)
            end
            win:activate("close")
            eq(writes, before)
        end
    end
end
widgets.plain("ui/widget/notification")
local listener = require("device/devicelistener")
local opened
check(Light.install(function(ctx) opened = ctx.ui end))
listener.onShowFlDialog({ ui = host })
eq(opened, host)
local sentinel = function() end
listener.onShowFlDialog = sentinel
check(not Light.install(open))
eq(listener.onShowFlDialog, sentinel)
T.finish()
