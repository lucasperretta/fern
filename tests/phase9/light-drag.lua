-- run-host:
-- covers: patches/FernLightWindow.lua patches/FernWindow.lua patches/FernNumber.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local UI, eq, check = k.ui.manager, T.eq, T.check
T.use("widgets")
local BB = require("ffi/blitbuffer")
T.module("ffi/mupdf", { openDocumentFromText = function()
    local doc = { close = function() end, getSize = function() return 24 end,
        draw_new = function(_, dc, w, h) return BB.new(w, h, BB.TYPE_BB8) end }
    function doc:openPage() return self end
    return doc
end })
T.module("ffi/drawcontext", { new = function() return { setZoom = function() end } end })
T.patch("KoboTheme")
local Light = T.patch("FernLightWindow")
-- Run the pinned Kobo framebuffer against a driver in memory. Keep stock
-- window requests in the ordinary recorder and trace slider ioctls here.
local finalMode = "GL16"
local waits, submissions, reject = {}, {}, false
local ffi = require("ffi")
do
    package.loaded["ffi/framebuffer_linux"] = require("ffi/framebuffer"):extend{ init = function() end }
    local file = assert(io.open(T.stock().."/ffi/framebuffer_mxcfb.lua"))
    local source, found = file:read("*a"):gsub("local C = ffi%.C\n", "local C = ...\n", 1)
    file:close()
    eq(found, 1)
    local calls = setmetatable({ ioctl = function(_, command, data)
        if command == ffi.C.HWTCON_SEND_UPDATE then
            if reject then return -1 end
            if data.update_mode == 1 then eq(data.waveform_mode, k.screen.night_mode and 8 or 2) end
            local d = data.update_region
            local mode = data.update_mode == 1 and "Full" or "GL16"
            if mode == "GL16" then eq(data.waveform_mode, 3) end
            table.insert(k.screen_refreshes, { mode = mode, x=d.left, y=d.top, w=d.width, h=d.height,
                marker=data.update_marker, time=k.clock })
        elseif command == ffi.C.HWTCON_WAIT_FOR_UPDATE_COMPLETE then
            local id = tonumber(data[0])
            check(not reject, "no wait on a rejected marker")
            check(not waits[id], "only one wait per marker")
            waits[id] = true
        elseif command == ffi.C.HWTCON_WAIT_FOR_UPDATE_SUBMISSION then
            local id = tonumber(data[0])
            check(not submissions[id], "only one submission wait")
            submissions[id] = true
        end
        return 0
    end }, { __index = function(_, name) return ffi.C[name] end })
    local class = assert(loadstring(source, "@ffi/framebuffer_mxcfb.lua"))(calls)
    local fb = setmetatable({ device=k.device, fd=3, fb_bpp=32, debug=function() end,
        getMxcWaitForBypass=function() return false end, noCFAPostProcess=function() return false end },
        { __index = class })
    class.init(fb)
    fb.mech_poweron = function() end
    for _, from in ipairs({ class, fb }) do
        for name, value in pairs(from) do
            if name ~= "init" and (not name:match("^refresh") or name == "refreshWaitForLastImp"
                    or name == "refresh_pixel_size") then k.screen[name] = value end
        end
    end
end
local writes, status, paints = 0, 0, 0
local power = require("device/generic/powerd"):new{
    device = k.device, fl_max = 100, fl_warmth_max = 10,
    frontlightIntensityHW = function() return 10 end,
    frontlightWarmthHW = function() return 10 end,
    setIntensityHW = function(self, v) writes = writes+1; self.is_fl_on = v > 0 end,
    setWarmthHW = function() writes = writes+1 end,
}
power:UIManagerReady(UI)
function k.device:getPowerDevice() return power end
local win = Light.open({ onChanged = function() status = status+1 end })
local repaint = UI.widgetRepaint
function UI:widgetRepaint(...)
    paints = paints+1
    return repaint(self, ...)
end
UI:_repaint()
local function event(key, kind, level, last, dispatch)
    local r = win.tracks[key]
    local function point(n)
        return { x = win.dimen.x+r.x+(n == 100 and r.w-1 or r.w*n/100), y = win.dimen.y+r.y+r.h/2 }
    end
    local ev = { ges = kind, pos = point(level), end_pos = last and point(last) }
    if dispatch then UI:sendEvent(require("ui/event"):new("Gesture", ev))
    else win:onGesture(ev) end
end
local function frame()
    k.ui.tick()
    UI:_repaint()
