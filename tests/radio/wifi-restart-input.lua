-- run-host:
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- The Wi-Fi restart and a reader who touches the Kobo meanwhile, on KOReader's own scheduler and input loop:
-- input reaches Fern only when that loop polls it, as on the Kobo. Painting the restart notice takes 1.1 s, and
-- writing the settings 5 ms each.
--   * After a wake, a tap queued while the notice paints, or while another task runs past the last look's
--     second, is handled before that last look: no restart, the message instead (11.5 Y14). KOReader runs every
--     due task before it polls input, so the last look waits for a poll of its own, through a message queue.
--   * Without input the restart goes on, also while the radio log is still being saved.
--   * At startup the 30 s since Fern opened count again at the last look (Y16), as they do after a wake.
--   * With KOReader's debug mode on, which stops with an error when a task that was never set is scheduled or
--     removed, the restart runs just the same.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local GUARD = "/mnt/onboard/.adds/koreader/fern-wifi-restart.guard"
local DEAF, RADIO_LOG = "/tmp/fern-wifi-radio-deaf", "/tmp/fern-wifi-radio-log"
local TOOL = "/mnt/onboard/.adds/fern-tools/tools.sh"
local RESTARTING = "show Wi-Fi isn’t responding. Restarting the Kobo…"
local MESSAGE = "show Wi-Fi isn’t responding. Restart the Kobo to fix it."
local PAINT = 1.1

-- o.wake: the restore after a sleep, else the one of a session opened from Kobo Home. o.at: seconds after the
-- wake or the opening when the restart starts. o.log: "saved", "saving" for 2 s more, or "none". o.tool: the
-- Fern tools can save one. o.tap: a tap halfway through the notice's paint; o.tap_at: one so long after the
-- restart starts. o.slow: { at, takes }, a task of somebody else that is due then, runs so long and schedules a
-- follow-up. o.cancel: a cancel during the last look. o.debug: KOReader's debug mode.
local function debugMode(manager) -- stock's own checks around its scheduler
    local dbg = dofile(T.stock() .. "/frontend/dbg.lua")
    local file = assert(io.open(T.stock() .. "/frontend/ui/uimanager.lua", "rb"))
    local source = file:read("*a"); file:close()
    dbg:turnOn()
    for _, name in ipairs({ "schedule", "scheduleIn", "unschedule" }) do
        local first = assert(source:find("dbg:guard(UIManager, '" .. name .. "',", 1, true), name .. " has a debug check in stock")
        local _, last = assert(source:find("end)", first, true))
        local code = "local dbg, UIManager = ...\n" .. source:sub(first, last)
        assert(loadstring(code, "=stock's debug check of " .. name))(dbg, manager)
    end
    check(not pcall(manager.unschedule, manager, nil), "debug mode refuses to remove a task that was never set")
end
local function restart(o)
    local W = session{ ui = "stock", getenv = { FERN_HOME_LAUNCH = not o.wake and "1" or nil } }
    local k, manager, inputs, idle = W.k, W.manager, {}, false
    if o.debug then debugMode(manager) end
    local Widget = require("ui/widget/widget")
    require("ui/widget/infomessage").new = function(_, options) return Widget:new(options) end
    manager._window_stack[1] = { widget = Widget:new{ text = "the page" } }
    local function takes(seconds) k.clock = k.clock + math.floor(seconds * 1000000 + 0.5) end
    local note, painting = W.note, false
    function W.note(row) if row == RESTARTING then painting = true end; note(row) end
    function manager._repaint()
        if not painting then return end
        painting = false
        if o.tap then inputs[1] = k.clock + PAINT / 2 * 1000000 end
        takes(PAINT)
    end
    function manager.handleInputEvent()
        W.note("tap")
        if o.power then W.quiet:cancel() end
    end
    function W.command(line)
        if o.sync and line == "sync" then
            inputs[1] = k.clock + 10000
            takes(0.05)
        end
        return 0
    end
    function manager.flushSettings() takes(0.005) end
    G_reader_settings.flush = function() takes(0.005) end
    function k.device.input.waitEvent(_, _, deadline)
        if inputs[1] and (not deadline or inputs[1] <= math.max(k.clock, deadline)) then
            k.clock = math.max(k.clock, table.remove(inputs, 1))
            return { { tap = true } }
        end
        if not deadline then idle = true; return end -- nothing left to do: the loop would block here
        k.clock = math.max(k.clock, deadline)
    end

    if o.wake then
        takes(600) -- long after the opening
        W.quiet:sleeping()
        W.wake_after(120)
        eq(W.quiet:woke(), true, o[1] .. ": the wake follows a sleep")
    end
    takes(o.at)
    W.put(DEAF)
    if o.log ~= "none" then W.put(RADIO_LOG, o.log == "saving" and "running\n" or "saved\n") end
    if o.tool then W.put(TOOL) end
    if o.log == "saving" then manager:scheduleIn(2, function() W.put(RADIO_LOG, "saved\n") end) end
    local ran, started = pcall(W.quiet.startupRestart, W.quiet, 0, o.wake)
    eq(ran and started or tostring(started), true, o[1] .. ": the restart starts")
    if o.slow then
        manager:scheduleIn(o.slow.at, function() takes(o.slow.takes); manager:nextTick(function() end) end)
    end
    if o.cancel then -- Off, a sleep or an exit, while the last look waits for the input
        local insert = manager.insertZMQ
        function manager.insertZMQ(...)
            local queue = insert(...)
            W.quiet:cancel()
            return queue
        end
    end
    if o.starting then
        manager:scheduleIn(0.5, function()
            T.module("apps/reader/readerui", { instance = { audiobook = { _audiobook_pending_start = {} } } })
        end)
    end
    if o.tap_at then inputs[1] = k.clock + o.tap_at * 1000000 end
    for _ = 1, 500 do
        if idle or W.count("reboot") > 0 then break end
        local ok, err = pcall(manager.handleInput, manager)
        if not ok then T.failed(o[1] .. ": the restart stops with an error: " .. tostring(err)); break end
    end
    check(not manager._zeromqs[1], o[1] .. ": no message queue left behind")
    return W
