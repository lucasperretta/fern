-- run-host:
-- covers: forks/audiobook.koplugin/devicevolume.lua
-- tier: read-along
-- needs: python3
-- The headphones' volume (devicevolume.lua) with a stand-in for pactl. Every call is a real process, while the
-- plugin's clock is the test's own: before it moves on, every call in flight runs to its end, so no result depends on
-- how fast the computer is. The case of the hung pactl has the bounds in real time: nothing holds the UI thread, a
-- call is quick, and the Python alarm ends a hung one after 1 s. The other cases leave the alarm out, which would
-- start Python each time.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local Children = T.use("children")
local write, read, wall, hasEnded, quickest = Children.write, Children.read, Children.wall, Children.ended, Children.quickest
local tmp, C = T.folder(), require("ffi").C
local late -- with it, a child does not run yet
require("ffi/util").runInSubProcess = function(fn) return Children.start(fn, late) end
local timers = k.ui.manager._task_queue
local logs, logger = {}, require("logger")
for _, level in ipairs({ "info", "warn" }) do
    logger[level] = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        logs[#logs + 1] = table.concat(parts, " ")
    end
end

local volumes = {} -- the DeviceVolume objects of the running case
local hanging = false -- pactl hangs: its calls do not end by themselves
-- A process takes milliseconds; one that is not there after this many real seconds (20) ends the test.
local function waitUntil(what, done, seconds)
    if not Children.wait(seconds or 20, done) then error("waited " .. (seconds or 20) .. " s for " .. what, 2) end
end
local function finishCalls()
    for _, dv in ipairs(volumes) do
        for proc in pairs(dv.procs) do
            if not proc.done and (proc.killed or not hanging) then
                waitUntil("a pactl call to end", function() return hasEnded(proc.pid) end)
            end
        end
    end
end
local longest = 0 -- the most real seconds one timer or call held the UI thread
local function timed(fn)
    local start = wall()
    fn()
    longest = math.max(longest, wall() - start)
end
-- Moves the clock on by so many seconds, timer by timer, or until done().
local function pump(seconds, done)
    local stop = k.clock + seconds * 1000000
    while not (done and done()) do
        if #timers == 0 or timers[#timers].time > stop then k.clock = stop; return end
        finishCalls()
        local timer = table.remove(timers)
        k.clock = math.max(k.clock, timer.time)
        timed(timer.action)
    end
end
local function since(start) return (k.clock - start) / 1000000 end

local function count(pattern)
    local n = 0
    for line in (read(tmp .. "/calls") or ""):gmatch("[^\n]+") do
        if line:find(pattern) then n = n + 1 end
    end
    return n
end
local function logged(pattern)
    local n = 0
    for _, line in ipairs(logs) do if line:find(pattern) then n = n + 1 end end
    return n
end

-- The fake pactl: state in files, one line per call in calls.
local SINK = "bluez_sink.00_00_00_00_00_00.a2dp_sink"
local pactl = tmp .. "/pactl"
write(pactl, ([[#!/bin/sh
D=@D@
shift # --server=...
echo "$*" >> "$D/calls"
# A hung call would end by itself, with success, after 30 s.
[ -f "$D/hang" ] && exec sleep 30
case "$1" in
list)
    case "$2" in
    sinks)
        [ -f "$D/fail-list" ] && exit 1
        printf 'Sink #1\n\tName: other_sink\n\tMute: no\n\tVolume: front-left: 65536 / 100%% / 0.00 dB\n'
        [ -f "$D/gone" ] && exit 0
        printf 'Sink #%s\n\tState: RUNNING\n\tName: @SINK@\n\tMute: %s\n' "$(cat "$D/index")" "$(cat "$D/mute")"
        printf '\tVolume: front-left: 1 / %s%% / -1 dB,   front-right: 1 / %s%% / -1 dB\n' "$(cat "$D/vol")" "$(cat "$D/vol")"
        printf '\t        balance 0.00\n\tBase Volume: 65536 / 100%% / 0.00 dB\n\tFlags: HARDWARE HW_VOLUME_CTRL DECIBEL_VOLUME\n'
        ;;
    sink-inputs)
        [ -f "$D/nostream" ] && exit 0
        printf 'Sink Input #9\n\tSink: 3\n\tMute: no\n\tVolume: front-left: 1 / %s%% / 0 dB\n' "$(cat "$D/input")"
        printf '\tProperties:\n\t\tapplication.process.id = "4242"\n\t\tapplication.process.binary = "paplay"\n'
        ;;
    esac ;;
set-sink-volume)
    [ -f "$D/fail-sink" ] && exit 1
    [ -f "$D/gone" ] && exit 1
    echo "${3%\%}" > "$D/vol"
    # PulseAudio tells subscribers at once.
    for f in "$D"/koreader-pactl-events-*; do
        [ -f "$f" ] && echo "Event 'change' on sink #$(cat "$D/index")" >> "$f"
    done ;;
set-sink-mute) echo no > "$D/mute" ;;
set-sink-input-volume)
    [ -f "$D/fail-input" ] && exit 1
    echo "${3%\%}" > "$D/input" ;;
