-- Exercise the plugin entry point with only firmware I/O replaced.
local root = assert(arg[1], "pass the plugin directory") .. "/"
local device = { model = "Kobo_monza", isKobo = function() return true end }
local state
package.loaded.device = device
package.loaded.logger = { warn = function() end, dbg = function() end }
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = {
    usleep = function(delay)
        assert(delay == 500000)
        state.waits = state.waits + 1
    end,
    template = function(s, v) return (s:gsub("%%1",v)) end,
    writeToSysfs = function(value, path)
        assert(path == "/dev/wmtBluetooth" and value == (state.off and "0" or "1"))
        state.writes = state.writes + 1
        return not state.write_fails
    end,
}
local bt = dofile(root .. "btmanager.lua")
for i = 1, 32 do
    local key = debug.getupvalue(bt.powerOn, i)
    if key == "bt_stack" then
        debug.setupvalue(bt.powerOn, i, "bluez")
        break
    end
end
local function init(overrides)
    state = { native = true, node = true, daemon = true, hci_after = 0, ready_after = 0,
              powered = true, starts = 0, writes = 0, sets = 0, waits = 0 }
    for k, v in pairs(overrides or {}) do state[k] = v end
end
local real_execute, real_popen, real_open = os.execute, io.popen, io.open
function os.execute(cmd)
    if cmd == "test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl" then
        return state.native and 0 or 256
    elseif cmd == "test -c /dev/wmtBluetooth" then
        return state.node and 0 or 256
    elseif cmd == "test -d /sys/class/bluetooth/hci0" then
        local exists = state.waits >= state.hci_after
        if state.off then exists = state.waits < state.hci_off_after end
        return exists and 0 or 256
    elseif cmd == "cd / && /etc/init.d/bluetooth start </dev/null >/dev/null 2>&1" then
        state.starts = state.starts + 1
        state.daemon = not state.daemon_disabled
        return 0
    end
    error("unexpected shell mutation " .. cmd)
end
function io.open(path, mode)
    error("unexpected file open " .. path .. " " .. mode)
end
function io.popen(cmd)
    local out
    if cmd == "pidof bluetoothd 2>/dev/null" then
        out = state.daemon and "123" or ""
    elseif cmd:find("org.freedesktop.DBus.Properties.Get", 1, true) then
        assert(cmd:find("--reply-timeout=400", 1, true))
        assert(cmd:find('--dest=org.bluez /org/bluez/hci0', 1, true))
        local powered = state.powered or (state.sets > 0 and state.waits >= (state.set_visible_after or 0))
        out = (not state.daemon or state.waits < state.ready_after) and "UnknownObject\n__EXIT:1" or
            ("variant boolean " .. tostring(powered) .. "\n__EXIT:" .. (state.bad_reply and "1" or "0"))
    elseif cmd:find("org.freedesktop.DBus.Properties.Set", 1, true) then
        assert(cmd:find('string:"Powered" variant:boolean:true', 1, true))
        state.sets = state.sets + 1
        out = state.set_fails and "error\n__EXIT:1" or "ok\n__EXIT:0"
    elseif cmd == "hciconfig hci0 2>/dev/null" then
        error("generic BlueZ branch")
    else
        error("unexpected process command " .. cmd)
    end
    return { read = function() return out end, close = function() return true end }
end
local function check(label, config, result, writes, starts, sets, waits)
    init(config)
    assert(bt:powerOn() == result, label)
    assert(state.writes == writes and state.starts == starts and state.sets == sets, label)
    assert(state.waits == waits, label)
    print("PASS " .. label)
end
check("already-powered adapter is untouched", {}, true, 0, 0, 0, 0)
check("cold radio registers, BlueZ object arrives later", {hci_after=2, ready_after=4}, true, 1, 0, 0, 4)
check("registered adapter switched on exactly once over DBus", {powered=false}, true, 0, 0, 1, 1)
check("absent daemon started through firmware init once", {daemon=false, hci_after=1}, true, 1, 1, 0, 1)
check("failed radio write handled", {hci_after=1, write_fails=true}, false, 1, 0, 0, 0)
check("controller never appears", {hci_after=999}, false, 1, 0, 0, 11)
check("BlueZ never exports adapter", {ready_after=999}, false, 0, 0, 0, 11)
check("BlueZ rejects power request", {powered=false,set_fails=true}, false, 0, 0, 1, 0)
check("late adapter still gets verified after Set", {powered=false, ready_after=11,set_visible_after=14}, true, 0, 0, 1, 14)
check("unconfirmed late Set fails", {powered=false, ready_after=11,set_visible_after=99}, false, 0, 0, 1, 14)
check("firmware-disabled daemon cannot report success", {daemon=false,daemon_disabled=true}, false, 0, 1, 0, 11)
check("failed Get cannot report success", {bad_reply=true}, false, 0, 0, 0, 11)

