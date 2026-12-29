-- run-host:
-- covers: patches/koreader-v2026.07.1-radio-recovery.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- limit: 90
-- A password dialog can outlive Home and precede the reader.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local generic, kobo = "frontend/device/generic/device.lua", "frontend/device/kobo/device.lua"
local root = T.use("build")("koreader", {generic, kobo})
local function source(path)
    local f = assert(io.open(path))
    local s = f:read("*a")
    f:close()
    return s
end
local function noop() end
local function no() return false end
local function yes() return true end
for _, app in ipairs({"password", "Home", "reader"}) do
    T.koreader()
    local d = {model="Kobo_monza", hasWifiToggle=yes, needsScreenRefreshAfterResume=no,
        disableKeyRepeat=noop, restoreKeyRepeat=noop, resume=noop, input={}}
    local ui = {event_handlers={}, unschedule=noop, flushSettings=noop, forceRePaint=noop}
    local inhibited, sleeps, wakes = false, 0, 0
    function d:rescheduleSuspend() end
    function d.input:inhibitInput(value) inhibited=value end
    d.powerd = {beforeSuspend=function() d:_beforeSuspend() end, afterResume=function() d:_afterResume() end}
    local listener = T.module("ui/network/networklistener", {
        onSuspend=function() sleeps=sleeps+1 end, onResume=function() wakes=wakes+1 end})
    T.module("ui/network/manager", {isWifiOn=no,quietWifi={}})
    local screen = T.module("ui/screensaver", {ui=app ~= "password" and {} or nil,setup=noop,
        show=function(self) if self.ui then d.screen_saver_mode=true end end,
        close=function() d.screen_saver_mode=false end})
    function ui:broadcastEvent(event)
        if screen.ui then listener[event.handler]() end
    end
    local g, k = source(root.."/"..generic), source(root.."/"..kobo)
    local code = "local Device,Kobo,UIManager,Event,logger=...\n"
        .. assert(g:match("function Device:onPowerEvent.-\nend\n"))
        .. assert(g:match("function Device:_beforeSuspend.-\nend\n"))
        .. assert(g:match("function Device:_afterResume.-\nend\n"))
        .. assert(k:match("function Kobo:setEventHandlers.-\n    end\n    UIManager.event_handlers.Light")):gsub("    UIManager.event_handlers.Light$", "end")
    assert(loadstring(code))(d,d,ui,require("ui/event"),require("logger"))
    d:setEventHandlers(ui)
    local press = ui.event_handlers.PowerRelease
    press()
    T.check(inhibited and d.screen_saver_mode and sleeps==1,app.." enters sleep once")
    d.is_cover_closed=true
    press()
    T.check(inhibited and wakes==0 and sleeps==1,app.." stays asleep with the cover closed")
    local order={}
    if app == "password" then
        d.fern_dialog_bluetooth = true
        T.module("ffi/util",{writeToSysfs=function(value)
            order[#order+1] = value
            return false
        end})
        function listener:onResume() wakes=wakes+1; order[#order+1]="Wi-Fi" end
    end
    d.is_cover_closed=false
    press()
    if app == "password" then
        T.eq(table.concat(order,","),"1,Wi-Fi","Bluetooth still starts first")
        T.check(d.fern_dialog_bluetooth,"the next window must restore a missing adapter")
    end
    T.check(not inhibited and not d.screen_saver_mode and wakes==1 and sleeps==1,app.." restores input and radios once")
    if app == "password" then
        press()
        press() -- Open again before the delayed kernel sleep can turn Bluetooth off.
        T.eq(table.concat(order,","),"1,Wi-Fi,Wi-Fi","no second Bluetooth write without another shutdown")
        T.check(d.fern_dialog_bluetooth,"the next window still checks adapter readiness")
    end
end
T.finish()