subscribe)
    # Left running, it ends by itself after about 30 s.
    n=0
    while [ $n -lt 3000 ]; do
        if [ -f "$D/emit" ]; then cat "$D/emit"; rm -f "$D/emit"; fi
        sleep 0.01
        n=$((n + 1))
    done
    echo "outlived" >> "$D/calls" ;;
esac
exit 0
]]):gsub("@D@", tmp):gsub("@SINK@", SINK), "+x")
local function reset(vol, mute)
    write(tmp .. "/vol", tostring(vol or 100) .. "\n")
    write(tmp .. "/mute", (mute or "no") .. "\n")
    write(tmp .. "/input", "100\n")
    write(tmp .. "/index", "3\n")
    os.remove(tmp .. "/calls")
    for _, f in ipairs{ "hang", "fail-sink", "fail-input", "fail-list", "emit", "gone", "nostream" } do os.remove(tmp .. "/" .. f) end
    logs = {}
end

local DeviceVolume = dofile(T.plugin() .. "/devicevolume.lua")
DeviceVolume.PACTL, DeviceVolume.TMP = pactl, tmp
local new = DeviceVolume.new
function DeviceVolume.new(options)
    volumes[#volumes + 1] = new(options)
    return volumes[#volumes]
end
-- The alarm runs the Kobo's Python; this computer's can be in another place.
local python = Children.sh("command -v python3"):gsub("%s+$", "")
local ALARM, found = DeviceVolume.LIMIT:gsub("^/usr/bin/python3 ", function() return python .. " " end)
eq(found, 1, "each pactl call runs behind an alarm in the Kobo's Python")

-- Has the running `pactl subscribe` report these events, and waits until it did.
local function emit(events)
    write(tmp .. "/emit.new", events)
    assert(os.rename(tmp .. "/emit.new", tmp .. "/emit"))
    waitUntil("the watcher to report its events", function() return not read(tmp .. "/emit") end)
end

local function case(_name, fn)
    k.ui.reset()
    volumes, hanging = {}, false
    DeviceVolume.LIMIT = ""
    fn()
    for _, dv in ipairs(volumes) do dv:close() end
end

case("parsing list sinks and sink-inputs", function()
    local text = table.concat({
        "Sink #0", "\tName: alsa_output", "\tMute: no", "\tVolume: front-left: 65536 / 100% / 0.00 dB",
        "Sink #2", "\tName: stereo", "\tMute: no",
        "\tVolume: front-left: 26214 / 40% / -23.88 dB,   front-right: 32768 / 50% / -18.06 dB",
        "\t        balance 0.10", "\tBase Volume: 65536 / 100% / 0.00 dB", "\tFlags: HARDWARE DECIBEL_VOLUME",
        "Sink #4", "\tName: mono", "\tMute: no", "\tVolume: mono: 19661 / 30% / -31.37 dB",
        "Sink #5", "\tName: muted", "\tMute: yes", "\tVolume: front-left: 1 / 70% / 0 dB, front-right: 1 / 70% / 0 dB",
        "\tFlags: HW_VOLUME_CTRL",
        "Sink #6", "\tName: old", "\tMute: no", "\tVolume: 0:  60% 1:  60%",
    }, "\n")
    local s = DeviceVolume.parseSinks(text, "stereo")
    check(s.index == 2 and s.pct == 45 and not s.muted and not s.hw, "stereo: the channel average, no hardware volume")
    s = DeviceVolume.parseSinks(text, "mono")
    check(s.index == 4 and s.pct == 30, "mono")
    s = DeviceVolume.parseSinks(text, "muted")
    check(s.pct == 0 and s.volume == 70 and s.muted and s.hw, "muted reads 0 %")
    eq(DeviceVolume.parseSinks(text, "old").pct, 60, "older volume lines")
    eq(DeviceVolume.parseSinks(text, "missing"), nil, "an unknown sink")
    local inputs = DeviceVolume.parseSinkInputs(table.concat({
        "Sink Input #7", "\tSink: 2", "\tMute: no", "\tVolume: front-left: 1 / 80% / 0 dB",
        "\tProperties:", '\t\tapplication.process.binary = "paplay"', '\t\tapplication.process.id = "99"',
        "Sink Input #8", "\tSink: 2", "\tVolume: front-left: 1 / 50% / 0 dB",
        "\tProperties:", '\t\tapplication.process.binary = "mpv"',
    }, "\n"))
    check(#inputs == 1 and inputs[1].index == 7 and inputs[1].sink == 2 and inputs[1].pid == 99
        and inputs[1].pct == 80, "only paplay streams")
end)

case("read, then set and read back", function()
    reset(70)
    DeviceVolume.LIMIT = ALARM
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct, info) got = { pct = pct, info = info } end)
    pump(3, function() return got end)
    check(got and got.pct == 70 and dv.index == 3 and got.info.hw, "read 70 % on sink #3")
    eq(logged("device volume mode= headset"), 1, "the mode is logged")
    local done
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    check(done and done.ok and done.pct == 40, "set 40, read back 40")
    check(read(tmp .. "/vol"):match("^40") and count("^set%-sink%-volume") == 1, "one set call")
    dv:close()
end)

