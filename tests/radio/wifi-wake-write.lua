-- run-host:
-- covers: forks/audiobook.koplugin/wakewrite.lua
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-monza-bt-handoff.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Wi-Fi at a wake beside the Background Bluetooth wake trial. Wi-Fi's worker turns its radio on 6 s after the wake, as
-- without the trial, and never while Bluetooth's driver write still runs. Nothing of the way back to Wi-Fi holds
-- Fern: with a driver that takes its time, every task of Fern's own runs when it is due.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local session = T.use("wifi-world")
local folder = T.folder()

-- One wake. write: seconds Bluetooth's driver write takes, from 0.1 s after the wake on (nil: without the trial;
-- false: it never ends, until it is stopped). Returns when Wi-Fi's radio went on and the longest hold of Fern, in seconds.
local function wake(write)
    local W = session{ settings = { wifi_was_on = true, auto_restore_wifi = true } }
    local k, listener = W.k, require("ui/network/networklistener")
    W.network.wifi_was_on = true
    W.put("/sys/class/bluetooth/hci0")
    for _, name in ipairs({ "onPowerEvent", "standby", "exit", "powerOff", "reboot" }) do k.device[name] = function() end end
    local ends, on, trial, during = 0, nil, nil, false
    function W.enable()
        on, during = k.clock, k.clock < ends
        W.sleep(1.5) -- its driver takes time as well
        W.radio.on, W.radio.connected = true, true
        return true
    end
    if write ~= nil then
        trial = dofile(T.plugin() .. "/wakewrite.lua")
        trial.LOCK = folder .. "/write"
        -- A worker is a process of its own, which sees only the lock.
        local fern = trial.pid()
        trial.pid = function() return coroutine.running() and -1 or fern end
        trial.held = function() return k.clock < ends end
        trial.fork = function() ends = k.clock + (write or 1000) * 1000000; return 4242 end
        trial.look = function() return k.clock < ends and "running" or "ok" end
        trial.kill = function() ends = k.clock end
        trial.prepare({ isPowered = function() end, powerOn = function() end, powerOff = function() end })
    end
    listener:onSuspend()
    W.wake_after(120)
    W.network.wifi_was_on = true
    local woke = k.clock
    listener:onResume()
    if trial then W.manager:scheduleIn(0.1, function() trial.start() end) end
    local held, due, tick = 0, nil, nil
    tick = function()
        held = math.max(held, due and k.clock - due or 0)
        due = k.clock + 50000
        W.manager:schedule(due, tick)
    end
    tick()
    W.wait(function() return on and not W.quiet.connection end, 60)
    check(W.network:isConnected(), "Wi-Fi is back")
    check(not during, "its radio did not go on during Bluetooth's write")
    check(not trial or trial.finish("the test"), "no write is left")
    return (on - woke) / 1000000, held / 1000000
end

local today, held = wake(nil)
check(math.abs(today - 6) < 0.3, ("without the trial Wi-Fi waits 6 s: %.2f"):format(today))
check(held < 0.01, ("and never holds Fern: %.3f s"):format(held))
for _, write in ipairs({ 0.7, 2 }) do
    local on, longest = wake(write)
    eq(on, today, ("a write of %.1f s changes nothing for Wi-Fi"):format(write))
    check(longest < 0.01, "and nothing holds Fern")
end
local late, longest = wake(8)
check(late >= 8.1 and late < 8.5, ("a write of 8 s is waited for by the worker: %.2f"):format(late))
check(longest < 0.01, "not by Fern")
late, longest = wake(false)
check(late >= 15.1 and late < 15.6, ("a write that never ends holds Wi-Fi until it is stopped: %.2f"):format(late))
check(longest < 0.01, "not Fern")
T.finish()
