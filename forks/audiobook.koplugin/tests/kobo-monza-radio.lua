-- run-host:
-- covers: forks/audiobook.koplugin/btmanager.lua forks/audiobook.koplugin/btnames.lua
-- covers: forks/audiobook.koplugin/btui.lua
-- tier: read-along
-- rounds: checkout installed
-- The Bluetooth radio of a Kobo Libra Colour on firmware 6: on through the Kobo's own device file, with a limited
-- number of looks, at most one start of the Bluetooth service and one request to BlueZ. What the menu then says is
-- what happened.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
T.use("dialogs").plain()
local function noop() end
require("logger").warn = noop

-- The radio, by how many waits (half a second each) have passed.
--   hci_after, hci_off_after   the adapter is there from, or until, this wait on
--   ready_after                BlueZ knows it from this wait on       set_visible_after   "Powered" is true from here on
--   writes, starts, sets       counts: the device file, the Bluetooth service, "Powered" in BlueZ
local state
local function radio(changes)
    state = { native = true, node = true, daemon = true, hci_after = 0, ready_after = 0, powered = true,
        starts = 0, writes = 0, sets = 0, waits = 0 }
    for key, value in pairs(changes) do state[key] = value end
end
local util = require("ffi/util")
function util.usleep(delay)
    eq(delay, 500000, "one wait")
    state.waits = state.waits + 1
end
function util.writeToSysfs(value, path)
    check(path == "/dev/wmtBluetooth" and value == (state.off and "0" or "1"), "the radio's own switch")
    state.writes = state.writes + 1
    return not state.write_fails
end
local real_execute, real_popen, real_open = os.execute, io.popen, io.open
local bt = dofile(T.plugin() .. "/btmanager.lua")
T.upvalue(bt.powerOn, "bt_stack", "bluez")
local OTHER_KOBO = "the way of other Kobos"
local function scripted()
    os.execute = function(cmd)
        if cmd == "test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl" then
            return state.native and 0 or 256
        elseif cmd == "test -c /dev/wmtBluetooth" then
            return state.node and 0 or 256
        elseif cmd == "test -d /sys/class/bluetooth/hci0" then
            local there = state.waits >= state.hci_after
            if state.off then there = state.waits < state.hci_off_after end
            return there and 0 or 256
        elseif cmd == "cd / && /etc/init.d/bluetooth start </dev/null >/dev/null 2>&1" then
            state.starts = state.starts + 1
            state.daemon = not state.daemon_disabled
            return 0
        end
        T.gap("unexpected command: " .. cmd)
    end
    io.open = function(path) T.gap("unexpected file: " .. path) end
    io.popen = function(cmd)
        local out
        if cmd == "pidof bluetoothd 2>/dev/null" then
            out = state.daemon and "123" or ""
        elseif cmd:find("org.freedesktop.DBus.Properties.Get", 1, true) then
            check(cmd:find("--reply-timeout=400", 1, true), "the question has a time limit")
            check(cmd:find("--dest=org.bluez /org/bluez/hci0", 1, true), "it goes to the adapter")
            local powered = state.powered or (state.sets > 0 and state.waits >= (state.set_visible_after or 0))
            out = (not state.daemon or state.waits < state.ready_after) and "UnknownObject\n__EXIT:1"
                or ("variant boolean " .. tostring(powered) .. "\n__EXIT:" .. (state.bad_reply and "1" or "0"))
        elseif cmd:find("org.freedesktop.DBus.Properties.Set", 1, true) then
            check(cmd:find('string:"Powered" variant:boolean:true', 1, true), "only Powered is set")
            state.sets = state.sets + 1
            out = state.set_fails and "error\n__EXIT:1" or "ok\n__EXIT:0"
        elseif cmd == "hciconfig hci0 2>/dev/null" then
            error(OTHER_KOBO)
        else
            T.gap("unexpected command: " .. cmd)
        end
        return { read = function() return out end, close = function() return true end }
    end
end
local function real() os.execute, io.popen, io.open = real_execute, real_popen, real_open end

scripted()
-- What the radio does: the result, then writes, starts, sets and waits.
for _, case in ipairs({
    { "already-powered adapter is untouched", {}, true, 0, 0, 0, 0 },
    { "cold radio registers, BlueZ object arrives later", { hci_after = 2, ready_after = 4 }, true, 1, 0, 0, 4 },
    { "registered adapter switched on exactly once over DBus", { powered = false }, true, 0, 0, 1, 1 },
    { "absent daemon started through firmware init once", { daemon = false, hci_after = 1 }, true, 1, 1, 0, 1 },
    { "failed radio write handled", { hci_after = 1, write_fails = true }, false, 1, 0, 0, 0 },
    { "controller never appears", { hci_after = 999 }, false, 1, 0, 0, 11 },
    { "BlueZ never exports adapter", { ready_after = 999 }, false, 0, 0, 0, 11 },
    { "BlueZ rejects power request", { powered = false, set_fails = true }, false, 0, 0, 1, 0 },
    { "late adapter still gets verified after Set", { powered = false, ready_after = 11, set_visible_after = 14 }, true, 0, 0, 1, 14 },
    { "unconfirmed late Set fails", { powered = false, ready_after = 11, set_visible_after = 99 }, false, 0, 0, 1, 14 },
    { "firmware-disabled daemon cannot report success", { daemon = false, daemon_disabled = true }, false, 0, 1, 0, 11 },
    { "failed Get cannot report success", { bad_reply = true }, false, 0, 0, 0, 11 },
}) do
    local label, changes, result, writes, starts, sets, waits = unpack(case)
    radio(changes)
    eq(bt:powerOn(), result, label)
    check(state.writes == writes and state.starts == starts and state.sets == sets, label .. ": writes, starts and sets")
    eq(state.waits, waits, label .. ": waits")