end
for _, key in ipairs({ "brightness", "warmth" }) do
    local function send(...) event(key, ...) end
    local function current()
        return key == "brightness" and power:frontlightIntensity() or power:frontlightWarmth()
    end
    local function counts(changes, draws)
        eq(writes, changes, key.." hardware changes")
        eq(paints, draws, key.." ruler paints")
        eq(#k.screen_refreshes, draws, key.." screen updates")
        eq(status, 0, "no status probes")
        for _, update in ipairs(k.screen_refreshes) do
            eq(update.x, 80)
            eq(update.y, key == "brightness" and 544 or 848)
            eq(update.w, 1104)
            eq(update.h, key == "brightness" and 288 or 304)
            eq(submissions[update.marker] or false, update.mode == "GL16")
        end
    end
    writes, paints, k.screen_refreshes = 0, 0, {}
    send("touch", 10)
    for n = 11, 90 do send("pan", n) end
    eq(#UI._task_queue, 1)
    frame()
    eq(current(), 90)
    eq(win.tracks[key].value, 90)
    counts(1, 1)
    local first = k.screen_refreshes[1]
    eq(first.mode, "GL16")
    check(not waits[first.marker], "do not block on the live update")
    for n = 80, 20, -10 do
        k.clock = k.clock+8000
        send("pan", n)
        frame()
        eq(current(), n)
    end
    counts(8, 1)
    k.ui.advance(0.393)
    frame()
    counts(8, 1)
    k.ui.advance(0.001)
    frame()
    counts(8, 2)
    eq(win.tracks[key].value, 20, "draw the last move even if the finger stops")
    eq(k.screen_refreshes[2].time-first.time, 450000)
    check(waits[first.marker])
    send("pan", 60)
    frame()
    send("pan", 30)
    send("pan_release", -5)
    frame()
    eq(current(), 0)
    eq(win.tracks[key].value, 0)
    local less = win:control(key.."-minus").enabled
    check(not less())
    counts(10, 3)
    if key == "brightness" then eq(power.fl_intensity, 60); eq(power.fl_was_on, false) end
    eq(k.screen_refreshes[3].mode, finalMode)
    for _, request in ipairs(k.screen_refreshes) do check(waits[request.marker]) end
    send("touch", 0)
    for _, n in ipairs({ 10, 20, 20, 10, 0, 50 }) do
        k.ui.advance(0.5)
        send("pan", n)
        frame()
        eq(current(), n)
        eq(win.tracks[key].value, n)
    end
    send("pan", 30)
    send("swipe", 0, 120)
    frame()
    eq(current(), 100)
    eq(win.tracks[key].value, 100)
    check(less())
    counts(16, 9)
    send("touch", 100)
    send("pan", 50)
    frame()
    send("pan_release", 50)
    frame()
    counts(17, 11)
    send("touch", 50)
    send("pan", 80)
    frame()
    send("pan_release", 50)
    frame()
    counts(19, 13)
    eq(#UI._task_queue, 0)
    eq(current(), 50)
end
-- Neither an ordinary page update nor another item's tap can take
-- the slider request away, even if the other callback runs last.
for _, mode in ipairs({ "ui", "partial", "full", "flashui", "flashpartial" }) do
    for _, late in ipairs({ false, true }) do
        k.screen_refreshes = {}
        event("brightness", "touch", 50)
        event("brightness", "pan", 80)
        if late then k.ui.tick(); UI:setDirty("all", function() return mode end)
        else UI:setDirty("all", mode) end
        frame()
        eq(#k.screen_refreshes, 2)
        eq(k.screen_refreshes[1].mode, "GL16")
        eq(k.screen_refreshes[2].mode:lower(), mode)
        eq(k.screen_refreshes[2].w, 1264)
        check(waits[k.screen_refreshes[1].marker])
        event("brightness", "pan_release", 50)
        frame()
        eq(k.screen_refreshes[3].mode, finalMode)
    end
end
k.settings.avoid_flashing_ui = true
event("brightness", "tap", 30)
frame()
eq(k.screen_refreshes[#k.screen_refreshes].mode, "GL16")
k.settings.avoid_flashing_ui = false
k.screen_refreshes = {}
event("brightness", "touch", 30)
event("brightness", "pan", 60)
k.ui.tick()
win:activate("warmth-plus")
frame()
eq(#k.screen_refreshes, 2)
eq(k.screen_refreshes[1].y, 544)
eq(k.screen_refreshes[2].y, 848)
eq(win.tracks.brightness.value, 60)
eq(win.tracks.warmth.value, 100)
event("brightness", "pan_release", 50)
frame()
-- A rejected driver call still consumes its marker. A retry must not
-- require new movement or keep firing forever on a broken driver.
for _, kind in ipairs({ "pan", "tap" }) do
    k.screen_refreshes = {}
    event("brightness", "touch", 50)
    event("brightness", kind, 64)
    reject = true
    frame()
    check(win.tracks.brightness.undrawn)
    eq(#k.screen_refreshes, 0)
    reject = false
    frame()
    eq(#k.screen_refreshes, 1)
    check(not win.tracks.brightness.undrawn)
    eq(win.tracks.brightness.value, 64)
    eq(power:frontlightIntensity(), 64)
    if kind == "pan" then event("brightness", "pan_release", 50)
    else event("brightness", "tap", 50) end
    frame()
end
local function pending()
    frame()
    event("brightness", "touch", 100)
    event("brightness", "pan", 70)
    frame()
    event("brightness", "pan", 60)
    frame()
    event("brightness", "pan", 20)
end
local function settled(level)
    event("brightness", "pan_release", 90)
    k.ui.advance(1)
    frame()
    eq(power:frontlightIntensity(), level)
    eq(win.tracks.brightness.value, level)
    eq(#UI._task_queue, 0)
end
pending()
event("brightness", "cancel", 20)
settled(60)
pending()
power:setIntensity(70) -- outside change while the next light value is waiting
settled(70)
event("brightness", "touch", 70)
event("brightness", "pan_release", 30)
eq(power:frontlightIntensity(), 30, "the next drag is independent")
pending()
power:toggleFrontlight()
power:updateResumeFrontlightState()
settled(0)
pending()
win:onSuspend()
k.ui.advance(1)
win:onResume()
settled(60)
event("warmth", "touch", 100)
event("warmth", "pan", 30)
power:setWarmth(51)
win:onAutoWarmthActivated()
event("warmth", "pan_release", 10)
k.ui.advance(1)
eq(win.tracks.warmth.value, 51, "the schedule wins")
eq(power:frontlightWarmth(), 51)
-- Like the listening lock screen, cover the window and switch only the hardware.
pending()
local top = UI.getTopmostVisibleWidget
function UI:getTopmostVisibleWidget() return {} end
power:setIntensityHW(0)
local before = writes
k.ui.advance(1)
eq(writes, before)
eq(power:frontlightIntensity(), 0)
UI.getTopmostVisibleWidget = top
power:setIntensityHW(power.fl_intensity)
win:paintTo(k.screen.bb, 0, 0)
settled(60)
-- Check both a queued batch and a lift delivered before the next tick.
local function interrupt(name, change, restore)
    for _, lift in ipairs({ false, true }) do
        event("brightness", "tap", 10)
        frame()
        pending()
        local n, count = writes, #k.screen_refreshes
        change()
        if not lift then frame() end
        settled(60)
        eq(writes, n, name.." discarded the old position")
        check(#k.screen_refreshes > count, name.." settled the applied level")
        if restore then restore() end
        win:refresh()
        frame()
    end
end
local dialog = { modal = true, handleEvent = function() end, paintTo = function() end }
interrupt("dialog still open", function() UI:show(dialog) end, function() UI:close(dialog) end)
-- A plain notification stacks below this modal. Show a modal toast above it
-- to exercise both stock event propagation and the visible-window check.
local function notify()
    local toast = require("ui/widget/notification"):new{ text = "Notice", modal = true, timeout = 0.01 }
    UI:show(toast)
    UI:_repaint()
    eq(UI:getTopmostVisibleWidget(), toast)
end
local function visible(level, name)
    local r = win.tracks.brightness
    local number, bar
    for _, item in ipairs(r.row.items) do
        if item.widget then number = item.widget.text end
        if item.h == 21 and item.x == 0 then bar = item.w end
    end
    eq(r.value, level, name.." ruler")
    eq(number, level.."%", name.." percentage")
    eq(bar, level == 0 and r.w or math.floor(r.w*level/100+0.5), name.." bar")
end
-- A window appearing *after* the lift cannot cancel an accepted change.
-- Check what reaches the screen, including when a new layout moves the row.
local Geom = require("ui/geometry")
local function accepted(name, change, restore)
    event("brightness", "tap", 10)
    frame()
    event("brightness", "touch", 10)
    event("brightness", "pan", 55)
    frame()
    k.screen_refreshes = {}
    event("brightness", "pan_release", 65)
    change()
    frame()
    frame()
    eq(power:frontlightIntensity(), 65, name)
    visible(65, name)
    local r = win.tracks.brightness
    local x, y = win.dimen.x+r.x, win.dimen.y+r.top
    local sent = false
    for _, update in ipairs(k.screen_refreshes) do
        check(update.mode == "UI" or update.mode == "GL16" or update.mode == finalMode, name)
        local a, b, w, h = x, y, r.row.dimen.w, r.row.dimen.h
        if update.marker then a,b,w,h = k.screen.bb:getPhysicalRect(a,b,w,h) end
        if update.x <= a and update.y <= b and update.x+update.w >= a+w
                and update.y+update.h >= b+h then sent = true end
    end
    check(sent, name.." includes the accepted row")
    restore()
    frame()
    visible(65, name.." restored")
end
for _, cover in ipairs({ false, true }) do
    local d = cover and win.tracks.brightness.row.dimen:copy() or Geom:new{ x=5, y=5, w=40, h=40 }
    local overlay = { modal = true, handleEvent = function() end, paintTo = function(_, bb)
        bb:paintRect(d.x, d.y, d.w, d.h, BB.COLOR_BLACK)
    end }
    local function pixel() return k.screen.bb:getPixel(d.x+1, d.y+1):getColor8().a end
    accepted(cover and "over the row" or "beside the row",
        function() UI:show(overlay, "ui", d) end,
        function()
            eq(pixel(), 0, "the dialog stays on top")
            UI:close(overlay, "ui", d)
        end)
    if cover then check(pixel() > 0, "closing uncovers the repainted row") end
end
-- Hold a notice across the lift. The notice and the live sample each
-- have their own marker. The final request must wait for both.
event("brightness", "tap", 10)
frame()
event("brightness", "touch", 10)
event("brightness", "pan", 70)
frame()
local liveMarker = k.screen.marker
local area = win.tracks.brightness.row.dimen:copy()
local toast = { modal = true, toast = true, handleEvent = function() end,
    paintTo = function(_, bb) bb:paintRect(area.x, area.y, area.w, area.h, BB.COLOR_BLACK) end }
UI:show(toast, "ui", area)
frame()
k.screen:mech_refresh(false, 3, area.x, area.y, area.w, area.h, false)
local noticeMarker = k.screen.marker
check(not waits[noticeMarker])
event("brightness", "pan_release", 41)
frame()
check(waits[liveMarker] and waits[noticeMarker] and waits[k.screen.marker])
eq(k.screen.marker, noticeMarker+1)
eq(k.screen_refreshes[#k.screen_refreshes].mode, finalMode)
eq(k.screen.bb:getPixel(area.x+1, area.y+1):getColor8().a, 0)
UI:close(toast, "ui", area)
frame()
check(k.screen.bb:getPixel(area.x+1, area.y+1):getColor8().a > 0)
visible(41, "notice closed")
eq(power:frontlightIntensity(), 41)
-- A late second lift in the same frame supersedes the first. A
-- rejection still leaves one bounded retry and no stale light write.
reject = true
event("brightness", "tap", 20)
event("brightness", "tap", 45)
frame()
frame()
check(win.tracks.brightness.undrawn)
eq(#UI._task_queue, 0)
reject = false
event("brightness", "tap", 45)
frame()
visible(45, "retry an unchanged value")
check(not win.tracks.brightness.undrawn)
eq(k.screen_refreshes[#k.screen_refreshes].mode, finalMode)
local function resetScreen()
    k.screen:setRotationMode(0)
    k.settings.night_mode = false
    if k.screen.night_mode then k.screen:toggleNightMode() end
    win:refresh()
end
accepted("quarter turn", function() k.screen:setRotationMode(1) end, resetScreen)
accepted("half turn", function() k.screen:setRotationMode(2) end, resetScreen)
accepted("Night mode after lift", function() k.settings.night_mode = true end, resetScreen)
accepted("inversion after lift", function() k.screen:toggleNightMode() end, resetScreen)
accepted("already repainted after rotation", function()
    k.screen:setRotationMode(1)
    UI:setDirty(win, "ui", Geom:new{ x=5, y=5, w=40, h=40 })
end, resetScreen)
local function continued(name, change, dismiss)
    event("brightness", "tap", 10)
    frame()
    if dismiss then notify() end
    event("brightness", "touch", 45, nil, dismiss)
    if dismiss then eq(UI:getTopmostVisibleWidget(), win, name) end
    event("brightness", "pan", 70)
    frame()
    eq(power:frontlightIntensity(), 70, name)
    event("brightness", "pan", 60)
    frame()
    eq(power:frontlightIntensity(), 60, name)
    if change then change() end
    -- A repaint keeps the last sample and the captured ruler.
    UI:_repaint()
    eq(win.drag, "brightness", name)
    visible(70, name)
    event("brightness", "pan", 30)
    frame()
    eq(power:frontlightIntensity(), 30, name.." continued")
    local before = #k.screen_refreshes
    event("brightness", "pan_release", 45)
    frame()
    eq(power:frontlightIntensity(), 45, name.." lift")
    visible(45, name)
    check(#k.screen_refreshes == before+1 and k.screen_refreshes[#k.screen_refreshes].mode == finalMode,
        name.." one clear on lift")
    k.ui.advance(1)
    frame()
    eq(power:frontlightIntensity(), 45)
    eq(#UI._task_queue, 0)
end
continued("page turn", function() UI:setDirty("all", "partial") end)
continued("notice expired", function()
    notify()
    k.ui.advance(0.02)
    eq(UI:getTopmostVisibleWidget(), win)
end)
continued("notice closed on touch", nil, true)
continued("notice appeared", notify)
continued("dialog already closed", function() UI:show(dialog); UI:close(dialog) end)
continued("window underneath closed", function()
    local other = { handleEvent = function() end, paintTo = function() end }
    UI:show(other)
    eq(UI:getTopmostVisibleWidget(), win)
    UI:close(other)
end)
-- No paint between closing the dialog and applying the queued position.
pending()
UI:show(dialog)
UI:close(dialog)
frame()
eq(power:frontlightIntensity(), 20)
visible(70, "dialog closed before paint")
local updates = #k.screen_refreshes
event("brightness", "pan_release", 20)
frame()
eq(#k.screen_refreshes, updates+1)
eq(k.screen_refreshes[#k.screen_refreshes].mode, finalMode, "update the row on lift")
visible(20, "after lift")
interrupt("half turn", function() k.screen:setRotationMode(2) end,
    function() k.screen:setRotationMode(0) end)
interrupt("screen inversion", function() k.screen:toggleNightMode() end,
    function() k.screen:toggleNightMode() end)
interrupt("Night mode", function() k.settings.night_mode = true end,
    function() k.settings.night_mode = false end)
interrupt("second contact before dispatch", function() k.device.input.gesture_detector = { contact_count = 2 } end,
    function() k.device.input.gesture_detector = nil end)
for _, kind in ipairs({ "touch", "inward_pan", "outward_pan", "pinch", "spread", "rotate", "two_finger_pan" }) do
    interrupt(kind, function()
        event("brightness", kind, 40)
        event("brightness", "pan", 10)
    end)
end
pending()
event("warmth", "touch", 30)
event("warmth", "outward_pan", 90)
event("warmth", "spread", 100)
event("warmth", "pan_release", 100)
k.ui.advance(1)
eq(power:frontlightWarmth(), 51, "a second finger cannot pick up the other ruler")
eq(power:frontlightIntensity(), 60)
pending()
win:close()
local last, drawn = writes, paints
k.ui.advance(1)
eq(writes, last)
eq(paints, drawn)
eq(#UI._task_queue, 0)
-- Driver bounds in all four rotations, with and without the schedule.
local host = { autowarmth = { activate = 2, control_warmth = true, sched_warmth_index = 1,
    sched_times_s = { 3600 }, sched_warmths = { 35 } } }
for rotation = 0, 3 do
    k.screen:setRotationMode(rotation)
    for _, night in ipairs({ false, true }) do
        if night ~= (k.screen.night_mode == true) then k.screen:toggleNightMode() end
        k.settings.night_mode = night
        for _, scheduled in ipairs({ false, true }) do
            win = Light.open({ ui = scheduled and host or nil })
            frame()
            for _, key in ipairs({ "brightness", "warmth" }) do
                local r = win.tracks[key]
                local a = r.section
                local x,y,w,h = k.screen.bb:getPhysicalRect(win.dimen.x+a.x, win.dimen.y+a.y, a.w, a.h)
                eq(a.w, 1104)
                eq(win.dimen.x+a.x, rotation%2 == 0 and 80 or 288)
                eq(win.tracks.brightness.section.y+win.tracks.brightness.section.h+16,
                    win.tracks.warmth.section.y)
                k.screen_refreshes = {}
                event(key, "touch", 50)
                event(key, "pan", 30)
                frame()
                event(key, "pan_release", 80)
                frame()
                eq(#k.screen_refreshes, 2)
                for i, update in ipairs(k.screen_refreshes) do
                    eq(update.mode, i == 1 and "GL16" or finalMode)
                    eq(update.x, x)
                    eq(update.y, y)
                    eq(update.w, w)
                    eq(update.h, h)
                    check(waits[update.marker])
                end
                eq(r.field.get(), 80)
                eq(r.value, 80)
            end
            win:close()
            frame()
        end
    end
end
resetScreen()
local reader = { document = {}, registerModule = function(self, key, module) self[key] = module end }
win = Light.open({ ui = reader })
frame()
pending()
local id = k.screen.marker
reader.fern_light:handleEvent(require("ui/event"):new("CloseDocument"))
check(win.closed and not reader.fern_light.window)
check(waits[id])
frame()
eq(#UI._task_queue, 0)
eq(power:frontlightIntensity(), 60)
-- Stock queues the start of a fade on this model. A reversal in the
-- same batch must not let that start overwrite the new level later.
T.module("device/sysfs_light", {})
T.module("ffi/rtc", {})
k.device.frontlight_settings = { delay_ramp_start = true, ramp_off_delay = 0, ramp_delay = 0.025 }
power = require("device/kobo/powerd"):new{
    device = k.device, init = function() end, hw_intensity = 40, fl_warmth = 0,
    fl = { setBrightness = function() end },
}
power:UIManagerReady(UI)
win = Light.open()
frame()
event("brightness", "tap", 0)
event("brightness", "tap", 55)
k.ui.advance(1)
eq(power.hw_intensity, 55)
eq(power.fl_was_on, true)
eq(win.tracks.brightness.value, 55)
event("brightness", "tap", 0)
k.ui.advance(1)
eq(power.hw_intensity, 0)
eq(power.fl_intensity, 55)
power:toggleFrontlight()
power:updateResumeFrontlightState()
win:refresh()
UI:_repaint()
event("brightness", "touch", 55)
event("brightness", "pan_release", 0)
k.ui.advance(1)
eq(power.hw_intensity, 0)
eq(power.fl_was_on, false)
-- Reverse before stock would start fading, at its first step, during
-- it and after it would have finished. The actual lamp is off at once.
for _, delay in ipairs({ false, 0, 0.008, 0.030, 1 }) do
    frame()
    event("brightness", "tap", 80)
    eq(power:frontlightIntensity(), 80)
    event("brightness", "touch", 80)
    event("brightness", "pan", 0)
    if delay then
        k.ui.advance(delay)
        eq(power.hw_intensity, 0, "no intermediate brightness on the way to zero")
        eq(power:frontlightIntensity(), 0)
        eq(power.fl_intensity, 80)
        eq(power.fl_was_on, false)
    end
    event("brightness", "pan", 30)
    frame()
    eq(power.hw_intensity, 30, "a reversal takes effect immediately")
    event("brightness", "pan_release", 45)
    k.ui.advance(1)
    eq(power.hw_intensity, 45)
    eq(power.fl_intensity, 45)
    eq(power.fl_was_on, true)
    eq(win.tracks.brightness.value, 45)
end
event("brightness", "touch", 45)
event("brightness", "pan", 25)
event("brightness", "pan_release", 0)
eq(power.hw_intensity, 0)
eq(power.fl_intensity, 45)
eq(power.fl_was_on, false)
eq(win.tracks.brightness.value, 0)
eq(#UI._task_queue, 0, "no delayed fade after lift")
power:_suspendFrontlight()
power:_resumeFrontlight()
eq(power.hw_intensity, 0, "wake leaves zero off")
power:toggleFrontlight()
power:updateResumeFrontlightState()
k.ui.advance(0.008)
check(power.hw_intensity > 0 and power.hw_intensity < 45, "the external toggle still fades")
k.ui.advance(1)
eq(power.hw_intensity, 45)
frame()
win:activate("brightness-minus")
eq(power.hw_intensity, 0, "quick off")
eq(power.fl_intensity, 45)
eq(power.fl_was_on, false)
eq(#UI._task_queue, 0)
win:activate("brightness-plus")
eq(power.hw_intensity, 100)
eq(power.fl_was_on, true)
win:close()
T.finish()
