local root = assert(arg[1]) .. "/"
local saved, other = "12:34:56:78:9A:BC", "22:34:56:78:9A:BC"
local busy = "Error org.bluez.Error.Failed: br-connection-busy\n__EXIT:1"
local rejected = "Error org.bluez.Error.NotSupported: profile unavailable\n__EXIT:1"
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
    state = {resumes = 0, starts = 0, probes = 0, disconnects = 0, powered = true, devices = {}, commands = {}}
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

local function selectForPlayback(address)
    plugin:_startReaderAudiobook(function() state.starts = state.starts + 1 end, true)
    advance(clock)
    local picker = visible
    local pending = assert(plugin._audiobook_pending_start)
    for _, row in ipairs(picker.item_table) do
        if row.device and row.device.address == address then
            picker:onMenuSelect(row)
            assert(plugin._audiobook_pending_start == pending)
            return pending
        end
    end
    error("missing picker row")
end

local function wake()
    plugin._paused_by_suspend, plugin._media_was_playing = true, true
    plugin.media_sync = {resume = function() state.resumes = state.resumes + 1 end}
    plugin:onResume()
end


local version = assert(arg[2])
local function ordinaryConnects()
    local count = 0
    for _, request in ipairs(state.commands) do
        assert(request.address == saved and not request.profile)
        count = count + 1
    end
    return count
end

for _, action in ipairs({"reader entry", "active wake", "paused wake", "enable auto preference", "turn Bluetooth on"}) do
    setup()
    bt.powerOn = function() state.powered = true; return true end
    bt.powerOnReadAlong = function(_, active, done)
        assert(active())
        state.powered = true
        done(true)
    end
    if action == "reader entry" then
        bt:restoreSavedDevice(plugin)
    elseif action == "active wake" then
        wake()
    elseif action == "paused wake" then
        plugin._paused_by_suspend, plugin._media_was_playing = true, false
        plugin:onResume()
    elseif action == "enable auto preference" then
        settings.bt_auto_enable_readalong = false
        ui.buildBluetoothMenu(plugin)[2].callback()
        assert(settings.bt_auto_enable_readalong)
    else
        state.powered = false
        ui.buildBluetoothMenu(plugin)[1].callback()
    end
    advance(2)
    local sent = ordinaryConnects()
    local expected = (version ~= "v5" or action == "reader entry" or action == "active wake") and 1 or 0
    assert(sent == expected, action .. ": unexpected Connect count " .. sent)
    assert(state.powered)
    print(("%s %s: ordinary Connect=%d; radio on; playback starts=%d")
        :format(version, action, sent, state.starts))
end

setup()
ui.buildBluetoothMenu(plugin)[1].callback()
assert(not state.powered and not plugin:allowReadAlongBluetooth())
bt.powerOn = function() return false end
ui.buildBluetoothMenu(plugin)[1].callback()
advance(1)
assert(not state.powered and #state.commands == 0)
local grant = plugin:allowReadAlongBluetooth()
bt.powerOn = function() state.powered = true; return true end
plugin._paused_by_suspend, plugin._media_was_playing = true, false
plugin:onResume()
advance(3)
print(("%s failed manual On after Off: permission=%s; next paused wake radio=%s; ordinary Connect=%d; narration starts=%d")
    :format(version, tostring(grant), tostring(state.powered), ordinaryConnects(), state.starts))
assert(not grant)
assert(not state.powered)
assert(#state.commands == 0)