end

-- For read-along the same steps run between other work: cold power yields between bounded checks, coalesces
-- callers, and drops canceled work.
local queue, active, result, joined = k.ui.manager._task_queue, true, nil, nil
local function powerStep()
    state.waits = state.waits + 1
    eq(#queue, 1, "one look waits")
    eq(queue[1] and queue[1].time - k.clock, 500000, "for half a second")
    k.ui.advance(0.5)
end
local function stillActive() return active end
radio({ powered = false, hci_after = 2, ready_after = 2, set_visible_after = 3 })
bt:powerOnReadAlong(stillActive, function(ok) result = ok end)
check(state.writes == 1 and state.waits == 0 and result == nil and #queue == 1, "the switch goes on, and the look at it waits")
bt:powerOnReadAlong(stillActive, function(ok) joined = ok end)
powerStep()
check(result == nil and state.sets == 0, "no adapter yet: nothing to ask BlueZ")
powerStep()
check(result == nil and state.sets == 1, "the adapter is there: BlueZ is asked once")
powerStep()
check(result and joined and #queue == 0 and state.writes == 1, "both callers hear of the one power-on")
radio({ powered = false, hci_after = 1 })
bt:powerOnReadAlong(stillActive, function() error("canceled power reopened UI") end)
active = false
powerStep()
check(state.sets == 0 and #queue == 0, "canceled work stops at its next look")

for _, case in ipairs({
    { "already off", { hci_off_after = 0 }, true, 0, 0 },
    { "power-off confirmed by HCI removal", { hci_off_after = 2 }, true, 1, 2 },
    { "power-off write rejected", { hci_off_after = 3, write_fails = true }, false, 1, 0 },
    { "powered adapter remains present after off request", { hci_off_after = 99 }, false, 1, 3 },
}) do
    local label, changes, off, writes, waits = unpack(case)
    radio(changes)
    state.off = true
    eq(bt:powerOff(), off, label)
    check(state.writes == writes and state.waits == waits and state.starts == 0 and state.sets == 0,
        label .. ": one write at most, and nothing turned on")
end

for what, changes in pairs({ ["another Kobo"] = { model = "Kobo_io" }, ["no PulseAudio"] = { native = false },
        ["no radio switch"] = { node = false } }) do
    radio(changes)
    k.device.model = changes.model or "Kobo_monza"
    local ok, failure = pcall(bt.powerOn, bt)
    check(not ok and tostring(failure):find(OTHER_KOBO, 1, true), what .. " keeps the way of other Kobos")
end
k.device.model = "Kobo_monza"
real()

-- What the menu says.
local function shown()
    local windows = k.ui.windows()
    return windows[#windows].text
end
local ui = dofile(T.plugin() .. "/btui.lua")
local function owner(manager)
    local values = { bt_device_addr = "saved" }
    return {
        bt_manager = manager,
        getSetting = function(_, key, default) return values[key] or default end,
        setSetting = function(_, key, value) values[key] = value end,
    }
end
for _, off in ipairs({ true, false }) do
    k.ui.reset()
    local plugin = owner({
        isPowered = function() return true end,
        powerOff = function() return off end,
        listAudioDevices = function() return {} end,
    })
    ui.buildBluetoothMenu(plugin)[1].callback()
    eq(shown(), off and "Bluetooth turned off." or "Could not turn Bluetooth off.", "the notice says what happened")
    eq(plugin:getSetting("bt_device_addr") == nil, off, "the saved pair is dropped only when the radio is off")
end
for _, case in ipairs({
    { "no text-to-speech engine" }, { "sound through PulseAudio", engine = true, native = true },
    { "no sound output", engine = true, native = false },
    { "a failed connection, radio still on", failed = true, off = false }, { "a failed connection, radio off", failed = true, off = true },
}) do
    k.ui.reset()
    local plugin = owner({
        connect = function() return not case.failed, "unavailable" end,
        powerOff = function() return case.off end,
        hasNativePulse = function() return case.native end,
    })
    plugin.tts_engine = case.engine and { findAudioPlayer = noop } or nil
    ui.btQuickConnect(plugin, { name = "AirPods", address = "saved", paired = true })
    k.ui.advance(0.3)
    if case.failed then
        check(shown():find(case.off and "Bluetooth turned off." or "Could not turn Bluetooth off.", 1, true), case[1])
    elseif not case.engine or case.native then
        eq(shown(), "Connected to AirPods.", case[1])
    else
        check(shown():find("no Bluetooth audio sink", 1, true), case[1])
    end
end

-- The manual off action may be tapped while the deferred restore notice is visible.
k.ui.reset()
local plugin, powers = owner(bt), 0
bt.isConnected = function() return false end
io.popen = function(cmd)
    eq(cmd, "pidof bluetoothd 2>/dev/null", "the only question before the reconnect")
    return { read = function() return "123" end, close = noop }
end
check(bt:restoreSavedDevice(plugin), "the reconnect is on its way")
plugin:setSetting("bt_device_addr", nil)
bt.powerOn = function() powers = powers + 1; return false end
check(#queue > 0 and queue[1].time <= k.clock + 300000, "and starts within 0.3 s")
k.ui.advance(0.3)
eq(powers, 0, "explicit off cancels in-flight automatic reconnect")
real()
T.finish()
