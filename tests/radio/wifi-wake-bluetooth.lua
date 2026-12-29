-- run-host:
-- covers: patches/koreader-v2026.07.1-radio-recovery.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-monza-bt-handoff.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Wi-Fi and Bluetooth share one radio. After a sleep Bluetooth comes back first and Wi-Fi waits for it. When the
-- scan after the wake hears no network at all, Fern may power an idle Bluetooth off, wait, and try Wi-Fi once more; it
-- never does so with headphones, narration, a pending Bluetooth change or an unclear state. Bluetooth comes
-- back afterwards, for the player that is open by then, unless the reader turned it off.
-- Each case below is a wake with a few words that say what is different; the steps themselves are in wake().
-- The last part: Fern's suspend finishes Bluetooth's shutdown before it lets the kernel sleep.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local HCI, JOINED = "/sys/class/bluetooth/hci0", "test"

-- The workers run by hand here, one at a time, so that a case can act between a worker's end and its result.
local function wake(words)
    local has = {}
    for word in words:gmatch("[^, ]+") do has[word] = true end
    local W = session{ settings = { wifi_was_on = true, wifi_enable_action = "turn_on" } }
    local k, q, settings = W.k, W.quiet, W.k.settings
    W.network.wifi_was_on, settings.auto_restore_wifi = true, true
    local function must(ok, what) return T.check(ok, ("wake (%s): %s"):format(words, what)) end
    local function now() return k.clock / 1000000 end
    local function pass(seconds) k.clock = k.clock + math.floor(seconds * 1000000 + 0.5) end
    local function near(value, expected) return math.abs(value - expected) < 0.001 end

    -- The player with its Bluetooth, and the hardware.
    local cycles, starts, callbacks, failures, restores = 0, 0, 0, 0, 0
    local action, powered, manual_off, worker, wifi_on = 0, true, false, nil, false
    local function power(on) powered = on; if on then W.put(HCI) else W.remove(HCI) end end
    power(true)
    if has.marker then W.put("/tmp/fern-wifi-off-failed") end
    local radio = {
        hasNativePulse = function() return not has.no_pulse end,
        supportsAutoReadAlongBluetooth = function() return true end,
        isPowered = function() must(worker, "only a worker asks the adapter"); return powered and not has.unpowered end,
        powerOff = function()
            must(worker == "bluetooth" and manual_off, "Bluetooth goes off for the reader's Off, in its worker")
            power(false)
            return true
        end,
        powerOnReadAlong = function() end,
        powerOn = function(_, wait)
            must(worker == "bluetooth" and (not manual_off or has.on_after) and wait, "Bluetooth comes back in its worker, and only when wanted")
            restores = restores + 1
            power(not has.restore_failed)
            return powered
        end,
    }
    local player = {
        bt_manager = radio, _init_ok = true, _bt_off_for_sleep = "native",
        allowReadAlongBluetooth = function() return not (manual_off or has.held or has.disconnect and action > 0) end,
        bluetoothTurnedOffByUser = function() return manual_off end,
        currentReadAlongBluetoothAction = function() return action end,
        _powerOffRadio = function()
            must(worker == "connection" and not wifi_on and not W.radio.connected and powered,
                "Bluetooth goes off in the retry, with Wi-Fi off")
            must(starts == (has.deferred and 2 or 1), "Bluetooth goes off only before the last retry")
            power(false)
            cycles = cycles + 1
            if has.throw_off then error("driver error") end
            return not has.failed_off, "native"
        end,
        _restoreBluetoothAfterSleep = function(_, how)
            must(not worker and how == "native" and (has.restore_fork_failed or has.play),
                "the player restores Bluetooth itself only when no worker starts, or to join a Play under way")
            restores = restores + 1
            power(true)
        end,
    }
    T.module("apps/filemanager/filemanager", { instance = { audiobook = player } })
    if has.stat_error then
        local open = io.open
        function io.open(path, ...) -- luacheck: ignore
            if path == "/sys/class/net/wlan0" or path == "/tmp/fern-wifi-off-failed" or path == HCI then return nil, "unknown", 5 end
            return open(path, ...)
        end
    end
    function W.command(line)
        must(worker and line == "test -c /dev/wmtBluetooth", "the only command is the driver check, in a worker")
        return has.no_driver and 1 or 0
    end
    local link_probes, cleanup_probes = 0, 0
    function W.pipe(line)
        -- Both workers have a deadline. The Kobo has no external timeout utility.
        must((worker == "cleanup" or worker == "connection") and line == "/usr/bin/hcitool con 2>&1 && echo checked", "links are asked for in a worker")
        if worker == "connection" then
            link_probes = link_probes + 1
            if has.final_picker and link_probes == 2 then player._headphone_picker = {} end
        else
            cleanup_probes = cleanup_probes + 1
        end
        if has.no_pipe then return end
        local settling = has.settles and worker == "cleanup" and cleanup_probes <= 2
        local deferred_link = has.deferred and worker == "cleanup" and (starts == 1 or has.deferred_busy)
        local final_link = (has.late_link or has.deferred_final_link) and worker == "connection"
        return (has.link or settling or deferred_link or final_link) and "Connections:\n private-name\nchecked\n"
            or has.warning and "warning\nConnections:\nchecked\n"
            or has.unknown and "Connections:\n" or "Connections:\nchecked\n", not has.bad_close
    end
    local settle_time, approval_wait, polls = 0, 0, 0
    require("ffi/util").usleep = function(us)
        if worker == "cleanup" then
            must(us == 1000000, "the power-off waits a second for a link to go")
            settle_time = settle_time + 1
            return pass(1)
        end
        must(worker == "connection", "only workers wait")
        if us ~= 25000 then return pass(us / 1000000) end
        -- The retry asks Fern's own process whether the player is still idle, and waits for the answer.
        if has.missed_check or has.slow_foreground or has.stale_foreground or has.slow_final_foreground then
            local delay = has.stale_foreground and 2.05 or us / 1000000
            approval_wait = approval_wait + delay
            pass(delay)
            if has.missed_check or has.slow_final_foreground and link_probes == 2 then return end
            polls = polls + 1
            if has.slow_foreground and link_probes == 1 and polls < 38 then return end
            polls = 0
        end
        if has.during_picker then player._headphone_picker = {} end
        if has.during_connect then player._bt_connect_attempt = {} end
        q.connection.confirmIdle()
    end

    -- A sleep the kernel refused is no wake; then one it did not.
    q:sleeping()
    must(not q:woke(), "nothing slept: not a wake")
    local before = now()
    q:waitForBluetooth()
    must(now() == before, "nothing slept: no wait for Bluetooth")
    -- An On by hand that the sleep cuts short: the player may hear of the sleep only after this.
    local off_for_sleep = player._bt_off_for_sleep
    power(false)
    player._bt_off_for_sleep, player.bluetoothTurningOn = nil, function() return true end
    q:sleeping()
    must(q.bluetooth_was_on, "the wake waits for Bluetooth after an On that has no answer yet")
    player._bt_off_for_sleep, player.bluetoothTurningOn = off_for_sleep, nil
    power(true)
    q:sleeping()
    W.wake_after(90)
    must(q:woke(), "the kernel slept: a wake")
    player._bt_off_for_sleep = nil
    for word in pairs(has) do
        if word == "_restore_request" or word == "_readalong_power" then radio[word] = {}
        elseif word:sub(1, 1) == "_" then player[word] = {} end
    end
    if has.no_restore then radio.powerOnReadAlong = nil end
    if has.speech then player.tts_engine = { isSpeaking = function() return true end } end
    if has.playing or has.paused or has.uncertain_audio then
        player.media_engine = {
            isPlaying = function() if has.uncertain_audio then error("unknown") end; return has.playing == true end,
            isPaused = function() return has.paused == true end,
        }
    end

    function W.network.isWifiOn() return wifi_on end
    function W.network.isConnected() return W.radio.connected == true end
    function W.network.getCurrentNetwork() return W.radio.connected and { ssid = JOINED } or nil end
    function W.network.turnOffWifi()
        must(worker == "cleanup", "Wi-Fi goes off in its worker")
        wifi_on, W.radio.connected = has.still_on == true, false
        if has.unknown_wifi then wifi_on = nil end
        if has.no_status then return end
        return has.shutdown_failed and 2 or 0
    end
    function q:start(kind, seconds, work, done)
        must(not self[kind] and not worker, "one worker of a kind at a time")
        if kind == "cleanup" then must(seconds <= 15, "the power-off has at most 15 s") end
        if kind == "bluetooth" then
            must(seconds <= 20, "Bluetooth has at most 20 s")
            if has.restore_fork_failed then return false end
        elseif kind == "connection" and starts > 0 and has.refused then return false end
        self[kind] = { callbacks = {}, seen = {}, work = work, done = done }
        return true
    end
    function q:connect(check_radio, after_wake, deferred)
        starts = starts + 1
        must(worker == "connection" and starts <= (has.deferred and 3 or 2), "no more attempts than allowed")
        wifi_on = true
        if starts == 1 then
            must(check_radio and after_wake and not deferred, "the first attempt is the wake's own")
            must(powered and near(now() - before, 6), "the first attempt waits 6 s for Bluetooth")
            return false, not has.not_empty
        end
        must(not check_radio and not after_wake and restores == 0, "a retry may not restart the Kobo")
        local blocked = has.deferred or has.link or has.unknown or has.bad_close or has.no_pipe or has.warning
        must(deferred == (blocked == true and starts == 2), "a retry with Bluetooth still busy may be followed by one more")
        local waited = now() - before - approval_wait - settle_time
        if cycles == 1 then must(near(waited, 8) and not powered, "2 s of quiet after Bluetooth went off")
        else must(near(waited, 6) and powered, "no other wait when Bluetooth stays on") end
        if starts == 2 and has.deferred and not has.deferred_success then return false, not has.deferred_associated end
        if has.failed or has.second_empty or has.deferred_failure then return false, has.second_empty end
        W.radio.connected = not has.lost_lease
        return true
    end
    -- The worker's work now; its result when the function it returns is called.
    local function run(kind)
        local job = assert(q[kind], "no " .. kind .. " worker")
        worker = kind
        local ok, success, empty = pcall(job.work)
        worker = nil
        if not ok then error(success, 0) end
        return function()
            must(q[kind] == job, "the same worker is still listed")
            q[kind] = nil
            job.done(job.callbacks, success == true, empty == true)
        end
    end
    local function complete(kind) run(kind)() end

    -- ── The restore after the wake: an empty scan, then the power-off ──
    q:restore({ wake = true })
    q:request(function() callbacks = callbacks + 1 end, { on_failure = function() failures = failures + 1 end })
    complete("connection")
    local cleaned = run("cleanup")
    if has.settles then must(settle_time == 2 and cleanup_probes == 3, "a link that goes gets the time") end
    if has.link then must(settle_time == 3 and cleanup_probes == 4, "a link that stays gets 3 s") end
    if has.late_picker then player._headphone_picker = {} end
    if has.late_play then player._audiobook_start_notice = {} end
    if has.late_action then action = action + 1 end
    if has.wifi_off then settings.fern_wifi_user_off = true end
    if has.queued then q:request(function() callbacks = callbacks + 2 end) end
    cleaned()
    must(cycles == 0 and callbacks == 0, "Bluetooth stays on until the retry")

    if has.deferred then -- Bluetooth was busy: an ordinary retry first, and perhaps the guarded one after it
        must(q.connection and not q.recovery, "an ordinary retry")
        local result = run("connection")
        must(cycles == 0 and starts == 2 and powered, "the ordinary retry leaves Bluetooth alone")
        if has.deferred_choice_off then settings.fern_wifi_user_off = true end
        if has.deferred_player_changed then action = action + 1 end
        result()
        if has.deferred_success then
            must(not q.connection and not q.cleanup and callbacks == 1 and failures == 0, "it connects, and the action runs once")
            return W
        end
        if has.deferred_final_link then q:request(function() callbacks = callbacks + 1 end) end
        complete("cleanup")
        if has.deferred_busy or has.deferred_choice_off or has.deferred_player_changed or has.deferred_associated then
            must(not q.connection and not q.recovery and cycles == 0 and failures == 1, "no guarded retry, one failure")
            return W
        end
        complete("connection")
        if has.deferred_final_link then
            must(cycles == 0 and starts == 3 and callbacks == 2 and failures == 0, "a link at the last moment: Bluetooth stays on")
        elseif has.deferred_failure then
            must(cycles == 1 and starts == 3 and callbacks == 0 and failures == 1, "the guarded retry fails once")
            complete("cleanup")
        else
            must(cycles == 1 and starts == 3 and callbacks == 1 and failures == 0, "the guarded retry connects")
        end
        complete("bluetooth")
        must(powered and restores == cycles and not q.recovery and not q.connection, "Bluetooth is back")
        return W
    end
    if has.no_retry then
        must(not q.connection and not q.recovery and failures == 1 and starts == 1, "no retry, one failure")
        return W
    end

    -- ── The guarded retry ──
    local connected = run("connection")
    must(restores == 0 and callbacks == 0, "nothing comes back before the result")
    if has.slow_foreground then must(approval_wait > 0.9 and approval_wait < 1, "a slow answer is waited for") end
    if has.slow_final_foreground then must(approval_wait > 0.5 and approval_wait < 0.55, "the last answer has half a second") end
    local protected = has.late_link or has.during_picker or has.during_connect or has.missed_check or has.stale_foreground
        or has.slow_final_foreground or has.final_picker
    if protected then must(cycles == 0 and powered and starts == 2, "Bluetooth is left alone")
    elseif has.skip then must(cycles == 0 and not q.recovery, "no Bluetooth cycle")
    else must(cycles == 1 and q.recovery and player._bt_restore_pending == "native", "one Bluetooth cycle, and its restore is owed") end
    if has.off then manual_off, action = true, action + 1 end
    if has.disconnect then action = action + 1 end
    if has.play then radio._readalong_power = {} end
    local function open_book() -- a new player with a manager of its own, the same adapter
        player._bt_closed = true
        local fresh = {}
        for name, value in pairs(radio) do if type(value) == "function" then fresh[name] = value end end
        radio = fresh
        local live = { bt_manager = radio, bluetoothTurnedOffByUser = player.bluetoothTurnedOffByUser }
        T.module("apps/reader/readerui", { instance = { audiobook = live } })
        return live
    end
    if has.new_book then open_book() end
    if has.cancel_restore then radio._restore_request = {} end
    if has.timeout then
        pass(40)
        k.ui.tick()
        must(q.connection and q.recovery and not q.bluetooth, "40 s: the retry still has its time")
        pass(25)
        local job = q.connection
        connected = function() q.connection = nil; job.done(job.callbacks, false, false) end -- killed at its deadline
    end
    if has.cancel or has.sleep or has.exit then
        q.connection = nil -- the worker has been collected and its result not delivered
        q.suspended, q.exiting = has.sleep, has.exit
        q:cancel()
        if has.sleep then
            must(player._bt_restore_pending == "native", "sleep hands the restore over")
            q:sleeping() -- the network listener may run before the player's own suspend handler
            W.wake_after(90)
            must(q:woke() and near(q.radio_ready_at / 1000000, now() + 6), "the next wake waits for Bluetooth again")
        end
        must(callbacks == 0 and failures == 0, "a cancelled retry reports nothing")
    else
        connected()
        if has.cancel_restore then radio._restore_request = nil end
        if has.failed or has.second_empty or has.lost_lease or has.timeout then
            must(not W.network.lease_ssid and failures == 1 and callbacks == 0, "the retry fails once")
            complete("cleanup")
        else
            must(W.network.lease_ssid == JOINED and callbacks == (has.queued and 3 or 1) and failures == 0, "the retry connects, each action once")
        end
    end

    -- ── Bluetooth comes back ──
    if has.off_during_power then
        local returned = run("bluetooth")
        manual_off, action = true, action + 1
        local function on()
            local current = action
            table.insert(radio._readalong_power, {
                active = function() return action == current end, done = function(ok) if ok then manual_off = false end end,
            })
        end
        if has.on_before then on() end
        if has.stale then action = action + 1 end
        local newer
        if has.on_own then -- Off marked the shared list, and the On after it has a list of its own and wrote its own 1
            radio._readalong_power.off = true
            if has.opened then open_book() end -- its manager never shared the turn-on
            newer = { { active = function() return not has.gone end, done = function() T.failed("only its own turn-on answers it") end } }
            newer.off = has.off_again
            radio._readalong_power = newer
            if has.ended then -- it powered on and was answered, as Play's, which leaves the hold; then perhaps another Off
                radio._readalong_power, radio._readalong_shared.on = nil, not has.off_again or nil
            end
        end
        returned()
        if newer and not (has.gone or has.off_again) then
            must(powered and not q.bluetooth, "no late shutdown over a newer turn-on")
            must(radio._readalong_power == (not has.ended and newer or nil) and #newer == 1, "the newer turn-on is left alone")
            return W
        elseif newer then
            must(q.bluetooth, "a newer turn-on that is off again, or that nobody waits for any more, doesn't count")
            if has.off_again then radio._readalong_power = nil end -- it ends by itself
        end
        if has.on_after then on() end
        if q.bluetooth then complete("bluetooth") end
        if q.bluetooth then complete("bluetooth") end
        must(powered == ((has.on_before or has.on_after) and not has.stale or false), "the reader's last choice counts")
        must(manual_off ~= powered and not radio._readalong_power and not player._bt_restore_pending, "nothing is left pending")
    elseif has.change_at_restore then
        local old, live = radio, open_book()
        q:joinBluetoothPower(radio)
        must(old._readalong_power and radio._readalong_power == old._readalong_power, "both managers share one power-on")
        live._bt_suspended = has.player_first
        -- The worker is normally driven by hand. Give cancel the pending poll a real worker has.
        q.bluetooth.poll = function() T.failed("the canceled worker was polled") end
        W.manager:nextTick(q.bluetooth.poll)
        q.bluetooth.pid = require("ffi/util").runInSubProcess(function() end)
        q.suspended = true
        q:sleeping()
        q:cancel()
        k.ui.tick()
        must(W.workers[1].collected, "sleep waits for the worker's end")
        must(not player._bt_restore_pending and not old._readalong_power and not radio._readalong_power, "the closed player owes nothing")
        must((has.player_first and live._bt_off_for_sleep or live._bt_restore_pending) == "native", "the open player owes the restore")
        W.wake_after(90)
        must(q:woke() and near(q.radio_ready_at / 1000000, now() + 6), "the next wake waits for Bluetooth again")
    elseif protected then
        if q.bluetooth then complete("bluetooth") end
        must(not radio._readalong_power and restores == 0 and powered, "Bluetooth never went off")
    elseif has.play then
        must(not q.bluetooth and restores == 1, "the restore joins the Play, which may be canceled")
    elseif has.off or has.sleep or has.exit or has.skip then
        must(not q.bluetooth and restores == 0, "Bluetooth is not restored here")
    else
        local joined, old = 0, radio
        if has.join_after_switch then
            open_book()
            q:joinBluetoothPower(radio)
            must(old._readalong_power and radio._readalong_power == old._readalong_power, "both managers share one power-on")
        end
        local join = has.join or has.new_book or has.join_after_switch
        if join then
            table.insert(radio._readalong_power, { active = function() return true end, done = function(ok) if ok then joined = joined + 1 end end })
            table.insert(radio._readalong_power, { active = function() return false end, done = function() joined = joined + 100 end })
        end
        if q.bluetooth then
            local owner = player._bt_closed and package.loaded["apps/reader/readerui"].instance.audiobook or player
            local refreshed
            function owner:_bt_refresh_settings(waking) refreshed = self == owner and waking end
            complete("bluetooth")
            must(refreshed, "the open player's Bluetooth settings follow")
        end
        must(restores == 1 and powered == not has.restore_failed, "Bluetooth is restored once")
        must(joined == (join and 1 or 0), "Play joins the same power-on, an outdated one does not")
        must(not player._bt_restore_pending and not radio._readalong_power and not old._readalong_power, "nothing is left pending")
    end
    must(not q.connection and not q.cleanup and not q.recovery and not q.bluetooth and not q.restarting, "no worker is left")
    must(#W.manager._task_queue == 0, "nothing is left to do")
    must(settings.wifi_was_on and settings.auto_restore_wifi, "Wi-Fi stays saved as on")
    return W
end

local function run(words)
    local ok, W = xpcall(function() return wake(words) end, debug.traceback)
    if not ok then T.failed(("wake (%s): %s"):format(words, W)); return "", {} end
    local log = table.concat(W.rows, "\n")
    T.check(not log:find("private-name", 1, true), words .. ": no device name in the log")
    T.eq(W.count("reboot"), 0, words .. ": the Kobo does not restart")
    return log, W
end

run("ordinary")
-- Bluetooth was busy at the first power-off: the ordinary retry gives it time, then one guarded retry may follow.
for _, words in ipairs({ "", "deferred_busy", "deferred_choice_off", "deferred_player_changed", "deferred_success",
    "deferred_final_link", "deferred_failure", "deferred_associated" }) do run("deferred " .. words) end
-- A link that is still going, and a slow answer from Fern's own process.
for _, words in ipairs({ "settles", "slow_foreground", "settles slow_foreground", "stale_foreground", "slow_final_foreground" }) do run(words) end
-- Headphones, audio, a Bluetooth change or an unclear state: an ordinary retry, Bluetooth stays as it is.
for _, word in ipairs({ "_headphone_picker", "_bt_scan", "_bt_connect_attempt", "_bt_disconnect_attempt", "_bt_wake_request",
    "_wake_route", "_bt_restore_pending", "_bt_pending_scan_power", "_bt_settings_scan", "_bt_quick_scan", "_bt_closed",
    "_bt_suspended", "_wake_restart", "_audiobook_pending_start", "_audiobook_start_notice", "_pending_aligned_start",
    "_restore_request", "_readalong_power", "playing", "paused", "uncertain_audio", "no_restore", "no_pulse", "no_driver",
    "unpowered", "held", "link", "unknown", "bad_close", "no_pipe", "warning", "late_picker", "late_action", "late_play",
    "marker", "shutdown_failed", "no_status", "speech", "stat_error" }) do
    T.check(run("skip " .. word):find("without Bluetooth cycle", 1, true), word .. ": the log says why Bluetooth was left alone")
end
-- Wi-Fi off, on already, or other networks nearby: no retry at all.
for _, word in ipairs({ "not_empty", "refused", "still_on", "unknown_wifi", "wifi_off" }) do run("no_retry " .. word) end
-- The guarded retry, and Bluetooth's way back.
for _, words in ipairs({ "queued", "failed", "second_empty", "lost_lease", "failed_off", "throw_off", "cancel", "off", "play", "join",
    "disconnect", "sleep", "exit", "timeout", "restore_fork_failed", "restore_failed", "new_book", "cancel_restore", "late_link",
    "change_at_restore", "change_at_restore player_first", "during_picker", "during_connect", "missed_check", "join_after_switch",
    "final_picker", "off_during_power", "off_during_power on_before", "off_during_power on_after", "off_during_power on_before stale",
    "off_during_power on_own", "off_during_power on_own opened", "off_during_power on_own gone", "off_during_power on_own gone on_after", "off_during_power on_own off_again",
    "off_during_power on_own ended", "off_during_power on_own ended off_again" }) do
    local log = run(words)
    if words == "join_after_switch" or words == "restore_failed" then
        T.eq(select(2, log:gsub("event FernBluetoothPowerChanged", "")), 1, words .. ": the Bluetooth popup hears of it once")
    end
end

-- ── Before the kernel sleeps ────────────────────────────────────────────────────────────────────────────────
-- Kobo:suspend of the built device file, also when no charging event came. On the cable the Kobo never sleeps.
local file = assert(io.open(T.use("build")("koreader", { "frontend/device/kobo/device.lua" }) .. "/frontend/device/kobo/device.lua"))
local suspend = file:read("*a"):match("\nfunction Kobo:suspend%(%).-\nend\n")
file:close()
for _, case in ipairs({
    { "on the cable", "guard", charging = true },
    { "Wi-Fi still up at the limit", "Wi-Fi off,Bluetooth,arm sleep,kernel sleep", failed=true, still=true, count=20 },
    { "last Wi-Fi deferral", "Wi-Fi off,guard", failed=true, count=19 },
    { "Bluetooth veto at the Wi-Fi limit", "Wi-Fi off,Bluetooth,guard", failed=true, count=20, blocked=true },
    { "Off reports failure", "Wi-Fi off,guard", failed=true },
    { "interface survived Off", "Wi-Fi off,guard", still=true },
    { "Bluetooth is still on", "Wi-Fi off,Bluetooth,guard", blocked = true },
    { "plugin disabled", "Wi-Fi off,Bluetooth,arm sleep,kernel sleep", adapter=true },
    { "adapter after plugin check", "Wi-Fi off,Bluetooth,guard", handled=true, adapter=true },
    { "password dialog", "Wi-Fi off,Bluetooth,adapter off,arm sleep,kernel sleep", dialog=true, adapter=true },
    { "Bluetooth is off", "Wi-Fi off,Bluetooth,arm sleep,kernel sleep" },
    { "another Kobo", "Wi-Fi off,arm sleep,kernel sleep", model = "Kobo_other" },
}) do
    T.koreader()
    local steps = {}
    local function note(step) steps[#steps + 1] = step end
    local Kobo = {
        unexpected_wakeup_count = case.count or 0,
        fern_dialog_sleep = case.dialog, model = case.model or "Kobo_monza", isMTK = function() return true end,
        powerd = { isCharging = function() return case.charging == true end },
        scheduleUnexpectedWakeupGuard = function() note("guard") end,
    }
    local on = true
    T.module("ui/network/manager", { isWifiOn = function() return on end,
        disableWifi = function() note("Wi-Fi off"); on = case.still; return not case.failed end })
    setfenv(assert(loadstring(suspend)), setmetatable({
        Kobo = Kobo, logger = require("logger"), lfs = { attributes = function() return case.adapter end },
        UIManager = {
            unschedule = function() end, scheduleIn = function() note("kernel sleep") end,
            broadcastEvent = function(_, event)
                T.eq(event.handler, "onFernPrepareBluetoothSleep", case[1] .. ": the player is asked to power Bluetooth off")
                note("Bluetooth")
                event.args[1].blocked = case.blocked
                event.args[1].handled = case.handled
            end,
        },
        ffiUtil = { writeToSysfs = function(value, path)
            if path == "/dev/wmtBluetooth" and value == "0" then
                note("adapter off")
                case.adapter = nil
                return true
            end
            T.eq(value .. " " .. path, "1 /sys/power/state-extended", case[1] .. ": what arms the sleep")
            note("arm sleep")
            return true
        end },
    }, { __index = _G }))()
    Kobo:suspend()
    T.eq(Kobo.fern_dialog_bluetooth, case.dialog, case[1] .. ": restore only our adapter")
    T.eq(table.concat(steps, ","), case[2], "sleep: " .. case[1])
end
for _, case in ipairs({{0,false,true},{0,true,false},{2,false,false},{2,true,false}}) do
    local W = session{}
    function W.network:turnOffWifi(done)
        W.radio.on = case[2]
        done(case[1])
        return case[1]
    end
    W.radio.on = true
    local result = W.network:disableWifi()
    T.eq(result, case[3], "Off needs both a clean write and a missing interface")
    W.radio.on = true
    require("ui/network/networklistener"):onInfoWifiOff()
    T.eq(W.count("show Wi-Fi off."), case[3] and 1 or 0, "announce only verified Off")
    T.eq(W.count("event NetworkDisconnected"), 2, "disassociation is independent of power")
end
T.finish()
