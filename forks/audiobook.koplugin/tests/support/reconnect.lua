-- The reconnect scene: main.lua, btmanager.lua and btui.lua on a Kobo Libra Colour with two paired headphones.
-- What the shell would answer (dbus-send to BlueZ, pactl) is scripted from R.state; the clock is the scene's.
--   local R = T.use("reconnect")                       after T.koreader()
--   local state, bt, ui, plugin, settings = R.setup()  a new reader with a saved pair and automatic Bluetooth on
-- state     devices[address]  what each pair does: connected (BlueZ), sink (sound output), mono, missing (BlueZ
--                             does not know it yet), connect_reply, profile_reply
--           powered           the radio      charging   on the charger, which keeps the radio on in sleep
--           commands          every Connect sent, {address, profile, at}
--           probes, uuid_probes, disconnects, resumes, starts   counts
-- R.advance(t)   run what falls due up to t seconds after the setup, at most 40 tasks: more is a loop
-- R.step()       run the next task alone    R.drain(n)  run all there is, at most n     R.waiting()  how many wait
-- R.App          main.lua's plugin; R.bind(fn, name, value) sets a local of it, an error when it has none
return function(T)
    local k = assert(T.k, 'call T.koreader() before T.use("reconnect")')
    local root, manager, D = T.plugin() .. "/", k.ui.manager, T.use("dialogs")
    local function noop() end
    require("logger").warn = noop
    D.plain()
    k.device.isTouchDevice = function() return true end

    local R = { saved = "12:34:56:78:9A:BC", other = "22:34:56:78:9A:BC", bind = T.upvalue,
        busy = "Error org.bluez.Error.Failed: br-connection-busy\n__EXIT:1",
        rejected = "Error org.bluez.Error.NotSupported: profile unavailable\n__EXIT:1" }
    k.device.powerd.isCharging = function() return R.state.charging == true end

    local App = dofile(root .. "main.lua")
    R.App = App
    -- init() fills these; the cases here start from a plugin that is running.
    T.upvalue(App.onSuspend, "Device", k.device)
    T.upvalue(App._resumeAfterSuspend, "UIManager", manager)
    T.upvalue(App._startReaderAudiobook, "InfoMessage", require("ui/widget/infomessage"))

    local started = k.clock
    function R.clock() return (k.clock - started) / 1000000 end
    function R.waiting() return #manager._task_queue end
    function R.step()
        local task = assert(table.remove(manager._task_queue), "no scheduled work")
        k.clock = math.max(k.clock, task.time)
        manager._now = k.clock
        task.action(unpack(task.args, 1, task.args.n))
    end
    function R.advance(time)
        local stop, steps = started + time * 1000000, 0
        while R.waiting() > 0 and manager._task_queue[R.waiting()].time <= stop do
            steps = steps + 1
            if steps > 40 then error("more than 40 tasks ran: a loop without an end", 2) end
            R.step()
        end
        k.clock = math.max(k.clock, math.floor(stop))
    end
    function R.drain(limit)
        for _ = 1, limit do
            if R.waiting() == 0 then return end
            R.step()
        end
        if R.waiting() > 0 then error("work goes on after " .. limit .. " tasks", 2) end
    end
    -- The window on top.
    function R.top()
        local windows = k.ui.windows()
        return windows[#windows]
    end

    function R.setup()
        k.ui.reset()
        started = k.clock
        local settings = { bt_auto_enable_readalong = true, bt_device_addr = R.saved }
        local state = { resumes = 0, starts = 0, probes = 0, uuid_probes = 0, disconnects = 0, powered = true,
            devices = {}, commands = {} }
        for _, address in ipairs({ R.saved, R.other }) do
            state.devices[address] = { address = address, name = address, paired = true, connected = false }
        end
        R.state, R.settings = state, settings
        local bt = dofile(root .. "btmanager.lua")
        T.upvalue(bt.powerOn, "bt_stack", "bluez")
        bt.isPowered = function() return state.powered end
        bt.powerOff = function() state.powered = false; return true end
        bt.listAudioDevices = function() return { state.devices[R.saved], state.devices[R.other] } end
        bt.disconnect = function() state.disconnects = state.disconnects + 1; return true end
        local ui = dofile(root .. "btui.lua")
        ui._headphonedialog = D.chooser()
        T.upvalue(App._startReaderAudiobook, "BtUI", ui)
        local plugin = setmetatable({ _init_ok = true, bt_manager = bt, ui = { document = {} } }, { __index = App })
        function plugin:getSetting(key, default)
            if settings[key] == nil then return default end
            return settings[key]
        end
        function plugin:setSetting(key, value) settings[key] = value end
        plugin:holdReadAlongBluetooth(false)
        R.bt, R.ui, R.plugin = bt, ui, plugin
        return state, bt, ui, plugin, settings
    end

    -- Narration played until the Kobo slept, or was paused before; now it wakes.
    function R.wake(was_playing)
        R.plugin._paused_by_suspend, R.plugin._media_was_playing = true, was_playing ~= false
        R.plugin.media_sync = { resume = function() R.state.resumes = R.state.resumes + 1 end }
        R.plugin:onResume()
        k.ui.tick() -- the page is drawn; until then Bluetooth waits
    end
    -- Play waits for headphones, and this pair is tapped in Choose a device. Returns the waiting start.
    function R.choose(address)
        R.plugin:_startReaderAudiobook(function() R.state.starts = R.state.starts + 1 end, true)
        R.advance(R.clock())
        local pending = assert(R.plugin._audiobook_pending_start, "Play does not wait for headphones")
        local window = R.top()
        for _, row in ipairs(window.item_table) do
            if row.device and row.device.address == address then
                window:onMenuSelect(row)
                return pending
            end
        end
        error("no row for " .. address)
    end

    local answers = { -- the paths the plugin tests for, all there on this Kobo
        ["test -c /dev/wmtBluetooth"] = 0,
        ["test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl"] = 0,
        ["test -x /usr/bin/paplay && test -f /drivers/mt8113t-ntx/mt66xx/wmt_cdev_bt_bluez.ko"] = 0,
    }
    os.execute = function(cmd) return answers[cmd] or T.gap("no answer for the command: " .. cmd) end
    io.popen = function(cmd)
        local state, reply, lines = R.state, "__EXIT:0", {}
        local path = cmd:match("dev_(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
        local dev = path and (state.devices[path:gsub("_", ":")] or T.gap("a command for unknown headphones: " .. cmd))
        if cmd:find(".Connect", 1, true) then
            local profile = cmd:find(".ConnectProfile", 1, true) ~= nil
            table.insert(state.commands, { address = dev.address, profile = profile, at = R.clock() })
            reply = (profile and dev.profile_reply or dev.connect_reply) or reply
        elseif cmd:find(".Get", 1, true) then
            if not cmd:find("--reply-timeout=400", 1, true) then T.gap("a query without its time limit: " .. cmd) end
            if cmd:find('"UUIDs"', 1, true) then state.uuid_probes = state.uuid_probes + 1 end
            if dev.missing then
                reply = "org.freedesktop.DBus.Error.UnknownObject\n__EXIT:1"
            elseif cmd:find('"Connected"', 1, true) then
                reply = "variant boolean " .. tostring(dev.connected) .. "\n__EXIT:0"
            elseif cmd:find('"UUIDs"', 1, true) then
                reply = "0000110b-0000-1000-8000-00805f9b34fb\n__EXIT:0"
            elseif cmd:find('"Modalias"', 1, true) then -- not AirPods, so nothing listens for them
                reply = 'variant string "bluetooth:v0075p0001d0100"\n__EXIT:0'
            else
                T.gap("no answer for the query: " .. cmd)
            end
        elseif cmd:find("pactl", 1, true) then
            state.probes = state.probes + 1
            for address, device in pairs(state.devices) do
                if device.sink then
                    lines[#lines + 1] = "1 bluez_sink." .. address:gsub(":", "_") .. ".a2dp_sink driver s16le "
                        .. (device.mono and "1ch" or "2ch") .. " 44100Hz SUSPENDED"
                end
            end
        else
            T.gap("no answer for the command: " .. cmd)
        end
        local i = 0
        return { close = noop, read = function() return reply end,
            lines = function() return function() i = i + 1; return lines[i] end end }
    end
    return R
end
