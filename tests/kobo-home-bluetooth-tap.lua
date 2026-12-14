-- run-host: {patches}
-- Exercise the status bar adapter, the Bluetooth popup and its power switch.
local patches = assert(arg[1])
local manager = { auto = true, starts = 0, restores = 0 }
local plugin = { bt_manager = manager, action = 0 }
local home = { file_chooser = {}, audiobook = plugin }
local book = { document = {}, audiobook = plugin }
function plugin:bluetoothTurnedOffByUser() return self.hold == "off" end
function plugin:currentReadAlongBluetoothAction() return self.action end
function plugin:allowReadAlongBluetooth() return not self.hold end
function plugin:holdReadAlongBluetooth(hold, origin)
    self.hold = hold and (origin or "off")
    self.action = self.action + 1
end
function plugin:getSetting() end
function manager:getStackType() return self.stack or "bluez" end
function manager:isPowered() return self.powered end
function manager:clearAudioDeviceCache() end
function manager:listAudioDevices() return {} end
function manager:supportsAutoReadAlongBluetooth() return true end
function manager:autoReadAlongBluetoothEnabled() return self.auto end
function manager:powerOff() self.powered = false; return true end
function manager:powerOnReadAlong(active, done)
    assert(active() and not self._readalong_power)
    self.starts = self.starts + 1
    self._readalong_power = { active = active, done = done }
end
function manager:restoreSavedDevice(owner, ...)
    -- Only the normal automatic reconnect checks whether AirPods are busy.
    assert(owner == plugin and not plugin.hold and self.auto and select("#", ...) == 0)
    self.restores = self.restores + 1
end
local function finish(ok)
    local worker = assert(manager._readalong_power)
    manager._readalong_power = nil
    assert(worker.active())
    manager.powered = ok
    worker.done(ok)
    assert(not worker.active())
end

local tick, shown, changes = nil, 0, 0
local ui = {}
function ui:nextTick(fn) assert(not tick); tick = fn end
function ui:show(popup) assert(popup.kind == "bluetooth"); shown = shown + 1 end
function ui:scheduleIn() end
function ui:unschedule() end
local function runTick()
    local fn = assert(tick)
    tick = nil
    fn()
end
package.loaded.kobo_reader_chrome = { isHome = function(chooser) return chooser == home.file_chooser end }
package.loaded["ui/network/manager"] = { isWifiOn = function() return false end }
package.loaded["ui/uimanager"] = ui
package.loaded["ui/event"], package.loaded["ui/widget/infomessage"] = {}, {}
package.loaded.device, package.loaded.util, package.loaded["ffi/util"] = {}, {}, {}
package.loaded.gettext = function(text) return text end
local Popup = {}
function Popup:new(options)
    setmetatable(options, { __index = self })
    options.visible = true
    options:refreshSoon()
    return options
end
function Popup:bounds() return {} end
function Popup:action() end
function Popup:row(label, detail, buttons)
    if label == "Bluetooth" then self.detail, self.switch = detail, buttons[1] end
end
function Popup:refreshSoon() self:before_rebuild(); self:build() end
local load = dofile
function dofile(path)
    if path:match("/KoboPopup%.lua$") then return Popup end
    if path:match("/btui%.lua$") then return {} end
    return load(path)
end
local adapter = dofile(patches .. "/kobo-status-popups.lua")
local function tap(host)
    return adapter.open("bluetooth", host or home, function() changes = changes + 1 end)
end
local function popup(host)
    local before, queued, starts = shown, tick, manager.starts
    local card = assert(tap(host))
    assert(card.context.ui == (host or home) and shown == before + 1)
    assert(tick == queued and manager.starts == starts)
    return card
end
local function start()
    local before, count = shown, changes
    assert(not tick and not tap() and tick and shown == before)
    assert(changes == count + 1 and adapter.status(home).bluetooth == "routing")
end

popup().closed() -- Off without an explicit choice
plugin:holdReadAlongBluetooth(true, "disconnect")
popup().closed()
plugin:holdReadAlongBluetooth(true, "off")
popup(book).closed()
popup({ file_chooser = {}, audiobook = plugin }).closed()
popup({ file_chooser = home.file_chooser }).closed()
local method = plugin.bluetoothTurnedOffByUser
plugin.bluetoothTurnedOffByUser = nil
popup().closed()
plugin.bluetoothTurnedOffByUser = method
for _, key in ipairs({ "_bt_closed", "_bt_suspended", "_bt_restore_pending", "_bt_wake_request",
        "_wake_route", "_bt_scan", "_bt_pending_scan_power", "_bt_disconnect_attempt", "_bt_connect_attempt" }) do
    plugin[key] = {}
    popup().closed()
    plugin[key] = nil
end
for _, key in ipairs({ "_readalong_power", "_restore_request", "powered" }) do
    manager[key] = true
    popup().closed()
    manager[key] = nil
end
manager.stack = "none"
popup().closed()
manager.stack = nil

start()
local card = popup() -- before the worker starts
assert(card.detail == "Turning on…")
card.switch.run()
card.closed()
runTick()
card = popup() -- while powering
card.switch.run()
assert(not tick and manager.starts == 1)
finish(true)
assert(not card.detail and card.switch.text == "On" and manager.restores == 1)
card.switch.run()
assert(plugin:bluetoothTurnedOffByUser() and not manager.powered)
card.closed()

start()
runTick()
local before = changes
finish(false)
assert(changes == before + 1 and adapter.status(home).bluetooth == "off" and plugin.hold == "off")
popup(book).closed()
card = popup() -- failure opens the popup on the next Home tap without retrying
assert(card.bt_error and not card.detail)
manager.auto = false
card.switch.run()
assert(not card.bt_error and card.detail)
runTick()
finish(true)
assert(not plugin.hold and manager.restores == 1)
card.closed()
popup().closed()

manager.auto = true
manager:powerOff()
plugin:holdReadAlongBluetooth(true, "off")
start()
plugin:holdReadAlongBluetooth(true, "disconnect")
runTick()
assert(manager.starts == 3 and plugin.hold == "disconnect")
plugin:holdReadAlongBluetooth(true, "off")
start()
runTick()
local canceled = manager._readalong_power
plugin._bt_suspended, plugin.action = true, plugin.action + 1
assert(not canceled.active())
manager._readalong_power, plugin._bt_suspended = nil, nil
start() -- the worker drops canceled callbacks
canceled.done(true)
assert(plugin.hold == "off" and manager.restores == 1)
runTick()
finish(true)
popup().closed()
assert(manager.starts == 5 and manager.restores == 2 and not plugin.hold)
manager.powered = false
card = popup()
assert(card.switch.text == "Off")
manager.powered = true
card:onFernBluetoothPowerChanged({})
assert(card.switch.text == "Off")
card:onFernBluetoothPowerChanged(plugin)
assert(card.switch.text == "On")
card.switch.run()
assert(not manager.powered and plugin:bluetoothTurnedOffByUser() and manager.restores == 2)
card.closed()
dofile = load
print("OK Home Bluetooth taps")
