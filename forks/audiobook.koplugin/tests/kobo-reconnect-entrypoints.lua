local root = assert(arg[1]) .. "/"
local saved, other = "12:34:56:78:9A:BC", "22:34:56:78:9A:BC"
local noop = function() end
local Device = {model = "Kobo_monza", isKobo = function() return true end, isAndroid = function() return false end}
local clock, queue, visible, menu_widget, settings, state, bt, ui, plugin
local UI = {
    scheduleIn = function(_, delay, fn)
        local event = {at = clock + delay, run = fn}
        for i, pending in ipairs(queue) do
            if pending.at > event.at then
                table.insert(queue, i, event)
                return
            end
        end
        queue[#queue + 1] = event
    end,
    tickAfterNext = function(self, fn) self:scheduleIn(0, fn) end,
    show = function(_, widget) visible = widget end,
    close = function(_, widget)
        if visible == widget then visible = nil end
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    forceRePaint = noop,
    topdown_widgets_iter = function()
        local widget = menu_widget
        return function()
            local current = widget
            widget = nil
            return current
        end
    end,
}
local widget = {new = function(_, options) return options end}
package.loaded.device = Device
package.loaded.logger = {warn = noop, dbg = noop}
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = {extend = function(_, options) return options end}
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = {now = function() return clock end, s = function(seconds) return seconds end}
package.loaded["ui/widget/infomessage"] = widget
package.loaded["ui/widget/menu"] = widget
package.loaded["ffi/util"] = {template = function(s, v) return (s:gsub("%%1", v)) end}

local App = dofile(root .. "main.lua")
local function bind(fn, key, value)
    for i = 1, 50 do
        local name = debug.getupvalue(fn, i)
        if name == key then debug.setupvalue(fn, i, value); return end
        if not name then break end
    end
    error("missing test binding: " .. key)
end
bind(App.onSuspend, "Device", Device)
bind(App._resumeAfterSuspend, "UIManager", UI)
if App._startReaderAudiobook then bind(App._startReaderAudiobook, "InfoMessage", widget) end

local function setup()
    clock, queue, visible, menu_widget = 0, {}, nil, nil
    settings = {bt_auto_enable_readalong = true, bt_device_addr = saved}
    state = {resumes = 0, probes = 0, disconnects = 0, powered = true, power_count = 0, devices = {}, commands = {}}
    for _, address in ipairs({saved, other}) do
        state.devices[address] = {address = address, name = address, paired = true, connected = false}
    end
    bt = dofile(root .. "btmanager.lua")
    bind(bt.powerOn, "bt_stack", "bluez")
    bt.isPowered = function() return state.powered end
    bt.powerOff = function() state.powered = false; return true end
    bt.listAudioDevices = function() return {state.devices[saved], state.devices[other]} end
    bt.disconnect = function() state.disconnects = state.disconnects + 1; return true end
    ui = dofile(root .. "btui.lua")
    ui._headphonedialog = dofile(root .. "tests/support/headphone-dialog-stub.lua")(UI)
    bind(App._startReaderAudiobook, "BtUI", ui)
    plugin = setmetatable({_init_ok = true, bt_manager = bt, ui = {document = {}}}, {__index = App})
    function plugin:getSetting(key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end
    function plugin:setSetting(key, value) settings[key] = value end
    plugin:holdReadAlongBluetooth(false)
end

os.execute = function(cmd)
    assert(cmd == "test -c /dev/wmtBluetooth" or cmd == "test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl"
        or cmd == "test -x /usr/bin/paplay && test -f /drivers/mt8113t-ntx/mt66xx/wmt_cdev_bt_bluez.ko", cmd)
    return 0
end
io.popen = function(cmd)
    local path = cmd:match("dev_(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
    local dev = path and assert(state.devices[path:gsub("_", ":")])
    local reply, lines = "__EXIT:0", {}
    if cmd:find(".Connect", 1, true) then
        local profile = cmd:find(".ConnectProfile", 1, true) ~= nil
        table.insert(state.commands, {address = dev.address, profile = profile, at = clock})
        reply = (profile and dev.profile_reply or dev.connect_reply) or reply
    elseif cmd:find(".Get", 1, true) then
        if dev.missing then
            reply = "org.freedesktop.DBus.Error.UnknownObject\n__EXIT:1"
        elseif cmd:find('"Connected"', 1, true) then
            reply = "variant boolean " .. tostring(dev.connected) .. "\n__EXIT:0"
        else
            assert(cmd:find('"UUIDs"', 1, true), cmd)
            reply = "0000110b-0000-1000-8000-00805f9b34fb\n__EXIT:0"
        end
    else
        assert(cmd:find("pactl", 1, true), cmd)
        state.probes = state.probes + 1
        for address, device in pairs(state.devices) do
            if device.sink then
                lines[#lines + 1] = "1 bluez_sink." .. address:gsub(":", "_") .. ".a2dp_sink driver s16le 2ch 44100Hz SUSPENDED"
            end
        end
    end
    return {close = noop, read = function() return reply end, lines = function()
        local i = 0
        return function() i = i + 1; return lines[i] end
    end}
end

local function advance(until_time)
    local steps = 0
    while queue[1] and queue[1].at <= until_time do
        local event = table.remove(queue, 1)
        clock = event.at
        event.run()
        steps = steps + 1
        assert(steps <= 40, "unexpected number of callbacks")
    end
    clock = until_time
end

local version = arg[2] or "v6"
assert(version == "installed" or version == "v5" or version == "v6")
local function wake(was_playing)
    plugin._paused_by_suspend, plugin._media_was_playing = true, was_playing
    plugin.media_sync = {resume = function() state.resumes = state.resumes + 1 end}
    plugin:onResume()
end

local function menu(index)
    ui.buildBluetoothMenu(plugin)[index].callback()
end

local function assertTransport(ordinary, profile)
    local connects, profiles = 0, 0
    for _, request in ipairs(state.commands) do
        assert(request.address == saved)
        if request.profile then profiles = profiles + 1 else connects = connects + 1 end
    end
    assert(connects == ordinary, "unexpected ordinary Connect count: " .. connects)
    assert(profiles == profile, "unexpected ConnectProfile count: " .. profiles)
end

local function check(label, action, expected, powered)
    setup()
    bt.powerOn = function()
        state.power_count = state.power_count + 1
        state.powered = true
        return true
    end
    action()
    advance(math.max(clock, 2))
    assertTransport(expected, 0)
    assert(state.powered == powered and state.resumes == 0 and state.disconnects == 0)
    print(("%s %s | Connect=%d | ConnectProfile=0 | radio=%s | narration resumes=%d")
        :format(version, label, expected, tostring(state.powered), state.resumes))
end

local restored = version == "v5" and 0 or 1
check("reader entry", function() bt:restoreSavedDevice(plugin) end, 1, true)
check("active wake waits for route", function() wake(true) end, 1, true)
check("manually paused wake", function() state.powered = false; wake(false) end, restored, true)
check("enable auto preference", function()
    settings.bt_auto_enable_readalong = false
    plugin:holdReadAlongBluetooth(true)
    state.powered = false
    menu(2)
    assert(settings.bt_auto_enable_readalong)
end, restored, true)
check("manual On with auto enabled", function()
    plugin:holdReadAlongBluetooth(true)
    state.powered = false
    menu(1)
end, restored, true)
check("manual On with auto disabled", function()
    plugin:holdReadAlongBluetooth(true)
    settings.bt_auto_enable_readalong, state.powered = false, false
    menu(1)
end, 0, true)
check("paused wake and entry with auto disabled", function()
    settings.bt_auto_enable_readalong, state.powered = false, false
    wake(false)
    bt:restoreSavedDevice(plugin)
end, 0, false)
check("Off cancels queued restore", function()
    wake(false)
    menu(1)
    assert(settings.bt_device_addr == saved)
end, 0, false)
check("wake sees a usable route after manual pause", function()
    state.devices[saved].connected, state.devices[saved].sink = true, true
    wake(false)
end, 0, true)
check("wake sees an existing link without a route", function()
    state.devices[saved].connected = true
    wake(false)
    advance(16)
end, 0, true)
check("cold wake without a saved headset", function()
    settings.bt_device_addr, state.powered = nil, false
    wake(false)
end, 0, true)

if version ~= "v6" then return end

setup()
state.powered = false
bt.powerOn = function(_, yield)
    state.power_count = state.power_count + 1
    yield(0.5)
    state.powered = true
    return true
end
wake(false)
advance(0.2)
local active = assert(bt._restore_request)
menu(1)
advance(2)
assert(bt._restore_request == active and state.power_count == 1)
assertTransport(1, 0)
menu(1)
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
assert(not bt._restore_request and not state.powered and state.disconnects == 0 and state.resumes == 0)
assertTransport(1, 0)
print("v6 manual On joins cold wake | one power operation and one ordinary Connect | Off cancels the wait")

setup()
state.powered = false
state.devices[saved].connect_reply = "Error org.bluez.Error.Failed: rejected\n__EXIT:1"
bt.powerOn = function(_, yield)
    yield(0.5)
    state.powered = true
    return true
end
wake(false)
advance(0.2)
menu(1)
advance(3)
assert(not bt._restore_request and state.powered and state.resumes == 0)
assertTransport(1, 0)
print("v6 manual On shares a rejected wake Connect | no second Connect and radio stays on")

setup()
settings.bt_auto_enable_readalong = false
ui.btQuickConnect(plugin, state.devices[saved])
advance(0.5)
local manual = assert(bt._restore_request)
local grant = assert(manual.manual).action
assertTransport(0, 1)
menu(2)
wake(false)
advance(2)
assert(bt._restore_request == manual and manual.manual.action == grant)
assertTransport(0, 1)
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(3)
assert(not bt._restore_request and state.resumes == 0 and state.disconnects == 0)
print("v6 enable auto and paused wake preserve the explicit request and its grant | one ConnectProfile from selection")
