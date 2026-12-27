-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua patches/*.lua
-- tier: everyday
-- A Bluetooth nickname that exists only in Fern, kept in Fern's settings by address: Rename… in the status bar's
-- popup, its dialog (Save, Enter, Reset, Cancel, an empty name), and the nickname everywhere a device is named, in
-- the popup and in Audiobook Read-Along's own messages. Forget keeps it, and nothing of it ever reaches the
-- Bluetooth stack. On the way: pairing, scanning and disconnecting go on when the popup is closed and reopened.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ color = false })
local widgets, UI, store, noop = T.use("widgets"), k.ui.manager, k.settings, function() end
local fork = T.plugin()
package.loaded.logger.warn = noop -- pairings that are refused on purpose
local function nicknames() return store.bluetooth_nicknames end
local flushes = 0
function G_reader_settings:flush() flushes = flushes + 1 end

-- Shell commands are recorded and not run, and every file loaded by path is.
local commands, paths = {}, {}
local execute, popen, load = os.execute, io.popen, dofile
function os.execute(cmd) commands[#commands + 1] = tostring(cmd); return 0 end
function io.popen(cmd)
    commands[#commands + 1] = tostring(cmd)
    return { read = function() return "" end, lines = function() return noop end, close = noop }
end
function dofile(path) paths[#paths + 1] = path; return load(path) end

T.module("ui/network/manager", { isWifiOn = function() return false end })
T.module("audiobook_gettext", require("gettext"))
widgets.plain("ui/widget/infomessage", "ui/widget/buttondialog") -- the plugin's messages, told by their text
-- A text field that holds its text; `typed` is what the test types.
local Geom = require("ui/geometry")
local KEYBOARD = Geom:new{ x = 0, y = 1680 - 500, w = 1264, h = 500 }
local Field = T.module("ui/widget/inputtext", widgets.class{ input_field = true })
function Field:getSize() return Geom:new{ w = self.width, h = self.height } end
function Field:getText() return self.typed or self.text end
function Field.getKeyboardDimen() return KEYBOARD end
function Field:isKeyboardVisible() return self.keyboard end
function Field:onShowKeyboard() self.keyboard = true end
function Field:onCloseKeyboard() self.keyboard = false end
Field.paintTo, Field.free = noop, noop

local Popups = T.patch("KoboStatusPopups")
local BtUI = dofile(fork .. "/btui.lua")
check(BtUI.names and BtUI.names.display, "the plugin shares its names helper with the popup")
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
T.patch("FernBluetoothPopup")
-- Everything that is due by now or later, once: the popup's watcher schedules itself again.
local function runTasks()
    local now = {}
    for i = #UI._task_queue, 1, -1 do now[#now + 1] = table.remove(UI._task_queue, i) end
    for _, task in ipairs(now) do task.action(unpack(task.args, 1, task.args.n)) end
end
local function top() local list = k.ui.windows(); return list[#list] end
local function texts()
    local list = {}
    for _, window in ipairs(k.ui.windows()) do if window.text then list[#list + 1] = window.text end end
    return table.concat(list, " | ")
end
local function messages(message, ...)
    for _, text in ipairs({ ... }) do check(k.ui.shown(text), ("%s: %q among: %s"):format(message, text, texts())) end
end

-- ── A Bluetooth manager that records every call ─────────────────────────
local A1, A2, A3, A4 = "AA:00:00:00:00:01", "AA:00:00:00:00:02", "AA:00:00:00:00:03", "AA:00:00:00:00:04"
local calls = {}
local devices = {
    { address = A1, name = "Headphones", paired = true, connected = true },
    { address = A2, name = "Speaker", paired = true, connected = false },
    { address = A3, name = "Car kit", paired = false, connected = true },
}
local function find(address)
    for i, dev in ipairs(devices) do if dev.address == address then return dev, i end end
end
local impl = {
    getStackType = function() return "bluez" end,
    isPowered = function() return true end,
    clearAudioDeviceCache = noop,
    listAudioDevices = function()
        local list = {}
        for i, dev in ipairs(devices) do
            list[i] = { address = dev.address, name = dev.name, paired = dev.paired, connected = dev.connected }
        end
        return list
    end,
    readAlongPulseRoutes = function()
        local routes = {}
        for _, dev in ipairs(devices) do if dev.connected then routes[dev.address:upper()] = true end end
        return routes
    end,
    readAlongPulseSink = function(_, address)
        local dev = find(address)
        return dev and dev.connected and ("bluez_sink." .. address:gsub(":", "_")) or nil
    end,
    supportsAutoReadAlongBluetooth = function() return false end,
    hasNativePulse = function() return true end,
    anyAudioDeviceConnected = function()
        for _, dev in ipairs(devices) do if dev.connected then return true end end
        return false
    end,
    connect = function(_, address) local dev = find(address); if dev then dev.connected = true end; return true end,
    disconnect = function(_, address) local dev = find(address); if dev then dev.connected = false end; return true end,
    remove = function(_, address)
        local _, i = find(address)
        if i then table.remove(devices, i) end
        return true
    end,
    powerOff = function() return true end,
}
local bt = setmetatable({}, { __index = function(_, key)
    local fn = impl[key]
    if not fn then return nil end
    return function(self, ...)
        calls[#calls + 1] = { name = key, args = { ... } }
        return fn(self, ...)
    end
end })

local settings = {}
local plugin = {
    bt_manager = bt, path = fork,
    getSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    setSetting = function(_, key, value) settings[key] = value end,
    -- As main.lua's: ends the current connect attempt.
    holdReadAlongBluetooth = function(self)
        local attempt = self._bt_connect_attempt
        self._bt_connect_attempt = nil
        if type(attempt) == "table" and attempt.on_canceled then attempt.on_canceled() end
        return "explicit"
    end,
    allowReadAlongBluetooth = function() return true end,
    currentReadAlongBluetoothAction = noop, keepBluetoothOn = noop, bluetoothGivenUp = noop,
}

-- ── The popup ───────────────────────────────────────────────────────────
local popup
local function open()
    popup = Popups.openBluetooth{ audiobook = plugin, bluetoothUI = BtUI }
    check(popup.modal, "the device list is modal")
end
local function refresh()
    if popup.queued_refresh then
        UI:unschedule(popup.queued_refresh)
        popup.queued_refresh()
    else popup:refresh() end
end
local function questionNames(title)
    for _, item in ipairs(top().items) do
        if item.widget and item.widget.text == title then return true end
    end
end
local function menu(addr)
    refresh()
    popup.list:activate(addr.."-actions")
    return top().list
end
open()
for _, addr in ipairs({ A1, A2, A3 }) do
    local actions = menu(addr)
    check(actions:control("rename"))
    eq(actions:control("forget") ~= nil, addr ~= A3)
    eq(actions:control("connection") ~= nil, addr ~= A2)
    top():onBack()
end
local function pair()
    popup.bt_discovered = { { address = A4, name = "New buds" } }
    refresh()
    check(not popup.list:control(A4.."-actions"))
    popup.list:activate(A4.."-primary")
    refresh()
    eq(popup.model.hint, "Pairing…")
end
pair()
popup:close()
open()
check(popup:control("dismiss"))
popup:activate("dismiss")
refresh()
check(not plugin._bt_connect_attempt and not popup.bt_connecting)
runTasks()
local disconnect, query, answer = impl.disconnect, BtUI.queryConnected
impl.disconnect = function() return false end
BtUI.queryConnected = function(_, address, done) eq(address, A1); answer = done end
for _, refused in ipairs({ false, true }) do
    popup.list:activate(A1.."-primary")
    popup:close()
    open()
    find(A1).connected = refused
    for _i = 1, refused and 3 or 1 do runTasks(); answer(refused) end
    refresh()
    if refused then
        eq(popup.model.title, "Couldn’t disconnect.")
        popup:activate("dismiss")
    else check(popup.list:control(A1) and not popup.list:control(A1.."-primary")) end
    find(A1).connected = true
    refresh()
end
popup.list:activate(A1.."-primary")
runTasks()
pair()
answer(false)
check(plugin._bt_connect_attempt and popup.bt_connecting == A4, "the older disconnect does not cancel pairing")
popup:activate("dismiss")
refresh()
impl.disconnect, BtUI.queryConnected = disconnect, query
local native, pairWorker = impl.supportsAutoReadAlongBluetooth, BtUI.pairInBackground
impl.supportsAutoReadAlongBluetooth = function() return true end
impl.powerOnReadAlong = function() error("already on") end
impl.startDiscovery = function() return true end
impl.stopDiscovery = noop
local done
BtUI.pairInBackground = function(_, addr, reply) eq(addr, A4); done = reply; return true end
pair()
runTasks()
popup:close()
open()
for i = 1, 76 do UI:unschedule(popup.bt_watch); popup.bt_watch() end
check(popup.bt_connecting == A4)
done(false, "Refused")
refresh()
eq(popup.model.hint, "Couldn’t pair. Check that pairing mode is on.")
popup:activate("retry")
runTasks()
function bt:restoreReadAlongBluetooth(owner, reply, manual)
    check(owner == plugin and manual.address == A4)
    reply(false, "No audio route")
end
done(true)
refresh()
eq(popup.model.hint, "Couldn’t connect. Check the device is on and nearby.")
devices[#devices+1] = { address = A4, name = "New buds" }
popup:activate("scan")
runTasks()
popup:close()
open()
check(popup.bt_scanning and plugin._bt_scan)
runTasks()
refresh()
eq(#popup.bt_discovered, 1)
check(popup.list:control(A4.."-primary"))
popup:activate("saved")
devices[#devices] = nil
BtUI.pairInBackground, impl.supportsAutoReadAlongBluetooth = pairWorker, native
impl.powerOnReadAlong, impl.startDiscovery, impl.stopDiscovery = nil, nil, nil
bt.restoreReadAlongBluetooth = nil
local function rename(addr)
    menu(addr):activate("rename")
    local editor = top()
    check(editor.modal and editor.is_always_active)
    check(editor[1].keyboard and editor.dimen.y+editor.dimen.h <= KEYBOARD.y)
    check(popup.hidden and editor:control("reset"))
    return editor, editor[1]
end
local editor, field = rename(A1)
eq(field.text, "Headphones")
field.typed = "  My   cans "
editor:activate("primary")
check(top() == popup and not popup.hidden and not field.keyboard)
eq(nicknames()[A1], "My cans")
check(flushes > 0)
editor, field = rename(A1)
eq(field.text, "My cans")
eq(field.hint, "Headphones")
field.typed = "Something else"
editor:onBack()
field.enter_callback()
eq(nicknames()[A1], "My cans")
editor, field = rename(A1)
local function tap(y) editor:onGesture{ ges = "tap", pos = Geom:new{ x = 600, y = y, w = 1, h = 1 } } end
tap(KEYBOARD.y+20)
check(top() == editor and field.keyboard)
tap(5)
check(top() == editor and not field.keyboard)
tap(5)
check(top() == popup and nicknames()[A1] == "My cans")
editor, field = rename(A1)
field.typed = "   "
field.enter_callback()
eq(nicknames(), nil)
local function save(addr, text)
    local d, f = rename(addr)
    f.typed = text
    d:activate("primary")
end
save(A1, "Headphones")
eq(nicknames(), nil)
save(A1, "My cans")
save(A2, "Desk speaker")
rename(A1):activate("reset")
check(nicknames()[A1] == nil and nicknames()[A2] == "Desk speaker")
menu(A2):activate("forget")
check(questionNames("Forget Desk speaker?"))
top():activate("primary")
eq(nicknames()[A2], "Desk speaker")
check(not find(A2))
top():close()
popup.bt_discovered = { { address = A2, name = "Speaker" } }
refresh()
check(popup.list:control(A2.."-primary"))
popup.bt_discovered = nil
table.insert(devices, { address = A2, name = "Speaker", paired = true, connected = false })
refresh()
eq(BtUI.names.display(A2, "Speaker"), "Desk speaker")
popup:close()

-- Cancel the exact pending power request and reject a late successful answer.
local powerBefore, automatic = impl.isPowered, impl.supportsAutoReadAlongBluetooth
local heldOff, powered, complete, write = false, false, nil, 0
impl.isPowered = function() return powered end
impl.supportsAutoReadAlongBluetooth = function() return true end
impl.powerOnReadAlong = function(_, allowed, finish)
    check(allowed())
    complete = finish
end
local off = impl.powerOff
impl.powerOff = function() write = write+1; powered = false; return true end
function plugin:liftBluetoothHold(failed) heldOff = failed end
-- The plugin decides at the end of the turn-on (kobo-bluetooth-orders has its real answers).
local withdrawn, allowed_off
function plugin:keepBluetoothOn(on_tapped) return on_tapped and { "this On" } end
function plugin:withdrawBluetoothOn(on) withdrawn = on end
function plugin:endWithdrawnBluetoothOn(_, canceled)
    check(next(canceled) ~= nil, "it knows which requests are canceled")
    return allowed_off and impl.powerOff()
end
local function cancelOn(ends_off)
    allowed_off, complete, withdrawn, powered = ends_off, nil, nil, false
    open()
    popup:activate("power")
    runTasks()
    refresh()
    check(complete and popup:control("dismiss"))
    popup:activate("dismiss")
    check(withdrawn and withdrawn[1] == "this On" and write == 0, "Cancel takes back this On, and writes nothing yet")
    refresh()
    check(popup.model.title == "Bluetooth is off", "the popup shows it off at once")
    powered = true
    complete(true)
    refresh()
end
cancelOn(true)
check(not powered and write == 1 and not popup.bt_error, "off once the turn-on has ended")
popup:close()
write = 0
cancelOn(false)
check(powered and popup.bt_error, "an off that fails is told")
popup:close()
-- An older plugin without these calls: Cancel still ends the request, and a late answer changes nothing.
plugin.withdrawBluetoothOn, plugin.endWithdrawnBluetoothOn, plugin.keepBluetoothOn = nil, nil, noop
powered, complete = false, nil
open()
popup:activate("power")
runTasks()
refresh()
popup:activate("dismiss")
complete(true)
refresh()
check(heldOff and write == 0 and popup.model.title == "Bluetooth is off")
popup:close()
impl.isPowered, impl.supportsAutoReadAlongBluetooth = powerBefore, automatic
impl.powerOff, impl.powerOnReadAlong, plugin.liftBluetoothHold = off, nil, nil

-- ── The plugin's own messages, as without Fern's popups and theme ───────
package.loaded.fern_window, package.loaded.kobo_popup, package.loaded.kobo_theme = nil, nil, nil
store.bluetooth_nicknames = { [A1] = "My cans" }
settings.bt_device_addr, settings.bt_device_name = A1, "Headphones"
find(A3).connected = false
local function connect(is_connected)
    k.ui.reset()
    BtUI.btQuickConnect(plugin, { address = A1, name = "Headphones", paired = true, connected = is_connected })
end
eq(BtUI.btMenuLabel(plugin), "BT: My cans", "the Bluetooth menu's label")
connect(true)
messages("disconnect", "Disconnected from My cans.")
connect(false)
messages("connect", "Connecting to My cans…\nVerifying audio…")
runTasks()
messages("ready", "Connected to My cans.")
check(settings.bt_device_addr == A1 and settings.bt_device_name == "Headphones",
    "the saved device keeps its own name, which the headphone buttons are matched by")
find(A1).connected = false
eq(BtUI.btMenuLabel(plugin), "BT: My cans (not connected)", "the label without a connection")

-- With Fern's status bar the ready message stays away, and no sign names a device.
local signs = {}
package.loaded.kobo_status_sign = { show = function(sign) signs[#signs + 1] = sign.text end }
connect(false)
runTasks()
check(#signs == 0 and not k.ui.shown("Connected to My cans."), "Fern indicates the connection in its status bar")
package.loaded.kobo_status_sign = nil

-- Narration without a device, and its Reconnect.
find(A1).connected = false
plugin._bt_silent_warned = nil
k.ui.reset()
BtUI._showBtSilentDialog(plugin)
local silent = top()
eq(silent.title, "Bluetooth is on but My cans is not connected, so you will not hear anything.", "the dialog names the nickname")
eq(silent.buttons[1][1].text, "Reconnect My cans", "and so does its button")
silent.buttons[1][1].callback()
messages("reconnect", "Reconnecting to My cans...", "Connected to My cans.")

-- The watcher that notices a lost connection.
k.ui.reset()
plugin._bt_disconnect_watching = nil
BtUI.startWatcher(plugin)
runTasks() -- it starts from connected
find(A1).connected = false
runTasks()
messages("watcher", "Bluetooth audio device My cans disconnected.")
BtUI.stopWatcher(plugin)

k.ui.reset()
BtUI.btDeviceHoldMenu(plugin, { address = A1, name = "Headphones", paired = true, connected = false })
top().list:activate("forget")
check(questionNames("Forget My cans?"))
top():activate("primary")
eq(top().spec.title, "Device forgotten")
eq(top().spec.body, "My cans")
eq(nicknames()[A1], "My cans")

-- ── Nothing reaches the Bluetooth stack ─────────────────────────────────
local function mentions(value, needle)
    if type(value) == "string" then return value:find(needle, 1, true) ~= nil end
    if type(value) == "table" then
        for key, v in pairs(value) do if mentions(key, needle) or mentions(v, needle) then return true end end
    end
    return false
end
check(#calls > 0, "the calls to the Bluetooth manager were recorded")
for _, call in ipairs(calls) do
    check(not call.name:lower():find("alias"), "no alias call: " .. call.name)
    for _, nick in ipairs{ "My cans", "Desk speaker" } do
        check(not mentions(call.args, nick), call.name .. " is not given the nickname " .. nick)
    end
end
for _, cmd in ipairs(commands) do
    check(not cmd:lower():find("alias") and not cmd:find("My cans", 1, true), "no nickname in the shell command: " .. cmd)
end
for _, path in ipairs(paths) do check(not path:match("btmanager%.lua$"), "the plugin's btmanager.lua is never loaded") end
os.execute, io.popen, dofile = execute, popen, load

-- ── The status bar shows state only ─────────────────────────────────────
for key, value in pairs(Popups.status{ audiobook = plugin }) do
    check(not mentions(value, "My cans") and not mentions(value, "Headphones"), "the bar's " .. key .. " names no device")
end
T.finish()
