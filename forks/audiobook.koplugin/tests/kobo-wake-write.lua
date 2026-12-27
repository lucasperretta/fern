-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- covers: patches/FernWindow.lua
-- covers: patches/FernConnectionActions.lua patches/FernLightWindow.lua patches/FernNumber.lua
-- tier: read-along
-- rounds: installed
-- The Background Bluetooth wake trial: the driver write that turns Bluetooth on at a wake runs in a process of its own.
--   * Off, a wake is as it was: the record of its writes and commands, with their times, is written down below.
--   * On, the record is the same, and Fern goes on during the write.
--   * A new sleep, Exit, a restart, a book or Home that closes, a second wake, standby and Wi-Fi's switch wait for the
--     write, whether it takes 0.7 s, 2 s, fails, dies or never ends. So do Bluetooth's own taps: on or off, Play, a
--     scan, Connect. No two writes ever overlap or change places, and all of it ends as without the trial: a tap whose
--     wake's write fails has the one new write that it has today.
--   * A write that never ends is stopped at the limit and ends as a failed write does today.
-- The plugin's sleep and wake code, the Kobo's own btmanager.lua and stock's task loop are real; the driver is a model
-- that takes its time. tests/kobo-wake-write-process.lua has the real process and its lock.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k, early = nil, 1000 * 1000000
k = T.koreader({ ui = "stock", now = function() -- it moves with every look at it, as a clock does
    if not k then early = early + 1; return early end
    k.clock = k.clock + 1
    return k.clock
end })
local W, manager, util, ffi = T.use("sleep"), k.ui.manager, require("ffi/util"), require("ffi")
local App, class, S = W.App, T.use("widgets").class, 1000000
local folder = T.folder()
-- The windows of btui.lua and of the Bluetooth popup: what they say is noted, and `rows` has what the last one offers.
local rows, note
package.loaded.kobo_popup = class{ paintTo = function() end, onShow = function() end, bounds = function() end,
    closeTimed = function(self) manager:close(self) end, handOff = function(self) self.closed() end }
function package.loaded.kobo_popup:row(label, _, buttons)
    note("says " .. tostring(label))
    if buttons and buttons[1] then rows[label] = buttons[1].run end
end
function package.loaded.kobo_popup:action(label, _, run) rows[label] = run end
function package.loaded.kobo_popup:refreshSoon()
    rows = {}
    if self.before_rebuild then self:before_rebuild() end
    if self.build then self:build() end
end
package.loaded.kobo_popup.init = package.loaded.kobo_popup.refreshSoon
local UI = dofile(T.plugin() .. "/btui.lua")
T.upvalue(App._prepareBackgroundWake, "PLUGIN_PATH", T.plugin() .. "/")
T.upvalue(App._endReadAlongAfterWake, "InfoMessage", class{ paintTo = function() end,
    init = function(self) note("says " .. self.text) end })