end
local function at(W, row)
    for i, found in ipairs(W.rows) do if found == row then return i end end
    return 0
end

for _, wake in ipairs({false, true}) do
    for _, offset in ipairs({-1, 0, 1}) do
        local W = session{ getenv = { FERN_HOME_LAUNCH = "1" } }
        local q = W.quiet
        q.restart_wake, q.woke_at, q.opened_at = wake, W.k.clock, W.k.clock
        W.k.clock = W.k.clock + 30000000 + offset
        eq(q:restartBlocker() ~= nil, offset > 0, "restart window at 30 seconds plus " .. offset .. " microseconds")
    end
end
for _, case in ipairs({
    { "tap during sync at launch", at = 12, sync = true },
    { "tap during sync after wake", at = 12, wake = true, sync = true },
    { "Power during sync", at = 12, wake = true, sync = true, power = true },
    { "at launch, a tap while the notice paints", at = 12, tap = true },
    { "at launch, a tap while saving the radio log", at = 12, log = "saving", tap_at = 1.5 },
    { "at launch, Play starts while saving the radio log", at = 12, starting = true },
    { "at wake, Play starts while saving the radio log", at = 12, starting = true, wake = true },
    { "after a wake, a tap while the notice paints", wake = true, at = 12, tap = true },
    { "after a wake, a tap while another task runs past the last look's second", wake = true, at = 12,
        slow = { at = 1.9, takes = 0.45 }, tap_at = 2.075 },
    { "after a wake, a tap while the radio log is saved", wake = true, at = 12, log = "saving", tap = true },
    { "at startup, the last look after 30 s", at = 29.5, late = true },
    { "after a wake, another task runs late and nobody touches the Kobo", wake = true, at = 12,
        slow = { at = 1.9, takes = 0.45 }, reboots = true },
    { "after a wake, nobody touches the Kobo", wake = true, at = 25, reboots = true },
    { "after a wake, nobody touches the Kobo while the radio log is saved", wake = true, at = 25, log = "saving", reboots = true },
    { "the radio log takes the wake past 30 seconds", wake = true, at = 28, log = "saving" },
    { "the radio log takes launch past 30 seconds", at = 28, log = "saving" },
    { "at startup, after 10 s", at = 10, reboots = true },
    { "debug mode, the radio log is saved already", at = 10, debug = true, reboots = true },
    { "debug mode, while the radio log is saved", at = 10, log = "saving", debug = true, reboots = true },
    { "debug mode, the restart saves the radio log", at = 10, log = "none", tool = true, debug = true, reboots = true },
    { "debug mode, no radio log and no Fern tools", at = 10, log = "none", debug = true },
    { "29.5 s after the wake: the final check is late", wake = true, at = 29.5 },
}) do
    local W, name = restart(case), case[1]
    check(at(W, RESTARTING) > 0, name .. ": the notice shows")
    eq(W.count("reboot"), case.reboots and 1 or 0, name .. ": restarts")
    eq(W.exists(GUARD), case.reboots == true, name .. ": the guard")
    if case.sync then
        eq(W.count("tap"),1,name .. ": input reached Fern")
        check(not W.exists(W.quiet.open_once_path),name .. ": removed one-shot flag")
    end
    eq(W.count(MESSAGE), (case.reboots or case.power) and 0 or 1, name .. ": the message")
    if case.reboots then check(at(W, "reboot") > at(W, RESTARTING), name .. ": the restart comes after the notice") end
    if case.tap or case.tap_at then
        check(at(W, "tap") > 0 and at(W, "tap") < at(W, MESSAGE), name .. ": the tap first, then the message")
    end
    if case.late then
        eq(W.count("log Kobo Wi-Fi: no automatic restart: more than 30 s since Fern opened"), 1, name .. ": the log says why")
        check(W.exists(DEAF), name .. ": the fault stays for the next opening from Kobo Home")
    end
end
do
    local W = restart({ "a cancel during the last look", wake = true, at = 12, cancel = true })
    check(at(W, RESTARTING) > 0, "a cancel during the last look: the notice had shown")
    eq(W.count("reboot"), 0, "a cancel during the last look: no restart")
    eq(W.exists(GUARD), false, "a cancel during the last look: no guard")
    eq(W.quiet.restarting, nil, "a cancel during the last look: nothing is pending")
    check(not W.manager:isWidgetShown(W.quiet.restart_notice), "a cancel during the last look: the notice is gone")
end
T.finish()
