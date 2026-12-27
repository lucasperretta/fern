-- run-host:
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-session-fixes.patch
-- covers: patches/FernStorytellerAccount.lua patches/FernBookLink.lua
-- scans: patches/koreader-v2026.07.1-*.patch patches/storyteller-*.patch
-- tier: everyday
-- Fern's quiet Wi-Fi, from a request to its result: what happens to the actions asked for while a failed
-- attempt powers the radio off (bug hunt E18), and what a sync at sleep leaves behind when the reader wakes
-- the Kobo meanwhile (E15) or turns Wi-Fi off (E14). The network manager, the quiet Wi-Fi and Storyteller Sync's
-- suspend sync are the built ones; the radio and the workers are those of tests/support/wifi-world.lua. The last
-- part uses real child processes and real time. Settings: network action "turn on".
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq, running = T.check, T.eq, T.use("running")
local sync_files = T.use("build")("storyteller-sync", { "StorytellerBookSync.lua", "StorytellerBookmarkJob.lua",
    "StorytellerSuspendSync.lua" })
local HALF_HOUR = 1800

-- A linked book at a wake. Use the real quiet worker with Bluetooth
-- starting first. Storyteller itself is covered in phase9/wifi-book.
for _, takeover in ipairs({ false, true }) do
    local W = session{ settings = { wifi_enable_action = "turn_on", fern_wifi_user_off = true, wifi_was_on = false } }
    function W.k.device.powerd.getCapacity() return 80 end
    W.quiet.radio_ready_at = W.k.clock + 3000000
    local earliest, checks = W.quiet.radio_ready_at, 0
    function W.enable()
        W.radio.began = W.k.clock
        W.radio.on, W.radio.connected = true, true
        return true
    end
    package.path = sync_files .. "/?.lua;" .. package.path
    T.module("StorytellerApi", {})
    T.module("StorytellerBookLink", { cached = function() return "linked" end })
    T.module("LocatorHelper", {})
    T.module("socket", { gettime = function() return W.k.clock / 1000000 end })
    T.use("widgets").plain("ui/widget/buttondialog")
    local book = require("StorytellerBookSync"):new({
        settings = { auto_sync = true }, isLoggedIn = function() return true end,
        ui = { document = {}, doc_settings = { readSetting = function(_, name)
            if name == "storyteller_book_uuid" then return "linked" end
        end } },
    })
    function book:compareAsync() checks = checks + 1 end
    book:open()
    W.pass(1)
    check(W.quiet.connection and not W.radio.on, "the open check leaves Bluetooth first")
    if not takeover then
        local deadline = W.k.clock + 44000000
        local function deadlines()
            local count = 0
            for _, task in ipairs(W.manager._task_queue) do
                if task.time == deadline then count = count + 1 end
            end
            return count
        end
        eq(deadlines(), 1, "the quiet connection has a 45-second deadline")
        book:close()
        eq(deadlines(), 0, "closing stops the quiet connection deadline with its worker")
        check(not W.quiet.connection and not W.radio.on, "close canceled the worker")
        local Account = T.patch("FernStorytellerAccount")
        book = require("StorytellerBookSync"):new(book.plugin)
        book:open()
        W.pass(0.25)
        local function late() T.failed("Sync now answered after Cancel") end
        local attempt = Account.connect(late, late, book:takeWifi())
        attempt:cancel()
        check(not W.quiet.connection and not W.radio.on, "Cancel stops the actual inherited worker")
        book:close()
        book = require("StorytellerBookSync"):new(book.plugin)
        function book:compareAsync() checks = checks + 1 end
        book:open()
        W.pass(1)
    end
    if takeover then W.network:runWhenConnected(function() W.note("reader") end) end
    W.pass(9)
    check(W.radio.began and W.radio.began >= earliest and W.radio.connected, "Wi-Fi waits for Bluetooth in the worker")
    eq(checks, 1, "the connection reaches the book once")
    W.pass(120)
    eq(W.count("turn off"), takeover and 0 or 3, "Off only without a takeover")
    check(not table.concat(W.rows, "\n"):find("show ", 1, true), "no list or notice on open")
    if takeover then eq(W.count("reader"), 1, "the reader's action ran")
    else check(W.k.settings.fern_wifi_user_off and not W.k.settings.wifi_was_on, "the saved Off survives the quiet worker") end
end

