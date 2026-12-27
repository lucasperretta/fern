-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/FernBatteryWindow.lua patches/2-fern-system-notices.lua patches/kobo-status-bar.lua
-- covers: patches/FernWindow.lua patches/1-fern-brand-text.lua
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local check, eq, ui = T.check, T.eq, k.ui.manager
local widgets = T.use("widgets")
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local W = T.patch("FernWindow")
local B = T.patch("FernBatteryWindow")
local time = require("ui/time")
local function usage(hours, percent) return {time = time.s(hours*3600), percentage = percent} end
local level, status, reads, resets = 82, "Discharging", 0, 0
local power = k.device.powerd
power.batt_capacity_file, power.is_charging_file = "level", "status"
function power:unchecked_read_int_file(file) eq(file, "level"); reads = reads+1; return level end
function power:read_str_file(file) eq(file, "status"); return status end
local data = {awake = usage(4,16), sleeping = usage(8.5,2), charging = usage(1.25,62), was_charging = false}
function data:resetAll()
    resets = resets+1
    self.awake, self.sleeping, self.charging = usage(0,0), usage(0,0), usage(0,0)
end
local function sample()
    data.awake_state = {percentage = level, timestamp = k.now()}
    data.charging_state = data.awake_state
    return B.snapshot(power, data)
