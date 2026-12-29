-- run-host:
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/KoboStatusPopups.lua nickelmenu/wifi.py
-- covers: patches/*.lua
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- A Wi-Fi radio that stops answering, which only a restart of the Kobo fixes. What Fern does then: no silent
-- retries, one message, the reader's Wi-Fi choice kept, and at most one Wi-Fi restart, only for a fault found
-- when Fern opens from Kobo Home or by the restore after a sleep, and never under a reader or narration.
-- One session of Fern per case, on the clock of tests/support/wifi-world.lua.
local popen = io.popen -- before a scene replaces it
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local FAULT, DEAF, RADIO_LOG = "/tmp/fern-wifi-radio-fault", "/tmp/fern-wifi-radio-deaf", "/tmp/fern-wifi-radio-log"
local GUARD, SPENT = "/mnt/onboard/.adds/koreader/fern-wifi-restart.guard", "/tmp/fern-wifi-restart-spent"
local FLAG, TOOL = "/mnt/onboard/.adds/kobo-launch/open-fern-once", "/mnt/onboard/.adds/fern-tools/tools.sh"
local MESSAGE = "show Wi-Fi isn’t responding. Restart the Kobo to fix it."
local NOTICE = "Wi-Fi isn’t responding. Restarting the Kobo…"
local SAVE_LOG = "run /bin/sh '" .. TOOL .. "' radio-log 2>/dev/null | grep -q '^Saved '"
local QUIET, MANAGER = "log Kobo Wi-Fi: ", "log NetworkMgr:enableWifi: "
local LOG_SERVES = QUIET .. "the radio log of this fault was saved when it was recorded"
local SAVED = "saved" -- the network of a radio that hears nothing
local LOG_LATE = QUIET .. "the radio log before the restart did not end; skipping restart"

-- ── A session ───────────────────────────────────────────────────────────────────────────────────────────────
-- o.known: the fault is there when Fern starts. o.bring_up: what powering the radio on does: "fault" (default
-- of o.finds), "works", "deaf" (it registers and never finishes a scan) or "nothing"; it takes o.takes seconds.
-- o.home: opened from Kobo Home. o.off: Wi-Fi was off. o.tool: the exit status of the radio log, false: no tool.
local function fern(o)
    -- Use the release UIManager for the last input check and radio log cleanup.
    -- The latter can unschedule a nil poll when no earlier save is running.
    return session{ ui = "stock",
        settings = { wifi_was_on = not o.off, auto_restore_wifi = o.no_restore == nil, wifi_enable_action = "turn_on",
            fern_wifi_user_off = o.user_off },
        getenv = { FERN_HOME_LAUNCH = o.home and "1" or nil },
        before = function(W)
            local manager = W.manager
            local Widget = require("ui/widget/widget")
            for _, name in ipairs{ "infomessage", "confirmbox", "multiconfirmbox" } do
                require("ui/widget/" .. name).new = function(_, options) return Widget:new(options) end
            end
            function W.used()
                W.note("input")
                manager.event_hook:execute("InputEvent")
            end
            local tasks = manager._checkTasks
            function manager:_checkTasks()
                tasks(self)
                self:processZMQs()
                local last = self._task_queue[#self._task_queue]
                return last and last.time, self._now
            end
            W.bring_up = o.bring_up or "nothing"
            local function power_on()
                W.note("power on")
                W.sleep(o.takes or 0)
                if W.bring_up == "fault" then W.put(FAULT) end
                W.radio.on = W.bring_up == "works" or W.bring_up == "deaf"
                W.radio.connected = W.bring_up == "works"
                return W.radio.on
            end
            W.enable = power_on
            W.backend.turnOnWifi = power_on
            W.backend.getConfiguredNetworks = function() return W.bring_up == "deaf" and { { id = "0", ssid = SAVED, flags = "" } } or {} end
            W.backend.noAssociation = function() return true end
            W.backend.scanHears = function() W.sleep(20.5); return W.bring_up ~= "deaf" end
            function W.command(line)
                if line == "./wmt-wifi-power.sh deaf" then W.put(DEAF); return 3 end
                if line:find("radio-log", 1, true) then
                    if W.during_log then W.during_log() end
                    -- The tool prints its result and exits zero on a full disk.
                    if o.full then return line:find("grep -q '^Saved '", 1, true) and 1 or 0 end
                    return o.tool or 0
                end
                return 0
            end
            if o.tool ~= false then W.put(TOOL) end
            if o.known then W.put(FAULT) end
            for _, path in ipairs(o.files or {}) do W.put(path) end
            if o.before then o.before(W) end
        end,
    }
end
-- Audiobook Read-Along with narration that plays, or is paused.
local function narrate(paused)
    T.module("apps/reader/readerui", { instance = { audiobook = { media_engine = {
        isPlaying = function() return true end, isPaused = function() return paused == true end } } } })
end
-- Sleep and wake, as the network listener hears of them. o.slept: how long the kernel slept (120 s); o.refused: it
-- refused the sleep after 1.2 s; o.cable: Fern skipped it. o.clock_fails: a clock read fails when sleep starts.
local function sleep_and_wake(W, o)
    local listener = require("ui/network/networklistener")
    if o.earlier then W.wake_after(120) end
    W.clock_fails.CLOCK_MONOTONIC = o.clock_fails
    listener:onSuspend()
    W.clock_fails.CLOCK_MONOTONIC = nil
    if o.refused then W.pass(1.2) elseif not o.cable then W.wake_after(120) end
    W.network.wifi_was_on = true -- Wi-Fi was on before the sleep
    W.note("woke")
    listener:onResume()
end
-- Once the restart notice shows, `act` runs before anything else that is due.
local function when_noticed(W, act)
    local note = W.note
    function W.note(row)
        note(row)
        if row == "show " .. NOTICE then W.manager:nextTick(act) end
    end
end

-- ── What to expect ──────────────────────────────────────────────────────────────────────────────────────────
local function in_order(W, expected, name)
    local at = 1
    for _, row in ipairs(expected) do
        while W.rows[at] and W.rows[at] ~= row do at = at + 1 end
        if not check(W.rows[at], name .. ": missing or out of order: " .. row) then
            print(table.concat(W.rows, "\n"))
            return
        end
        at = at + 1
    end
end
local function files(W, expected, name)
    local function there(path) return tostring(W.exists(path)) end
    eq(("guard=%s flag=%s spent=%s radio-log=%d"):format(there(GUARD), there(FLAG), there(SPENT), W.count(SAVE_LOG)), expected,
        name .. ": files")
end
local NONE = "guard=false flag=false spent=false radio-log=0"
local LOGGED = "guard=false flag=false spent=false radio-log=1"
local function restarted(W, name)
    in_order(W, { "flush settings", "flush reader settings", "show " .. NOTICE, "worker", SAVE_LOG, "write " .. GUARD,
        "write " .. FLAG, "run sync", "reboot" }, name)
    eq(W.count("reboot"), 1, name .. ": one restart")
    eq(W.count(MESSAGE), 0, name .. ": no message besides the notice")
    files(W, "guard=true flag=true spent=false radio-log=1", name)
end
-- Only the message, once. noticed: the restart had started and was dropped.
local function message_only(W, name, expected, noticed)
    eq(W.count("reboot"), 0, name .. ": no restart")
    eq(W.count("show " .. NOTICE), noticed and 1 or 0, name .. ": the restart notice")
    eq(W.count("close " .. NOTICE), noticed and 1 or 0, name .. ": the restart notice is closed")
    eq(W.count(MESSAGE), 1, name .. ": the message once")
    files(W, expected or NONE, name)
end
local function said(W, text, name) eq(W.count(QUIET .. text), 1, name .. ": the log: " .. text) end
local function silent(W, name)
    for _, row in ipairs(W.rows) do check(not row:find("^show ") and row ~= "reboot", name .. ": nothing shown, no restart: " .. row) end
end

-- ── At startup ──────────────────────────────────────────────────────────────────────────────────────────────
do
    local W = fern{ home = true, known = true }
    W.pass(2.9)
    eq(W.count("show " .. NOTICE), 0, "the restart waits 3 s for the first screen")
    W.pass(60)
    restarted(W, "a known fault, Fern opened from Kobo Home")
    eq(W.count("power on"), 0, "a known fault: the radio is not tried again")
    eq(W.k.settings.wifi_was_on, true, "a known fault: Wi-Fi stays saved as on")
end
do
    local W = fern{ home = true, bring_up = "fault" }
    W.pass(60)
    restarted(W, "the first power-on fails")
    in_order(W, { "event NetworkDisconnected", "flush settings" }, "the failed attempt's power-off ends before the restart starts")
end
do -- without Kobo Home: KOReader that restarted itself in place
    local W = fern{ known = true }
    W.pass(60)
    said(W, "no automatic restart: Fern was not opened from Kobo Home", "not opened from Kobo Home")
    message_only(W, "not opened from Kobo Home")
    eq(W.count("worker"), 0, "a known fault: no attempt")
    W.quiet:restore() -- a later wake
    W.pass(60)
    eq(W.count("worker") + W.count("power on"), 0, "a known fault: no attempt at a later wake either")
    eq(W.count(MESSAGE), 1, "a known fault: no second message")
end
do
    local W = fern{ bring_up = "fault" }
    W.pass(60)
    eq(W.count("worker"), 2, "a fault found in the background: the attempt, then its power-off")
    eq(W.count(MESSAGE), 1, "a fault found in the background: the message once")
    eq(W.k.settings.wifi_was_on, true, "a fault found in the background: Wi-Fi stays saved as on")
end
do -- more than 30 s after the opening
    local W = fern{ home = true, known = true }
    W.k.clock = W.k.clock + 31 * 1000000 -- something keeps Fern busy
    W.pass(60)
    message_only(W, "a restart that comes late")
    said(W, "no automatic restart: more than 30 s since Fern opened", "a restart that comes late")
    W = fern{ home = true, bring_up = "fault", takes = 31 }
    W.pass(120)
    message_only(W, "a fault found late")
    said(W, "no automatic restart: more than 30 s since Fern opened", "a fault found late")
end
do -- the guard: one restart for one fault
    local W = fern{ home = true, known = true, files = { GUARD } }
    W.pass(60)
    message_only(W, "the fault is still there after the restart", "guard=false flag=false spent=true radio-log=0")
    W = fern{ home = true, known = true, files = { SPENT } }
    W.pass(60)
    message_only(W, "a second opening in the same boot", "guard=false flag=false spent=true radio-log=0")
    W = fern{ home = true, files = { GUARD }, before = function(W) W.radio.on, W.radio.connected = true, true end }
    W.pass(60)
    said(W, "Wi-Fi works; clearing the automatic restart guard", "Wi-Fi is up already")
    files(W, NONE, "Wi-Fi is up already")
    W = fern{ home = true, files = { GUARD }, bring_up = "works" }
    W.pass(60)
    said(W, "Wi-Fi works; clearing the automatic restart guard", "Wi-Fi connects")
    files(W, NONE, "Wi-Fi connects")
    W = fern{ home = true, files = { GUARD }, off = true }
    W.pass(5)
    eq(W.quiet:restartBlocker(), "this fault already had its automatic restart", "Wi-Fi off: no result yet, so the guard counts")
    files(W, "guard=true flag=false spent=false radio-log=0", "Wi-Fi off")
end
for name, o in pairs({ ["Wi-Fi off"] = { off = true }, ["Wi-Fi on"] = { home = true, before = function(W) W.radio.on, W.radio.connected = true, true end } }) do
    o.files = { FLAG }
    local W = fern(o)
    W.pass(60)
    files(W, NONE, name .. ": the one-shot open is gone after every start")
end
for name, path in pairs({ ["the guard"] = GUARD, ["the one-shot open"] = FLAG }) do
    local W = fern{ home = true, known = true, before = function(W) W.unwritable[path] = true end }
    W.pass(60)
    name = name .. " can't be written"
    in_order(W, { "show " .. NOTICE, "write " .. GUARD, "close " .. NOTICE, MESSAGE }, name)
    eq(W.count("run sync"), 0, name .. ": nothing more happens")
    message_only(W, name, LOGGED, true)
end

-- ── Narration, sleep, Off and taps before the restart ───────────────────────────────────────────────────────
do
    local W = fern{ home = true, known = true, before = function() narrate() end }
    W.pass(60)
    message_only(W, "narration plays")
    said(W, "no automatic restart: narration is playing", "narration plays")
    W = fern{ home = true, known = true, before = function() narrate(true) end }
    W.pass(60)
    restarted(W, "paused narration does not hold the restart")
    W = fern{ home = true, known = true, before = function(W) W.during_log = narrate end }
    W.pass(60)
    in_order(W, { "show " .. NOTICE, "worker", QUIET .. "no automatic restart: narration is playing", "close " .. NOTICE, MESSAGE },
        "narration starts while the radio log is saved")
    eq(W.count("write " .. GUARD) + W.count("run sync"), 0, "narration starts while the radio log is saved: no guard")
    message_only(W, "narration starts while the radio log is saved", LOGGED, true)
end
do
    local W = fern{ home = true, known = true }
    W.pass(1)
    W.quiet.suspended = true
    W.quiet:cancel()
    W.pass(60)
    eq(W.count(MESSAGE) + W.count("reboot"), 0, "sleep before the restart drops it")
    W.quiet.suspended = false
    W.quiet:restore()
    W.pass(60)
    message_only(W, "sleep before the restart, then a wake")
    W = fern{ home = true, known = true }
    W.pass(1)
    W.network:disableWifi(nil, true)
    W.pass(60)
    silent(W, "the reader's Off before the restart")
    files(W, NONE, "the reader's Off before the restart")
end
do -- a Wi-Fi tap leaves it to the restart that is on its way
    local W = fern{ home = true, known = true }
    W.pass(1)
    eq(W.quiet.restarting, true, "a tap before the restart: it is pending")
    W.network:enableWifi(nil, true)
    eq(W.count(MANAGER .. "the automatic restart is pending; leaving Wi-Fi to it"), 1, "a tap before the restart: the log")
    W.pass(60)
    eq(W.count("power on"), 0, "a tap before the restart: no attempt")
    restarted(W, "a tap before the restart")
    W = fern{ home = true, known = true, before = function(W) W.put(RADIO_LOG, "running\n") end }
    when_noticed(W, function()
        W.note("tap")
        W.network:enableWifi(nil, true)
        W.manager:scheduleIn(1, function() W.put(RADIO_LOG, "saved\n") end)
    end)
    W.pass(60)
    in_order(W, { "show " .. NOTICE, "tap", MANAGER .. "the automatic restart is pending; leaving Wi-Fi to it", "write " .. GUARD,
        "write " .. FLAG, "run sync", "reboot" }, "a tap while the radio log is saved")
    eq(W.count("power on"), 0, "a tap while the radio log is saved: no attempt")
    eq(W.count("close " .. NOTICE), 0, "a tap while the radio log is saved: the notice stays")
    eq(W.count("reboot"), 1, "a tap while the radio log is saved: one restart")
    files(W, "guard=true flag=true spent=false radio-log=0", "a tap while the radio log is saved")
end
do -- the interface comes back before the restart: a tap connects
    local W = fern{ home = true, known = true }
    W.pass(1)
    eq(W.quiet.restarting, true, "the radio answers again: the restart was pending")
    W.radio.on, W.bring_up = true, "works"
    W.network:enableWifi(nil, true)
    W.pass(60)
    in_order(W, { MANAGER .. "the radio answered; cancelling the automatic restart", "power on" }, "a tap after the radio answered")
    check(W.radio.connected, "a tap after the radio answered connects")
    eq(W.count(MANAGER .. "the automatic restart is pending; leaving Wi-Fi to it"), 0, "a tap after the radio answered: not left to the restart")
    eq(W.count("reboot") + W.count("show " .. NOTICE) + W.count(MESSAGE), 0, "a tap after the radio answered: no restart, no message")
    files(W, NONE, "a tap after the radio answered")
end
for name, toggle in pairs({
    ["Toggle Wi-Fi"] = function() require("ui/network/networklistener"):onToggleWifi() end,
    ["the menu's Wi-Fi switch"] = function(W) W.network:getWifiToggleMenuTable().callback({ updateItems = function() end }) end,
}) do
    name = name .. " while the failed attempt powers the radio off"
    local W = fern{ home = true, bring_up = "fault", before = function(W)
        function W.backend.turnOffWifi() W.sleep(1.5); return 0 end
    end }
    W.wait(function() return W.quiet.cleanup and W.quiet.restarting end)
    toggle(W)
    W.pass(60)
    eq(W.count(MANAGER .. "the automatic restart is pending; leaving Wi-Fi to it"), 1, name .. ": the log")
    eq(W.count("show Wi-Fi off."), 0, name .. " is not an Off")
    eq(W.k.settings.fern_wifi_user_off, nil, name .. ": no Off is saved")
    restarted(W, name)
end

-- ── The radio log before the restart ────────────────────────────────────────────────────────────────────────
do
    local W = fern{ home = true, known = true, tool = 1 }
    W.pass(60)
    eq(W.count("reboot"), 0, "failed save prevents a restart")
    said(W, "the radio log before the restart failed or timed out", "the radio log fails")
    W = fern{ home = true, known = true, full = true }
    W.pass(60)
    eq(W.count("reboot"), 0, "zero exit with a failed save message prevents a restart")
    W = fern{ home = true, known = true, tool = false }
    W.pass(60)
    eq(W.count("reboot"), 0, "missing tools prevent a restart")
    said(W, "no radio log before the restart: " .. TOOL .. " is missing", "no Fern tools")
    files(W, "guard=false flag=false spent=false radio-log=0", "no Fern tools")
end
for _, case in ipairs({
    { "a log that was saved with the fault", state = "saved\n" },
    { "a log that is still being saved", state = "running\n", ends = 2, bring_up = "fault" },
}) do
    local W = fern{ home = true, known = not case.bring_up, bring_up = case.bring_up, before = function(W) W.put(RADIO_LOG, case.state) end }
    local noticed
    when_noticed(W, function()
        noticed = W.k.clock
        if case.ends then W.manager:scheduleIn(case.ends, function() W.put(RADIO_LOG, "saved\n") end) end
    end)
    W.wait(function() return W.count("reboot") > 0 end, 60)
    local took = (W.k.clock - noticed) / 1000000
    W.pass(60)
    in_order(W, { "show " .. NOTICE, LOG_SERVES, "write " .. GUARD, "write " .. FLAG, "run sync", "reboot" }, case[1])
    eq(W.count(SAVE_LOG), 0, case[1] .. ": no second one")
    eq(W.count("worker"), case.bring_up and 2 or 0, case[1] .. ": no worker for one") -- 2: the attempt, its power-off
    eq(W.count("reboot"), 1, case[1] .. ": one restart")
    files(W, "guard=true flag=true spent=false radio-log=0", case[1])
    local least = case.ends and 3 or 1 -- the last look comes a second after the log
    check(took >= least and took < least + 0.6, ("%s: the restart %.2f s after the notice"):format(case[1], took))
end
do
    local W = fern{ home = true, known = true, before = function(W) W.put(RADIO_LOG, "failed\n") end }
    W.pass(60)
    restarted(W, "a log that failed is saved again")
    -- "running" for longer than a save can take: it was stopped with its caller.
    W = fern{ home = true, known = true, before = function(W) W.put(RADIO_LOG, "running\n"); W.age(RADIO_LOG, 30) end }
    W.pass(60)
    restarted(W, "a log left running is saved again")
    said(W, "the radio log of this fault stopped without a result", "a log left running")
    eq(W.count(LOG_LATE), 0, "a log left running: no wait for it")
    for _, mode in ipairs({"running", "timeout", "failed"}) do
        W = fern{ home = true, known = true, before = function(W)
            if mode == "timeout" then
                W.unkillable = true
                function W.during_log() W.sleep(100000) end
            else
                W.put(RADIO_LOG, "running\n")
                if mode == "failed" then W.manager:scheduleIn(4, function() W.put(RADIO_LOG, "failed\n") end) end
            end
        end }
        W.pass(60)
        eq(W.count("reboot"), 0, mode .. ": no restart without a saved log")
        check(not W.exists(GUARD) and not W.exists(FLAG), mode .. ": no guard or one-shot flag")
        eq(W.count(MESSAGE), 1, mode .. ": restart advice instead")
    end
end

-- ── After a wake ────────────────────────────────────────────────────────────────────────────────────────────
-- The radio fault, or the radio that registers and never finishes a scan, found by the restore after the sleep.
local AFTER_WAKE = QUIET .. "the radio is not responding after the wake; restarting the Kobo"
local function wake(o)
    local W = fern{ home = o.home ~= false, off = true, bring_up = o.deaf and "deaf" or "fault", files = o.files, takes = o.takes, before = o.before }
    W.pass(o.late and 40 or 5)
    if o.ready then o.ready(W) end
    if o.noticed then when_noticed(W, function() o.noticed(W) end) end
    sleep_and_wake(W, o)
    if o.awake then o.awake(W) end
    W.pass(120)
    return W
end
for _, case in ipairs({
    { "a wake", {} }, { "a wake long after Fern opened", { late = true } },
    { "a wake, not opened from Kobo Home", { home = false } },
    { "a wake and a deaf radio", { deaf = true, late = true } },
    { "a wake after an earlier sleep", { deaf = true, late = true, earlier = true } },
    -- Narration that was paused when the Kobo went to sleep does not resume.
    { "a wake with paused narration", { awake = function()
        T.module("apps/reader/readerui", { instance = { audiobook = { _paused_by_suspend = true } } })
    end } },
}) do
    local W = wake(case[2])
    in_order(W, { "woke", AFTER_WAKE, "show " .. NOTICE }, case[1])
    restarted(W, case[1])
    if case[2].deaf then
        in_order(W, { "woke", "worker", QUIET .. "background connection did not complete", AFTER_WAKE }, case[1])
        eq(W.count("run ./wmt-wifi-power.sh deaf"), 1, case[1] .. ": the fault is recorded once")
    end
end
do -- still deaf after that restart
    local W = wake{ home = false, deaf = true, files = { GUARD } }
    message_only(W, "still deaf after the restart", "guard=false flag=false spent=true radio-log=0")
end
local function resumes(state)
    return function() T.module("apps/reader/readerui", { instance = { audiobook = state } }) end
end
for _, case in ipairs({
    { "more than 30 s since the wake", "found 31 s after the wake", { deaf = true, takes = 11 } },
    { "narration is playing", "narration plays", { deaf = true, ready = function() narrate() end } },
    -- Narration that played when the Kobo went to sleep waits for the headphones, or resumes without Bluetooth.
    { "narration is playing", "narration waits for the headphones", { awake = resumes({ _bt_wake_request = {}, _paused_by_suspend = true }) } },
    { "narration is playing", "narration waits for the headphones, a deaf radio",
        { late = true, deaf = true, awake = resumes({ _bt_wake_request = {}, _paused_by_suspend = true }) } },
    { "narration is playing", "narration resumes", { awake = resumes({ _paused_by_suspend = true, _suspend_was_playing = true }) } },
    { "the Kobo was used since the wake", "a page turn before the restart", { awake = function(W) W.used() end } },
    { "the Kobo was used since the wake", "a page turn before the restart, a deaf radio",
        { late = true, deaf = true, awake = function(W) W.pass(12); W.used() end } },
}) do
    local W = wake(case[3])
    message_only(W, case[2])
    said(W, "no automatic restart: " .. case[1], case[2])
end
for _, case in ipairs({
    { "a page turn while the radio log is saved", {}, LOGGED },
    { "a page turn, the radio log saved already", { state = true }, NONE },
    { "a page turn, the radio log saved already, a deaf radio", { state = true, late = true, deaf = true }, NONE },
}) do
    local o = case[2]
    if o.state then o.awake = function(W) W.put(RADIO_LOG, "saved\n") end end
    function o.noticed(W) W.used() end
    local W = wake(o)
    in_order(W, { "show " .. NOTICE, "input", QUIET .. "no automatic restart: the Kobo was used since the wake", "close " .. NOTICE, MESSAGE }, case[1])
    message_only(W, case[1], case[3], true)
    eq(W.count("write " .. GUARD), 0, case[1] .. ": no guard")
end
do
    local W = wake{ late = true, deaf = true, awake = function(W) W.put(RADIO_LOG, "saved\n") end }
    in_order(W, { "show " .. NOTICE, LOG_SERVES, "write " .. GUARD, "write " .. FLAG, "run sync", "reboot" }, "a deaf radio, its log saved already")
    eq(W.count(MESSAGE), 0, "a deaf radio, its log saved already: no message")
    files(W, "guard=true flag=true spent=false radio-log=0", "a deaf radio, its log saved already")
end
-- Nothing slept: Fern skips the sleep on the cable; the kernel refuses it after 1.2 s; and a failed clock read when
-- sleep starts must not count an earlier sleep again.
for name, o in pairs({ ["on the cable"] = { cable = true }, ["a refused sleep"] = { refused = true },
        ["a refused sleep, and a clock read that fails"] = { refused = true, earlier = true, clock_fails = true } }) do
    for _, deaf in ipairs({ false, true }) do
        local label = name .. (deaf and ", a deaf radio" or "")
        local W = wake{ deaf = deaf, late = deaf, cable = o.cable, refused = o.refused, earlier = o.earlier, clock_fails = o.clock_fails }
        eq(W.count(AFTER_WAKE), 0, label .. ": not a wake")
        message_only(W, label)
    end
end
do
    local W = fern{ home = true, known = true, user_off = true }
    W.pass(5)
    sleep_and_wake(W, {})
    W.pass(60)
    eq(W.count("woke"), 1, "the reader's Off: it woke")
    eq(W.count("worker"), 0, "the reader's Off beats a connection made before: no attempt")
    silent(W, "the reader's Off")
end

-- ── Background work, taps and network actions never restart the Kobo ────────────────────────────────────────
-- "restartable": a fault found by the restore at startup would restart it, so only the path decides here.
local function restartable(W, name) W.pass(5); eq(W.quiet:restartBlocker(), nil, name .. ": a restart would be possible") end
do
    local W = fern{ home = true, off = true, bring_up = "fault" }
    restartable(W, "a Wi-Fi tap")
    W.network:enableWifi(nil, true)
    W.pass(60)
    eq(W.count("power on"), 1, "a Wi-Fi tap: one attempt")
    message_only(W, "a Wi-Fi tap")
    W = fern{ off = true, bring_up = "fault" }
    W.network.wifi_was_on, W.k.settings.wifi_was_on = true, true
    W.network:enableWifi(nil, true)
    eq(W.count(MESSAGE), 1, "a Wi-Fi tap says it at once")
    eq(W.k.settings.wifi_was_on, true, "a Wi-Fi tap that fails keeps Wi-Fi saved as on")
end
local function connect_for(W)
    W.quiet:connectFor(10, function(ok, why) W.note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
    W.pass(60)
end
for name, o in pairs({ ["a sync with a known fault"] = { files = { FAULT } }, ["a sync that finds the fault"] = { bring_up = "fault" } }) do
    local W = fern{ home = true, off = true, bring_up = o.bring_up }
    restartable(W, name)
    if o.files then W.put(FAULT) end
    connect_for(W)
    eq(W.count("connectFor false radio_fault"), 1, name .. " fails with that reason")
    eq(W.count("worker") > 0, not o.files, name .. ": an attempt only when the fault is new")
    silent(W, name)
end
do
    local W = fern{ off = true }
    connect_for(W)
    eq(W.count("connectFor false failed"), 1, "a sync out of range fails")
    silent(W, "a sync out of range")
    eq(W.k.settings.wifi_was_on, false, "a sync out of range: Wi-Fi stays saved as off")
    W = fern{ off = true, no_restore = true }
    W.put(FAULT)
    W.network:runWhenOnline(function() W.note("action") end)
    W.pass(60)
    eq(W.count("action"), 1, "a network action with a radio fault runs at once, to fail with its own error")
    eq(W.count("worker"), 0, "a network action with a radio fault: no attempt")
    eq(W.count(MESSAGE), 1, "a network action with a radio fault: the message once")
end
-- Only the restore of the reader's Wi-Fi may find out that the radio is deaf.
for _, case in ipairs({
    { "the restore at startup", true, { home = true }, function() end },
    { "the restore after a wake", true, { home = true, off = true }, function(W) sleep_and_wake(W, {}) end },
    { "a sync at sleep", false, { home = true, off = true }, connect_for },
    { "a plugin's own request", false, { home = true, off = true }, function(W) W.network:willRerunWhenOnline(function() end) end },
}) do
    local o = case[3]
    function o.before(W)
        require("ui/network/koboquietwifi").connect = function(_, check_radio) W.note("checks the radio: " .. tostring(check_radio)) end
    end
    local W = fern(o)
    W.pass(5)
    case[4](W)
    W.pass(60)
    eq(W.count("checks the radio: " .. tostring(case[2])), 1, case[1] .. (case[2] and " may" or " may not") .. " record a deaf radio")
    eq(W.count("checks the radio: " .. tostring(not case[2])), 0, case[1] .. ": and nothing else asks")
end

-- ── The end of a fault ──────────────────────────────────────────────────────────────────────────────────────
do
    local early = fern{ off=true, files={DEAF} }
    check(early.quiet:noticeRadioFault(), "queues the first fault")
    early.pass(2.999)
    early.quiet:wifiWorks()
    early.pass(0.002)
    eq(early.count(MESSAGE), 0, "recovery before display withdraws the notice")
    early.put(DEAF)
    check(early.quiet:noticeRadioFault(), "a later independent fault gets a notice")
    early.pass(3.001)
    eq(early.count(MESSAGE), 1, "the new fault is visible exactly once")
    local W = fern{ off = true, files = { FAULT, RADIO_LOG }, before = function(W) W.radio.on = true end }
    eq(W.quiet:radioFault(), false, "the interface is there: the radio answers")
    eq(W.exists(FAULT), false, "the interface is there: the fault is over")
    eq(W.exists(RADIO_LOG), false, "the interface is there: the state of its radio log goes with it")
    W = fern{ off = true, files = { DEAF, RADIO_LOG }, before = function(W) W.radio.on = true end }
    eq(W.quiet:radioFault(), true, "a deaf radio: the interface proves nothing")
    check(W.exists(DEAF) and W.exists(RADIO_LOG), "a deaf radio: the fault and its log state stay")
    W = fern{ home = true, files = { DEAF, RADIO_LOG }, before = function(W) W.radio.on, W.radio.connected = true, true end }
    check(not W.exists(DEAF) and not W.exists(RADIO_LOG), "a deaf radio: a connection ends the fault")
end

-- ── The reader's choice, and what the launcher makes of it ──────────────────────────────────────────────────
do
    local W = fern{ no_restore = true, off = true }
    W.k.settings.wifi_was_on, W.network.wifi_was_on = true, true
    local settings, folder, states = W.k.settings, T.folder(), {}
    local function state(name, was_on, user_off, kept_off)
        eq(settings.wifi_was_on, was_on, name .. ": Wi-Fi saved as on")
        eq(settings.fern_wifi_user_off, user_off, name .. ": the reader's Off")
        local file = assert(io.open(("%s/%d"):format(folder, #states + 1), "wb")) -- in the form KOReader saves it
        file:write("-- settings\nreturn ", require("dump")(settings, nil, true), "\n")
        file:close()
        states[#states + 1] = { name, kept_off }
    end
    W.network:enableWifi(nil, false) -- away from home, no known network
    state("a failed On", true, nil, false)
    W.network:disableWifi(nil, true)
    state("Off", false, true, true)
    W.bring_up = "works" -- a sync at sleep brings Wi-Fi up and down again
    connect_for(W)
    eq(W.count("connectFor true nil"), 1, "background work connects")
    check(W.count("worker") > 0, "background work: a real attempt")
    W.network:disableWifi()
    state("background work", false, true, true)
    W.bring_up = "nothing"
    W.network:toggleWifiOn(nil, nil, true)
    state("On, which fails", true, nil, false)
    W.network:disableWifi(nil, true)
    state("Off again", false, true, true)
    -- The Wi-Fi popup's switch is the reader's choice too.
    local rows, load = nil, dofile
    local Popup = require("ui/widget/widget"):extend{
        action = function() end, bounds = function() end, close = function() end, refreshSoon = function() end,
    }
    function Popup:row(title, _, controls) rows[#rows + 1] = { title = title, controls = controls } end
    function dofile(path) return path:match("KoboPopup%.lua$") and Popup or load(path) end -- luacheck: ignore
    local popups = load(T.repo .. "/patches/KoboStatusPopups.lua")
    local popup = popups.openWifi({})
    dofile = load -- luacheck: ignore
    local function build() rows = {}; popup.build(popup); return rows end
    W.bring_up = "fault"
    build()[1].controls[1].run()
    local told = 0
    for _, row in ipairs(build()) do if row.title == MESSAGE:sub(6) then told = told + 1 end end
    eq(told, 1, "the Wi-Fi popup tells the reader to restart")
    state("On in the Wi-Fi popup", true, nil, false)
    eq(popups.wifiRowValue(), MESSAGE:sub(6), "panel reports an active fault")
    W.radio.on, W.radio.connected = true,true
    W.quiet:wifiWorks()
    check(popups.wifiRowValue() ~= MESSAGE:sub(6), "panel drops obsolete restart advice")
    for _, row in ipairs(build()) do check(row.title ~= MESSAGE:sub(6), "popup drops obsolete restart advice") end

    local paths = {}
    for i = 1, #states do paths[i] = T.quote(folder .. "/" .. i) end
    local pipe = popen(("python3 -I -B -c %s %s %s"):format(T.quote([[
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("wifi", sys.argv[1])
wifi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wifi)
for path in sys.argv[2:]:
    wifi.SETTINGS = pathlib.Path(path)
    print(wifi.kept_off())
]]), T.quote(T.repo .. "/nickelmenu/wifi.py"), table.concat(paths, " ")))
    for _, one in ipairs(states) do
        eq(pipe:read("*l"), one[2] and "True" or "False", one[1] .. ": the launcher " .. (one[2] and "keeps" or "does not keep") .. " Wi-Fi off")
    end
    pipe:close()
end

-- ── Which attempt, which network ────────────────────────────────────────────────────────────────────────────
do -- an address of another network does not count
    local W = fern{ off = true, no_restore = true }
    W.radio.on, W.radio.connected = true, true
    W.network.lease_ssid = "previous"
    W.quiet.manual_callbacks = { expected_ssid = "previous", callbacks = {} }
    W.network:connectivityCheck(1, function() W.note("stale lease accepted") end)
    eq(W.network.lease_ssid, "previous", "another network's address: the lease stays")
    eq(#W.manager._task_queue, 1, "another network's address: Fern asks again")
    W.network.lease_ssid, W.quiet.manual_callbacks.expected_ssid = "test", "test"
    W.network:connectivityCheck(2, function() W.note("matched") end)
    eq(W.count("matched"), 1, "the expected network's address counts")
    eq(W.count("stale lease accepted"), 0, "another network's address never does")
end
do -- one cancellable scan for every way to turn Wi-Fi on
    local W = fern{ off = true, no_restore = true }
    local network, ran = W.network, {}
    local function ready() end
    local function cancel() end
    function network:fernScan(callback, interactive, choose, cancel_wait, keep_choice)
        check(callback == ready, "Fern's scan gets the action")
        eq(keep_choice == true, cancel_wait ~= nil, "Fern's scan keeps the saved choice only for a waiting action")
        if cancel_wait then check(cancel_wait == cancel, "Fern's scan gets the way to cancel") end
        ran[#ran + 1] = cancel_wait and "wait" or choose and "hold" or interactive and "gesture" or "prompt"
        self.wifi_toggle_long_press = nil
        return true
    end
    network:enableWifi(ready, true)
    network:toggleWifiOn(ready)
    network.fern_wifi_wait_cancel = cancel
    network:turnOnWifiAndWaitForConnection(ready)
    W.quiet.connection, network.pending_connection = {}, true
    network:toggleWifiOn(ready, true, true)
    check(W.quiet.connection and network.pending_connection, "Fern's scan leaves the attempt that runs alone")
    eq(table.concat(ran, " "), "gesture prompt wait hold", "a gesture, the prompt, a waiting action and a hold use Fern's scan")
    eq(W.count("power on"), 0, "Fern's scan replaces the foreground attempt")
end
T.finish()