local function events(W)
    local found = {}
    for _, row in ipairs(W.rows) do found[#found + 1] = row:match("^event (Network.*)") end
    return table.concat(found, ",")
end
-- The names of what ran, in order.
local function recorder()
    local ran = {}
    return ran, function(name) return function() ran[#ran + 1] = name end end
end

-- ── Actions while a failed attempt powers the radio off ─────────────────────────────────────────────────────
-- A restore, or with `sleep` a sync at sleep, fails out of range; `during` runs in the power-off, which takes
-- 1.5 s. A later attempt connects, unless sleep.fail_again.
local function out_of_range(during, sleep)
    local W = session{ settings = { wifi_enable_action = "turn_on" } }
    local network, quiet = W.network, W.quiet
    W.radio.attempts = 0
    network.wifi_was_on = true
    W.k.settings.auto_restore_wifi = true
    function W.enable()
        W.radio.attempts = W.radio.attempts + 1
        W.sleep(0.3)
        if W.radio.attempts == 1 or sleep and sleep.fail_again then return false end
        W.radio.on, W.radio.connected = true, true
        return true
    end
    local off = network.turnOffWifi
    function network.turnOffWifi(...) W.sleep(1.5); return off(...) end
    local replies = {}
    if sleep then
        quiet:connectFor(10, function(ok) replies[#replies + 1] = tostring(ok) end)
        if sleep.before then sleep.before(W) end
    else
        quiet:restore()
    end
    assert(quiet.connection and network.pending_connection, "the background connection started")
    W.wait(function() return quiet.cleanup ~= nil end, 5)
    local result = during(W)
    W.wait(function()
        return not quiet.cleanup and not quiet.connection and not quiet.dns and not network.pending_connection
    end, 20)
    W.pass(120) -- nothing comes later
    if sleep then eq(table.concat(replies, ","), "false", "the sleep failure is reported just once") end
    return W, result
end
local function ask(W, note)
    W.network:runWhenConnected(note("runWhenConnected"))
    W.network:runWhenOnline(note("runWhenOnline"))
    local rerun = W.network:willRerunWhenOnline(note("willRerunWhenOnline"))
    W.network:beforeWifiAction(note("beforeWifiAction"))
    return rerun
end
local function nothing() end

do -- four actions during the power-off
    local ran, note = recorder()
    local W, rerun = out_of_range(function(W) return ask(W, note) end)
    eq(rerun, true, "willRerunWhenOnline asks its caller to wait for the rerun")
    eq(W.radio.attempts, 2, "exactly one new attempt after the power-off")
    eq(W.count("event NetworkConnecting"), 2, "and Fern says so once")
    table.sort(ran)
    eq(table.concat(ran, " "), "beforeWifiAction runWhenConnected runWhenOnline willRerunWhenOnline",
        "each action ran once, when the new attempt had connected")
    check(not table.concat(W.rows, "\n"):find("show ", 1, true), "nothing shown")
end
do -- nobody asks
    local W = out_of_range(nothing)
    eq(W.radio.attempts, 1, "a failed background restore doesn't retry by itself")
    eq(W.count("event NetworkConnecting"), 1, "no new attempt without an action")
end
do -- the reader's Off
    local ran, note = recorder()
    local W = out_of_range(function(W)
        W.network:runWhenConnected(note("connected"))
        W.network:willRerunWhenOnline(note("rerun"))
        W.network:disableWifi()
    end)
    eq(W.radio.attempts, 1, "Off: no new attempt")
    eq(W.count("event NetworkConnecting"), 1, "Off: none is announced")
    eq(#ran, 0, "Off: the queued actions are dropped")
    eq(W.quiet.after_cleanup, nil, "Off: nothing is left queued")
end
do -- the Wi-Fi restart waits for the power-off
    local ran, note = recorder()
    local W = out_of_range(function(W)
        W.quiet.restarting = true
        W.network:runWhenConnected(note("connected"))
        W.network:runWhenOnline(note("online"))
    end)
    eq(W.radio.attempts, 1, "restart pending: no new attempt")
    eq(W.count("event NetworkConnecting"), 1, "restart pending: none is announced")
    eq(#ran, 0, "restart pending: nothing ran")
    eq(W.quiet.after_cleanup, nil, "restart pending: nothing is left queued")
end
do -- the power-off records a radio fault, so the retry is refused
    local ran = {}
    local W = out_of_range(function(W)
        local function note(name) return function() ran[#ran + 1] = name .. (W.network:isConnected() and " online" or " offline") end end
        W.put("/tmp/fern-wifi-radio-fault")
        ask(W, note)
    end)
    eq(W.radio.attempts, 1, "radio fault: no new attempt")
    eq(W.count("event NetworkConnecting"), 1, "radio fault: none is announced")
    table.sort(ran)
    eq(table.concat(ran, ", "), "runWhenOnline offline, willRerunWhenOnline offline",
        "radio fault: the online actions run at once and fail with their own error; the others are dropped")
    eq(W.quiet.fault_noticed, true, "radio fault: the fault is noticed")
    eq(W.quiet.after_cleanup, nil, "radio fault: nothing is left queued")
end

-- ── A wake during the sync at sleep, or during its power-off ────────────────────────────────────────────────
local function restore(W) W.quiet:restore({ wake = false }) end
do
    local W = out_of_range(restore, {})
    eq(W.radio.attempts, 2, "a wake during the sleep power-off restores Wi-Fi without an action")
    check(W.radio.connected, "and it connects")
end
local function restore_and_ask(note)
    return function(W)
        restore(W)
        W.network:runWhenConnected(note.connected)
        W.network:willRerunWhenOnline(note.online)
    end
end
for _, case in ipairs({ { "before the power-off" }, { "before and during the power-off", again = true } }) do
    local ran, note = recorder()
    local actions = restore_and_ask({ connected = note("connected"), online = note("online") })
    local W = out_of_range(case.again and actions or nothing, { before = actions })
    eq(W.radio.attempts, 2, "a wake " .. case[1] .. ": one restore after the failed sleep sync")
    table.sort(ran)
    eq(table.concat(ran, " "), "connected online", "a wake " .. case[1] .. ": both kinds of action run once")
end
do
    local W = out_of_range(restore, { before = restore, fail_again = true })
    eq(W.radio.attempts, 2, "a failed restore never queues itself")
    check(not W.radio.connected, "a failed restore leaves Wi-Fi off")
    eq(W.quiet.after_cleanup, nil, "a failed restore leaves nothing queued")
end
for _, case in ipairs({
    { "Off", function(W) W.k.settings.fern_wifi_user_off = true end },
    { "saved off", function(W) W.network.wifi_was_on = false end },
    { "restore disabled", function(W) W.k.settings.auto_restore_wifi = false end },
    { "sleep", function(W) W.quiet.suspended = true end },
    { "exit", function(W) W.quiet:cancel(); W.network.pending_connection = false end },
    { "manual takeover", function(W)
        local broadcast = W.manager.broadcastEvent
        function W.manager.broadcastEvent(self, event)
            broadcast(self, event)
            if event.handler == "onNetworkDisconnected" then
                W.network.pending_connection = true
                self:nextTick(function() W.network.pending_connection = false end)
            end
        end
    end },
    { "radio fault", function(W) W.put("/tmp/fern-wifi-radio-fault") end },
}) do
    local ran, note = recorder()
    local actions, restarts = restore_and_ask({ connected = note("connected"), online = note("online") }), 0
    local W = out_of_range(function(W)
        local restart = W.quiet.startupRestart
        function W.quiet.startupRestart(...) restarts = restarts + 1; return restart(...) end
        W.quiet:restore({ wake = true })
        case[2](W)
    end, { before = actions })
    eq(W.radio.attempts, 1, case[1] .. " stops the delayed restore")
    -- With a radio fault the online action runs and fails with its own error, as it does without a wake.
    eq(table.concat(ran, " "), case[1] == "radio fault" and "online" or "", case[1] .. ": what still runs")
    eq(W.quiet.after_cleanup, nil, case[1] .. ": nothing stays queued")
    eq(W.quiet.manual_callbacks, nil, case[1] .. ": no action waits for a manual connection")
    eq(restarts + W.count("reboot"), 0, case[1] .. ": the Kobo does not restart")
end

-- ── A sync at sleep, and the reader wakes the Kobo ──────────────────────────────────────────────────────────
-- One lock with the quiet connection for Storyteller Sync, whose worker connects after 1 s. o.wifi_on: Wi-Fi
-- was on before, and is restored at a wake; o.wifi: "works", "out of range" (0.2 s) or "associating" (30 s, then nothing).
local function lock(o)
    local W = session{ settings = { wifi_enable_action = "turn_on" } }
    if o.wifi_on then -- after the start, so that Fern does not restore it there
        W.network.wifi_was_on = true
        W.k.settings.wifi_was_on, W.k.settings.auto_restore_wifi = true, true
    end
    local device = W.k.device
    W.wifi = o.wifi or "works"
    function W.enable()
        W.radio.attempts = (W.radio.attempts or 0) + 1
        if W.wifi == "out of range" then W.sleep(0.2); return false end
        if W.wifi == "associating" then W.sleep(30); return false end
        W.radio.on = true
        W.sleep(1)
        W.radio.connected = true
        return true
    end
    device.screen_saver_mode, device.suspend_wait_timeout = false, 15
    function device.rescheduleSuspend() end
    function device.powerd.getCapacity() return 80 end
    package.path = sync_files .. "/?.lua;" .. package.path
    W.SuspendSync = require("StorytellerSuspendSync")
    local book, position = {}, {}
    W.sync = W.SuspendSync:new({
        suspendCandidate = function() return book, position end,
        significantChange = function() return true end,
        suspendWork = function() return function() return { ok = true } end end,
        applySuspendResult = function() W.written = true; return true end,
    })
    function W.lock()
        device.screen_saver_mode, W.quiet.suspended = true, true
        W.sync:onSuspend()
        W.wait(function() return W.sync.job and W.sync.job.phase == "connecting" end, 5)
        assert(W.quiet.connection and W.network.pending_connection, "the quiet worker is running")
    end
    function W.wake()
        device.screen_saver_mode, W.quiet.suspended = false, false
        W.sync:onResume()
    end
    function W.settle()
        W.wait(function() return not W.sync.job and not W.quiet.connection and not W.quiet.cleanup end, 120)
    end
    -- Storyteller Sync collects its own worker, that of the write.
    local util = require("ffi/util")
    function util.isSubProcessDone(pid)
        local worker = W.workers[pid - 2000000000]
        if worker.ended and worker.ended <= W.k.clock then worker.collected = true end
        return worker.collected == true
    end
    W.lock()
    return W
end

do -- wake, then a network action: a Storyteller Home refresh, or a Wikipedia lookup
    local W, ran = lock({}), 0
    W.wake()
    W.network:runWhenConnected(function() ran = ran + 1 end)
    W.settle()
    eq(ran, 1, "the reader's network action ran after the connection completed")
    check(W.radio.on, "wake and act: Wi-Fi is still on for the reader")
    eq(W.k.settings.wifi_was_on, true, "wake and act: the saved Wi-Fi state matches the radio")
end
do -- wake, and nothing asks for the network
    local W = lock({})
    W.wake()
    W.settle()
    check(not W.radio.on, "a wake without a network action still powers Wi-Fi off")
    check(not W.k.settings.wifi_was_on, "a wake without a network action saves nothing")
end
do -- wake with Wi-Fi saved as on
    local W = lock({ wifi_on = true })
    W.wake()
    W.quiet:restore()
    W.settle()
    check(W.radio.on, "auto_restore_wifi keeps Wi-Fi on after the wake")
end
do -- no wake
    local W = lock({})
    W.settle()
    check(W.written, "asleep: the position was written")
    check(not W.radio.on, "asleep: Wi-Fi is off after the write")
end
do -- the short sleep worker fails after the wake: the restore owns one full attempt
    local W, calls = lock({ wifi_on = true, wifi = "out of range" }), 0
    W.wake()
    W.quiet:restore({ wake = false }) -- the kernel never slept
    W.network:runWhenConnected(function() calls = calls + 1 end)
    W.wifi = "works"
    W.settle()
    check(W.radio.on, "the restore recovers Wi-Fi after the failed sleep sync")
    eq(calls, 1, "the restore recovers the action once")
    check(not W.written, "without resuming the sleep write")
    eq(events(W), "NetworkConnecting,NetworkDisconnected,NetworkConnecting,NetworkConnected",
        "the failed sleep worker powers off before one full restore")
end

-- ── What starts the 30-minute wait after a sync at sleep out of range ───────────────────────────────────────
local function backoff(W) return (W.SuspendSync.backoff_until or os.time()) - os.time() end
do
    local W = lock({ wifi = "associating" })
    W.wake()
    local socket = "/tmp/lj-wpaclient-" .. W.workers[1].pid
    W.put(socket)
    W.network:disableWifi()
    check(W.workers[1].stopped and W.workers[1].collected, "Off stops the worker and waits for its end")
    eq(table.concat(W.workers[1].signals, ", "), "group 9, worker 9", "Off stops what the worker started too")
    check(not W.exists(socket), "Off removes the stopped worker's socket")
    W.wait(function() return W.sync.job == nil end, 60)
    eq(W.SuspendSync.backoff_until, nil, "the reader's Off after waking does not start the wait")
end
for _, awake in ipairs({ false, true }) do
    local W = lock({ wifi = "out of range" })
    if awake then W.wake() end
    W.settle()
    local left, name = backoff(W), awake and "that ran its course after a wake" or "while asleep"
    check(left > 1700 and left <= HALF_HOUR, ("an out-of-range attempt %s starts the wait (left: %s s)"):format(name, left))
end

-- ── Limits ──────────────────────────────────────────────────────────────────────────────────────────────────
do -- a driver that hangs: each worker is stopped at its limit, and the next one still runs
    local W = session{ settings = { wifi_enable_action = "turn_on" } }
    local function lasts(worker, limit, name)
        local seconds = worker.stopped and (worker.stopped - worker.began) / 1000000
        check(seconds and seconds >= limit and seconds <= limit + 0.25, ("%s: stopped after %s s, not %d"):format(name, seconds, limit))
        check(worker.collected, name .. ": and collected")
    end
    local run = require("ffi/util").runInSubProcess
    require("ffi/util").runInSubProcess = function(work)
        local pid = run(work)
        W.workers[#W.workers].began = W.k.clock
        return pid
    end
    function W.enable() W.sleep(1000); return true end
    function W.network.turnOffWifi() W.sleep(1000) end
    function W.network.isOnline() W.sleep(1000); return true end
    W.quiet:restore()
    W.wait(function() return not W.quiet.connection and not W.quiet.cleanup end, 120)
    lasts(W.workers[1], 65, "a connection that hangs")
    lasts(W.workers[2], 15, "a power-off that hangs")
    W.radio.on, W.radio.connected = true, true
    eq(W.quiet:whenOnline(nothing), true, "the caller waits for the look at the internet")
    W.wait(function() return not W.quiet.dns end, 30)
    lasts(W.workers[3], 12, "a look at the internet that hangs")
end
do -- the message about a fault
    local W = session{ settings = { wifi_enable_action = "turn_on" } }
    local MESSAGE = "show Wi-Fi isn’t responding. Restart the Kobo to fix it."
    W.put("/tmp/fern-wifi-radio-fault")
    eq(W.quiet:request(nothing), false, "a fault: no attempt")
    W.pass(10)
    eq(W.count(MESSAGE), 1, "a fault: the message shows")
    W.quiet:request(nothing)
    W.pass(10)
    eq(W.count(MESSAGE), 1, "a fault: only once for what Fern asks by itself")
    W.quiet:noticeRadioFault(true)
    W.pass(10)
    eq(W.count(MESSAGE), 2, "a fault: again when the reader turns Wi-Fi on")
    eq(#W.workers, 0, "a fault: no worker starts")
end

-- ── Real child processes and real time ──────────────────────────────────────────────────────────────────────
do -- a quiet connection from the fork to the network action
    local W, ran = session{ settings = { wifi_enable_action = "turn_on" } }, 0
    function W.enable()
        W.sleep(0.05)
        W.radio.on, W.radio.connected = true, true
        W.network.lease_ssid = "the worker's own"
        return true
    end
    W.fork()
    W.network:runWhenConnected(function() ran = ran + 1 end)
    check(W.quiet.connection and W.workers[1].pid > 0, "real processes: the attempt runs in a child")
    W.wait(function() return ran > 0 and not W.quiet.connection end, 60)
    eq(ran, 1, "real processes: the action runs once the child has connected")
    eq(W.network.lease_ssid, "test", "real processes: what the child changed stays in the child")
end
do -- a worker past its time is stopped with everything it started
    local C = require("ffi").C
    local W = session{ settings = {} }
    W.fork()
    local result
    local before = W.k.clock
    W.quiet:start("connection", 1, function()
        while not W.radio.started do C.usleep(5000) end -- Fern gives the worker a group of its own first
        local helper = C.fork()
        if helper > 0 then W.radio.helper = helper end
        for _ = 1, 300 do C.usleep(300000) end -- both hang: 90 s, unless they are stopped
    end, function(_, ok) result = ok end)
    W.radio.started = true
    W.wait(function() return result ~= nil end, 60)
    eq(result, false, "real time: a worker past its time counts as failed")
    check(W.k.clock - before >= 1000000, "real time: not before its time")
    check(W.k.clock - before < 60 * 1000000, "real time: and long before it would have ended")
    eq(C.waitpid(W.workers[1].pid, nil, 1), -1, "real time: the worker is gone and collected")
    local helper = W.radio.helper
    if check(helper, "real time: the worker had started another process") then
        local gone = pcall(W.wait, function() return not running(helper) end, 30)
        check(gone, "real time: what the worker had started is gone too")
        if not gone then C.kill(helper, 9) end
    end
end
T.finish()