case("latest wins: ten quick sets make at most three set calls", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    local results = {}
    for pct = 10, 100, 10 do
        dv:set(pct, function(ok, level) results[#results + 1] = { ok = ok, level = level, asked = pct } end)
    end
    pump(5, function() return not dv.busy and #results > 0 end)
    check(count("^set%-sink%-volume") <= 3, "set calls: " .. count("^set%-sink%-volume"))
    check(read(tmp .. "/vol"):match("^100"), "the last level wins")
    check(#results == 1 and results[1].asked == 100 and results[1].level == 100,
        "only the last set reports, with its readback")
    dv:close()
end)

case("a muted sink is unmuted by the next set", function()
    reset(60, "yes")
    local dv = DeviceVolume.new{ sink = SINK }
    local got, done
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    check(got == 0 and dv.muted, "muted reads 0 %")
    dv:set(30, function(ok, pct) done = pct end)
    pump(3, function() return done end)
    check(done == 30 and read(tmp .. "/mute"):match("^no") and count("^set%-sink%-mute") == 1, "unmuted and set")
    dv:close()
end)

case("a hung pactl is ended by the alarm, never blocking", function()
    reset(50)
    write(tmp .. "/hang", "")
    hanging = true
    -- Without the alarm the call hangs for 30 s: a poll that waited for it would
    -- end with the read done.
    local dv, call
    local done, ticks = false, 0
    local function tick() ticks = ticks + 1; k.ui.manager:scheduleIn(0.05, tick) end
    local function hangs()
        waitUntil("the hung pactl to start", function() return count("^list sinks") > 0 or hasEnded(call.pid) end)
        check(count("^list sinks") > 0, "the call reached pactl")
    end
    local held = quickest(1, function()
        reset(50)
        write(tmp .. "/hang", "")
        longest, ticks = 0, 0
        k.ui.reset()
        tick()
        dv = DeviceVolume.new{ sink = SINK }
        timed(function() dv:read(function(pct) done = { pct = pct } end) end)
        call = assert(next(dv.procs), "a call in flight")
        pump(0.5)
        hangs() -- so that close ends all of it
        timed(function() dv:close() end)
        return longest
    end)
    check(ticks >= 10 and not done, "the UI timers kept running: " .. ticks)
    check(held < 1, ("no call holds the UI thread (%.2f s)"):format(held))
    -- With it, the alarm ends the call: the module's own deadline is out of reach.
    -- From below, timed from the start of the call; from above, from pactl's first
    -- line, so that a slow start of Python does not count.
    k.ui.reset()
    DeviceVolume.LIMIT = ALARM
    local deadline = DeviceVolume.DEADLINE_S
    DeviceVolume.DEADLINE_S = 1e9
    local alarm = quickest(2, function()
        reset(50)
        write(tmp .. "/hang", "")
        done = false
        dv = DeviceVolume.new{ sink = SINK }
        local start = wall()
        dv:read(function(pct) done = { pct = pct } end)
        call = assert(next(dv.procs), "a call in flight")
        hangs()
        local hung = wall()
        waitUntil("the alarm to end a hung pactl", function() return hasEnded(call.pid) end, 10)
        local stop = wall()
        pump(0.1, function() return done end)
        check(done and done.pct == nil, "the read fails")
        check(stop - start >= 0.9 and call.code ~= 0 and not call.killed,
            ("ended by the 1 s alarm, took %.2f s"):format(stop - start))
        dv:close()
        return stop - hung
    end)
    check(alarm < 2, ("ended by the 1 s alarm, took %.2f s"):format(alarm))
    DeviceVolume.DEADLINE_S = deadline
    -- Calls that do not hang are quick: a read with its alarm, which is mostly the
    -- start of Python, and a set that reads the level back, without it.
    hanging = false
    local function seconds(call_it)
        reset(50)
        done = false
        dv = DeviceVolume.new{ sink = SINK }
        local start = wall()
        call_it()
        pump(1, function() return done end)
        check(done and done.pct == 50, "the call works")
        dv:close()
        return wall() - start
    end
    local took = quickest(3, function()
        return seconds(function() dv:read(function(pct) done = { pct = pct } end) end)
    end)
    check(took < 3, ("a read is quick, took %.2f s"):format(took))
    DeviceVolume.LIMIT = ""
    took = quickest(2, function()
        return seconds(function() dv:set(50, function(_, pct) done = { pct = pct } end) end)
    end)
    check(took < 2, ("a set is quick, took %.2f s"):format(took))
end)

case("headset changes: our sink only, one read per burst, none for our own set", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    local changes = {}
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    dv:watch(function(pct) changes[#changes + 1] = pct end)
    pump(0.6)
    local reads = count("^list sinks")
    emit("Event 'change' on sink #1\nEvent 'new' on sink-input #9\n")
    pump(1.5)
    check(#changes == 0 and count("^list sinks") == reads, "another sink's events read nothing")
    write(tmp .. "/vol", "35\n")
    emit("Event 'change' on sink #3\nEvent 'change' on sink #3\nEvent 'change' on sink #3\n")
    pump(2, function() return #changes > 0 end)
    pump(0.6)
    check(#changes == 1 and changes[1] == 35, "one change, 35 %")
    eq(count("^list sinks"), reads + 1, "one read for the burst")
    -- Our own set (the fake pactl reports its change event): its readback
    -- reports; the watcher stays quiet and reads nothing more.
    local done
    reads = count("^list sinks")
    dv:set(60, function(ok, pct) done = pct end)
    pump(3, function() return done end)
    pump(1)
    check(done == 60 and #changes == 1, "no change reported for our own set")
    eq(count("^list sinks"), reads + 1, "only the readback reads: " .. count("^list sinks") - reads)
    -- The same level again: nothing.
    emit("Event 'change' on sink #3\n")
    pump(1.5)
    eq(#changes, 1, "an unchanged level reports nothing")
    dv:close()
end)

case("the event file is emptied past 16 KB", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    dv:watch(function() end)
    pump(0.6)
    local path, line = dv.watcher.path, "Event 'new' on client #1\n"
    emit(line:rep(math.floor(16384 / #line)))
    pump(1.5)
    check(#read(path) > 16000 and dv.watcher.offset == #read(path), "up to 16 KB it stays")
    emit(line:rep(10))
    pump(1.5)
    local size = #(read(path) or "")
    check(size < 200 and dv.watcher.offset == 0, "truncated: " .. size .. " bytes")
    emit("Event 'new' on client #99\n")
    pump(1)
    check((read(path) or ""):find("#99", 1, true) and dv.watcher.offset > 0, "new events still arrive")
    dv:close()
    eq(read(path), nil, "close removes the event file")
end)

case("fallbacks: the sink, then the paplay stream, then failed; each logged once", function()
    reset(50)
    write(tmp .. "/fail-sink", "")
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    local done
    dv:set(30, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(5, function() return done end)
    check(dv.mode == "input" and done.ok and done.pct == 30, "the stream volume took over")
    check(read(tmp .. "/input"):match("^30") and count("^set%-sink%-volume") == 2, "after two failed sink sets")
    eq(logged("sink volume failed"), 1, "logged once")
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    check(done.ok and count("^set%-sink%-volume") == 2, "later sets go to the stream only")
    write(tmp .. "/fail-input", "")
    done = nil
    dv:set(50, function(ok) done = { ok = ok } end)
    pump(5, function() return done end)
    check(done.ok == false and dv.mode == "failed", "both failed")
    check(logged("stream volume failed") == 1 and logged("sink volume failed") == 1, "each fallback logged once")
    done = nil
    dv:set(60, function(ok) done = { ok = ok } end)
    check(done and done.ok == false, "a volume that failed answers at once")
    dv:close()
end)

case("close() ends the watcher and any call in flight", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    dv:watch(function() end)
    emit("Event 'new' on client #1\n")
    check((read(dv.watcher.path) or ""):find("#1", 1, true), "the watcher runs")
    local watcher_pid = dv.watcher.proc.pid
    check(not Children.groupGone(watcher_pid), "the watcher put itself in a group of its own")
    write(tmp .. "/hang", "")
    hanging = true
    dv:read(function() error("no callback after close") end)
    local call = assert(next(dv.procs), "a call in flight")
    waitUntil("the hung pactl to start", function() return count("^list sinks") > 0 or hasEnded(call.pid) end)
    local watcher = dv.watcher.proc
    dv:close()
    waitUntil("the watcher to be killed", function() return watcher.done or hasEnded(watcher_pid) end, 2)
    waitUntil("the hung call to be killed", function() return call.done or hasEnded(call.pid) end, 2)
    pump(0.5)
    check(C.kill(watcher_pid, 0) ~= 0 and count("^outlived") == 0, "the watcher is gone")
    check(C.kill(call.pid, 0) ~= 0 and call.code ~= 0, "the call is gone")
    eq(#timers, 0, "no timer left")
end)

case("close() right after a read, before the call has run", function()
    reset(50)
    write(tmp .. "/held", "")
    late = function() return Children.exists(tmp .. "/held") end
    local dv = DeviceVolume.new{ sink = SINK }
    dv:read(function() error("no callback after close") end)
    local call = assert(next(dv.procs), "a call in flight")
    check(not Children.groupGone(call.pid), "its group is there before the call has run")
    dv:close()
    late = nil
    os.remove(tmp .. "/held")
    waitUntil("the call to be killed", function() return call.done or hasEnded(call.pid) end, 2)
    pump(0.5)
    eq(count("^list sinks"), 0, "it never asked pactl")
end)

case("headphones gone during a set: no fallback, the mode stays", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    write(tmp .. "/gone", "")
    for _round = 1, 3 do
        local done
        dv:set(30, function(ok, pct, why) done = { ok = ok, pct = pct, why = why } end)
        pump(4, function() return done end)
        check(done and done.ok == false and done.why == "missing", "the set answers missing")
        check(dv.mode == "sink" and dv.failures == 0 and not dv.busy, "no fallback: " .. dv.mode)
    end
    eq(logged("volume failed"), 0, "nothing logged as failed")
    os.remove(tmp .. "/gone")
    local done
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    check(done.ok and done.pct == 40 and read(tmp .. "/vol"):match("^40"), "back: the sink volume again")
    dv:close()
end)

case("paused, the watcher sleeps; a new sink is read for its index", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    local changes = {}
    dv:watch(function(pct) changes[#changes + 1] = pct end)
    pump(0.6)
    dv:setIdle(true)
    pump(0.6)
    eq(#timers, 0, "idle: no timer wakes the UI (" .. #timers .. ")")
    -- Headphones back: a new index, and a level changed meanwhile.
    write(tmp .. "/index", "7\n")
    write(tmp .. "/vol", "35\n")
    emit("Event 'remove' on sink #3\nEvent 'new' on sink #7\n")
    pump(0.5)
    eq(#changes, 0, "nothing read while idle")
    dv:setIdle(false)
    pump(2, function() return #changes > 0 end)
    check(changes[1] == 35 and dv.index == 7, "read on waking: 35 % on sink #7")
    write(tmp .. "/vol", "45\n")
    emit("Event 'change' on sink #7\n")
    pump(2, function() return #changes > 1 end)
    eq(changes[2], 45, "changes on the new index are followed")
    dv:close()
end)

case("stream mode: no stream during a restart is no failure", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    dv.mode = "input" -- after the sink fallback (case 8 covers getting there)
    write(tmp .. "/nostream", "")
    local done
    dv:set(30, function(ok, pct, why) done = { ok = ok, pct = pct, why = why } end)
    pump(5, function() return done end)
    check(done and done.ok == false and done.why == "missing", "the set answers missing")
    check(dv.mode == "input" and dv.failures == 0 and not dv.busy, "no fallback: " .. dv.mode)
    eq(count("^list sink%-inputs"), 4, "looked again three times while it waited")
    eq(logged("volume failed"), 0, "nothing logged as failed")
    -- The stream is back while the set waits: the level is set.
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(0.1)
    os.remove(tmp .. "/nostream")
    pump(3, function() return done end)
    check(done.ok and done.pct == 40 and read(tmp .. "/input"):match("^40"), "set once the stream is there")
    dv:close()
end)

case("stream mode: only the audio worker's own stream is written or read", function()
    reset(50)
    -- The stream listed (pid 4242) belongs to process group 777.
    DeviceVolume.PROC = tmp .. "/proc"
    assert(os.execute("mkdir -p " .. tmp .. "/proc/4242") == 0)
    write(tmp .. "/proc/4242/stat", "4242 (paplay) S 1 777 777 0 -1 0\n")
    local dv = DeviceVolume.new{ sink = SINK }
    dv.mode = "input"
    -- After a seek the old stream is still listed and the new one is not yet.
    dv:setStreamGroup(888)
    local done
    dv:set(30, function(ok, pct, why) done = { ok = ok, pct = pct, why = why } end)
    pump(5, function() return done end)
    check(count("^set%-sink%-input%-volume") == 0 and read(tmp .. "/input"):match("^100"),
        "the old stream was written (" .. count("^set%-sink%-input%-volume") .. " writes)")
    check(done and done.ok == false and done.why == "missing", "the set waits for the worker's stream")
    local got, answered = nil, false
    dv:read(function(pct) got, answered = pct, true end)
    pump(3, function() return answered end)
    check(answered and got == nil, "the old stream's level was read back (" .. tostring(got) .. ")")
    -- The worker's own stream is written.
    dv:setStreamGroup(777)
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    check(done.ok and done.pct == 40 and read(tmp .. "/input"):match("^40"), "the worker's stream gets the level")
    dv:close()
    DeviceVolume.PROC = "/proc"
end)

-- How soon each result comes, on the plugin's clock.
case("a call is looked at every 0.05 s and given up after 3 s", function()
    reset(70)
    local dv, start, level, answered = DeviceVolume.new{ sink = SINK }, k.clock, nil, false
    dv:read(function(pct) level, answered = pct, true end)
    pump(1, function() return answered end)
    check(level == 70 and since(start) == 0.05, ("a call that has ended is seen after 0.05 s, not %.2f s"):format(since(start)))
    write(tmp .. "/hang", "")
    hanging, answered, start = true, false, k.clock
    dv:read(function(pct) level, answered = pct, true end)
    local call = next(dv.procs)
    pump(2.99)
    check(not answered and not call.killed, "a hung call without its alarm has 3 s")
    pump(0.02)
    check(call.killed, "then it is killed")
    pump(1, function() return answered end)
    check(level == nil and since(start) < 3.1, ("the read fails right after, at %.2f s"):format(since(start)))
    eq(logged("did not end"), 1, "it is logged")
end)

case("a change on the headphones is read 0.2 s after it was seen", function()
    reset(50)
    local dv, answered, reported = DeviceVolume.new{ sink = SINK }, false, nil
    dv:read(function() answered = true end)
    pump(1, function() return answered end)
    local start = k.clock
    dv:watch(function(pct) reported = pct end)
    pump(0.6)
    write(tmp .. "/vol", "35\n")
    emit("Event 'change' on sink #3\n")
    pump(3, function() return reported end)
    check(reported == 35 and since(start) == 1.25,
        ("seen at the look after 1 s, read 0.2 s later, reported with the next look at the call: %.2f s"):format(since(start)))
end)

T.finish()
