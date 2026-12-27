-- run-host:
-- covers: patches/KoboStatusPopups.lua patches/kobo-status-popups.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/FernLightWindow.lua patches/FernNumber.lua
-- tier: everyday
-- A tap on the Wi-Fi or Bluetooth icon in the status bar. With Wi-Fi off, the first tap turns it on, on Home and
-- in a book. Bluetooth: only on Home, after the reader turned it off. In every other state a tap opens the popup
-- and starts nothing, and so does the tap after a first one that didn't connect.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
T.use("widgets")
local OTHER = "other" -- an invented network
local windows, queued = 0, {}
k.ui.manager.show = function() windows = windows + 1 end
k.ui.manager.nextTick = function(_, task)
    T.check(#queued == 0, "one task waits at a time")
    queued[#queued + 1] = task
end
local function runTick() table.remove(queued, 1)() end

-- The popups, without their drawing. Bluetooth's keeps what its header says and its switch, from the status bar's own
-- state and actions (tests/phase9/j.lua and tests/panel/bluetooth-rename.lua have the drawn one).
local Popup = {}
Popup.__index = Popup
function Popup:new(options) return setmetatable(options, self) end
local Bluetooth = {}
function Bluetooth.new(options, radio)
    function options:refreshSoon()
        local state, request = radio.state(self.plugin, true), radio.request(self.plugin)
        self.detail = request and request.pending and "Turning on…" or nil
        self.switch = { text = state.powered and "On" or "Off",
            run = function() radio.power(self.plugin, state.powered, self) end }
    end
    options.visible = true
    options:refreshSoon()
    return setmetatable(options, Popup)
end
function Popup:bounds() return {} end
function Popup:action() end
function Popup:close() self.closed() end
function Popup:row() end

local network = T.module("ui/network/manager", { isWifiOn = function() return false end })
local home = { file_chooser = {} }
local book = { document = {} }
T.module("kobo_reader_chrome", { isHome = function(chooser) return chooser == home.file_chooser end })
local load = dofile
local startScan
function dofile(path)
    if path:match("/KoboPopup%.lua$") then return Popup end
    if path:match("/FernBluetoothPopup%.lua$") then return Bluetooth end
    if path:match("/btui%.lua$") then return {} end
    if path:match("/FernWifiScan%.lua$") then return function(...) return startScan(...) end end
    return load(path)
end
local bar = T.patch("kobo-status-popups")

-- ── Bluetooth ───────────────────────────────────────────────────────────
local manager = { auto = true, starts = 0, restores = 0 }
local plugin = { bt_manager = manager, action = 0 }
home.audiobook, book.audiobook = plugin, plugin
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
    T.check(active() and not self._readalong_power, "one power worker at a time, for a request still wanted")
    self.starts = self.starts + 1
    self._readalong_power = { active = active, done = done }
end
function manager:restoreSavedDevice(owner, ...)
    T.check(owner == plugin and not plugin.hold and self.auto and select("#", ...) == 0,
        "the saved headphones reconnect as on any automatic start")
    self.restores = self.restores + 1
end
local function finishPower(ok)
    local worker = assert(manager._readalong_power, "no power worker runs")
    manager._readalong_power = nil
    T.check(worker.active(), "the request is still wanted when the worker ends")
    manager.powered = ok
    worker.done(ok)
    T.check(not worker.active(), "and done after it")
end

local changes = 0
local function tapBluetooth(host) return bar.open("bluetooth", host or home, function() changes = changes + 1 end) end
local function opens(why, host)
    local shown, tasks, starts = windows, #queued, manager.starts
    local popup = tapBluetooth(host)
    T.check(popup and popup.kind == "bluetooth" and popup.context.ui == (host or home) and windows == shown + 1,
        why .. ": the Bluetooth popup opens")
    T.check(#queued == tasks and manager.starts == starts, why .. ": nothing starts")
    return popup
end
local function turnsOn(why)
    local shown, count = windows, changes
    T.check(#queued == 0 and not tapBluetooth(), why .. ": no popup")
    T.check(#queued == 1 and windows == shown, why .. ": Bluetooth is about to turn on")
    T.check(changes == count + 1 and bar.status(home).bluetooth == "routing", why .. ": and the icon says so")
end

opens("Bluetooth off, but not by the reader").closed()
plugin:holdReadAlongBluetooth(true, "disconnect")
opens("the reader only disconnected").closed()
plugin:holdReadAlongBluetooth(true, "off")
opens("in a book", book).closed()
opens("in the file browser outside Home", { file_chooser = {}, audiobook = plugin }).closed()
opens("without Audiobook Read-Along", { file_chooser = home.file_chooser }).closed()
local method = plugin.bluetoothTurnedOffByUser
plugin.bluetoothTurnedOffByUser = nil
opens("with a plugin that doesn't know who turned it off").closed()
plugin.bluetoothTurnedOffByUser = method
for _, state in ipairs({ "_bt_closed", "_bt_suspended", "_bt_restore_pending", "_bt_wake_request",
        "_wake_route", "_bt_scan", "_bt_pending_scan_power", "_bt_disconnect_attempt", "_bt_connect_attempt" }) do
    plugin[state] = {}
    opens("while the plugin is busy (" .. state .. ")").closed()
    plugin[state] = nil
end
for _, state in ipairs({ "_readalong_power", "_restore_request", "powered" }) do
    manager[state] = true
    opens("while the radio is busy or on (" .. state .. ")").closed()
    manager[state] = nil
end
manager.stack = "none"
opens("without a Bluetooth radio").closed()
manager.stack = nil

-- Turned on with one tap, and off again from the popup.
turnsOn("the reader's Off")
local popup = opens("a second tap, before the worker starts")
T.eq(popup.detail, "Turning on…", "the popup says what happens")
popup.switch.run()
popup.closed()
runTick()
popup = opens("a tap while powering on")
popup.switch.run()
T.check(#queued == 0 and manager.starts == 1, "its switch doesn't start a second worker")
finishPower(true)
T.check(not popup.detail and popup.switch.text == "On" and manager.restores == 1, "on, and the saved headphones are looked for")
popup.switch.run()
T.check(plugin:bluetoothTurnedOffByUser() and not manager.powered, "the switch turns it off as the reader's choice")
popup.closed()

-- A radio that doesn't turn on: the next tap explains, and only the switch tries again.
turnsOn("off again")
runTick()
local before = changes
finishPower(false)
T.eq(changes, before + 1, "the failure redraws the icon")
T.check(bar.status(home).bluetooth == "off" and plugin.hold == "off", "still the reader's Off")
opens("a failure, in a book", book).closed()
popup = opens("a failure, on Home")
T.check(popup.bt_error and not popup.detail, "the popup names the failure")
manager.auto = false
popup.switch.run()
T.check(not popup.bt_error and popup.detail, "its switch tries again")
runTick()
finishPower(true)
T.check(not plugin.hold and manager.restores == 1, "on, without looking for headphones when that is switched off")
popup.closed()
opens("Bluetooth on").closed()

-- A choice made while it turns on wins over the tap.
manager.auto = true
manager:powerOff()
plugin:holdReadAlongBluetooth(true, "off")
turnsOn("off once more")
plugin:holdReadAlongBluetooth(true, "disconnect")
runTick()
T.check(manager.starts == 2 + 1 and plugin.hold == "disconnect", "a newer choice before the worker starts cancels it")
plugin:holdReadAlongBluetooth(true, "off")
turnsOn("before sleep")
runTick()
local canceled = manager._readalong_power
plugin._bt_suspended, plugin.action = true, plugin.action + 1
T.check(not canceled.active(), "sleep cancels the running worker")
manager._readalong_power, plugin._bt_suspended = nil, nil
turnsOn("after sleep")
canceled.done(true)
T.check(plugin.hold == "off" and manager.restores == 1, "the canceled worker's late result changes nothing")
runTick()
finishPower(true)
opens("on after sleep").closed()
T.check(manager.starts == 5 and manager.restores == 2 and not plugin.hold, "and the second request completes")

-- Its window closes meanwhile. The plugin here is an older one, which can't lift the Off quietly: the request ends.
local function closesMeanwhile(why)
    manager:powerOff()
    plugin:holdReadAlongBluetooth(true, "off")
    turnsOn(why)
    runTick()
    plugin._bt_closed = true
    return manager._readalong_power, plugin.action
end
local power = closesMeanwhile("off, with an older plugin")
T.check(not power.active(), "an older plugin's request ends with its window")
manager._readalong_power, plugin._bt_closed = nil, nil
function plugin:liftBluetoothHold() self.hold = nil end
local _, action = closesMeanwhile("off, with this one")
finishPower(true)
T.check(not plugin.hold and plugin.action == action, "On goes on after its window and lifts the Off, which is no new change by hand")
plugin._bt_closed, plugin.liftBluetoothHold, manager.restores = nil, nil, 2

-- An open popup follows the radio of its own plugin.
manager.powered = false
popup = opens("off, not by the reader")
T.eq(popup.switch.text, "Off", "the switch is off")
manager.powered = true
popup:onFernBluetoothPowerChanged({})
T.eq(popup.switch.text, "Off", "another plugin's change is ignored")
popup:onFernBluetoothPowerChanged(plugin)
T.eq(popup.switch.text, "On", "its own is followed")
popup.switch.run()
T.check(not manager.powered and plugin:bluetoothTurnedOffByUser() and manager.restores == 2, "and turned off from there")
popup.closed()

-- ── Wi-Fi ───────────────────────────────────────────────────────────────
-- The scan is a stand-in that the test ends (finishWifi): tests/panel/wifi-popup.lua has the real one.
local scans, refreshes, faulty, picker = 0, 0, false, nil
local quiet = { generation = 0, start = true, enable_radio = true }
network.quietWifi, network.wpa_supplicant = quiet, {}
function quiet:cancel() self.generation, self.fern_scan = self.generation + 1, nil end
function quiet:radioFault() return faulty end
function network:isWifiOn() return self.powered end
function network:isConnected() return self.connected end
function network:getCurrentNetwork() return self.connected and {} end
function network:disableWifi(done, explicit)
    T.check(not explicit, "a tap never counts as the reader's Off")
    quiet:cancel()
    self.powered, self.connected, self.pending_connection = false, false, false
    if done then done() end
end
function startScan(choose, interactive, done, options)
    scans = scans + 1
    T.check(not choose and interactive, "it connects to a saved network first, and a list may follow")
    T.check(options.silent and not options.keep_choice, "nothing covers the page, and it is the reader's choice")
    T.check(options.current(), "it goes on while the Kobo is awake")
    k.device.screen_saver_mode = true
    T.check(not options.current(), "and shows nothing on the Sleep screen")
    k.device.screen_saver_mode = false
    quiet.fern_scan, network.pending_connection = done, true
end
T.module("ui/widget/networksetting", { new = function(_, list)
    picker = list
    list.popup, list.onCloseWidget = {}, function() end
    return list
end })
k.ui.manager.setDirty = function() end
k.ui.manager.forceRePaint = function() T.check(network.powered, "the list leaves the screen before the radio goes off") end
local function finishWifi(reason, result)
    local done = assert(quiet.fern_scan, "no Wi-Fi attempt runs")
    quiet.fern_scan = nil
    network.pending_connection = result ~= nil and result.list ~= nil
    network.powered = result ~= nil
    network.connected = reason == "complete" and result.joined ~= nil
    done(reason, result)
end
local function tapWifi(host) return bar.open("wifi", host or home, function() refreshes = refreshes + 1 end) end
local function opensWifi(why, host)
    local shown, count = windows, scans
    local card = tapWifi(host)
    T.check(card and card.kind == "wifi" and card.context.ui == (host or home) and windows == shown + 1,
        why .. ": the Wi-Fi popup opens")
    T.eq(scans, count, why .. ": nothing starts")
    if card then card.closed() end
end
local function connects(why, host)
    local shown, count, drawn = windows, scans, refreshes
    T.check(not tapWifi(host) and windows == shown, why .. ": no popup")
    T.eq(scans, count + 1, why .. ": Wi-Fi turns on")
    T.eq(refreshes, drawn + 1, why .. ": the icon is redrawn at once")
end
local function off() network:disableWifi() end

for where, host in pairs({ ["on Home"] = home, ["in a book"] = book, ["in the file browser outside Home"] = { file_chooser = {} } }) do
    connects(where, host)
    opensWifi("the second tap, " .. where, host)
    before = refreshes
    finishWifi("complete", { joined = "home" })
    T.eq(refreshes, before + 1, where .. ": the icon follows the connection")
    opensWifi("connected, " .. where, host)
    network.connected = false
    opensWifi("on but not connected, " .. where, host)
    off()
end

connects("before a failure")
local shown = windows
before = refreshes
finishWifi("failed")
T.check(windows == shown + 1 and refreshes == before + 1, "a failure is told, and the icon follows")
opensWifi("the tap after a failure")
connects("the tap after that popup")
finishWifi("failed")
off() -- as sleep does
connects("a failure before a sleep is forgotten")

-- No saved network nearby: the list. Closed without a choice, Wi-Fi goes off again.
shown = windows
finishWifi("complete", { list = { { ssid = OTHER } } })
T.check(picker and windows == shown + 1, "the network list opens")
picker:onCloseWidget()
runTick()
T.check(not network.powered, "closed without a choice, Wi-Fi is off again")
opensWifi("the tap after a closed list")
connects("and the one after that")
finishWifi("complete", { list = { { ssid = OTHER } } })
network.pending_connectivity_check = true
picker:onCloseWidget()
runTick()
T.check(network.powered, "closed by a choice, Wi-Fi stays on")
network.pending_connectivity_check = false
off()
connects("before the popup opens")
local card = tapWifi()
finishWifi("complete", { list = { { ssid = OTHER } } })
T.check(card.context.ui == home and picker, "the list also comes while the popup is open")
off()

network.pending_connection = true
opensWifi("while something else connects")
network.pending_connection = false
quiet.cleanup = {}
opensWifi("while the last attempt is cleaned up")
quiet.cleanup = nil
faulty = true
opensWifi("a radio that needs a restart")
faulty = false
connects("a radio that works again")
finishWifi("cancelled")
connects("after a cancel")
off()
network.quietWifi = nil
opensWifi("without Fern's quiet connection, stock's way stays")
dofile = load
T.finish()
