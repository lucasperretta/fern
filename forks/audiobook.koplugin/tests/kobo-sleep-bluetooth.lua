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
kernelSleep()
plugin:onResume()
plugin:holdReadAlongBluetooth(true, "off")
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

-- 9. A rotation just before sleep must not restart audio during sleep.
setup()
plugin.media_sync.playback_bar = { visible = true, onSetDimensions = noop }
Device.screen = { getScreenMode = function() return "portrait" end,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end }
plugin:onSetRotationMode()
assert(playback.state == "paused" and plugin._rotation_resume)
advance(0.2)
plugin:onSuspend()
advance(1)
assert(state.resumes == 0 and playback.state == "paused", "no resume behind the sleep screen")
kernelSleep()
plugin:onResume()
advance(20)
assert(state.resumes == 1 and state.stale_resumes == 0, "the wake resumes audio that was playing")
resultLine("rotation before sleep: no audio during sleep, resumes on wake")

print("Sleep and wake with headphones: all cases passed (host stubs only; no radio).")