local scheduled, active, result
package.loaded["ui/uimanager"] = {scheduleIn = function(_, delay, next_step)
    assert(delay == 0.5)
    scheduled = next_step
end}
local function powerStep()
    state.waits = state.waits + 1
    local next_step = assert(scheduled)
    scheduled = nil
    next_step()
end
init{powered = false, hci_after = 2, ready_after = 2, set_visible_after = 3}
active = true
local function stillActive() return active end
bt:powerOnReadAlong(stillActive, function(ok) result = ok end)
assert(state.writes == 1 and state.waits == 0 and result == nil and scheduled)
local joined
bt:powerOnReadAlong(stillActive, function(ok) joined = ok end)
powerStep()
assert(result == nil and state.sets == 0)
powerStep()
assert(result == nil and state.sets == 1)
powerStep()
assert(result and joined and not scheduled and state.writes == 1)
init{powered = false, hci_after = 1}
bt:powerOnReadAlong(stillActive, function() error("canceled power reopened UI") end)
active = false
powerStep()
assert(state.sets == 0 and not scheduled)
print("PASS cold power yields between bounded checks, coalesces callers, and drops canceled work")
local function checkOff(label, config, result, writes, waits)
    init(config)
    state.off = true
    assert(bt:powerOff() == result, label)
    assert(state.writes == writes and state.waits == waits and state.starts == 0 and state.sets == 0, label)
    print("PASS " .. label)
end
checkOff("already off", {hci_off_after=0}, true, 0, 0)
checkOff("power-off confirmed by HCI removal", {hci_off_after=2}, true, 1, 2)
checkOff("power-off write rejected", {hci_off_after=3,write_fails=true}, false, 1, 0)
checkOff("powered adapter remains present after off request", {hci_off_after=99}, false, 1, 3)
for _, config in ipairs({ {model="Kobo_io"}, {native=false}, {node=false} }) do
    init(config)
    device.model = config.model or "Kobo_monza"
    local ok, failure = pcall(bt.powerOn, bt)
    assert(not ok and failure:find("generic BlueZ branch", 1, true))
    print("PASS out-of-scope hardware follows original path")
end
os.execute, io.popen, io.open = real_execute, real_popen, real_open

local shown, pending
package.loaded["ui/widget/infomessage"] = { new = function(_, opts) return opts end }
package.loaded["ui/uimanager"] = {
    show = function(_, notice) shown = notice.text end,
    close = function(_, notice) if notice.dismiss_callback then notice.dismiss_callback() end end,
    scheduleIn = function(_, delay, fn) if delay == 0.3 then pending = fn end end,
}
local ui = dofile(root .. "btui.lua")
local function settings(manager)
    local values = {bt_device_addr = "saved"}
    return {
        bt_manager = manager,
        getSetting = function(_, key, default) return values[key] or default end,
        setSetting = function(_, key, value) values[key] = value end,
    }
end
for _, off in ipairs({true, false}) do
    local plugin = settings({
        isPowered = function() return true end,
        powerOff = function() return off end,
        listAudioDevices = function() return {} end,
    })
    ui.buildBluetoothMenu(plugin)[1].callback()
    assert(shown == (off and "Bluetooth turned off." or "Could not turn Bluetooth off."))
    assert((plugin:getSetting("bt_device_addr") == nil) == off)
    print("PASS power menu reports actual outcome and updates reconnect preference on success")
end
for _, opts in ipairs({
    {engine=false,native=false}, {engine=true,native=true}, {engine=true,native=false},
    {failed=true, off=false}, {failed=true, off=true},
}) do
    local plugin = settings({
        connect = function() return not opts.failed, "unavailable" end,
        powerOff = function() return opts.off end,
        hasNativePulse = function() return opts.native end,
    })
    plugin.tts_engine = opts.engine and {findAudioPlayer = function() end} or nil
    ui.btQuickConnect(plugin, {name="AirPods",address="saved",paired=true})
    pending()
    if opts.failed then
        assert(shown:find(opts.off and "Bluetooth turned off." or "Could not turn Bluetooth off.",1,true))
    elseif not opts.engine or opts.native then
        assert(shown == "Connected to AirPods.")
    else
        assert(shown:find("no Bluetooth audio sink",1,true))
    end
    print("PASS connection reports actual evidence")
end

-- The manual off action may be tapped while the deferred restore notice is visible.
device.model = "Kobo_monza"
local plugin = settings(bt)
bt.isConnected = function() return false end
local orig_popen = io.popen
io.popen = function(cmd)
    assert(cmd == "pidof bluetoothd 2>/dev/null")
    return {read=function() return "123" end,close=function() end}
end
assert(bt:restoreSavedDevice(plugin))
plugin:setSetting("bt_device_addr", nil)
local restores = 0
bt.powerOn = function() restores = restores + 1; return false end
pending()
assert(restores == 0)
io.popen = orig_popen
print("PASS explicit off cancels in-flight automatic reconnect")
