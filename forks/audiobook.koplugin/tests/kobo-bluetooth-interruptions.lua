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
bind(App._startReaderAudiobook, "InfoMessage", widget)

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

for _, ordinary_reply in ipairs({"__EXIT:0", busy}) do
    for _, outcome in ipairs({"profile", "route first", "off", "suspend", "deadline", "profile timeout"}) do
        setup()
        local dev = state.devices[saved]
        dev.connect_reply, dev.missing, dev.sink = ordinary_reply, true, true
        bt:restoreSavedDevice(plugin)
        advance(1)
        assert(#state.commands == 0)
        dev.missing = false
        advance(1.2)
        assert(#state.commands == 1 and not state.commands[1].profile)
        advance(outcome == "deadline" and 12 or 1.3)
        local pending = selectForPlayback(saved)
        dev.sink = false
        local joined_at = clock
        advance(joined_at + 0.5)
        dev.connected = true
        if outcome == "route first" then
            dev.sink = true
        elseif outcome == "off" then
            ui.buildBluetoothMenu(plugin)[1].callback()
            dev.sink = true
        elseif outcome == "suspend" then
            plugin:onSuspend()
            dev.sink = true
        elseif outcome == "profile" or outcome == "profile timeout" then
            dev.profile_reply = ordinary_reply == busy and rejected or busy
            advance(6.3)
            assert(#state.commands == 2 and state.commands[2].profile and state.commands[2].address == saved)
            assert(plugin._audiobook_pending_start == pending and state.starts == 0)
            if outcome == "profile" then dev.sink = true end
        end
        advance(14.2)
        local played = outcome == "route first" or outcome == "profile"
        assert(state.starts == (played and 1 or 0), outcome)
        assert(not bt._restore_request, "original deadline extended")
        local promoted = outcome == "profile" or outcome == "profile timeout"
        assert(#state.commands == (promoted and 2 or 1), outcome)
        assert(state.disconnects == 0, "manual join claimed the automatic link")
    end
end
print("PASS queued Play across delayed BlueZ, busy, stale sink, route arrival, Off, suspend and the original deadline")

for _, route_arrives in ipairs({true, false}) do
    setup()
    local dev = state.devices[saved]
    dev.connected, dev.profile_reply, dev.connect_reply = true, rejected, rejected
    local pending = selectForPlayback(saved)
    advance(4)
    assert(#state.commands == 1 and state.commands[1].profile)
    assert(bt._restore_request and plugin._audiobook_pending_start == pending and state.starts == 0)
    dev.sink = route_arrives
    local deadline = state.commands[1].at - 3 + 14
    advance(deadline - 0.1)
    if not route_arrives then assert(bt._restore_request) end
    advance(deadline + 0.1)
    assert(not bt._restore_request and state.starts == (route_arrives and 1 or 0))
    dev.sink = true
    advance(16)
    assert(#state.commands == 1 and state.disconnects == 0)
    assert(state.starts == (route_arrives and 1 or 0))
end
print("PASS rejected profile on an existing link waits for the queued Play within the original deadline")

setup()
wake()
advance(0.2)
local shared = assert(bt._restore_request)
selectForPlayback(saved)
advance(0.7)
assert(bt._restore_request == shared)
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
assert(state.resumes == 0 and state.starts == 1 and #state.commands == 1)
print("PASS explicit Play supersedes active wake and keeps the shared reconnect")

setup()
package.loaded["ui/event"] = {}
package.loaded["ffi/util"].runInSubProcess = function() error("unexpected audio process") end
local engine = dofile(root .. "mediaengine.lua"):new{}
engine.plugin = plugin
engine.commandExists = function() return false end
engine.backend_cmd = "ffmpeg"
engine.current_path = "track.m4b"
local message
engine._on_fail = function(reason) message = reason end
assert(engine:_playFfmpegPipe(1) == false)
advance(2)
assert(message == "Reconnecting headphones. Try Play again once connected.")
assert(#state.commands == 1 and not state.commands[1].profile and state.commands[1].address == saved)
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
assert(#state.commands == 1 and not bt._restore_request)
print("PASS media fallback reconnects the saved device with ordinary Connect")

setup()
bt:restoreSavedDevice(plugin)
advance(0.2)
state.devices[saved].connected = true
selectForPlayback(other)
advance(0.8)
assert(#state.commands == 2 and state.commands[2].profile and state.commands[2].address == other)
assert(not bt:restoreReadAlongBluetooth(plugin, nil, nil, true))
state.devices[saved].sink = true
advance(2)
assert(state.starts == 0)
state.devices[other].connected, state.devices[other].sink = true, true
advance(16)
assert(state.starts == 1 and state.disconnects == 0 and #state.commands == 2)
assert(settings.bt_device_addr == other)
print("PASS a different explicit target rejects automatic takeover and ignores the old headset route")

for _, manual in ipairs({false, true}) do
    setup()
    wake()
    advance(0.2)
    local marker = assert(plugin._bt_wake_request)
    if manual then
        ui.btQuickConnect(plugin, state.devices[saved])
        advance(0.6)
        assert(bt._restore_request.manual)
    end
    plugin:onResume()
    assert(plugin._bt_wake_request == marker)
    ui.buildBluetoothMenu(plugin)[2].callback()
    assert(not plugin._bt_wake_request)
    state.devices[saved].connected = true
    advance(5.5)
    assert(#state.commands == (manual and 2 or 1))
    state.devices[saved].sink = true
    plugin:onResume()
    advance(16)
    assert(state.resumes == 0 and not bt._restore_request and not plugin._bt_wake_request)
end

setup()
wake()
advance(0.2)
ui.btQuickConnect(plugin, state.devices[saved])
advance(0.6)
plugin:onResume()
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
assert(state.resumes == 1 and #state.commands == 1 and not plugin._bt_wake_request)

setup()
local tts_starts = 0
plugin._powerOffBluetoothForSleep = noop
plugin.tts_engine = { forceKillAll = noop }
plugin.sync_controller = {
    parsed_data = {}, reading_sentence_idx = 27,
    state = "playing", STATE = { PLAYING = "playing", PAUSED = "paused" },
    isPlaying = function(self) return self.state == "playing" end,
    isPaused = function(self) return self.state == "paused" end,
    readNextSentence = function() tts_starts = tts_starts + 1 end,
}
plugin:onSuspend()
state.devices[saved].connected, state.devices[saved].sink = true, true
plugin:onResume()
advance(0.2)
assert(plugin._bt_wake_request and not bt._restore_request)
ui.buildBluetoothMenu(plugin)[2].callback()
advance(3)
assert(not plugin._bt_wake_request and tts_starts == 0)
print("PASS repeated wake preserves a shared resume, and disabling auto cancels resume while manual Connect continues")

-- These cases keep the radio on through sleep, as while charging (the MTK Kobo
-- then skips the kernel sleep). tests/kobo-sleep-bluetooth.lua covers the
-- radio going off for sleep.
Device.isMTK = function() return true end
Device.powerd = {isCharging = function() return true end}
for _, menu_state in ipairs({"open", "closed", "reopened", "submenu"}) do
    setup()
    local dev = state.devices[saved]
    dev.connected, dev.sink = true, true
    local menu = ui.buildBluetoothMenu(plugin)
    local paints = 0
    local touchmenu = {item_table = menu, updateItems = function() paints = paints + 1 end}
    menu_widget = {touchmenu}
    plugin:onSuspend()
    local probes = state.probes
    advance(4)
    assert(state.probes == probes and #queue == 0)
    dev.connected = false
    if menu_state == "closed" then
        menu_widget = nil
    elseif menu_state == "reopened" then
        touchmenu.item_table = ui.buildBluetoothMenu(plugin)
    elseif menu_state == "submenu" then
        touchmenu.item_table, touchmenu.item_table_stack = {}, {menu}
    end
    probes = state.probes
    plugin:onResume()
    plugin:onResume()
    assert(state.probes == probes + (menu_state == "open" and 1 or 0))
    assert(paints == (menu_state == "open" and 1 or 0))
    if menu_state == "submenu" then
        touchmenu.item_table = table.remove(touchmenu.item_table_stack)
        touchmenu.item_table = touchmenu.item_table.refresh_func()
    end
    if menu_state ~= "closed" then
        assert(not touchmenu.item_table[4].checked_func())
        dev.connected = true
        advance(7.1)
        assert(touchmenu.item_table[4].checked_func() and #queue == 1)
    end
    menu_widget = nil
    advance(11)
    if menu_state == "closed" then
        assert(bt._restore_request and #queue == 1)
        assert(#state.commands == 1 and not state.commands[1].profile)
        advance(20)
        assert(not bt._restore_request and #state.commands == 1)
    end
    assert(#queue == 0 and not plugin._bt_menu_refreshes)
end
print("PASS suspended menu polls resume once and stop on close, including submenu and reopen")