end
eq(sample().answer, "2 d 9 h")
level = 0
eq(sample().answer, "0%")
level = nil
eq(sample().answer, "?")
level = 82
status = "Not charging"
eq(sample().state, "On the cable · Not charging")
status, data.was_charging = "Charging", true
sample()
k.clock=k.clock+time.s(4500)
data.charging_state.percentage=20
data.charging=usage(0,0)
eq(B.snapshot(power,data).answer, "22 min")
data.charging=usage(1.25,62)
level = 0
eq(sample().answer, "0%", "no estimate from a stale charge at zero")
eq(sample().state, "Charging")
level = 100
status = "Not charging"
eq(sample().state, "Charged · On the cable")
level, status = 100, "Full"
eq(sample().state, "Charged · On the cable")
level, status = 82, "Discharging"
eq(sample().answer, "82%", "plug transition")
data.was_charging = false
sample()
data.awake_state.timestamp = k.now()+1
eq(B.snapshot(power, data).answer, "82%", "future sample")
level=99
eq(sample().answer,"99%","usage from an older cycle")
level=82
sample()
data.awake_state.percentage = 75
eq(B.snapshot(power,data).answer,"82%","counter went backward")
status="Unknown"
eq(sample().state,"Charging state unavailable")
status="Discharging"
data.awake, data.sleeping = usage(1,0), usage(0,0)
eq(sample().answer, "82%", "zero rate")
data.awake = usage(1,1)
eq(sample().answer, "82%", "little history")
data.awake = usage(0,0)
eq(sample().answer, "82%", "empty")
local host = {batterystat = {stat = function() return data end}}
local function top() return ui._window_stack[#ui._window_stack].widget end
local popup = B.open({},power)
check(not popup:control("stats"))
popup:onBack()
popup = B.open(host,power)
local before = reads
popup:refresh()
popup:activate("stats",true)
eq(reads, before, "painting and holding do not poll")
popup:activate("stats")
local stats = top()
eq(stats.dimen.w,1120)
k.screen:setRotationMode(k.screen.DEVICE_ROTATED_CLOCKWISE)
stats:onSetDimensions()
eq(stats.dimen.w,1589,"landscape statistics span 528 of 420 units")
k.screen:setRotationMode(k.screen.DEVICE_ROTATED_UPRIGHT)
stats:onSetDimensions()
eq(stats.dimen.w,1120)
stats:activate("clear")
local ask = top()
ask:onBack()
ask:activate("primary")
eq(resets,0)
stats:activate("clear")
sample()
top():activate("primary")
eq(resets,0,"stale confirmation")
stats:activate("clear")
top():activate("primary")
eq(resets,1)
check(not stats:control("clear"))
stats:onBack()
top():onPageForward()

-- A live provider on both status bars. The older indicator tests use a
-- provider without these files, so still exercise the native fallback.
local bar = T.use("status-bar")
for _, book in ipairs{false,true} do
    local strip = bar.open(book)
    bar.window.batterystat = host.batterystat
    bar.frame(strip):free()
    local r = strip.slots[2].region
    bar.settle()
    check(bar.gesture(strip,"tap",r.x+20,40))
    eq(#bar.events,0)
    eq(top().spec.title,"Battery")
    local win = top()
    status = "Not charging"
    win:onCharging()
    k.ui.tick()
    local found
    for _, item in ipairs(win.items) do
        if item.widget and item.widget.text == "On the cable · Not charging" then found=true end
    end
    check(found)
    status = "Discharging"
    win:onNotCharging()
    k.ui.tick()
    win:onNext()
    eq(win.focus,"close")
    win:onActivate()
    check(not B.update)
    local sign = package.loaded.kobo_status_sign
    sign.show{kind="sync-failed",detail="Server did not answer."}
    strip.slots[9].action()
    eq(top().spec.title,"Storyteller")
    eq(top().spec.icon,"book-action-warning")
    eq(top().spec.body,"Server did not answer.")
    top():onBack()
end
bar.hide()
local function noop() end
local called, flush, exit = 0,0,nil
local function action() called=called+1 end
k.device.hasBattery = function() return true end
k.device.canToggleMassStorage = function() return true end
local messages={}
T.module("ui/widget/notification",{getPastMessages=function() return messages end})
widgets.plain("ui/widget/confirmbox","ui/widget/infomessage","ui/widget/textviewer")
T.module("apps/reader/modules/readerdevicestatus", {startBatteryChecker=noop})
local plugins = T.use("stock-plugin")
host.batterystat.ui = host
data.showStatistics = function() error("native fallback") end
T.patch("2-fern-system-notices")
host.batterystat.name = "batterystat"
host.batterystat.new = function(self) return self end
plugins.new(host.batterystat, host)
data:showStatistics()
check(top():control("back"))
top():onBack()
local usb = require("ui/elements/mass_storage")
local sign = package.loaded.kobo_status_sign
local reachable = false
sign.canShow = function() return reachable end
function ui:flushSettings() flush=flush+1 end
function ui:broadcastEvent(event) eq(event.handler,"onClose") end
function ui:quit(code) exit=code end
usb:start()
local stale=top()
eq(stale.spec.title,"Share storage via USB?")
usb:dismiss()
stale:activate("primary")
eq(exit,nil)
reachable = true
usb:start()
sign.persistent.on_tap()
top():onBack()
check(not usb.usbms_widget and sign.persistent)
sign.persistent.on_tap()
top():activate("primary")
eq(flush,1)
eq(exit,86)
local Confirm, Info = require("ui/widget/confirmbox"), require("ui/widget/infomessage")
local function checkQuestion(text,button,title,cancel)
    local o = {text=text,ok_text=button,cancel_text=cancel,ok_callback=action,dismissable=false}
    local q=Confirm:new(o)
    ui:show(q)
    eq(q.spec.title,title)
    local count=called
    if title:match("^High ") then
        q:onGesture{ges="tap",pos={x=0,y=0}}
        q:onPageBack()
        q:onPageForward()
        q:onBack()
        check(not q.closed and not q:control("close"),"an alarm requires an answer")
        q:activate("cancel",true)
        check(not q.closed,"a hold never answers an alarm")
        q:onNext()
        q:onActivate()
        check(q.closed,"explicit secondary answer works")
    else
        if title=="Cannot open last file" then
            eq(q.spec.icon,"book-action-warning")
            eq(q.spec.actions[1].label,"Close")
            eq(q.spec.actions[2].label,"Retry")
        elseif title=="Fern was updated" then
            eq(q.spec.actions[1].label,"Ignore")
            eq(q.spec.actions[2].label,"Exit")
        end
        q:onPageBack()
    end
    q:activate("primary")
    eq(called,count)
    q=Confirm:new(o)
    ui:show(q)
    q:activate("primary")
    eq(called,count+1)
end
checkQuestion("Are you sure you want to power off the device?","Power off","Power off the Kobo?")
checkQuestion("Are you sure you want to reboot the device?","Reboot","Reboot the Kobo?")
checkQuestion("High battery level: 96 %\n\nDismiss battery level alert?","Dismiss","High battery level: 96 %")
checkQuestion("High memory usage: 212 MB\n\nRestart KOReader?","Restart","High memory usage: 212 MB")
checkQuestion("KOReader's startup script has been updated. You'll need to completely exit KOReader to finalize the update.",
    "Quit","Fern was updated","Ignore")
checkQuestion("Cannot open last file.\nThis could be because it was deleted or because external storage is still being mounted.\nDo you want to retry?",
    nil,"Cannot open last file")
eq(Info:new{text="Error applying patch:\n/patches/2-example.lua"}.spec.title,"A customization did not load")
eq(Info:new{text="Error applying patch:\n/patches/2-example.lua"}.spec.icon,"book-action-warning")
eq(Info:new{text="High memory usage!\n\nKOReader is restarting…"}.spec.body,"Fern is restarting…")
eq(Info:new{text="Battery 5 %."}.spec.title,"Battery 5 %")
local custom={text="Another power action",ok_text="Reboot",ok_callback=action}
eq(Confirm:new(custom),custom)
local Viewer=require("ui/widget/textviewer")
local function past()
    return Viewer:new{title="Past notifications",justified=false,
        text=#messages==0 and "No notifications available." or table.concat(messages,"\n")}
end
eq(past().spec.title,"No notifications available")
messages={"15:34:02: Page pinned","07:15:09: New note"}
bar.clock=nil
k.settings.twelve_hour_clock=true
local log = past()
eq(log.spec.title,"Past notifications")
local clock
for _, item in ipairs(log.items) do
    if item.widget and item.widget.text and item.widget.text:find("3:34 PM",1,true) then clock=true end
end
check(clock)
k.settings.twelve_hour_clock=false
messages={"15:34:02: "..("Long notification text. "):rep(120)}
local long=past()
check(long:control("next"))
check(long.spec.body:find("15:34",1,true))
long:free()
local brand = T.patch("1-fern-brand-text")
messages={"15:34:02: KOReader is restarting…"}
local branded = past()
local changed
for _,item in ipairs(branded.items) do
    if item.widget and item.widget.text == "Fern is restarting…" then changed = true end
end
check(changed, "history applies the app name to the original message")
branded:free()
checkQuestion(brand.text("High memory usage: 212 MB\n\nRestart KOReader?"),"Restart","High memory usage: 212 MB")
checkQuestion(brand.text("High memory usage: 212 MB\n\nExit KOReader?"),"Exit","High memory usage: 212 MB")
-- Exercise the actual plugin's menu closure, live interval, and reset.
local Settings=require("luasettings")
local open=Settings.open
function Settings:open() return self:wrap({}) end
T.module("dispatcher", {registerAction=noop})
T.module("ui/widget/keyvaluepage", {new=function() error("old statistics page") end})
local hardwareReads=0
function power:getCapacityHW() hardwareReads=hardwareReads+1; return level end
function power:isCharging() return status ~= "Discharging" end
local native=plugins.load("batterystat")
Settings.open=open
host.menu={registerToMainMenu=noop}
host.batterystat=plugins.new(native, host)
local menu={}
host.batterystat:addToMainMenu(menu)
local state=host.batterystat:stat()
local anchor=state.awake_state
k.clock=k.clock+time.s(3600)
level=78
local measured=B.snapshot(power,state)
eq(measured.answer,"19 h 30 min")
eq(state.awake.time,0)
eq(state.awake_state,anchor)
menu.battery_statistics.callback()
stats=top()
check(stats:control("clear"))
stats:activate("clear")
top():onBack()
eq(state.awake_state,anchor)
stats:activate("clear")
top():activate("primary")
check(state.awake_state~=anchor)
eq(state.awake_state.percentage,78)
check(not stats:control("clear"))
stats:close()
-- The native plug flag also means idle and full. Its absolute deltas
-- cannot distinguish gains from losses.
local function hours(n) k.clock=k.clock+time.s(n*3600) end
local function contains(win, text)
    for _,item in ipairs(win.items) do
        if item.widget and item.widget.text==text then return true end
    end
    return false
end
level,status=84,"Not charging"
state:onCharging()
hours(1)
level=80
local wasRead=hardwareReads
state:onSuspend()
eq(hardwareReads,wasRead+3,"only the three native charging samples")
state:onResume()
status="Charging"
local fall=B.snapshot(power,state)
eq(fall.answer,"80%","no estimate from a four-point loss")
check(not fall.charge,"a drop is never a charge")
state:resetAll()
hours(1)
level=90
state:onSuspend()
status="Not charging"
hours(10)
state:onResume()
local idle=B.snapshot(power,state)
eq(idle.charge.seconds,3600,"ten idle hours excluded")
eq(idle.charge.used,10)
status="Charging"
local charging=B.snapshot(power,state)
eq(charging.answer,"90%","a restart in an observed idle interval must wait for clean data")
hours(10)
check(not B.snapshot(power,state).charge,"idle gains stay hidden after a restart")
level=92
eq(B.snapshot(power,state).answer,"92%","a rise after idle has no reliable start time")
state:onSuspend()
state:onResume()
eq(state.charging.percentage,12,"stock still records its own absolute changes")
eq(state.charging.time,time.s(21*3600),"display filtering leaves native times alone")
state:onNotCharging()
status="Discharging"
hours(1)
level=86
local openStats=B.open(host,power,true)
state:onSuspend()
hours(2)
local startReads=reads
openStats:onResume()
state:onResume()
k.ui.tick()
eq(reads,startReads+1,"wake uses a single snapshot")
check(contains(openStats,"2 h") and contains(openStats,"3 h"),"shows the sleep interval counted after wake")
status="Charging"
openStats:onCharging()
state:onCharging()
k.ui.tick()
check(not openStats:control("clear"),"new cycle replaces old totals after native accounting")
hours(0.125)
level=88
B.update()
check(contains(openStats,"+2% · 8 min"))
hours(0.125)
state:onSuspend()
state:onResume()
B.update()
check(contains(openStats,"+2% · 15 min"),"same level and state, updated history")
openStats:onResume()
openStats:close()
local atClose=reads
k.ui.tick()
eq(reads,atClose,"dismissed window cancels the pending refresh")
-- No popup or extra reading between these native samples. A per-hour
-- minimum applies to the latest gain even after a good first hour.
local function levelOnly(why)
    local before, hw=reads,hardwareReads
    local view=B.snapshot(power,state)
    eq(view.answer,level.."%",why)
    eq(view.state,"Charging",why)
    check(not view.use and not view.charge and not view.note,why.." (summary and table)")
    eq(reads,before+1,"one snapshot")
    eq(hardwareReads,hw,"no extra hardware sample")
end
level,status=72,"Charging"
state:resetAll()
hours(1)
level=82
state:onSuspend()
status="Not charging"
hours(10)
status,level="Charging",84
hours(1/60)
levelOnly("ten idle hours and a late rise, before accumulation")
state:onResume()
levelOnly("ten idle hours and a late rise, after accumulation")
eq(state.charging.time,time.s(11*3600+60))
eq(state.charging.percentage,12)

level=84
state:resetAll()
hours(1)
level,status=80,"Not charging"
hours(10)
level,status=86,"Charging"
levelOnly("a fall and recovery net only two points in 11 hours")
state:onSuspend()
state:onResume()
levelOnly("the slow recovery is still hidden after sleep")

-- A persisted absolute four-point delta could have been a rapid loss.
-- Even its rate is no proof of a rise.
state:resetAll()
state.charging.percentage,state.charging.time=4,time.s(600)
levelOnly("old unsigned total")
status="Discharging"
function Settings:open() return self:wrap({charging=usage(1/6,4)}) end
local restored=plugins.load("batterystat")
Settings.open=open
plugins.new(restored, host)
local saved=restored:stat()
check(not B.snapshot(power,saved).charge,"no bogus Last charge on battery")
eq(saved.charging.percentage,4)
eq(saved.charging.time,time.s(600))
status,level="Charging",50
state:resetAll()
hours(1)
level=75
local normal=B.snapshot(power,state)
eq(normal.answer,"1 h","25 points an hour")
eq(normal.use,"During this charge: +25% · 1 h")
state:onSuspend()
state:onResume()
eq(B.snapshot(power,state).answer,"1 h","native samples retain a proven rise")
hours(0.8)
level=95
state:onSuspend()
state:onResume()
hours(1)
level=99
levelOnly("last four points in an hour after fast charging")
state:onSuspend()
state:onResume()
levelOnly("slow final interval remains hidden after accumulation")
eq(state.charging.percentage,49,"slow gain kept by native accounting")
eq(state.charging.time,time.s(2.8*3600))
level=50
state:resetAll()
hours(0.5)
level=54
eq(B.snapshot(power,state).answer,"5 h 45 min","exactly eight points per hour")
k.clock=k.clock+time.s(1)
levelOnly("slower than eight before rounding")

-- Repeated sleep and wake samples cannot renew the last real gain.
level=72
state:resetAll()
hours(1)
level=97
for i=1,6 do
    state:onSuspend()
    k.clock=k.clock+time.s(20)
    state:onResume()
    if i==1 then eq(B.snapshot(power,state).answer,"7 min","20 seconds since the last gain") end
end
levelOnly("six unchanged 20-second intervals")

-- A failed native capacity read can look like zero.
level=0
state:resetAll()
k.clock=k.clock+time.s(60)
level=82
levelOnly("impossible rise from zero in one minute")
state:onSuspend()
state:onResume()
levelOnly("impossible rise after accumulation")
T.finish()