UI.holdDiscovery = function() end
local MediaSync = dofile(T.plugin() .. "/mediasync.lua")
function k.device.input:waitEvent(_, deadline) k.clock = math.max(k.clock, deadline or 0) end
local said, warn = {}, require("logger").warn
require("logger").warn = function(...)
    local parts = { ... }
    for i = 1, select("#", ...) do parts[i] = tostring(parts[i]) end
    said[#said + 1] = table.concat(parts, " ")
    return warn(...)
end
local function logged(text)
    local n = 0
    for _, line in ipairs(said) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local function run(seconds) -- stock's main loop
    local stop = k.clock + seconds * S
    manager:schedule(stop, function() end)
    while k.clock < stop do manager:handleInput() end
end

-- ── The driver ───────────────────────────────────────────────────────────
-- D.how: "ok", "fails", "fails once" (the next one works), "dies" (its process), "hangs" (until it is killed), "wedged" (not even then)
-- D.takes: seconds a 1 takes. A 0 takes 0.1 s. Each write: { value, from, to, background }.
-- D.early: hci0 is there although the write that brings it has not ended.
-- D.set: when the adapter was asked to be on. D.at_once: it is on as soon as it is there.
local D, record, trial, plugin, state, bt, playback
local SAVED, OTHER = "12:34:56:78:9A:BC", "22:34:56:78:9A:BC" -- two pairs of headphones
function note(what) record[#record + 1] = { what = what, at = k.clock } end
local function current() -- the write that runs
    local last = D.writes[#D.writes]
    return last and k.clock < last.to and last or nil
end
local function begin(value, background)
    check(not current(), "a write starts while another one runs")
    note("write " .. value)
    local hangs = value == "1" and (D.how == "hangs" or D.how == "wedged")
    local write = { value = value, from = k.clock, background = background,
        to = k.clock + (hangs and 10000 or value == "1" and D.takes or 0.1) * S,
        ok = value == "0" or D.how == "ok" }
    if D.how == "fails once" and value == "1" then D.how = "ok" end
    D.writes[#D.writes + 1] = write
    return write
end
local function adapter() -- since when hci0 is there, or nil
    local since
    for _, write in ipairs(D.writes) do
        if D.early and write.wedged then since = write.from end
        if write.ok and k.clock >= write.to then since = write.value == "1" and write.to or nil end
    end
    return since
end
-- A new adapter is off. It is on 0.6 s after it was asked to be, with "set Powered".
local function powered()
    local since = adapter()
    if D.at_once then return since ~= nil end
    return since ~= nil and D.set ~= nil and D.set >= since and k.clock - D.set >= 0.6 * S
end
util.writeToSysfs = function(value, path)
    eq(path, "/dev/wmtBluetooth", "the driver's node")
    local write = begin(value)
    if write.to - write.from > 100 * S then error("Fern's own thread hangs in the driver") end
    k.clock = write.to
    if value == "0" then state.powered, state.dev.connected, state.dev.sink, state.dev.stale = false, false, false, false end
    return write.ok
end

local answer, pipe, open = os.execute, io.popen, io.open
os.execute = function(cmd)
    if cmd == "test -d /sys/class/bluetooth/hci0" then return adapter() and 0 or 256 end
    if cmd:find("^cd / && /etc/init.d/bluetooth") then note("service"); return 0 end
    return answer(cmd)
end
io.open = function(path, ...)
    if path == "/sys/class/bluetooth/hci0/uevent" then return adapter() and { close = function() end } or nil end
    return open(path, ...)
end
io.popen = function(cmd)
    if state then state.powered = powered() end
    local out
    if cmd:find("pidof bluetoothd", 1, true) then
        out = "77"
    elseif cmd:find('"Powered"', 1, true) then
        local set = cmd:find("Properties.Set", 1, true)
        note(set and "set Powered" or "get Powered")
        if set and adapter() then D.set = k.clock end
        out = "variant boolean " .. tostring(state.powered) .. "\n__EXIT:0"
    elseif cmd:find("RemoveDevice", 1, true) then -- BlueZ forgets a device of an adapter that is there
        note(adapter() and "forgotten" or "not forgotten")
        out = adapter() and "__EXIT:0" or "Error\n__EXIT:1"
    elseif cmd:find(OTHER:gsub(":", "_"), 1, true) then -- the other headphones are never in reach
        if cmd:find(".Connect", 1, true) then note("Connect to the others") end
        out = "variant boolean false\n__EXIT:0"
    end
    if out then return { read = function() return out end, close = function() return true end } end
    if cmd:find(".Connect", 1, true) then note("Connect") elseif cmd:find("pactl", 1, true) then note("route search") end
    return pipe(cmd)
end

-- ── The Kobo around the plugin ───────────────────────────────────────────
local idle -- what must not happen during a write says so here
local function quiet(what)
    local write = current()
    note(what)
    idle[#idle + 1] = { what = what, at = k.clock, during = write and not write.wedged }
end
local plain = {
    onPowerEvent = function(_, ev)
        quiet(ev)
        if ev == "Suspend" then plugin:onSuspend() else plugin:onResume() end
    end,
    standby = function() quiet("standby") end,
    exit = function() quiet("exit") end,
    powerOff = function() quiet("power-off") end,
    reboot = function() quiet("reboot") end,
}
local wifi = {
    turnOnWifi = function() quiet("Wi-Fi on"); return true end,
    turnOffWifi = function() quiet("Wi-Fi off"); return 0 end,
}
local radio_on = function() quiet("Wi-Fi radio on"); return true end
local network = { quietWifi = {} }
package.loaded["ui/network/manager"] = network
local load = dofile
function dofile(path) return path:find("/KoboPopup.lua", 1, true) and package.loaded.kobo_popup or load(path) end
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return T.use("widgets").IconWidget:new{ file = file, width = size, height = size } end
T.patch("FernBluetoothPopup")
package.loaded.kobo_theme = nil -- Keep the stand-in for Play as it was.
local Popups = T.patch("KoboStatusPopups")
dofile = load

-- A Kobo that slept 5 minutes and wakes now. o: on (the trial), how, takes, at_once, kind ("playing", "paused", "stopped"),
-- unsaved (no saved headphones), and what W.setup takes (auto, hold, native). o.event(at) with o.at: this runs so many seconds after the write began.
local function wake(o)
    manager:quit()
    manager._exit_code = nil
    record, idle = {}, {}
    D = { how = "ok", takes = 0.7, writes = {}, set = 0 }
    D.writes[1] = { value = "1", from = 0, to = 0, ok = true }
    package.loaded["audiobook_wakewrite"], trial = nil, nil
    for name, fn in pairs(plain) do k.device[name] = fn end
    for name, fn in pairs(wifi) do network[name] = fn end
    network.quietWifi.enable_radio = radio_on
    local settings
    state, plugin, playback, settings, bt = W.setup{ paused = o.kind == "paused", auto = o.auto, hold = o.hold,
        native = o.native, manual_off = o.manual_off, charging = o.charging }
    local real = dofile(T.plugin() .. "/btmanager.lua")
    T.upvalue(real.powerOn, "bt_stack", "bluez")
    for _, name in ipairs({ "isPowered", "powerOn", "powerOff" }) do bt[name] = real[name] end
    settings.bt_background_wake_trial = o.on
    if o.kind == "stopped" then playback.state = "stopped" end
    if o.unsaved then settings.bt_device_addr = nil end
    bt.listAudioDevices = function() return {} end
    bt.startDiscovery = function() note("discovers"); return true end
    bt.stopDiscovery = function() end
    D.settings = settings
    local resume = plugin.media_sync.resume
    plugin.media_sync.resume = function(...) note("resume"); return resume(...) end
    plugin.stopReadAlong = function() note("read-along off"); playback.state = "stopped" end

    manager:show(class{ covers_fullscreen = true, paintTo = function() end }:new{}) -- without a window Fern ends
    k.device:onPowerEvent("Suspend")
    trial = package.loaded["audiobook_wakewrite"]
    if trial then
        trial.LOCK = folder .. "/write"
        trial.fork = function(work)
            check(type(work) == "function", "the write is the process's work")
            note("process")
            return begin("1", true) and 4242
        end
        trial.look = function(pid)
            eq(pid, 4242, "only the write's process is asked for")
            local write = D.writes[#D.writes]
            if k.clock < write.to then return "running" end
            return write.ok and "ok" or "failed"
        end
        trial.kill = function()
            local write = D.writes[#D.writes]
            note("kill")
            write.ok = false
            if D.how == "wedged" then write.wedged = true else write.to = k.clock end
        end
    end
    k.clock = k.clock + 300 * S
    state.dev.connected, state.dev.sink = false, false
    D.how, D.takes, D.at_once = o.how or "ok", o.takes or 0.7, o.at_once
    D.page = UI.buildBluetoothMenu(plugin) -- the page Bluetooth, as a wake shows it: Bluetooth is off
    if o.asleep then o.asleep() end
    record, idle = {}, {}
    local before = #D.writes
    -- The event meets the write at its start, middle or end; on Fern's thread it can only come after it.
    if o.event then
        local first = begin
        begin = function(...)
            local write = first(...)
            begin = first
            manager:schedule(write.from + math.floor(o.at * S), o.event)
            return write
        end
    end
    local started = k.clock
    k.device:onPowerEvent("Resume")
    if o.after then manager:scheduleIn(15, o.after) end
    local ticks, tick = {}, nil
    tick = function() ticks[#ticks + 1] = k.clock; manager:scheduleIn(0.05, tick) end
    tick()
    run(o.seconds or 25)
    manager:unschedule(tick)
    local result = { writes = {}, record = {}, times = {}, held = 0 }
    for i = before + 1, #D.writes do
        result.writes[#result.writes + 1] = D.writes[i].value
        result.first = result.first or D.writes[i]
    end
    result.writes = table.concat(result.writes, " ")
    for _, event in ipairs(record) do
        if event.what ~= "process" then
            result.record[#result.record + 1] = event.what
            result.times[#result.times + 1] = (event.at - started) / S
        end
    end
    result.order = table.concat(result.record, ", ")
    for i = 2, #ticks do result.held = math.max(result.held, (ticks[i] - ticks[i - 1]) / S - 0.05) end
    result.ends = ("resumes %d, pickers %d, stops %s, %s, radio %s, on %s, owed %s %s %s %s, saved %s"):format(
        state.resumes, state.pickers,
        tostring(state.stops), playback.state, tostring(adapter() ~= nil), tostring(powered()),
        tostring(plugin._bt_wake_request ~= nil), tostring(plugin._bt_restore_pending),
        tostring(bt._restore_request ~= nil), tostring(bt._readalong_power ~= nil), tostring(settings.bt_device_addr))
    return result
end
local function clean(name)
    if not trial then return end
    check(trial.finish("the test"), name .. ": no write is left")
    check(not open(trial.LOCK, "r") and not trial.held(), name .. ": no lock is left")
end
local function calm(name) -- nothing that must wait ran during a write
    for _, event in ipairs(idle) do check(not event.during, ("%s: %s during a write"):format(name, event.what)) end
end

-- Recorded with the plugin and the btmanager.lua from before the trial: what a wake does, and after how many seconds.
local ON = "write 1 %s, get Powered %s, set Powered %s, get Powered %s, get Powered %s"
local ROUTE = ", route search 1.8, Connect 1.8, route search 2.8, route search 3.8, route search 4.8"
local RECONNECT = "Resume 0.0, get Powered 0.1, " .. ON:format("0.1", "0.8", "0.8", "1.3", "1.8") .. ROUTE
local RESTORE = ON:format("0.5", "1.2", "1.2", "1.7", "2.2")
local TODAY = {
    { "narration playing at sleep", { kind = "playing" }, RECONNECT .. ", resume 4.8" },
    { "narration paused at sleep", { kind = "paused" }, RECONNECT },
    { "Automatic Bluetooth off", { kind = "paused", auto = false },
        "Resume 0.0, route search 0.0, read-along off 0.0, " .. RESTORE },
    { "after a Disconnect", { kind = "paused", auto = false, hold = "disconnect" }, "Resume 0.0, " .. RESTORE },
    { "without saved headphones", { kind = "stopped", unsaved = true }, "Resume 0.0, get Powered 0.1, "
        .. ON:format("0.1", "0.8", "0.8", "1.3", "1.8") },
    { "without PulseAudio", { kind = "playing", native = false }, "Resume 0.0, read-along off 0.1, write 1 0.5" },
    { "the write fails", { kind = "playing", how = "fails" },
        "Resume 0.0, get Powered 0.1, write 1 0.1, read-along off 0.8" },
    { "Bluetooth off by hand", { kind = "paused", manual_off = true }, "Resume 0.0" },
}
local function with(o, more)
    local new = {}
    for key, value in pairs(o) do new[key] = value end
    for key, value in pairs(more) do new[key] = value end
    return new
end
local function timed(r)
    local list = {}
    for i, what in ipairs(r.record) do
        if what:sub(1, 5) ~= "says " then list[#list + 1] = ("%s %.1f"):format(what, r.times[i]) end
    end
    return table.concat(list, ", ")
end
for _, case in ipairs(TODAY) do
    local name, o, want = unpack(case)
    local off = wake(o)
    eq(timed(off), want, name .. ", the trial off: the record of before")
    check(trial == nil and package.loaded["audiobook_wakewrite"] == nil, name .. ", off: nothing of the trial is loaded")
    for what, fn in pairs(plain) do eq(k.device[what], fn, name .. ", off: untouched " .. what) end
    for what, fn in pairs(wifi) do eq(network[what], fn, name .. ", off: untouched " .. what) end
    eq(network.quietWifi.enable_radio, radio_on, name .. ", off: untouched Wi-Fi radio")
    check(not bt._wake_write_guard and not bt.writeAtWake, name .. ", off: untouched Bluetooth manager")
    if off.first then check(off.held > 0.69 and not off.first.background, name .. ", off: Fern waits for the write") end

    local on = wake(with(o, { on = true }))
    eq(on.order, off.order, name .. ": the same record in the background")
    eq(on.writes, off.writes, name .. ": the same writes")
    eq(on.ends, off.ends, name .. ": the same end")
    for i, at in ipairs(on.times) do
        check(math.abs(at - (off.times[i] or 0)) < 0.06, ("%s: %s when it was, %.3f s"):format(name, on.record[i], at))
    end
    if on.first then check(on.first.background and on.held < 0.02, name .. ": Fern goes on") end
    calm(name)
    clean(name)
end

-- ── Nothing crosses the write ────────────────────────────────────────────
local function sleep() k.device:onPowerEvent("Suspend") end
local function resumed() k.device:onPowerEvent("Resume") end
local loadManager = T.upvalue(App._initSubmodules, "loadBluetoothManager")
local function another() -- a Bluetooth manager of its own, as Home and every book load one
    local new = loadManager(T.plugin() .. "/")
    T.upvalue(new.getStackType, "bt_stack", "bluez")
    new.hasNativePulse, new.listAudioDevices = bt.hasNativePulse, bt.listAudioDevices
    return new
end
local function opened() -- Home closes, and the book it opens looks for the saved headphones
    plugin:onCloseWidget()
    local book = setmetatable({ _bt_closed = false, bt_manager = another() }, { __index = plugin })
    manager:scheduleIn(2, function()
        if book.bt_manager:autoReadAlongBluetoothEnabled(book) then book.bt_manager:restoreSavedDevice(book) end
    end)
end
local function tap(label) -- a row of the page Bluetooth
    for _, row in ipairs(D.page) do
        if row.kobo_panel_label == label or row.text == label then
            return row.callback{ item_table = D.page, updateItems = function() end }
        end
    end
    error("no row " .. label)
end
local function connect(address, hooks) -- a tap on headphones
    UI.btQuickConnect(plugin, { address = address, name = "Headphones", paired = true }, nil, nil, hooks ~= nil, nil,
        hooks, not hooks and function(ok) note(ok and "went on" or "no connection") end or nil)
end
local EVENTS = {
    ["Turn Bluetooth on in Bluetooth settings"] = function() tap("Turn Bluetooth on") end,
    ["the switch in the Bluetooth popup"] = function()
        Popups.openBluetooth{ audiobook = plugin, bluetoothUI = UI }:activate("power")
    end,
    ["Auto-enable for read-along on"] = function() tap("Auto-enable for read-along") end,
    ["Play"] = function() plugin:_startReaderAudiobook(function() note("starts") end, true) end,
    ["Play in the player"] = function()
        local player = plugin.media_sync
        player.plugin, player.media_engine._pulse_clock = plugin, true
        player.media_engine.releasePausedPulse = function() end
        MediaSync.resume(player)
    end,
    ["Scan"] = function() tap("Scan for devices…") end,
    ["Scan, then Cancel"] = function()
        tap("Scan for devices…")
        manager:scheduleIn(7, function() tap("Scanning for devices…") end) -- it is looking for them by then
    end,
    ["Connect"] = function() connect(SAVED) end,
    ["Connect in Choose a device"] = function()
        connect(SAVED, { report = function(ok, _, kind)
            note(("%s %s"):format(ok and "went on" or "no connection", tostring(kind)))
        end })
    end,
    ["a new sleep"] = sleep,
    ["a short sleep"] = function() sleep(); manager:scheduleIn(1, resumed) end,
    ["a second wake"] = resumed,
    ["Exit"] = function() plugin:onCloseWidget(); k.device:exit() end,
    ["the book closes"] = function() plugin:onCloseDocument(); plugin:onCloseWidget() end,
    ["a book opens from Home"] = opened,
    ["Auto-enable for read-along off"] = function() tap("Auto-enable for read-along") end,
    ["Forget device"] = function()
        local device = { address = SAVED, name = "Headphones", paired = true }
        bt.listAudioDevices = function() return { device } end
        local held = UI.btDeviceHoldMenu(plugin, device)
        held.list:activate("forget")
        local question = next(held.children)
        question:activate("primary")
    end,
    ["a new headset choice"] = function() connect(OTHER) end,
    ["a connection canceled"] = function() plugin:holdReadAlongBluetooth(nil) end,
    ["Bluetooth on by hand"] = function()
        bt:powerOnReadAlong(function() return true end, function(ok) note(ok and "went on" or "stays off") end)
    end,
    ["the end without a close"] = function() k.device:exit() end,
    ["power off"] = function() k.device:powerOff() end,
    ["a restart of the Kobo"] = function() k.device:reboot() end,
    ["Bluetooth off by hand"] = function()
        plugin:holdReadAlongBluetooth(true, "off")
        note(bt:powerOff() and "went off" or "stays on")
    end,
    ["Bluetooth off and on by hand"] = function()
        plugin:holdReadAlongBluetooth(true, "off")
        bt:powerOff()
        manager:scheduleIn(1, function()
            plugin:holdReadAlongBluetooth(false)
            bt:powerOnReadAlong(function() return true end, function(ok) note(ok and "went on" or "stays off") end)
        end)
    end,
    ["standby"] = function() k.device:standby() end,
    ["Wi-Fi off"] = function() network:turnOffWifi() end,
    ["Wi-Fi on"] = function() network:turnOnWifi(); network.quietWifi.enable_radio() end,
}
local WAYS = { -- without PulseAudio these go another way
    ["Turn Bluetooth on in Bluetooth settings"] = true, ["the switch in the Bluetooth popup"] = true, ["Play"] = true,
    ["Play in the player"] = true, ["Scan"] = true, ["Scan, then Cancel"] = true,
}
local function fits(event, base, at_once)
    -- Without the trial it opens after the write, shows Bluetooth on, and a tap turns it off.
    if at_once and event == "the switch in the Bluetooth popup" then return false end
    if event == "Auto-enable for read-along off" and base.auto == false then return false end -- it is off
    if event == "Auto-enable for read-along on" and base.auto ~= false then return false end
    return base.native ~= false or not (WAYS[event] or event:find("by hand", 1, true))
end
local function count(r, what)
    local n = 0
    for _, found in ipairs(r.record) do if found == what then n = n + 1 end end
    return n
end
local WAKES = { { kind = "playing" }, { kind = "paused", auto = false }, { kind = "playing", native = false },
    { kind = "stopped", unsaved = true }, { kind = "paused", hold = "disconnect" }, { kind = "paused" } }
local WRITES = { { "ok", 0.7 }, { "ok", 2 }, { "fails", 0.7 }, { "fails", 2 }, { "fails once", 0.7 }, { "fails once", 2 },
    { "dies", 0.3 }, { "ok", 0.7, true } } -- the last with an adapter that is on at once
local ASKS = { ["get Powered"] = true, ["route search"] = true } -- a look, that repeats while something runs
for event, act in pairs(EVENTS) do
    for number, base in ipairs(WAKES) do
        for _, write in ipairs(WRITES) do
            local moments = { start = 0, middle = write[2] / 2, ["end"] = write[2] - 0.001 }
            for when, at in pairs(fits(event, base, write[3]) and moments or {}) do
                local name = ("%s at the %s of a %.1f s write that is %s, wake %d"):format(event, when, write[2], write[1], number)
                if write[3] then name = name .. ", the adapter on at once" end
                local o = with(base, { how = write[1], takes = write[2], at_once = write[3], event = act, at = at, seconds = 30 })
                local today = wake(o)
                local now = wake(with(o, { on = true }))
                check(now.first and now.first.background, name .. ": the write runs in the background")
                eq(now.writes, today.writes, name .. ": the same writes in the same order")
                eq(now.ends, today.ends, name .. ": the same end")
                for _, side in ipairs({ today.record, now.record }) do
                    for _, what in ipairs(side) do
                        if not ASKS[what] then eq(count(now, what), count(today, what), name .. ": as often " .. what) end
                    end
                end
                calm(name)
                clean(name)
            end
        end
    end
end

-- What Bluetooth says during the write, from the manager of the wake and from one loaded meanwhile.
for number, base in ipairs(WAKES) do
    for _, act in ipairs(base.native ~= false and { "isPowered", "powerOn" } or { "isPowered" }) do
        for _, which in ipairs({ "its", "a new" }) do
            local name = ("%s of %s manager during the write, wake %d"):format(act, which, number)
            local answer, asked, waited
            wake(with(base, { on = true, at = 0.3, event = function()
                local radio = which == "its" and bt or another()
                local before, from = #record, k.clock
                answer = radio[act](radio)
                asked, waited = #record - before, (k.clock - from) / S
            end }))
            if act == "isPowered" then
                check(answer == false and asked == 0 and waited < 0.01, name .. ": off, and BlueZ is not asked")
            else
                check(answer == true and waited > 0.39, name .. ": it waits, and Bluetooth is on")
            end
            eq(#D.writes, 3, name .. ": on, off for the sleep, on, and no other write")
            clean(name)
        end
    end
end

-- ── A write that never ends ──────────────────────────────────────────────
for number, base in ipairs(WAKES) do
    local fails = wake(with(base, { how = "fails", seconds = 40 }))
    local hangs = wake(with(base, { on = true, how = "hangs", seconds = 40 }))
    local name = "a write that never ends, wake " .. number
    eq(hangs.writes, fails.writes, name .. ": the same writes as a failed one today")
    eq(hangs.ends, fails.ends, name .. ": it ends like a failed one today")
    eq(count(hangs, "kill"), 1, name .. ": stopped once")
    check(math.abs(hangs.first.to - hangs.first.from - trial.LIMIT * S) < 0.1 * S, name .. ": at the limit")
    check(hangs.held < 0.02, name .. ": Fern goes on all the time")
    clean(name)
    for event, act in pairs(EVENTS) do
        for _, at in ipairs(fits(event, base) and { 0, 7, 14.9 } or {}) do
            local label = ("%s, %s after %.1f s"):format(name, event, at)
            -- As after a failed write today, but the next write works, or the driver would hang Fern for good.
            local function acted()
                D.how = "ok"
                act()
            end
            local o = with(base, { event = acted, at = at, seconds = 60 })
            local today = wake(with(o, { how = "fails" }))
            local now = wake(with(o, { on = true, how = "hangs" }))
            eq(now.writes, today.writes, label .. ": the same writes")
            eq(now.ends, today.ends, label .. ": the same end")
            check(now.held < trial.LIMIT + 1, label .. ": the wait has a limit")
            calm(label)
            clean(label)
        end
    end
end

-- Not even the kill ends it: the driver is left alone until it is free.
do
    local blocked, off, on, wifi_on, new_on
    wake{ on = true, kind = "playing", how = "wedged", event = function()
        off = bt:powerOff()
        on = bt:powerOn()
        wifi_on = network:turnOnWifi()
        new_on = another():powerOn()
        check(not bt:isPowered(), "a wedged write: Bluetooth is not on")
        k.device:onPowerEvent("Suspend")
        local radio = {}
        plugin:onFernPrepareBluetoothSleep(radio)
        blocked = radio.blocked
        k.device:onPowerEvent("Resume")
    end, at = 1, seconds = 40 }
    check(off == false and on == false, "a wedged write: Bluetooth goes neither off nor on")
    check(new_on == false, "a wedged write: nor does the next book turn it on")
    check(wifi_on == false, "a wedged write: Wi-Fi does not start")
    eq(blocked, true, "a wedged write: the kernel does not sleep on it")
    local writes = #D.writes
    run(30)
    eq(#D.writes, writes, "a wedged write: no other one starts")
    check(trial.finish("the test") == false, "a wedged write: known to be there")
    D.writes[writes].to = k.clock
    run(2)
    clean("a wedged write that ended at last")
    D.how = "ok"
    check(bt:powerOn() == true, "then Bluetooth can be turned on again")
end
-- Exit goes on without it.
for number, base in ipairs(WAKES) do
    local r = wake(with(base, { on = true, how = "wedged", seconds = 40, at = 0, event = EVENTS["Exit"] }))
    check(count(r, "exit") == 1 and r.held < trial.LIMIT + 1.1, "a wedged write, wake " .. number .. ": Exit waits 16 s at most")
end
-- A sleep and a wake beside it, with hci0 there or not: neither writes. Once it has ended, the next wake turns Bluetooth on.
for number, base in ipairs(WAKES) do
    for _, early in ipairs({ false, true }) do
        local name = ("a wedged write, wake %d, hci0 %s"):format(number, early and "there" or "not there")
        local r = wake(with(base, { on = true, how = "wedged", seconds = 40, at = 17, event = function()
            D.early = early
            k.device:onPowerEvent("Suspend")
            manager:scheduleIn(1, function() k.device:onPowerEvent("Resume") end)
        end }))
        eq(r.writes, "1", name .. ": no other write")
        k.device:onPowerEvent("Suspend")
        D.how, D.early, D.writes[#D.writes].to = "ok", false, k.clock
        k.device:onPowerEvent("Resume")
        run(10)
        check(adapter() ~= nil, name .. ": Bluetooth is back with the next wake")
        clean(name)
    end
end

-- ── The write of a Fern that crashed still runs ──────────────────────────
for number, base in ipairs(WAKES) do
    local name = "an earlier write still runs, wake " .. number
    local lock
    local function failures() return logged("back on after sleep: failed") + logged("wake Bluetooth route failed") end
    said = {}
    local fails = wake(with(base, { how = "fails" }))
    local told = failures()
    said = {}
    local now = wake(with(base, { on = true, asleep = function() -- the lock, held from outside
        lock = assert(open(trial.LOCK, "w"))
        eq(ffi.C.flock(ffi.C.fileno(lock), 2 + 4), 0, name .. ": the lock is taken")
    end }))
    lock:close()
    os.remove(trial.LOCK)
    eq(now.writes, "", name .. ": no write beside it")
    eq(now.ends, fails.ends, name .. ": it ends like a failed one today")
    eq(count(now, "read-along off"), count(fails, "read-along off"), name .. ": read-along ends as often")
    eq(logged("an earlier Bluetooth write still runs"), 1, name .. ": the reason is told once")
    eq(logged("cannot resume") + logged("could not turn Bluetooth on"), 0, name .. ": and no other one")
    eq(failures(), told, name .. ": the failure is told as often as today")
    clean(name)
end

-- ── No process, and the switch ───────────────────────────────────────────
for name, spoil in pairs({
    ["no process starts"] = function() trial.fork = function() return false end end,
    ["no lock can be made"] = function() trial.LOCK = folder .. "/none/write" end,
}) do
    for number, base in ipairs(WAKES) do
        local today = wake(base)
        local now = wake(with(base, { on = true, asleep = spoil }))
        eq(timed(now), timed(today), ("%s, wake %d: the record of today"):format(name, number))
        eq(now.ends, today.ends, ("%s, wake %d: the end of today"):format(name, number))
        check(not now.first.background, name .. ": Fern writes itself")
        clean(name)
    end
end
for number, base in ipairs(WAKES) do
    local name = "the switch, wake " .. number
    local function set(value) return function() D.settings.bt_background_wake_trial = value end end
    local off = wake(with(base, { on = true, asleep = set(false) }))
    check(not off.first.background, name .. ": it is read at the wake")
    check(not wake(with(base, { asleep = set(true) })).first.background, name .. ": without a sleep under it, nothing changes")
    local normal = wake(with(base, { on = true }))
    local during = wake(with(base, { on = true, event = set(false), at = 0.3 }))
    check(during.first.background and during.order == normal.order, name .. ": a power-on that runs goes on as it began")
    if base.native ~= false then
        -- Bluetooth turned off and on long after the wake is no wake.
        wake(with(base, { on = true, after = EVENTS["Bluetooth off and on by hand"] }))
        local last = D.writes[#D.writes]
        check(last.value == "1" and not last.background, name .. ": by hand, Bluetooth is turned on as today")
        -- Nor is it after a sleep on the charger, which left Bluetooth on: that wake had no write.
        local charging = wake(with(base, { on = true, charging = true, after = EVENTS["Bluetooth off and on by hand"] }))
        eq(charging.writes, "0 1", name .. ": on the charger, only by hand")
        check(not D.writes[#D.writes].background, name .. ": and that is as today")
        -- Turned on by hand before the wake gets to it, Bluetooth needs no write of the wake either.
        local sooner = wake(with(base, { on = true, after = EVENTS["Bluetooth off and on by hand"], asleep = function()
            manager:scheduleIn(0.05, EVENTS["Bluetooth on by hand"])
        end }))
        eq(sooner.writes, "1 0 1", name .. ": by hand before the wake")
        check(not D.writes[#D.writes].background, name .. ": and later by hand, as today")
    end
end

T.finish()
