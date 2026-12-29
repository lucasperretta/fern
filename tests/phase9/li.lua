-- run-host:
-- covers: patches/FernLightWindow.lua patches/FernWindow.lua patches/FernNumber.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
T.use("widgets")
local BB = require("ffi/blitbuffer")
T.module("ffi/mupdf", { openDocumentFromText = function()
    local doc = { close = function() end, getSize = function() return 24 end,
        draw_new = function(_, dc, w, h) return BB.new(w, h, BB.TYPE_BB8) end }
    function doc:openPage() return self end
    return doc
end })
T.module("ffi/drawcontext", { new = function() return { setZoom = function() end } end })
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
-- Keep row requests separate from stock's editor dismissal.
local finalMode = "GL16"
k.screen.marker, k.screen.waveform_full = 0, 2
function k.screen:getMxcWaitForBypass() return false end
function k.screen:mech_wait_update_complete() return 0 end
function k.screen:mech_refresh(flash, waveform, x, y, w, h)
    self.marker = self.marker+1
    table.insert(k.screen_refreshes, { mode = flash and "Full" or "GL16", x=x, y=y, w=w, h=h })
end
local function frame()
    k.ui.tick()
    ui:_repaint()
    local sent = k.screen_refreshes
    k.screen_refreshes = {}
    return sent
end
local function area(update, mode, d)
    check(update and update.mode == mode, mode.." refresh")
    if not update then return end
    eq(update.x, d.x)
    eq(update.y, d.y)
    eq(update.w, d.w)
    eq(update.h, d.h)
