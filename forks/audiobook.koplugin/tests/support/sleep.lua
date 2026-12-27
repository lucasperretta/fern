-- The sleep scene: a read-along book is open, its headphones are linked and the Kobo sleeps and wakes.
-- It models what the logs of a real Kobo show: a link that lives through the kernel sleep is stale. BlueZ still says
-- Connected and PulseAudio still lists the output, but sound sent there is lost. Turning the radio off clears both.
--   local W = T.use("sleep")                 after T.koreader()
--   local state, plugin, playback, settings, bt = W.setup(options)     a new session, playing
-- options   paused, charging            how it starts          auto = false     automatic Bluetooth is off
--           manual_off, hold            Bluetooth turned off by hand, or the origin of the hold ("disconnect")
--           native = false              PulseAudio is gone     hci0            the adapter's node is there (without it,
--                                                              what BlueZ calls Powered decides)
--           off_fails                   btmanager.lua's powerOff fails         hci0_lingers    the driver's 0 is lost
-- state     powered, hci0, dev (connected, sink, stale, available), commands (each Connect: profile), writes (to the
--           driver), and the counts power_offs, power_ons, resumes, stale_resumes, stops, saved_positions, opens and
--           closes (the headphones' button node), ui_suspends, device_suspends, pickers
-- W.advance(s)      run what falls due in the next s seconds; more than 200 tasks is a loop
-- W.sleep([s])      the kernel sleep, 300 s        W.logged(pattern)   a warning with it was written
-- W.window()        the window on top              W.App, W.Media      main.lua, btmediacontrol.lua
return function(T)
    local k = assert(T.k, 'call T.koreader() before T.use("sleep")')
    local root, manager = T.plugin() .. "/", k.ui.manager
    local W, saved, logs, state = {}, "12:34:56:78:9A:BC", {}, nil
    local function noop() end
    T.use("dialogs").plain()

    local input = k.device.input
    input.event_map, input.event_map_adapter, input.opened_devices = {}, {}, {}
    function input:open(path)
        state.opens = state.opens + 1
        self.opened_devices[path] = 10 + state.opens
        return self.opened_devices[path]
    end
    function input:close(path)
        if self.opened_devices[path] then state.closes = state.closes + 1 end
        self.opened_devices[path] = nil
    end
    function input:isEvKeyPress(event) return event.value == 1 end
    k.device.powerd.isCharging = function() return state.charging == true end
    k.device.suspend = function() state.device_suspends = state.device_suspends + 1 end
    manager.suspend = function() state.ui_suspends = state.ui_suspends + 1 end
    manager.event_handlers = {}
    require("logger").warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        logs[#logs + 1] = table.concat(parts, " ")
    end

    local function radioOff()
        state.powered, state.hci0 = false, nil
        state.dev.connected, state.dev.sink, state.dev.stale = false, false, false
    end
    -- The driver's node, for a Kobo without PulseAudio: 0 takes the adapter away, 1 brings it back.
    local util = require("ffi/util")
    function util.writeToSysfs(value, path)
        if path ~= "/dev/wmtBluetooth" then T.gap("a write to " .. path) end
        table.insert(state.writes, value)
        if value ~= "0" then
            state.powered, state.hci0 = true, true
        elseif not state.hci0_lingers then
            radioOff()
        end
        return true
    end
    function util.usleep(us)
        state.usleeps = state.usleeps + 1
        k.clock = k.clock + us
    end
    -- The button node exists only while the link is up.
    local lfs = require("libs/libkoreader-lfs")
    local dir = lfs.dir
    function lfs.dir(path)
        if path ~= "/sys/class/input" then return dir(path) end
        return (state.powered and state.dev.connected and "event4" or ""):gmatch("%S+")
    end
    local open = io.open
    io.open = function(path, ...)
        if path == "/sys/class/bluetooth/hci0/uevent" then return state.hci0 and { close = noop } or nil end
        if path == "/sys/class/input/event4/device/name" then
            return { read = function() return "Test Headset (AVRCP)" end, close = noop }
        end
        if path == "/proc/bus/input/devices" then return { read = function() return "" end, close = noop } end
        return open(path, ...)
    end

    local App, Media = dofile(root .. "main.lua"), dofile(root .. "btmediacontrol.lua")
    W.App, W.Media = App, Media
    -- init() fills these; the cases start from a plugin that is running.
    T.upvalue(App.onSuspend, "Device", k.device)
    T.upvalue(App._resumeAfterSuspend, "UIManager", manager)
    T.upvalue(App._cancelBluetoothWork, "UIManager", manager)
    T.upvalue(App._endReadAlongAfterWake, "InfoMessage", require("ui/widget/infomessage"))
    T.upvalue(App._powerOffRadio, "BtMediaControl", Media)
    T.upvalue(App._startReaderAudiobook, "BtUI", {
        showPlaybackDevicePicker = function() state.pickers = state.pickers + 1; return {} end,
        closeHeadphonePicker = function() return false end,
        stopWatcher = noop,
    })

    local answers = { -- the paths the plugin tests for, all there on this Kobo
        ["test -c /dev/wmtBluetooth"] = 0,
        ["test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl"] = 0,
        ["test -x /usr/bin/paplay && test -f /drivers/mt8113t-ntx/mt66xx/wmt_cdev_bt_bluez.ko"] = 0,
    }
    os.execute = function(cmd) return answers[cmd] or T.gap("no answer for the command: " .. cmd) end
    local function output(...)
        local lines, i = { ... }, 0
        return { close = noop, read = function() return table.concat(lines, "\n") end,
            lines = function() return function() i = i + 1; return lines[i] end end }
    end
    io.popen = function(cmd)
        local dev = state.dev
        if cmd:find("pactl", 1, true) then
            if not (state.powered and dev.sink) then return output() end
            return output("1 bluez_sink." .. saved:gsub(":", "_")
                .. ".a2dp_sink module-bluez5-device.c s16le 2ch 44100Hz SUSPENDED")
        end
        local address = cmd:match("dev_(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
        if not address or address:gsub("_", ":") ~= saved then T.gap("no answer for the command: " .. cmd) end
        if cmd:find(".Connect", 1, true) then
            table.insert(state.commands, { profile = cmd:find(".ConnectProfile", 1, true) ~= nil })
            if state.powered and dev.available then -- linked after a second, and PulseAudio has its output later
                manager:scheduleIn(1, function() if state.powered then dev.connected = true end end)
                manager:scheduleIn(3, function() if state.powered and dev.connected then dev.sink = true end end)
            end
            return output("__EXIT:0")
        elseif cmd:find('"Connected"', 1, true) then
            return output("variant boolean " .. tostring(state.powered and dev.connected), "__EXIT:0")
        elseif cmd:find('"UUIDs"', 1, true) then
            return output("0000110b-0000-1000-8000-00805f9b34fb", "__EXIT:0")
        elseif cmd:find('"Modalias"', 1, true) then -- not AirPods, so nothing listens for them
            return output('variant string "bluetooth:v0075p0001d0100"', "__EXIT:0")
        end
        T.gap("no answer for the command: " .. cmd)
    end

    function W.advance(seconds)
        local queue, stop, steps = manager._task_queue, k.clock + seconds * 1000000, 0
        while #queue > 0 and queue[#queue].time <= stop do
            steps = steps + 1
            if steps > 200 then error("more than 200 tasks ran: a loop without an end", 2) end
            local task = table.remove(queue)
            k.clock = math.max(k.clock, task.time)
            manager._now = k.clock
            task.action(unpack(task.args, 1, task.args.n))
        end
        k.clock = math.max(k.clock, math.floor(stop))
        manager._now = k.clock
    end
    function W.sleep(seconds)
        if state.powered and state.dev.connected then state.dev.stale = true end
        W.advance(seconds or 300)
    end
    function W.logged(pattern)
        for _, line in ipairs(logs) do if line:find(pattern) then return true end end
        return false
    end
    function W.window()
        local windows = k.ui.windows()
        return windows[#windows]
    end

    function W.setup(o)
        o = o or {}
        k.ui.reset()
        logs, input.opened_devices = {}, {}
        state = { powered = true, charging = o.charging, hci0 = o.hci0, off_fails = o.off_fails,
            hci0_lingers = o.hci0_lingers, commands = {}, writes = {}, power_offs = 0, power_ons = 0, usleeps = 0,
            resumes = 0, stale_resumes = 0, stops = 0, saved_positions = 0, opens = 0, closes = 0, ui_suspends = 0,
            device_suspends = 0, pickers = 0, dev = { address = saved, connected = true, sink = true, available = true } }
        local settings = { bt_auto_enable_readalong = o.auto ~= false, bt_device_addr = saved }

        local bt = dofile(root .. "btmanager.lua")
        T.upvalue(bt.powerOn, "bt_stack", "bluez")
        bt.isPowered = function() return state.powered end
        bt.hasNativePulse = function() return o.native ~= false end
        bt.powerOff = function()
            state.power_offs = state.power_offs + 1
            if state.off_fails then return false end
            radioOff()
            return true
        end
        bt.powerOn = function()
            state.power_ons = state.power_ons + 1
            state.powered = true
            return true
        end
        bt.disconnect = function() return true end

        local plugin = setmetatable({ _init_ok = true, bt_manager = bt, ui = { document = { file = "example.epub" } },
            _smil_doc_path = "example.epub" }, { __index = App })
        function plugin:getSetting(key, default)
            if settings[key] == nil then return default end
            return settings[key]
        end
        function plugin:setSetting(key, value) settings[key] = value end
        function plugin:_savePosition() state.saved_positions = state.saved_positions + 1 end
        local playback = { state = o.paused and "paused" or "playing" }
        plugin.media_sync = setmetatable({
            overlay_mode = true, STATE = { PLAYING = "playing", PAUSED = "paused", STOPPED = "stopped" },
            media_engine = { current_path = "/narration.mp3", getPosition = function() return 42 end,
                releasePausedPulse = noop },
            isPlaying = function() return playback.state == "playing" end,
            isPaused = function() return playback.state == "paused" end,
            pause = function() if playback.state == "playing" then playback.state = "paused" end end,
            resume = function()
                state.resumes = state.resumes + 1
                if state.dev.stale then state.stale_resumes = state.stale_resumes + 1 end
                playback.state = "playing"
            end,
            stop = function() state.stops = state.stops + 1; playback.state = "stopped" end,
        }, { __index = function(_, key) if key == "state" then return playback.state end end })
        plugin:holdReadAlongBluetooth((o.manual_off or o.hold) and true or false, o.hold)
        -- The headphones' buttons are listened to while the session runs.
        Media._avrcp_evdev_path, Media._evdev_active, Media._evdev_opened_by_us = nil, false, false
        Media.start(plugin)
        return state, plugin, playback, settings, bt
    end
    return W
end
