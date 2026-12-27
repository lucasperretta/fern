-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- rounds: installed
-- Bluetooth goes off while an earlier turn-on still waits for the adapter's answer, and is asked for again at once: by a
-- quick sleep and wake, or by hand. The driver's 0 undid the 1 of that turn-on, so the new request writes a 1 of its own,
-- and Bluetooth ends as the last request says. Requests without an off between them still share one turn-on.
-- The plugin's sleep, wake and Bluetooth settings code and the Kobo's own btmanager.lua are real; the driver is a model.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local W, util, S = T.use("sleep"), require("ffi/util"), 1000000
local App, manager = W.App, k.ui.manager
local UI = dofile(T.plugin() .. "/btui.lua")
T.upvalue(App._prepareBackgroundWake, "PLUGIN_PATH", T.plugin() .. "/")
local folder = T.folder()
for _, name in ipairs({ "onPowerEvent", "standby", "exit", "powerOff", "reboot" }) do k.device[name] = function() end end

-- ── The driver ───────────────────────────────────────────────────────────
-- A 1 takes 0.7 s and brings hci0, a 0 takes 0.1 s and takes it away. A new adapter is off, and on 0.6 s after "set
-- Powered". D.off: "fails" (the 0 is refused), "lost" (it ends well, and hci0 stays).
local D, state, plugin, settings, bt
local function write(value, background)
    check(k.clock >= D.free, "no write overlaps another")
    D.writes[#D.writes + 1] = value
    local ok = value == "1" or D.off ~= "fails"
    D.free = k.clock + (value == "1" and 0.7 or 0.1) * S
    if value == "1" then D.since, D.set = D.free, nil elseif not D.off then D.since, D.set = nil, nil end
    if not background then k.clock = D.free end
    return ok
end
function util.writeToSysfs(value, path)
    eq(path, "/dev/wmtBluetooth", "the driver's node")
    return write(value)
end
local function adapter() return D.since ~= nil and k.clock >= D.since end
local function powered() return adapter() and D.set ~= nil and k.clock - D.set >= 0.6 * S end
local execute, popen, open = os.execute, io.popen, io.open
os.execute = function(cmd)
    if cmd == "test -d /sys/class/bluetooth/hci0" then return adapter() and 0 or 256 end
    return execute(cmd)
end
io.open = function(path, ...)
    if path == "/sys/class/bluetooth/hci0/uevent" then return adapter() and { close = function() end } or nil end
    return open(path, ...)
end
io.popen = function(cmd)
    if not state then return popen(cmd) end
    state.powered = powered()
    if not state.powered then state.dev.connected, state.dev.sink = false, false end
    local out
    if cmd:find("pidof bluetoothd", 1, true) then
        out = "77"
    elseif cmd:find('"Powered"', 1, true) then
        if cmd:find("Properties.Set", 1, true) and adapter() then D.set = D.set or k.clock end
        out = "variant boolean " .. tostring(state.powered) .. (adapter() and "\n__EXIT:0" or "\n__EXIT:1")
    end
    if out then return { read = function() return out end, close = function() return true end } end
    return popen(cmd)
end

-- A session with Bluetooth on. trial: the Background Bluetooth wake trial is on.
local function start(trial, o)
    D = { writes = {}, free = 0, since = 0, set = 0 }
    package.loaded["audiobook_wakewrite"] = nil
    local _
    state, plugin, _, settings, bt = W.setup(o)
    local real = dofile(T.plugin() .. "/btmanager.lua")
    T.upvalue(real.powerOn, "bt_stack", "bluez")
    for _, name in ipairs({ "isPowered", "powerOn", "powerOff" }) do bt[name] = real[name] end
    bt.listAudioDevices = function() return {} end
    settings.bt_background_wake_trial = trial
end
local function sleep()
    plugin:onSuspend()
    local write_job = package.loaded["audiobook_wakewrite"]
    if write_job and not D.modeled then
        D.modeled = true
        write_job.LOCK = folder .. "/write"
        write_job.fork = function() return write("1", true) and 4242 end
        write_job.look = function() return k.clock < D.free and "running" or "ok" end
    end
end
local function writes() return table.concat(D.writes, " ") end
local function said(text)
    for _, window in ipairs(k.ui.windows()) do
        if tostring(window.text):find(text, 1, true) then return true end
    end
    return false
end

-- ── Asleep and awake again ───────────────────────────────────────────────
-- The second sleep comes so long after the first wake, and the second wake so long after that sleep.
for _, trial in ipairs({ false, true }) do
    for _, case in ipairs({ { "narration playing", {} }, { "Automatic Bluetooth off", { auto = false, paused = true } } }) do
        for _, after in ipairs({ 0.3, 0.9, 1.3, 1.45, 1.6 }) do
            for _, asleep in ipairs({ 0, 0.1, 0.3, 1, 60 }) do
                local name = ("%s, trial %s, asleep %.2f s after the wake for %.1f s"):format(
                    case[1], trial and "on" or "off", after, asleep)
                start(trial, case[2])
                sleep()
                W.advance(300)
                plugin:onResume()
                W.advance(after)
                sleep()
                check(not adapter(), name .. ": off for the sleep")
                local before = writes()
                W.advance(asleep)
                plugin:onResume()
                W.advance(25)
                eq(writes(), before .. " 1", name .. ": the wake has a write of its own")
                check(powered(), name .. ": Bluetooth is on")
                check(not bt._readalong_power and not bt._restore_request and not plugin._bt_restore_pending,
                    name .. ": nothing is left waiting")
                if case[2].auto ~= false then
                    check(state.dev.connected and state.resumes == 1, name .. ": the headphones are back, and narration goes on")
                end
            end
        end
    end
end

-- ── By hand, in Bluetooth settings ───────────────────────────────────────
local function tap(label)
    for _, row in ipairs(UI.buildBluetoothMenu(plugin)) do
        if row.text == label then return row.callback() end
    end
    error("no row " .. label)
end
local function failed(seconds) -- the failure was on screen
    local found = false
    for _ = 1, seconds do
        W.advance(1)
        found = found or said("Could not turn Bluetooth on")
    end
    return found
end
for _, kind in ipairs({ "with headphones", "without headphones", "after a wake with the trial on" }) do
    for _, between in ipairs({ 0, 0.1, 0.25, 1 }) do
        local name = ("off, then on %.2f s later, %s"):format(between, kind)
        start(kind:find("trial") ~= nil, { paused = true })
        if kind == "without headphones" then settings.bt_device_addr = nil end
        if kind:find("trial") then
            sleep()
            plugin:onResume()
            W.advance(25)
            D.writes = {}
        end
        tap("Turn Bluetooth off")
        W.advance(5)
        tap("Turn Bluetooth on")
        -- BlueZ says on 0.6 s after it was asked, and the turn-on looks each half second: here it has not looked yet.
        W.advance(1.45)
        check(powered() and bt._readalong_power, name .. ": on, and the turn-on still waits")
        tap("Turn Bluetooth off")
        check(not adapter(), name .. ": off again")
        W.advance(between)
        tap("Turn Bluetooth on")
        check(not failed(25), name .. ": no failure is told")
        eq(writes(), "0 1 0 1", name .. ": each request has its write")
        check(powered(), name .. ": Bluetooth is on")
        check(not bt._readalong_power, name .. ": nothing is left waiting")
    end
end
start(false, { paused = true }) -- the last request is an off
tap("Turn Bluetooth off")
W.advance(1)
tap("Turn Bluetooth on")
W.advance(1.45)
tap("Turn Bluetooth off")
W.advance(0.1)
tap("Turn Bluetooth on")
W.advance(1.45)
tap("Turn Bluetooth off")
W.advance(25)
eq(writes(), "0 1 0 1 0", "off at the end: each request has its write")
check(not adapter() and not bt._readalong_power, "off at the end: Bluetooth stays off")

-- ── Who shares a turn-on ─────────────────────────────────────────────────
-- Each asks for Bluetooth and notes the answer, with the seconds since the start.
local told, from
local function ask(who)
    bt:powerOnReadAlong(function() return true end, function(ok)
        told[#told + 1] = ("%s %s %.1f"):format(who, tostring(ok), (k.clock - from) / S)
    end)
end
local function asks(between, off, before_first)
    start(false, { paused = true })
    bt:powerOff()
    W.advance(1)
    D.writes, told, from = {}, {}, k.clock
    if before_first then before_first() end
    ask("first")
    W.advance(0.6)
    D.off = off
    if between then between() end
    D.off = nil
    ask("second")
    W.advance(25)
    return writes(), table.concat(told, ", ")
end
local made, answers = asks()
eq(made, "1", "two requests without an off: one write")
eq(answers, "first true 1.7, second true 1.7", "two requests without an off: one answer, at the same time")
made, answers = asks(function() check(bt:powerOff(), "it goes off") end)
eq(made, "1 0 1", "an off between them: a write each")
eq(answers, "first true 3.1, second true 3.1", "an off between them: whoever still waits hears of the new turn-on, once")
made, answers = asks(function() check(not bt:powerOff(), "the off fails") end, "fails")
eq(made, "1 0", "an off that the driver refuses: Bluetooth never went off, so they share the turn-on")
eq(answers, "first true 1.7, second true 1.7", "an off that the driver refuses: as without it")
made, answers = asks(function() check(not bt:powerOff(), "hci0 stays") end, "lost")
eq(made, "1 0", "an off that leaves hci0: no second write, as an adapter that is there needs none")
check(answers:find("first true", 1, true) and answers:find("second true", 1, true), "an off that leaves hci0: both hear of it")

-- An off and no new request: whoever still waits is told of the failure, when it was told before.
start(false, { paused = true })
bt:powerOff()
W.advance(1)
D.writes, told, from = {}, {}, k.clock
ask("first")
W.advance(0.6)
bt:powerOff()
W.advance(25)
eq(writes(), "1 0", "an off alone: nothing turns Bluetooth on again")
eq(table.concat(told, ", "), "first false 6.2", "an off alone: the failure is told when it was")

T.finish()