end
for _, night in ipairs({ false, true }) do
    if night then k.screen:toggleNightMode() end
    k.settings.night_mode = night
    local window = open()
    frame()
    for _, key in ipairs({ "brightness", "warmth" }) do
        local r = window.tracks[key]
        local region = { x = window.dimen.x+r.section.x, y = window.dimen.y+r.section.y,
            w = r.section.w, h = r.section.h }
        for _, id in ipairs({ "-minus", "-plus" }) do
            touch(window, key..id, 0.5)
            local sent = frame()
            eq(#sent, 1)
            area(sent[1], finalMode, region)
            touch(window, key..id, 0.5)
            eq(#frame(), 0, "inactive endpoint")
        end
        window:activate(key)
        local editor = k.ui.windows()[2]
        frame()
        editor:activate(key == "brightness" and "4" or "5")
        editor:activate("0")
        frame()
        editor:activate("primary")
        local sent = frame()
        eq(#sent, 2, "dismiss the editor and clear only the ruler")
        area(sent[1], finalMode, region)
        area(sent[2], "UI", editor.dimen)
        eq(window.tracks[key].value, key == "brightness" and 40 or 50)
        eq(#frame(), 0)
    end
    window:close()
    frame()
end
k.screen:toggleNightMode()
k.settings.night_mode = false
writes, closes = 0, 0
local win = open()
eq(win.dimen.w, 1116)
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
touch(win, "brightness-track", 0.001)
eq(power:frontlightIntensity(), 0)
eq(power.fl_intensity, 40)
eq(power.fl_was_on, false)
win:activate("brightness-minus")
eq(writes, 1)
touch(win, "warmth-plus", 0.5)
eq(power:frontlightWarmth(), 100)
eq(power:frontlightIntensity(), 0)
eq(power.fl_was_on, false)
touch(win, "warmth-minus", 0.5)
eq(power:frontlightWarmth(), 0)
eq(power.fl_intensity, 40)
eq(power.fl_was_on, false)
touch(win, "brightness-plus", 0.5)
eq(power:frontlightIntensity(), 100, "maximum even with a previous level")
eq(power.fl_was_on, true)
eq(writes, 4, "one write per change")
touch(win, "brightness-plus", 0.5)
touch(win, "warmth-minus", 0.5)
eq(writes, 4, "no writes at the selected end")
touch(win, "brightness-minus", 0.5)
eq(power:frontlightIntensity(), 0)
eq(power.fl_intensity, 100)
eq(power.fl_was_on, false)
win:activate("brightness")
do
    local exact = k.ui.windows()[2]
    exact:activate("5")
    exact:activate("primary")
end
eq(power:frontlightIntensity(), 5, "an exact value from Off")
local beforePan = writes
touch(win, "brightness-track", 0.5, "pan", -0.2)
eq(power:frontlightIntensity(), 5)
touch(win, "brightness-track", 0.5, "pan", 0.2)
k.ui.tick()
eq(power:frontlightIntensity(), 50)
touch(win, "brightness-track", 1.2, "pan_release")
eq(power:frontlightIntensity(), 100)
win:activate("brightness-plus")
eq(writes, beforePan+2)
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
eq(changes, 0, "only Night mode changes the status bar icon")
-- A slanted drag crosses the other ruler. Only the original one changes.
local function point(track, fraction)
    return { x = win.dimen.x+track.x+track.w*fraction, y = win.dimen.y+track.y+track.h/2 }
end
local start = point(b, 0.2)
win:onGesture{ ges = "touch", pos = start }
eq(power:frontlightIntensity(), 100)
win:onGesture{ ges = "pan", pos = point(b, 0.5), start_pos = start, direction = "east" }
k.ui.tick()
eq(power:frontlightIntensity(), 50)
win:onGesture{ ges = "pan", pos = point(w, 0.75), start_pos = start, direction = "southeast" }
k.ui.tick()
check(power:frontlightIntensity() > 50 and power:frontlightIntensity() < 100, "slanted pan still changes Brightness")
win:onGesture{ ges = "pan_release", pos = point(w, 1) }
eq(power:frontlightIntensity(), 100, "Brightness follows the lift")
eq(power:frontlightWarmth(), 70)
win:onGesture{ ges = "touch", pos = point(w, 0.7) }
win:onGesture{ ges = "pan", pos = point(b, 0.5), direction = "north" }
k.ui.tick()
eq(power:frontlightWarmth(), 50, "capture Warmth on touch even when the first pan leaves it")
win:onGesture{ ges = "multiswipe", pos = point(w, 0.7), end_pos = point(b, 0), direction = "northwest" }
eq(power:frontlightWarmth(), 0)
eq(power:frontlightIntensity(), 100)
win:onGesture{ ges = "pan_release", pos = point(w, 1) }
eq(power:frontlightWarmth(), 0, "release clears the captured ruler")
local beforeDrag = writes
win:onGesture{ ges = "touch", pos = point(b, -0.1) }
win:onGesture{ ges = "pan", pos = point(b, 0.4), direction = "east" }
k.ui.tick()
win:onGesture{ ges = "pan_release", pos = point(b, 0.2) }
eq(writes, beforeDrag, "a drag that starts off the track stays off")
win:onGesture{ ges = "touch", pos = start }
win:onGesture{ ges = "hold", pos = start }
win:onGesture{ ges = "hold_release", pos = start }
eq(writes, beforeDrag, "holding without moving does not change the level")
win:onGesture{ ges = "touch", pos = start }
win:onGesture{ ges = "hold", pos = start }
win:onGesture{ ges = "hold_pan", pos = point(w, 0.5), direction = "southeast" }
k.ui.tick()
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
eq(changes, 2, "notify the status bar of each Night mode switch")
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
eq(win.dimen.w, 1116)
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
-- Run stock Kobo sleep and wake with the same simulated light as the window.
T.module("ffi/rtc", {})
T.module("device/sysfs_light", {})
local KoboPowerD = require("device/kobo/powerd")
T.module("ui/widget/notification", { notify = function() end })
local listener = require("device/devicelistener")
local function checkLight(level, last, warmth)
    local before = writes
    win:activate("close")
    eq(writes, before, "closing leaves the light alone")
    eq(power:frontlightIntensity(), level)
    eq(power.fl_intensity, last)
    eq(power.fl_was_on, level > 0)
    KoboPowerD._suspendFrontlight(power)
    eq(power:frontlightIntensity(), 0)
    KoboPowerD._resumeFrontlight(power)
    eq(power:frontlightIntensity(), level, "wake respects the on or off choice")
    if level > 0 then listener:onToggleFrontlight() end
    listener:onToggleFrontlight()
    eq(power:frontlightIntensity(), last, "toggle restores the last nonzero level")
    eq(power:frontlightWarmth(), warmth)
end
win = open()
touch(win, "brightness-plus", 0.5)
checkLight(100, 100, 80)
win = open()
touch(win, "brightness-track", 0.5)
touch(win, "brightness-minus", 0.5)
checkLight(0, 50, 80)
win = open()
touch(win, "warmth-minus", 0.5)
checkLight(50, 50, 0)
win = open()
touch(win, "warmth-plus", 0.5)
checkLight(50, 50, 100)
-- Even without a remembered level, the large sun goes straight to 100%.
power.is_fl_on, power.fl_was_on, power.fl_intensity = false, false, 0
win = open()
touch(win, "brightness-plus", 0.5)
checkLight(100, 100, 100)
win = open()
touch(win, "brightness-minus", 0.5)
checkLight(0, 100, 100)
-- The lower edge of a percentage must never set a level or wake the light.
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
            eq(win:control(key.."-minus").enabled(), level > 0)
            eq(win:control(key.."-plus").enabled(), level < 100)
            local expected = level.."%"
            local found = false
            for _, item in ipairs(track.row.items) do
                local text = item.widget
                if text and text.text == expected and track.top+item.y >= target.y and track.top+item.y < bottom then
                    found = text:getAllLineCount() == 1 and track.top+item.y+text:getSize().h <= bottom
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
-- Inspect the masks drawn below each percentage. The host stub has no SVG pixels.
local function checkEndpoints(key, track, bar)
    local section, seen = track.section, {}
    local function blit(_, mask, x, y, sx, sy, w, h)
        local left = x < track.x
        local id = key..(left and "-minus" or "-plus")
        local target = win:control(id)
        seen[id] = true
        eq(w, 75, id.." mask width")
        eq(h, w)
        check(target.w >= 132 and target.h >= 132, id.." keeps its touch area")
        check(x >= section.x and y >= section.y and x+w <= section.x+section.w
            and y+h <= section.y+section.h, id.." stays inside the row update")
        local cx = x+w/2
        local inset = left and cx-target.x or target.x+target.w-cx
        local dy = y+h/2-(track.top+bar.y+bar.h/2)
        check(inset >= 35 and inset <= 37, id.." aligns with the text edge")
        check(dy >= -1 and dy <= 1, id.." aligns with the bar")
    end
    local bb = { colorblitFrom = blit, colorblitFromRGB32 = blit }
    for _, item in ipairs(win.items) do
        if item.widget and item.y >= track.y and item.y < section.y+section.h then
            item.widget:paintTo(bb, item.x, item.y)
        end
    end
    check(seen[key.."-minus"] and seen[key.."-plus"], key.." draws both icons")
end
-- Both halves share one centerline, also for a retained off-step value.
for _, rotation in ipairs({ 0, 1 }) do
    k.screen:setRotationMode(rotation)
    for _, night in ipairs({ false, true }) do
        k.settings.night_mode = night
        for _, level in ipairs({ 0, 40, 51, 100 }) do
            power.is_fl_on, power.fl_intensity, power.fl_warmth = level > 0, level, level
            local before = writes
            win = open()
            for key, track in pairs(win.tracks) do
                local bars = {}
                for _, item in ipairs(track.row.items) do
                    if item.h == 21 then table.insert(bars, item) end
                    check(not item.radius or item.radius == 0, "no knob")
                end
                eq(#bars, level > 0 and level < 100 and 2 or 1)
                checkEndpoints(key, track, bars[1])
                eq(bars[1].x, 0)
                eq(bars[1].w, level == 0 and track.w or math.floor(track.w*level/100+0.5))
                if bars[2] then
                    eq(bars[1].y, bars[2].y)
                    eq(bars[1].w, bars[2].x)
                    eq(bars[1].w+bars[2].w, track.w)
                end
            end
            win:activate("close")
            eq(writes, before)
        end
    end
end
local opened
check(Light.install(function(ctx) opened = ctx.ui end))
listener.onShowFlDialog({ ui = host })
eq(opened, host)
local sentinel = function() end
listener.onShowFlDialog = sentinel
check(not Light.install(open))
eq(listener.onShowFlDialog, sentinel)
T.finish()
