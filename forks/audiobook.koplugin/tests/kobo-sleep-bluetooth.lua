-- Sleep and wake with Bluetooth headphones on the Libra Colour path.
-- Run: luajit tests/kobo-sleep-bluetooth.lua "$PWD"
--
-- Models what the device logs showed: after a kernel sleep with the headset
-- linked, BlueZ still says Connected and PulseAudio still lists the stereo
-- sink, but the link carries no audio ("stale"). Audio resumed into that
-- route is lost. Powering the radio off clears the link and the sink, as the
-- real driver does. Covers:
--   * the radio goes off for sleep whenever it is up (hci0 decides, not
--     BlueZ's Powered), except while charging, whatever the read-along
--     settings: the kernel's suspend hook would otherwise switch the
--     Bluetooth function off behind BlueZ. Without PulseAudio, the plugin
--     does btmanager's driver write itself, keeping bluetoothd;
--   * the wake turns it back on: the wake reconnect when it is on, otherwise
--     a plain power-on with no Connect, after the wake screen draws; after a
--     Disconnect too, but never after Bluetooth turned off by hand;
--   * a failed power-off at sleep is retried at wake before any Bluetooth
--     traffic; if it fails again, no reconnect and no resume;
--   * unplugged while asleep on the charger: the radio goes off before the
--     kernel sleep that follows;
--   * the wake logs its route result;
--   * a wake without the headphones ends read-along with the position
--     saved; a returning headset, a Play or a newer sleep keeps it;
--   * the sleep timer's "put device to sleep" takes the full sleep path;
--   * a rotation just before sleep cannot restart audio during sleep;
--   * a sleep, pause, or close in the wake window cancels the pending
--     sentence restart;
--   * the headset button node is closed for sleep and stays ours.
-- Host stubs only: this proves the plugin's decisions, not the radio.
local root = assert(arg[1]) .. "/"
local saved = "12:34:56:78:9A:BC"
local noop = function() end
local clock, queue, visible, settings, state, bt, plugin, playback
local logs = {}
local Input = { event_map = {}, event_map_adapter = {}, opened_devices = {}, next_fd = 10 }
function Input:open(path)
    self.next_fd = self.next_fd + 1
    self.opened_devices[path] = self.next_fd
    state.opens = state.opens + 1
    return self.next_fd
end
function Input:close(path)
    if self.opened_devices[path] then state.closes = state.closes + 1 end
    self.opened_devices[path] = nil
end
function Input:isEvKeyPress(ev) return ev.value == 1 end
local Device = {
    model = "Kobo_monza", input = Input,
    isKobo = function() return true end,
    isAndroid = function() return false end,
    isKindle = function() return false end,
    isMTK = function() return true end,
    powerd = { isCharging = function() return state.charging end },
    suspend = function() state.device_suspends = state.device_suspends + 1 end,
}
local UI = {
    event_handlers = {},
    scheduleIn = function(_, delay, fn)
        local event = { at = clock + delay, run = fn }
        for i, pending in ipairs(queue) do
            if pending.at > event.at then
                table.insert(queue, i, event)
                return
            end
        end
        queue[#queue + 1] = event
    end,
    unschedule = function(_, fn)
        for i = #queue, 1, -1 do
            if queue[i].run == fn then table.remove(queue, i) end
        end
    end,
    tickAfterNext = function(self, fn) self:scheduleIn(0, fn) end,
    nextTick = function(self, fn) self:scheduleIn(0, fn) end,
    suspend = function() state.ui_suspends = state.ui_suspends + 1 end,
    show = function(_, widget) visible = widget end,
    close = function(_, widget)
        if visible == widget then visible = nil end
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    forceRePaint = noop,
    setDirty = noop,
}
local widget = { new = function(_, options) return options end }
package.loaded.device = Device
package.loaded.logger = setmetatable({ warn = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    logs[#logs + 1] = table.concat(parts, " ")
end }, { __index = function() return noop end })
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, options) return options end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = { now = function() return clock end, s = function(seconds) return seconds end }
package.loaded["ui/widget/infomessage"] = widget
package.loaded["ui/widget/menu"] = widget
-- The driver node, for the path without PulseAudio: 0 unregisters hci0 (unless
-- a case makes it linger), 1 registers it.
package.loaded["ffi/util"] = { template = function(s, v) return (s:gsub("%%1", v)) end,
    writeToSysfs = function(value, path)
        assert(path == "/dev/wmtBluetooth", path)
        state.writes[#state.writes + 1] = value
        if value == "0" then
            if state.hci0_lingers then return true end
            state.powered, state.hci0 = false, nil
            state.dev.connected, state.dev.sink, state.dev.stale = false, false, false
        else
            state.powered, state.hci0 = true, true
        end
        return true
    end,
    usleep = function() state.usleeps = state.usleeps + 1 end,
}

local App = dofile(root .. "main.lua")
local Media = dofile(root .. "btmediacontrol.lua")
local function bind(fn, key, value)
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if name == key then debug.setupvalue(fn, i, value); return end
        if not name then break end
    end
    error("missing test binding: " .. key)
end
bind(App.onSuspend, "Device", Device)
bind(App._resumeAfterSuspend, "UIManager", UI)
bind(App._endReadAlongAfterWake, "InfoMessage", widget)
bind(App._powerOffRadio, "BtMediaControl", Media)
if App._cancelBluetoothWork then bind(App._cancelBluetoothWork, "UIManager", UI) end
bind(App._startReaderAudiobook, "BtUI", {
    showPlaybackDevicePicker = function() state.pickers = state.pickers + 1; return {} end,
    closeHeadphonePicker = function() return false end,
    stopWatcher = noop,
})

os.execute = function(cmd)
    assert(cmd == "test -c /dev/wmtBluetooth"
        or cmd == "test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl"
        or cmd == "test -x /usr/bin/paplay && test -f /drivers/mt8113t-ntx/mt66xx/wmt_cdev_bt_bluez.ko", cmd)
    return 0
end

local function headset() return state.dev end
local function reader(lines)
    return { close = noop, read = function() return table.concat(lines, "\n") end, lines = function()
        local i = 0
        return function() i = i + 1; return lines[i] end
    end }
end
io.popen = function(cmd)
    if cmd:find("/sys/class/input", 1, true) then
        -- The headset's button node exists only while the link is up.
        local dev = headset()
        return reader((dev.connected and state.powered) and { "/sys/class/input/event4 Test Headset (AVRCP)" } or {})
    end
    if cmd:find("/proc/bus/input/devices", 1, true) then return reader({}) end
    local path = cmd:match("dev_(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
    local dev = headset()
    if path then assert(path:gsub("_", ":") == dev.address, cmd) end
    local reply = "__EXIT:0"
    if cmd:find(".Connect", 1, true) then
        local profile = cmd:find(".ConnectProfile", 1, true) ~= nil
        table.insert(state.commands, { profile = profile, at = clock })
        if state.powered and dev.available then
            -- The headset links after a second, PulseAudio adds its sink later.
            UI:scheduleIn(1, function() if state.powered then dev.connected = true end end)
            UI:scheduleIn(3, function() if state.powered and dev.connected then dev.sink = true end end)
        end
    elseif cmd:find(".Get", 1, true) then
        if cmd:find('"Connected"', 1, true) then
            reply = "variant boolean " .. tostring(state.powered and dev.connected) .. "\n__EXIT:0"
        else
            assert(cmd:find('"UUIDs"', 1, true), cmd)
            reply = "0000110b-0000-1000-8000-00805f9b34fb\n__EXIT:0"
        end
    else
        assert(cmd:find("pactl", 1, true), cmd)
        local lines = {}
        if state.powered and dev.sink then
            lines[1] = "1 bluez_sink." .. dev.address:gsub(":", "_") .. ".a2dp_sink module-bluez5-device.c s16le 2ch 44100Hz SUSPENDED"
        end
        return reader(lines)
    end
    return { close = noop, read = function() return reply end, lines = function() return noop end }
end

-- The adapter node in sysfs. By default it follows nothing, so BlueZ's
-- Powered decides; a case sets state.hci0 to model hci0 with a slow bluetoothd.
local real_open = io.open
io.open = function(path, mode)
    if path == "/sys/class/bluetooth/hci0/uevent" then
        return state.hci0 and { close = noop } or nil
    end
    return real_open(path, mode)
end

local function advance(seconds)
    local until_time = clock + seconds
    local steps = 0
    while queue[1] and queue[1].at <= until_time do
        local event = table.remove(queue, 1)
        clock = event.at
        event.run()
        steps = steps + 1
        assert(steps <= 200, "unexpected number of callbacks")
    end
    clock = until_time
end

local function hasLog(pattern)
    for _, line in ipairs(logs) do
        if line:find(pattern) then return true end
    end
    return false
end

-- A read-along session of the open book with the saved headset linked.
local function setup(opts)
    opts = opts or {}
    clock, queue, visible, logs = 0, {}, nil, {}
    settings = { bt_auto_enable_readalong = opts.auto ~= false, bt_device_addr = saved }
    state = {
        powered = true, charging = opts.charging, power_offs = 0, power_ons = 0, commands = {},
        hci0 = opts.hci0, native = opts.native ~= false, off_fails = opts.off_fails,
        hci0_lingers = opts.hci0_lingers, writes = {}, usleeps = 0,
        resumes = 0, stale_resumes = 0, stops = 0, saved_positions = 0,
        opens = 0, closes = 0, ui_suspends = 0, device_suspends = 0, pickers = 0,
        dev = { address = saved, connected = true, sink = true, available = true },
    }
    Input.opened_devices = {}
    bt = dofile(root .. "btmanager.lua")
    bind(bt.powerOn, "bt_stack", "bluez")
    bt.isPowered = function() return state.powered end
    bt.hasNativePulse = function() return state.native end
    bt.powerOff = function()
        state.power_offs = state.power_offs + 1
        if state.off_fails then return false end
        state.powered, state.hci0 = false, nil
        state.dev.connected, state.dev.sink, state.dev.stale = false, false, false
        return true
    end
    bt.powerOn = function()
        state.power_ons = state.power_ons + 1
        state.powered = true
        return true
    end
    bt.disconnect = function() return true end
    local document = { file = "example.epub" }
    plugin = setmetatable({ _init_ok = true, bt_manager = bt, ui = { document = document },
        _smil_doc_path = "example.epub" }, { __index = App })
    function plugin:getSetting(key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end
    function plugin:setSetting(key, value) settings[key] = value end
    function plugin:_savePosition() state.saved_positions = state.saved_positions + 1 end
    playback = { state = "playing" }
    local engine = { current_path = "/narration.mp3", getPosition = function() return 42 end,
        releasePausedPulse = noop }
    plugin.media_sync = {
        overlay_mode = true, STATE = { PLAYING = "playing", PAUSED = "paused", STOPPED = "stopped" },
        media_engine = engine,
        isPlaying = function() return playback.state == "playing" end,
        isPaused = function() return playback.state == "paused" end,
        pause = function() if playback.state == "playing" then playback.state = "paused" end end,
        resume = function()
            state.resumes = state.resumes + 1
            if state.dev.stale then state.stale_resumes = state.stale_resumes + 1 end
            playback.state = "playing"
        end,
        stop = function() state.stops = state.stops + 1; playback.state = "stopped" end,
    }
    setmetatable(plugin.media_sync, { __index = function(t, k)
        if k == "state" then return playback.state end
    end })
    -- manual_off: Bluetooth turned off by hand; hold: the origin of the hold.
    plugin:holdReadAlongBluetooth((opts.manual_off or opts.hold) and true or false, opts.hold)
    if opts.paused then playback.state = "paused" end
    -- The headset's buttons are listened to while the session runs.
    Media._avrcp_evdev_path, Media._evdev_active, Media._evdev_opened_by_us = nil, false, false
    Media.start(plugin)
    assert(Media._evdev_opened_by_us and state.opens == 1, "button node opened by the plugin")
    Media.start(plugin)
    assert(Media._evdev_opened_by_us and state.opens == 1, "a second start keeps the node ours")
end

-- The kernel sleep: a link that survives it is stale.
local function kernelSleep(seconds)
    if state.powered and state.dev.connected then state.dev.stale = true end
    advance(seconds or 300)
end

local function resultLine(name)
    print(("PASS %s | radio off=%d on=%d | Connect=%d | resumes=%d (stale %d) | stops=%d")
        :format(name, state.power_offs, state.power_ons, #state.commands, state.resumes,
            state.stale_resumes, state.stops))
end

-- 1. The repro: playing at sleep, the same headset on wake.
setup()
plugin:onSuspend()
assert(playback.state == "paused")
assert(state.power_offs == 1 and not state.powered, "radio goes off for sleep")
assert(state.closes == 1 and not Media._evdev_active, "button node closed before the radio goes off")
kernelSleep()
plugin:onResume()
advance(1)
assert(state.resumes == 0, "no resume before a fresh route")
advance(20)
assert(state.power_ons == 1 and #state.commands == 1 and not state.commands[1].profile,
    "one power-on and one ordinary Connect")
assert(state.resumes == 1 and state.stale_resumes == 0, "resumed once, into the fresh route")
assert(hasLog("wake Bluetooth route ok"), "wake result logged")
assert(state.stops == 0 and plugin._wake_readalong == nil)
assert(Media._evdev_active and Media._evdev_opened_by_us and state.opens == 2,
    "the new button node is opened by the plugin")
resultLine("stale link after sleep: radio cycled, one Connect, resume into the fresh route")

-- 2. Paused at sleep: no resume, the route comes back, read-along stays.
setup({ paused = true })
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(20)
assert(state.power_offs == 1 and #state.commands == 1 and state.dev.sink)
assert(state.resumes == 0 and state.stops == 0 and playback.state == "paused")
assert(Media._evdev_active and state.opens == 2, "buttons work after wake while paused")
resultLine("paused at sleep: route restored, stays paused")

-- 2b. The saved AirPods play on another device at wake (airpodsstate.lua says
-- "busy"): no Connect, the radio stays on, and read-along ends with the usual
-- notice, as when the headphones can't be reached (the maintainer's choice).
-- Play, explicit, takes them later (tests/kobo-airpods-in-use.lua).
for _, was_paused in ipairs({ false, true }) do
    setup({ paused = was_paused })
    local gates = 0
    bind(bt.cancelReadAlongBluetooth, "airpods_state", {
        gate = function(request)
            gates = gates + 1
            request.airpods = "busy"
            return "busy"
        end,
        cancel = noop, skip = noop,
    })
    plugin:onSuspend()
    kernelSleep()
    plugin:onResume()
    advance(30)
    assert(gates == 1 and #state.commands == 0, "no Connect while the headphones are in use elsewhere")
    assert(state.powered and state.power_ons == 1, "the radio is back on")
    assert(state.resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
    assert(visible ~= nil, "the usual notice")
    assert(plugin._wake_readalong == nil and plugin._bt_wake_request == nil and bt._restore_request == nil)
    assert(plugin._media_was_playing == nil, "no resume owed later")
    assert(hasLog("left alone: headphones in use elsewhere"))
    resultLine("AirPods in use elsewhere at wake" .. (was_paused and " (paused)" or " (playing)")
        .. ": no Connect, read-along off")
end

-- 3. Charging: MTK skips the kernel sleep, the radio and link stay.
setup({ charging = true })
plugin:onSuspend()
assert(state.power_offs == 0 and state.powered and state.closes == 0)
advance(300)
plugin:onResume()
advance(20)
assert(state.power_ons == 0 and #state.commands == 0 and state.resumes == 1 and state.stops == 0)
resultLine("charging: radio left on, live route resumes")

-- 3b. Asleep on the charger, then unplugged. Stock goes back to sleep without
-- a new Suspend event, so the unplug turns the radio off before the kernel
-- sleep that follows.
setup({ charging = true })
state.charging = false
assert(not plugin:onNotCharging() and state.power_offs == 0, "an unplug while awake changes nothing")
state.charging = true
plugin:onSuspend()
assert(state.power_offs == 0 and state.powered)
advance(60)
state.charging = false
assert(not plugin:onNotCharging(), "the event is not consumed")
assert(state.power_offs == 1 and not state.powered, "radio off after the unplug")
assert(state.closes == 1 and not Media._evdev_active, "button node closed before the radio goes off")
plugin:onNotCharging()
assert(state.power_offs == 1, "a second unplug event changes nothing")
kernelSleep()
plugin:onResume()
advance(20)
assert(state.power_ons == 1 and #state.commands == 1 and not state.commands[1].profile,
    "one power-on and one ordinary Connect")
assert(state.resumes == 1 and state.stale_resumes == 0 and state.stops == 0, "resumed into the fresh route")
assert(Media._evdev_active and state.opens == 2, "buttons work after the wake")
resultLine("unplugged while asleep: radio off before the kernel sleep, fresh route on wake")

-- 4a. Automatic reconnect off: the radio still goes off for sleep, and the
-- wake turns it back on without connecting the headset. The link is gone, so
-- the one route check ends read-along instead of resuming into a dead link.
setup({ auto = false })
plugin:onSuspend()
assert(state.power_offs == 1 and not state.powered, "radio off for sleep with automatic reconnect off")
kernelSleep()
plugin:onResume()
assert(state.power_ons == 0, "the power-on waits for the wake screen to draw")
advance(20)
assert(state.power_ons == 1 and state.powered, "radio back on after the wake")
assert(#state.commands == 0, "no Connect: automatic reconnect stays off")
assert(state.resumes == 0 and state.stale_resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
assert(hasLog("Bluetooth back on after sleep: ok"))
resultLine("automatic reconnect off: radio cycled, no Connect, read-along off")

-- 4b. Bluetooth turned off by hand: no change at sleep or wake.
setup({ manual_off = true, paused = true })
state.powered = false
plugin:onSuspend()
advance(300)
plugin:onResume()
advance(20)
assert(state.power_offs == 0 and state.power_ons == 0 and #state.commands == 0)
assert(state.stops == 0 and state.resumes == 0)
resultLine("Bluetooth off by hand: no power-on at wake, session untouched")

-- 4a2. A sleep right after the wake withdraws the pending power-on.
setup({ auto = false, paused = true })
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(0.2)
plugin:onSuspend()
advance(20)
assert(state.power_ons == 0 and not state.powered, "no power-on behind the new sleep")
plugin:onResume()
advance(20)
assert(state.power_ons == 1 and state.powered, "the next wake turns the radio back on")
assert(#state.commands == 0)
resultLine("automatic reconnect off, sleep again at once: no power-on, back on at the next wake")

-- 4a3. The same without PulseAudio: the next wake writes the 1.
setup({ native = false, hci0 = true, auto = false, paused = true })
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(0.2)
plugin:onSuspend()
advance(20)
assert(#state.writes == 1 and not state.hci0, "no power-on behind the new sleep")
plugin:onResume()
advance(20)
assert(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the next wake writes the 1")
resultLine("no native PulseAudio, sleep again at once: back on at the next wake")

-- 4a4. Bluetooth turned off by hand in that window still wins: the carried
-- power-on meets the hold at the next wake.
setup({ auto = false, paused = true })
plugin:onSuspend()
assert(not plugin:bluetoothTurnedOffByUser(), "sleep is not an explicit Off")
kernelSleep()
plugin:onResume()
plugin:holdReadAlongBluetooth(true, "off")
assert(plugin:bluetoothTurnedOffByUser(), "Home recognizes an explicit Off")
advance(0.2)
plugin:onSuspend()
advance(20)
plugin:onResume()
advance(20)
assert(state.power_ons == 0 and not state.powered, "turned off by hand: stays off")
resultLine("off by hand before the wake's power-on: stays off after the next wake")

-- 4c. The saved headset disconnected in Fern: the radio stays up with the
-- reconnect held. Off for sleep, and back on at wake, still with no Connect.
setup({ hold = "disconnect", paused = true })
assert(not plugin:bluetoothTurnedOffByUser(), "Disconnect keeps the normal Home action")
plugin:onSuspend()
assert(state.power_offs == 1 and not state.powered, "radio off for sleep")
kernelSleep()
plugin:onResume()
advance(20)
assert(state.power_ons == 1 and state.powered, "a Disconnect doesn't leave Bluetooth off after the wake")
assert(#state.commands == 0 and not plugin:allowReadAlongBluetooth(), "no Connect: the hold stays")
assert(state.stops == 0 and state.resumes == 0)
resultLine("after a Disconnect: off for sleep, back on at wake, no Connect")

-- 4c2. Off by hand failed and the adapter is up: off for sleep, and it stays off.
setup({ manual_off = true, paused = true })
plugin:onSuspend()
assert(state.power_offs == 1 and not state.powered, "radio off for sleep")
kernelSleep()
plugin:onResume()
advance(20)
assert(state.power_ons == 0 and #state.commands == 0, "the user's off is kept after the wake")
resultLine("Bluetooth off by hand failed, adapter up: off for sleep, stays off")

-- 4d. hci0 is registered but bluetoothd doesn't answer: still off for sleep.
setup({ hci0 = true })
state.powered = false
plugin:onSuspend()
assert(state.power_offs == 1 and state.hci0 == nil, "hci0 decides, not BlueZ")
resultLine("hci0 up, BlueZ silent: off for sleep")

-- 4e. PulseAudio is gone, so btmanager would stop bluetoothd: the plugin
-- writes 0 to the driver itself, after the button node, and 1 after the wake.
setup({ native = false, hci0 = true, auto = false, paused = true })
plugin:onSuspend()
assert(state.power_offs == 0, "btmanager's powerOff is not used")
assert(#state.writes == 1 and state.writes[1] == "0" and state.hci0 == nil, "one driver write, hci0 gone")
assert(state.closes == 1, "button node closed first")
assert(hasLog("Bluetooth off for sleep: ok %(no PulseAudio%)"))
kernelSleep()
plugin:onResume()
assert(#state.writes == 1, "the power-on waits for the wake screen")
advance(20)
assert(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the driver write turns it back on")
assert(state.power_ons == 0 and #state.commands == 0)
resultLine("no native PulseAudio: driver write off for sleep, on at wake")

-- 4e1. The same with automatic reconnect on: the wake reconnect finds no
-- route without PulseAudio, so the driver write still turns the radio on.
setup({ native = false, hci0 = true })
plugin:onSuspend()
assert(#state.writes == 1 and state.writes[1] == "0" and state.hci0 == nil, "one driver write, hci0 gone")
kernelSleep()
plugin:onResume()
advance(30)
assert(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the driver write turns it back on")
assert(state.power_ons == 0 and #state.commands == 0, "no Connect")
assert(state.resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
assert(visible and visible.text:find("Read%-along is off"), "the read-along end message")
resultLine("no native PulseAudio, automatic reconnect on: on at wake, no Connect, read-along off")

-- 4e2. Without PulseAudio and hci0 lingers: bounded, and retried at wake.
setup({ native = false, hci0 = true, hci0_lingers = true, paused = true })
plugin:onSuspend()
assert(#state.writes == 1 and state.usleeps == 3 and state.hci0, "three 0.5 s waits, then it gives up")
assert(hasLog("Bluetooth off for sleep: failed %(no PulseAudio%)"))
kernelSleep()
plugin:onResume()
advance(20)
assert(#state.writes == 2 and state.writes[2] == "0", "retried once at wake, never powered on")
assert(#state.commands == 0 and state.resumes == 0)
resultLine("no native PulseAudio, hci0 lingers: bounded, retried at wake, no traffic")

-- 4f. The power-off fails at sleep and again at wake: logged, no power-on.
setup({ auto = false, off_fails = true, paused = true })
plugin:onSuspend()
assert(state.power_offs == 1 and state.powered, "one attempt")
assert(hasLog("Bluetooth off for sleep: failed"))
advance(300)
plugin:onResume()
advance(20)
assert(state.power_offs == 2, "retried once at wake")
assert(state.power_ons == 0, "no power-on for a radio that never went off")
assert(state.stops == 0, "the session is left as it was")
resultLine("power-off fails twice: logged, no change at wake")

-- 4g. The power-off fails at sleep: the kernel hook may have switched the
-- function off behind hci0. The wake turns the radio off again before any
-- Bluetooth traffic, then reconnects as after a clean sleep.
setup({ off_fails = true })
plugin:onSuspend()
assert(state.power_offs == 1 and state.powered and hasLog("Bluetooth off for sleep: failed"))
kernelSleep()
state.off_fails = false
plugin:onResume()
assert(state.power_offs == 2 and not state.powered and #state.commands == 0, "off again before any traffic")
advance(20)
assert(state.power_ons == 1 and #state.commands == 1, "then one power-on and one Connect")
assert(state.resumes == 1 and state.stale_resumes == 0, "resumed into the fresh route")
assert(hasLog("on the second try: ok"))
resultLine("power-off fails at sleep: off again at wake, then a clean reconnect")

-- 4h. It fails at wake too: no reconnect and no resume into the dead link.
setup({ off_fails = true })
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(20)
assert(state.power_offs == 2 and state.power_ons == 0, "one retry, no power-on")
assert(#state.commands == 0 and state.resumes == 0, "no Connect and no resume")
assert(hasLog("no reconnect and no resume"))
resultLine("power-off fails at sleep and wake: no Bluetooth traffic, logged")

-- 5. Quick wake before the kernel step: one power-on, one Connect, one resume.
setup()
plugin:onSuspend()
advance(2)
plugin:onResume()
advance(20)
assert(state.power_offs == 1 and state.power_ons == 1 and #state.commands == 1)
assert(state.resumes == 1 and state.stale_resumes == 0 and state.stops == 0)
resultLine("quick wake: one reconnect, one resume")

-- 6a. Wake without the headphones: read-along ends, the position is saved.
setup()
plugin:onSuspend()
state.dev.available = false
kernelSleep()
plugin:onResume()
advance(10)
assert(state.stops == 0, "nothing ends before the wake reconnect gives up")
advance(15)
assert(state.resumes == 0 and state.stops == 1 and state.saved_positions == 1, "read-along off, position saved")
assert(visible and visible.timeout and visible.text:find("Read%-along is off"), "short notice")
assert(hasLog("wake Bluetooth route failed"))
assert(plugin._bt_wake_request == nil and plugin._wake_readalong == nil)
resultLine("wake without headphones: read-along off with the position saved")

-- 6b. The headset comes back within the wake window: read-along stays.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
kernelSleep()
plugin:onResume()
advance(5)
-- The headset links again by itself.
state.dev.connected = true
advance(3)
state.dev.sink = true
advance(20)
assert(state.stops == 0 and state.dev.sink and playback.state == "paused")
resultLine("wake, headset back in time: read-along stays")

-- 6c. A Play during the wake window is the reader's own choice.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
kernelSleep()
plugin:onResume()
advance(3)
plugin:_startReaderAudiobook(function() end, true)
advance(25)
assert(state.pickers == 1, "the Play opens the headphone picker")
assert(state.stops == 0, "a Play keeps the session")
resultLine("wake, Play during the wake window: session kept")

-- 6d. A newer sleep during the wake window drops the old decision.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
kernelSleep()
plugin:onResume()
advance(3)
plugin:onSuspend()
advance(30)
assert(state.stops == 0 and plugin._wake_readalong == nil)
resultLine("wake, newer sleep: no stop while asleep")

-- 7. Automatic reconnect off: one route check on wake.
setup({ auto = false })
plugin:onSuspend()
state.dev.connected, state.dev.sink = false, false
advance(300)
plugin:onResume()
advance(5)
assert(state.stops == 1 and state.resumes == 0 and #state.commands == 0)
-- On the charger the radio and the link stay, so the route passes.
setup({ auto = false, paused = true, charging = true })
plugin:onSuspend()
advance(300)
plugin:onResume()
advance(5)
assert(state.power_offs == 0 and state.stops == 0 and state.resumes == 0)
resultLine("wake without headphones, no automatic reconnect: read-along off only when no route")

-- 7b. No saved headset and no session: the radio goes off for sleep and the
-- wake turns it back on, without waiting for a route or logging a failure.
setup()
settings.bt_device_addr = nil
plugin.media_sync.stop()
state.stops = 0
plugin:onSuspend()
assert(state.power_offs == 1 and not state.powered, "radio off for sleep without a saved headset")
advance(300)
plugin:onResume()
advance(0.2)
local polled = queue[1] ~= nil or bt._restore_request ~= nil
advance(20)
assert(not polled, "no route polling after the wake")
assert(state.power_ons == 1 and state.powered, "radio back on after the wake")
assert(#state.commands == 0 and state.stops == 0)
assert(not hasLog("wake Bluetooth route failed"), "no failure logged")
assert(hasLog("no saved headset"), "the skipped check is logged")
resultLine("no saved headset: radio cycled, no wake polling")

-- 8. Sleep timer: "put device to sleep" takes the full sleep path.
setup()
settings.sleep_timer_suspend_device = true
plugin._sleep_timer_end = os.time() - 1
plugin._cancelSleepTimer = function(self) self._sleep_timer_end = nil end
plugin:_scheduleSleepTimerCheck()
advance(6)
assert(state.ui_suspends == 1 and state.device_suspends == 0, "UIManager:suspend, not Device:suspend")
resultLine("sleep timer: full Suspend path")

-- 9. A rotation keeps narration playing; just before sleep, sleep still
-- pauses it, nothing restarts it during sleep, and the wake resumes it.
setup()
plugin.media_sync.playback_bar = { visible = true, onSetDimensions = noop }
local resyncs = 0
plugin.media_sync.resyncAfterRelayout = function() resyncs = resyncs + 1 end
Device.screen = { getScreenMode = function() return "portrait" end,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end }
plugin:onSetRotationMode()
assert(playback.state == "playing" and not plugin._rotation_resume, "a rotation does not pause narration")
advance(1)
assert(resyncs == 1 and playback.state == "playing", "the highlight follows the new layout")
plugin:onSetRotationMode()
advance(0.2)
plugin:onSuspend()
advance(1)
assert(resyncs == 1 and not plugin._rotation_resync, "sleep drops the pending resync")
assert(state.resumes == 0 and playback.state == "paused", "no resume behind the sleep screen")
kernelSleep()
plugin:onResume()
advance(20)
assert(state.resumes == 1 and state.stale_resumes == 0, "the wake resumes audio that was playing")
resultLine("rotation: narration keeps playing; before sleep: no audio during sleep, resumes on wake")

-- 10. A second sleep inside the wake reconnect window (a jiggling cover, a
-- double press) keeps the resume the first wake still owed: the next wake
-- resumes, as after one sleep. Before the headset links, and after it links
-- but before its sink.
for _, at in ipairs({ 1.5, 2.5 }) do
    setup()
    plugin:onSuspend()
    kernelSleep()
    plugin:onResume()
    advance(at)
    assert(state.resumes == 0 and plugin._bt_wake_request, "the resume is still pending")
    plugin:onSuspend()
    assert(not state.powered, "radio off for the second sleep")
    kernelSleep()
    assert(state.resumes == 0 and not state.powered, "nothing resumes or powers on while asleep")
    plugin:onResume()
    advance(20)
    assert(state.power_ons == 2 and #state.commands == 2, "one reconnect per wake")
    assert(playback.state == "playing" and state.resumes == 1 and state.stale_resumes == 0,
        ("resumed once after the second wake (resumes=%d, state=%s)"):format(state.resumes, playback.state))
end
-- Paused at the first sleep: still nothing to resume after the second.
setup({ paused = true })
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(1.5)
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(20)
assert(playback.state == "paused" and state.resumes == 0, "paused stays paused")
-- A pause by the reader in the window withdraws the owed resume.
setup()
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(1.5)
plugin:notifyAudioPaused()
plugin:onSuspend()
kernelSleep()
plugin:onResume()
advance(20)
assert(playback.state == "paused" and state.resumes == 0, "the reader's pause is kept")
resultLine("second sleep in the wake window: the owed resume is kept, a pause is not overridden")

-- 10b. Text-to-speech: the second sleep comes after the route is back, in the
-- 1.5 s before the sentence restarts. The next wake restarts that sentence.
setup()
playback.state = "stopped"
local tts_starts = 0
plugin.tts_engine = { forceKillAll = noop, BACKENDS = { PIPER = "piper" }, backend = "espeak" }
plugin.sync_controller = {
    STATE = { PLAYING = "playing", PAUSED = "paused" }, state = "playing",
    reading_sentence_idx = 7, parsed_data = {},
    isPlaying = function(self) return self.state == "playing" end,
    isPaused = function(self) return self.state == "paused" end,
    readNextSentence = function(self)
        tts_starts = tts_starts + 1
        assert(self.reading_sentence_idx == 6, "restarts the sentence it was reading")
    end,
}
plugin:onSuspend()
assert(plugin.sync_controller.state == "paused" and plugin._suspend_was_playing)
kernelSleep()
plugin:onResume()
for _ = 1, 200 do
    if plugin._suspend_tts_sentence == nil then break end
    advance(0.1)
end
assert(plugin._suspend_tts_sentence == nil and plugin._bt_wake_request and tts_starts == 0,
    "route back, sentence restart pending")
plugin:onSuspend()
kernelSleep()
assert(tts_starts == 0, "no speech behind the sleep screen")
plugin:onResume()
advance(20)
assert(tts_starts == 1 and plugin.sync_controller.state == "playing",
    ("speech restarts after the second wake (starts=%d)"):format(tts_starts))
resultLine("text-to-speech, second sleep before the sentence restarts: restarts after the next wake")

-- A text-to-speech session with the mini bar's own handlers from
-- synccontroller.lua, around a stub bar widget.
UI.getTime = function() return clock end
package.loaded["ui/event"] = { new = function(_, name) return { name = name } end }
local SyncController = dofile(root .. "synccontroller.lua")
local function ttsSession(opts)
    setup(opts)
    playback.state = "stopped"
    tts_starts = 0
    plugin.tts_engine = { forceKillAll = noop, pause = noop, resume = noop,
        BACKENDS = { PIPER = "piper" }, backend = "espeak" }
    local controller = SyncController:new{ plugin = plugin, tts_engine = plugin.tts_engine }
    controller.state, controller.reading_sentence_idx, controller.parsed_data = "playing", 7, {}
    if not (opts and opts.real_chain) then
        controller.readNextSentence = function() tts_starts = tts_starts + 1 end
    end
    local real_dofile, bar = dofile, nil
    dofile = function(path)
        if not path:find("audiobookplayer", 1, true) then return real_dofile(path) end
        return { new = function(_, options)
            bar = options
            options.show, options.hide = noop, noop
            options.updatePlayState, options.setSuppressed = noop, noop
            options.updateSleepTimer, options.isVisible = noop, function() return true end
            return options
        end }
    end
    local ok, err = pcall(controller.showPlaybackBar, controller)
    dofile = real_dofile
    assert(ok, err)
    plugin.sync_controller = controller
    return assert(bar, "the mini bar was built")
end
local function sleepAndWake(after)
    plugin:onSuspend()
    kernelSleep()
    plugin:onResume()
    advance(after)
end

-- 10c. In the wake window the reader taps the mini bar's Play, then Pause.
-- The pause wins over the resume the wake still owes: at the next wake, and
-- when no sleep follows, before the route is back and in the 1.5 s before
-- the sentence restarts.
local bar = ttsSession()
sleepAndWake(1.5)
assert(plugin._bt_wake_request and tts_starts == 0, "the wake still owes the restart")
bar.on_play_pause()
assert(plugin.sync_controller.state == "playing" and plugin._bt_wake_request, "Play keeps the owed resume")
bar.on_play_pause()
assert(plugin.sync_controller.state == "paused", "the reader paused")
sleepAndWake(20)
assert(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the bar's pause survives the next sleep (starts=%d state=%s)"):format(tts_starts, plugin.sync_controller.state))
bar = ttsSession()
sleepAndWake(1.5)
bar.on_play_pause(); bar.on_play_pause()
advance(20)
assert(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the route coming back does not override the pause (starts=%d)"):format(tts_starts))
bar = ttsSession()
plugin:onSuspend()
kernelSleep()
plugin:onResume()
for _ = 1, 200 do
    if plugin._suspend_tts_sentence == nil then break end
    advance(0.1)
end
assert(plugin._suspend_tts_sentence == nil and plugin._bt_wake_request and tts_starts == 0,
    "route back, sentence restart pending")
bar.on_play_pause(); bar.on_play_pause()
advance(20)
assert(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the pending restart does not override the pause (starts=%d)"):format(tts_starts))
-- Play alone in the window, then sleep: it was playing, so the next wake restarts.
bar = ttsSession()
sleepAndWake(1.5)
bar.on_play_pause()
sleepAndWake(20)
assert(tts_starts == 1 and plugin.sync_controller.state == "playing", "Play then sleep restarts after the wake")
resultLine("text-to-speech, the mini bar's pause in the wake window: kept")

-- 10d. Automatic reconnect off: a sleep in the 1.5 s before the sentence
-- restarts cancels it, so no speech starts behind the sleep screen; the next
-- wake restarts that sentence. A bar pause in that window is kept too.
ttsSession({ auto = false })
sleepAndWake(0.5)
assert(plugin._suspend_tts_sentence == nil and tts_starts == 0, "sentence restart pending")
plugin:onSuspend()
advance(1.5)
assert(tts_starts == 0, "no speech behind the sleep screen")
kernelSleep()
plugin:onResume()
advance(20)
assert(tts_starts == 1 and plugin.sync_controller.state == "playing",
    ("speech restarts once after the next wake (starts=%d)"):format(tts_starts))
bar = ttsSession({ auto = false })
sleepAndWake(0.5)
bar.on_play_pause(); bar.on_play_pause()
advance(20)
assert(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the restart does not override the bar's pause (starts=%d)"):format(tts_starts))
resultLine("text-to-speech without the wake reconnect: a sleep cancels the pending restart")

-- 10e. Closing the mini bar cancels the pending restart with reconnect on or off.
for _, auto in ipairs({ true, false }) do
    bar = ttsSession({ auto = auto })
    sleepAndWake(0.5)
    for _ = 1, 200 do
        if plugin._wake_restart then break end
        advance(0.1)
    end
    assert(plugin._wake_restart and tts_starts == 0, "sentence restart pending")
    bar.on_close()
    local controller = plugin.sync_controller
    assert(controller.state == "stopped" and not controller.playback_bar, "the reader closed the bar")
    advance(20)
    assert(tts_starts == 0 and controller.state == "stopped" and not controller.playback_bar,
        ("the bar's close cancels the restart (reconnect=%s starts=%d state=%s)")
            :format(tostring(auto), tts_starts, controller.state))
end
resultLine("text-to-speech, the mini bar's close cancels the restart with reconnect on or off")

-- A rolling document holding the sentences in order, one space apart.
-- Xpointers are character offsets. show(a, b) shows characters a..b and
-- returns that view's parse: a sentence the view's edge cuts is a fragment.
local tdoc
local function textDocument(texts)
    local full = table.concat(texts, " ")
    local starts, at = {}, 1
    for i, text in ipairs(texts) do starts[i] = at; at = at + #text + 1 end
    local view = { 1, #full }
    local function page() return full:sub(view[1], view[2]) end
    local function n(xp) return tonumber(xp:match("^xp(%d+)$")) end
    local doc = plugin.ui.document
    plugin.ui.rolling = {}
    Device.screen.getWidth = Device.screen.getWidth or function() return 600 end
    Device.screen.getHeight = Device.screen.getHeight or function() return 800 end
    doc.getTextFromPositions = function()
        return { text = page(), pos0 = "xp" .. view[1], pos1 = "xp" .. view[2] }
    end
    doc.compareXPointers = function(_, a, b)
        a, b = n(a), n(b)
        if a == b then return 0 end
        return b > a and 1 or -1
    end
    doc.getTextFromXPointers = function(_, a, b) return full:sub(n(a), n(b) - 1) end
    -- The live remap's scan of nearby pages finds nothing new here.
    doc.getCurrentPos, doc.gotoPos = function() return 0 end, noop
    plugin.getCurrentPageText = page
    local d = { texts = texts }
    -- First character of sentence i (plus skip), last one (or keep characters).
    function d.at(i, skip) return starts[i] + (skip or 0) end
    function d.last(i, keep) return starts[i] + (keep or #texts[i]) - 1 end
    function d.show(a, b)
        view = { a, b }
        local parse = {}
        for i, text in ipairs(texts) do
            local x, y = math.max(starts[i], a), math.min(starts[i] + #text - 1, b)
            if x <= y then parse[#parse + 1] = { index = i, text = full:sub(x, y) } end
        end
        return parse
    end
    return d
end

-- Run the real sentence reader and stub only the audio and highlight work.
-- layout: { texts = the document's sentences, to = the last character the
-- page before sleep shows, from = the sentence a "read from here" started
-- at }; by default 20 sentences, all on the page, read from the top.
local function wakeTtsChain(auto, pause_on_menu, before_route, layout)
    local player = ttsSession({ auto = auto, real_chain = true })
    settings.pause_on_menu = pause_on_menu
    local controller = plugin.sync_controller
    local texts, dispatched = {}, {}
    for i = 1, 20 do
        texts[i] = layout and layout.texts[i] or ("Sentence " .. i)
    end
    tdoc = textDocument(texts)
    local from = layout and layout.from or 1
    local sentences = tdoc.show(1, layout and layout.to or tdoc.last(#texts))
    if from > 1 then
        -- The page shows every line; the parse holds it from the selection on.
        local suffix = {}
        for i = from, #sentences do suffix[#suffix + 1] = sentences[i] end
        sentences = suffix
    end
    controller.parsed_data = { sentences = sentences }
    if from > 1 then
        -- 7 is still the sentence heard.
        local parts = {}
        for i, sentence in ipairs(sentences) do parts[i] = sentence.text end
        controller.parsed_data.text = table.concat(parts, " ")
        controller.reading_sentence_idx = 7 - from + 1
    end
    controller.total_sentences = #sentences
    controller._highest_dispatched_idx = 7
    controller._piper_abandoned = true
    plugin.tts_engine.espeak_bin = "espeak"
    plugin.tts_engine.usePrefetched = function() return true end
    plugin.tts_engine.current_audio_file = "sentence.wav"
    plugin.tts_engine.stop = noop
    controller.highlight_manager = { clearHighlights = noop }
    controller._cleanConcatFiles = noop
    controller.applySentenceTiming = noop
    controller.beginSentencePlayback = function(self, sentence)
        dispatched[#dispatched + 1] = sentence.index
        self.state = self.STATE.PLAYING
        self._highest_dispatched_idx = sentence.index
    end
    if before_route then
        plugin:onSuspend()
        kernelSleep()
        plugin:onResume()
        before_route(controller)
    else
        sleepAndWake(0.5)
    end
    for _ = 1, 200 do
        if plugin._wake_restart then break end
        advance(0.1)
    end
    assert(plugin._wake_restart and #dispatched == 0, "sentence restart pending")
    return player, controller, dispatched
end

-- 10f. Wake redispatches the sentence heard before sleep.
for _, auto in ipairs({ true, false }) do
    local _, _, dispatched = wakeTtsChain(auto)
    advance(20)
    assert(table.concat(dispatched, ",") == "7", "wake dispatches sentence 7 once")
end
resultLine("text-to-speech, wake dispatches the same sentence with reconnect on or off")

-- The reader rotates the Kobo: the page now shows characters a..b.
local function relayout(controller, a, b)
    local old = controller.parsed_data.sentences
    local reflow = tdoc.show(a, b)
    controller.text_parser = { parse = function() return { sentences = reflow } end }
    controller.current_sentence = old[7]
    controller.highlightCurrentSentence = noop
    controller.playback_bar.updateProgress = noop
    controller:_remapAfterRotation()
end
local function reflowTts(controller)
    relayout(controller, tdoc.at(5), tdoc.last(20))
end

for _, auto in ipairs{ true, false } do
    local _, controller, dispatched = wakeTtsChain(auto)
    reflowTts(controller)
    advance(20)
    assert(table.concat(dispatched, ",") == "7", "rotation after route check restarts sentence 7 once")
end
local _, _, early_reflow = wakeTtsChain(true, nil, reflowTts)
advance(20)
assert(table.concat(early_reflow, ",") == "7", "rotation before route check restarts sentence 7 once")

local _, rotated_controller, repeated_wake = wakeTtsChain(true)
reflowTts(rotated_controller)
sleepAndWake(20)
assert(table.concat(repeated_wake, ",") == "7", "another sleep retains the original sentence through relayout")

local _, new_session, superseded_wake = wakeTtsChain(false)
reflowTts(new_session)
new_session._chain_generation = new_session._chain_generation + 1
advance(20)
assert(#superseded_wake == 0, "a new TTS session supersedes the pending wake after relayout")

_, new_session, superseded_wake = wakeTtsChain(false)
reflowTts(new_session)
new_session._chain_generation = new_session._chain_generation + 1
new_session.state, new_session.reading_sentence_idx = "playing", 4
sleepAndWake(20)
assert(table.concat(superseded_wake, ",") == "8", "another sleep uses the newer session's sentence")
resultLine("text-to-speech, wake resolves the saved sentence in the rotated layout")

-- 10f''. A repeated line: wake resumes the occurrence heard before sleep, or
-- stays paused when the rotated page cannot show which one it is.
-- texts: the sentences that differ from "Sentence i"; from: the first
-- sentence on the rotated page; to: the last on the page before sleep
-- (all 20 when not given).
local function repeatedWake(auto, texts, from, to)
    local all = {}
    for i = 1, 20 do all[i] = texts[i] or ("Sentence " .. i) end
    local layout = { texts = all }
    if to then
        local d = textDocument(all)
        layout.to = d.last(to)
    end
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil, layout)
    relayout(controller, tdoc.at(from), tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- The original (7) is off the rotated page; a later copy (11) is on it.
    local dispatched, controller = repeatedWake(auto, { [7] = "Refrain.", [11] = "Refrain." }, 9)
    assert(#dispatched == 0 and controller.state == "paused",
        ("a later copy of the line is not the one heard (reconnect=%s dispatched %s)")
            :format(tostring(auto), table.concat(dispatched, ",")))
    -- The same with the same lines around it.
    dispatched, controller = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [10] = "Over.", [11] = "Refrain.", [12] = "And over." }, 9)
    assert(#dispatched == 0 and controller.state == "paused",
        "a later copy with the same lines around it is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- Both on the rotated page: the original.
    dispatched = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [10] = "Over.", [11] = "Refrain.", [12] = "And over." }, 5)
    assert(table.concat(dispatched, ",") == "7", "the occurrence heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end
for _, auto in ipairs{ true, false } do
    -- The rotated page shares only the page's last line (8) with the page
    -- before sleep, and holds a later copy of 6-8 (15-17).
    local dispatched, controller = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [15] = "Over.", [16] = "Refrain.", [17] = "And over." }, 8, 8)
    assert(#dispatched == 0 and controller.state == "paused",
        "a later copy of the passage is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end
resultLine("text-to-speech, a repeated line resumes only where it was heard after a wake rotation")

-- 10f'''. A page edge cuts a sentence next to the one heard, or the one
-- heard itself: it still resumes there.
local function cutWake(auto, before_to, after_from, after_to)
    local texts = {}
    for i = 1, 20 do texts[i] = "Sentence " .. i .. " has a few words." end
    texts[6] = "Sentence six runs long and is cut after it."
    texts[8] = "Sentence eight is cut by the old page edge."
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil,
        { texts = texts, to = before_to(textDocument(texts)) })
    relayout(controller, after_from(tdoc), after_to and after_to(tdoc) or tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- Before sleep, 8 was cut by the page's bottom; after the rotation the
    -- page starts inside 6. Only 7 is whole on both.
    local dispatched = cutWake(auto, function(d) return d.last(8, #"Sentence eight is cut") end,
        function(d) return d.at(6, #"Sentence six ") end)
    assert(table.concat(dispatched, ",") == "7",
        ("the sentence heard resumes between cut neighbors (reconnect=%s dispatched %s)")
            :format(tostring(auto), table.concat(dispatched, ",")))
    -- The rotated page ends inside the sentence heard.
    dispatched = cutWake(auto, function(d) return d.last(10) end,
        function(d) return d.at(3) end, function(d) return d.last(7, 12) end)
    assert(table.concat(dispatched, ",") == "7", "cut at the rotated page's bottom (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- The rotated page starts inside the sentence heard.
    dispatched = cutWake(auto, function(d) return d.last(10) end, function(d) return d.at(7, 9) end)
    assert(table.concat(dispatched, ",") == "7", "cut at the rotated page's top (dispatched " .. table.concat(dispatched, ",") .. ")")
end
resultLine("text-to-speech, a sentence cut by a page edge still resumes after a wake rotation")

-- 10f''''. Copies of the sentence heard next to it or above a "read from
-- here" selection: wake resumes the one heard, or stays paused when it is
-- off the rotated page.
local function nearWake(auto, texts, from, after_from)
    local all = {}
    for i = 1, 20 do all[i] = texts[i] or ("Sentence " .. i) end
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil, { texts = all, from = from })
    relayout(controller, tdoc.at(after_from), tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- The same short line twice in a row: the first one was heard.
    local dispatched = nearWake(auto, { [7] = "I.", [8] = "I." }, 1, 5)
    assert(table.concat(dispatched, ",") == "7",
        ("an adjacent copy of the line heard (reconnect=%s dispatched %s)"):format(tostring(auto), table.concat(dispatched, ",")))
    -- The line heard is off the rotated page; the copy right after it is on it.
    local controller
    dispatched, controller = nearWake(auto, { [7] = "I.", [8] = "I." }, 1, 8)
    assert(#dispatched == 0 and controller.state == "paused",
        "the copy after an off-page line is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- Read from here at 7; the page holds a copy of it higher up (3).
    dispatched = nearWake(auto, { [3] = "Refrain.", [7] = "Refrain." }, 7, 2)
    assert(table.concat(dispatched, ",") == "7",
        "read from here resumes the line heard, not the copy above it (dispatched " .. table.concat(dispatched, ",") .. ")")
    dispatched = nearWake(auto, {}, 7, 2)
    assert(table.concat(dispatched, ",") == "7", "read from here resumes the line heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end
resultLine("text-to-speech, a copy next to the line heard or above the selection is not resumed after a wake rotation")

-- 10g. Mini bar navigation supersedes the wake's saved position.
for _, auto in ipairs({ true, false }) do
    for _, move in ipairs({
        { "skip forward", function(player) player.on_skip_forward() end, "8,9" },
        { "skip back", function(player) player.on_skip_back() end, "6,7" },
        { "seek to the same sentence", function(player) player.on_seek(0.35) end, "7,8" },
    }) do
        local player, controller, dispatched = wakeTtsChain(auto)
        move[2](player)
        assert(not plugin._wake_restart and not plugin._bt_wake_request, move[1] .. " cancels the wake restart")
        advance(20)
        controller:readNextSentence()
        assert(table.concat(dispatched, ",") == move[3], move[1] .. " keeps its sentence chain")
    end

    local player, controller, dispatched = wakeTtsChain(auto)
    local page = 1
    local document = plugin.ui.document
    document.getToc = function() return { { page = 1 }, { page = 5 } } end
    document.getCurrentPage = function() return page end
    document.gotoPage = function(_, target) page = target end
    plugin.getCurrentPageText = function() return "New chapter" end
    controller.start = function(self) self:seekToProgress(0) end
    -- The chapter's delayed start would come after the old wake restart.
    advance(0.8)
    player.on_next_chapter()
    advance(20)
    assert(page == 5 and table.concat(dispatched, ",") == "1", "chapter jump dispatches only its own sentence")
end
resultLine("text-to-speech, skip, seek and chapter jump keep their position after wake")

-- 10h. A reader menu holds the pending sentence until it closes.
for _, auto in ipairs({ true, false }) do
    local _, controller, dispatched = wakeTtsChain(auto)
    plugin:onShowReaderMenu()
    advance(20)
    assert(#dispatched == 0 and controller:isPaused(), "speech stays paused under the open menu")
    plugin:onCloseReaderMenu()
    advance(20)
    assert(table.concat(dispatched, ",") == "7", "closing the menu restarts sentence 7 once")

    _, controller, dispatched = wakeTtsChain(auto)
    plugin:onShowReaderMenu()
    plugin:onCloseReaderMenu()
    assert(#dispatched == 0 and controller:isPaused(), "closing the menu early keeps the wake delay")
    advance(20)
    assert(table.concat(dispatched, ",") == "7", "the pending timer dispatches after an early close")

    _, _, dispatched = wakeTtsChain(auto, false)
    plugin:onShowReaderMenu()
    advance(20)
    assert(table.concat(dispatched, ",") == "7", "wake restarts under the menu when pause on menu is off")

    -- Native menus use the bar's overlay detector without sending menu events.
    local player
    player, controller, dispatched = wakeTtsChain(auto)
    local overlay_open = true
    player._isOverlayActive = function() return overlay_open end
    advance(20)
    assert(#dispatched == 0 and controller:isPaused(), "speech stays paused under a native menu")
    overlay_open = false
    controller:resume(true)
    assert(controller:isPaused(), "overlay auto-resume leaves the restart to wake")
    advance(0.3)
    assert(table.concat(dispatched, ",") == "7", "closing the native menu restarts sentence 7 once")
end
resultLine("text-to-speech, the reader menu holds wake speech when pause on menu is on")

print("Sleep and wake with headphones: all cases passed (host stubs only; no radio).")
