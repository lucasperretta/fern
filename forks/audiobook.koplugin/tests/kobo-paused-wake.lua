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

local version = arg[2] or "v6"
local mode = arg[3] or "ready"
assert(version == "installed" or version == "v5" or version == "v6")
assert(mode == "ready" or mode == "off" or mode == "timeout" or mode == "suspend")
if App._cancelBluetoothWork then bind(App._cancelBluetoothWork, "UIManager", UI) end

setup()
Device.isTouchDevice = function() return true end
local dev = state.devices[saved]
dev.name = "AirPods Max"
dev.connected, dev.sink = true, true
bt.powerOn = function() return true end

local playback = {playing = true, position = 27}
plugin.media_sync = {
    isPlaying = function() return playback.playing end,
    isPaused = function() return not playback.playing end,
    pause = function() playback.playing = false end,
    resume = function() state.resumes = state.resumes + 1 end,
    media_engine = {releasePausedPulse = function()
        state.released = (state.released or 0) + 1
    end},
}
local pointer = "/body/DocFragment[2]/body/p[7]/span/text().1"
local selected = {text = "The selected sentence.", pos0 = pointer}
plugin.ui.document.file = "example.epub"
plugin.ui.document.getWordFromPosition = function()
    return {word = selected.text, pos0 = pointer, pos1 = pointer,
        sbox = {contains = function() return true end}}
end
plugin.ui.view = {screenToPageTransform = function(_, pos) return pos end}
plugin.ui.registerTouchZones = function(self, zones) self.tap = zones[1].handler end
plugin._hasMediaOverlays = function() return true end
local matches = {}
plugin._startSmilPlaybackFromSelection = function(_, path, selection, allow_resume)
    assert(path == "example.epub" and selection.tapped_word and selection.pos0 == pointer
        and selection.text == selected.text and allow_resume == false)
    matches[#matches + 1] = selection
end
settings.double_tap_aligned_play = true
plugin:onReaderReady()
plugin.media_sync:pause()
plugin:onSuspend()
assert(not playback.playing and playback.position == 27)
if version ~= "installed" then assert(state.released == 1) end
dev.connected, dev.sink = false, false
advance(1)
plugin:onResume()
advance(2)
assert(state.resumes == 0 and #matches == 0 and playback.position == 27)
local wake_connects = version == "v5" and 0 or 1
assert(#state.commands == wake_connects)
if wake_connects == 1 then
    assert(state.commands[1].address == saved and not state.commands[1].profile)
end

assert(plugin.ui.tap({pos = {x = 4, y = 8}}))
advance(2)
local pending, picker = assert(plugin._audiobook_pending_start), assert(visible)
-- The picker sorts by connection, pairing, then name: select the saved pair by address.
local saved_row
for _, row in ipairs(picker.item_table) do
    if row.device and row.device.address == saved then saved_row = row end
end
picker:onMenuSelect(assert(saved_row))
assert(plugin._audiobook_pending_start == pending)
advance(3)
assert(#state.commands == (version == "v5" and 1 or wake_connects))
assert(state.resumes == 0 and #matches == 0)
dev.connected = true
advance(12)
assert(#matches == 0 and state.resumes == 0)
if mode == "off" then
    ui.buildBluetoothMenu(plugin)[1].callback()
    assert(not state.powered and settings.bt_device_addr == saved)
elseif mode == "suspend" then
    plugin:onSuspend()
elseif mode == "timeout" then
    advance(17)
    assert(not bt._restore_request)
end
dev.sink = true
advance(20)

local expect = mode == "ready" and 1 or 0
assert(#matches == expect and state.resumes == 0)
local ordinary_connects, profiles = 0, 0
for _, request in ipairs(state.commands) do
    assert(request.address == saved)
    if request.profile then
        assert(request.at > 2, "profile requested before the explicit picker selection")
        profiles = profiles + 1
    else
        ordinary_connects = ordinary_connects + 1
    end
end
assert(ordinary_connects == wake_connects)
assert(profiles == (version == "installed" and 0 or 1))
-- Only v5's direct explicit connection owns the link. v6 joined the wake's ordinary attempt.
assert(state.disconnects == ((version == "v5" and mode ~= "ready") and 1 or 0))
print(("%s %s | ordinary Connect=%d | explicit ConnectProfile=%d | exact sentence starts=%d | wake resumes=%d | cleanup Disconnect=%d")
    :format(version, mode, ordinary_connects, profiles, #matches, state.resumes, state.disconnects))
