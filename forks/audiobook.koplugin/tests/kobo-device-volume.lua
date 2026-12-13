-- run-host: {fork} {tmp}
-- The device volume module (devicevolume.lua) against a fake pactl: real
-- processes, the real Python alarm wrapper when /usr/bin/python3 exists, and a
-- UIManager that runs its timers in real time.
--
-- Covers: parsing `list sinks` (stereo, mono, muted, old-style volume lines)
-- and `list sink-inputs`; set then read back; latest wins for a burst of sets;
-- a hung pactl ended by the 1 s alarm without blocking; subscribe events for
-- our sink only, read once per burst, and nothing for our own change; the
-- event file truncated past its limit; the fallback order (sink, then the
-- paplay stream, then failed), each logged once; close() leaves no process;
-- headphones gone and no stream during a restart are no failure.
-- Arguments: the plugin dir and an empty temporary directory.
local root = assert(arg[1], "pass the plugin dir"):gsub("/?$", "/")
local tmp = assert(arg[2], "pass an empty temporary directory"):gsub("/$", "")
local ffi = require("ffi")
pcall(ffi.cdef, "int usleep(unsigned int usec);")
pcall(ffi.cdef, "int kill(int pid, int sig);")
pcall(ffi.cdef, "typedef struct { long sec; long usec; } dvt_timeval; int gettimeofday(dvt_timeval *tv, void *tz);")

local function wall()
    local tv = ffi.new("dvt_timeval[1]")
    ffi.C.gettimeofday(tv, nil)
    return tonumber(tv[0].sec) + tonumber(tv[0].usec) / 1e6
end

-- UIManager on the wall clock.
local timers = {}
local UI = {}
function UI:scheduleIn(delay, fn) timers[#timers + 1] = { due = wall() + (tonumber(delay) or 0), fn = fn } end
function UI:unschedule(fn)
    for i = #timers, 1, -1 do if timers[i].fn == fn then table.remove(timers, i) end end
end
package.loaded["ui/uimanager"] = UI
local logs = {}
package.loaded.logger = setmetatable({}, { __index = function()
    return function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        logs[#logs + 1] = table.concat(parts, " ")
    end
end })

-- Runs timers until cond() or the time is up; returns the seconds waited.
local function pump(seconds, cond)
    local start = wall()
    while wall() - start < seconds do
        if cond and cond() then break end
        local now = wall()
        for i = #timers, 1, -1 do
            local t = timers[i]
            if t and t.due <= now then
                table.remove(timers, i)
                t.fn()
            end
        end
        ffi.C.usleep(10000)
    end
    return wall() - start
end

local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end
local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end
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
[ -f "$D/hang" ] && exec sleep 5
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
    while :; do
        if [ -f "$D/emit" ]; then cat "$D/emit"; rm -f "$D/emit"; fi
        sleep 0.05
    done ;;
esac
exit 0
]]):gsub("@D@", tmp):gsub("@SINK@", SINK))
os.execute("chmod +x " .. pactl)
local function reset(vol, mute)
    write(tmp .. "/vol", tostring(vol or 100) .. "\n")
    write(tmp .. "/mute", (mute or "no") .. "\n")
    write(tmp .. "/input", "100\n")
    write(tmp .. "/index", "3\n")
    os.remove(tmp .. "/calls")
    for _, f in ipairs{ "hang", "fail-sink", "fail-input", "fail-list", "emit", "gone", "nostream" } do os.remove(tmp .. "/" .. f) end
    logs = {}
end

local DeviceVolume = dofile(root .. "devicevolume.lua")
DeviceVolume.PACTL = pactl
DeviceVolume.TMP = tmp
local python = io.open("/usr/bin/python3", "r")
if python then python:close() else DeviceVolume.LIMIT = "" end

local passed, failed = 0, 0
local function case(name, fn)
    timers = {}
    local ok, err = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1; print("ok    " .. name)
    else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end

case("1. parsing list sinks and sink-inputs", function()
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
    assert(s.index == 2 and s.pct == 45 and not s.muted and not s.hw, "stereo: the channel average, no hardware volume")
    s = DeviceVolume.parseSinks(text, "mono")
    assert(s.index == 4 and s.pct == 30, "mono")
    s = DeviceVolume.parseSinks(text, "muted")
    assert(s.pct == 0 and s.volume == 70 and s.muted and s.hw, "muted reads 0 %")
    assert(DeviceVolume.parseSinks(text, "old").pct == 60, "older volume lines")
    assert(DeviceVolume.parseSinks(text, "missing") == nil, "an unknown sink")
    local inputs = DeviceVolume.parseSinkInputs(table.concat({
        "Sink Input #7", "\tSink: 2", "\tMute: no", "\tVolume: front-left: 1 / 80% / 0 dB",
        "\tProperties:", '\t\tapplication.process.binary = "paplay"', '\t\tapplication.process.id = "99"',
        "Sink Input #8", "\tSink: 2", "\tVolume: front-left: 1 / 50% / 0 dB",
        "\tProperties:", '\t\tapplication.process.binary = "mpv"',
    }, "\n"))
    assert(#inputs == 1 and inputs[1].index == 7 and inputs[1].sink == 2 and inputs[1].pid == 99
        and inputs[1].pct == 80, "only paplay streams")
end)

case("2. read, then set and read back", function()
    reset(70)
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct, info) got = { pct = pct, info = info } end)
    pump(3, function() return got end)
    assert(got and got.pct == 70 and dv.index == 3 and got.info.hw, "read 70 % on sink #3")
    assert(logged("device volume mode= headset") == 1, "the mode is logged")
    local done
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    assert(done and done.ok and done.pct == 40, "set 40, read back 40")
    assert(read(tmp .. "/vol"):match("^40") and count("^set%-sink%-volume") == 1, "one set call")
    dv:close()
end)

case("3. latest wins: ten quick sets make at most three set calls", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    local results = {}
    for pct = 10, 100, 10 do
        dv:set(pct, function(ok, level) results[#results + 1] = { ok = ok, level = level, asked = pct } end)
    end
    pump(5, function() return not dv.busy and #results > 0 end)
    assert(count("^set%-sink%-volume") <= 3, "set calls: " .. count("^set%-sink%-volume"))
    assert(read(tmp .. "/vol"):match("^100"), "the last level wins")
    assert(#results == 1 and results[1].asked == 100 and results[1].level == 100,
        "only the last set reports, with its read-back")
    dv:close()
end)

case("4. a muted sink is unmuted by the next set", function()
    reset(60, "yes")
    local dv = DeviceVolume.new{ sink = SINK }
    local got, done
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    assert(got == 0 and dv.muted, "muted reads 0 %")
    dv:set(30, function(ok, pct) done = pct end)
    pump(3, function() return done end)
    assert(done == 30 and read(tmp .. "/mute"):match("^no") and count("^set%-sink%-mute") == 1, "unmuted and set")
    dv:close()
end)

case("5. a hung pactl is ended by the alarm, never blocking", function()
    if DeviceVolume.LIMIT == "" then print("      (no /usr/bin/python3: the alarm is not tested)") return end
    reset(50)
    write(tmp .. "/hang", "")
    local dv = DeviceVolume.new{ sink = SINK }
    local done, ticks = false, 0
    local function tick() ticks = ticks + 1; UI:scheduleIn(0.05, tick) end
    tick()
    local start = wall()
    dv:read(function(pct) done = { pct = pct } end)
    pump(4, function() return done end)
    local took = wall() - start
    assert(done and done.pct == nil, "the read fails")
    assert(took >= 0.9 and took < 2.5, ("ended by the 1 s alarm, took %.2f s"):format(took))
    assert(ticks >= took / 0.05 * 0.5, "the UI timers kept running: " .. ticks)
    dv:close()
end)

case("6. headset changes: our sink only, one read per burst, none for our own set", function()
    reset(50)
    DeviceVolume.EVENTS_MAX = 16384
    local dv = DeviceVolume.new{ sink = SINK }
    local changes = {}
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    dv:watch(function(pct) changes[#changes + 1] = pct end)
    pump(0.6)
    local reads = count("^list sinks")
    write(tmp .. "/emit", "Event 'change' on sink #1\nEvent 'new' on sink-input #9\n")
    pump(1.5)
    assert(#changes == 0 and count("^list sinks") == reads, "another sink's events read nothing")
    write(tmp .. "/vol", "35\n")
    write(tmp .. "/emit", "Event 'change' on sink #3\nEvent 'change' on sink #3\nEvent 'change' on sink #3\n")
    pump(2, function() return #changes > 0 end)
    pump(0.6)
    assert(#changes == 1 and changes[1] == 35, "one change, 35 %")
    assert(count("^list sinks") == reads + 1, "one read for the burst")
    -- Our own set (the fake pactl reports its change event): its read-back
    -- reports; the watcher stays quiet and reads nothing more.
    local done
    reads = count("^list sinks")
    dv:set(60, function(ok, pct) done = pct end)
    pump(3, function() return done end)
    pump(1)
    assert(done == 60 and #changes == 1, "no change reported for our own set")
    assert(count("^list sinks") == reads + 1, "only the read-back reads: " .. count("^list sinks") - reads)
    -- The same level again: nothing.
    write(tmp .. "/emit", "Event 'change' on sink #3\n")
    pump(1.5)
    assert(#changes == 1, "an unchanged level reports nothing")
    dv:close()
end)

case("7. the event file is truncated past its limit", function()
    reset(50)
    DeviceVolume.EVENTS_MAX = 200
    local dv = DeviceVolume.new{ sink = SINK }
    dv:watch(function() end)
    pump(0.6)
    local lines = {}
    for i = 1, 20 do lines[i] = "Event 'new' on client #" .. i end
    write(tmp .. "/emit", table.concat(lines, "\n") .. "\n")
    pump(1.5)
    local path = dv.watcher.path
    local size = #(read(path) or "")
    assert(size < 200 and dv.watcher.offset == 0, "truncated: " .. size .. " bytes")
    write(tmp .. "/emit", "Event 'new' on client #99\n")
    pump(1)
    assert((read(path) or ""):find("#99", 1, true) and dv.watcher.offset > 0, "new events still arrive")
    DeviceVolume.EVENTS_MAX = 16384
    dv:close()
    assert(read(path) == nil, "close removes the event file")
end)

case("8. fallbacks: the sink, then the paplay stream, then failed; each logged once", function()
    reset(50)
    write(tmp .. "/fail-sink", "")
    local dv = DeviceVolume.new{ sink = SINK }
    local got
    dv:read(function(pct) got = pct end)
    pump(3, function() return got end)
    local done
    dv:set(30, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(5, function() return done end)
    assert(dv.mode == "input" and done.ok and done.pct == 30, "the stream volume took over")
    assert(read(tmp .. "/input"):match("^30") and count("^set%-sink%-volume") == 2, "after two failed sink sets")
    assert(logged("sink volume failed") == 1, "logged once")
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    assert(done.ok and count("^set%-sink%-volume") == 2, "later sets go to the stream only")
    write(tmp .. "/fail-input", "")
    done = nil
    dv:set(50, function(ok) done = { ok = ok } end)
    pump(5, function() return done end)
    assert(done.ok == false and dv.mode == "failed", "both failed")
    assert(logged("stream volume failed") == 1 and logged("sink volume failed") == 1, "each fallback logged once")
    done = nil
    dv:set(60, function(ok) done = { ok = ok } end)
    assert(done and done.ok == false, "a failed device volume answers at once")
    dv:close()
end)

case("9. close() ends the watcher and any call in flight", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    dv:watch(function() end)
    pump(0.3)
    local watcher_pid = dv.watcher.proc.pid
    write(tmp .. "/hang", "")
    dv:read(function() error("no callback after close") end)
    pump(0.2)
    local call_pid
    for proc in pairs(dv.procs) do call_pid = proc.pid end
    assert(call_pid, "a call in flight")
    dv:close()
    pump(0.5)
    assert(ffi.C.kill(watcher_pid, 0) ~= 0, "the watcher is gone")
    assert(ffi.C.kill(call_pid, 0) ~= 0, "the call is gone")
    assert(#timers == 0, "no timer left")
end)

case("10. headphones gone during a set: no fallback, the mode stays", function()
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
        assert(done and done.ok == false and done.why == "missing", "the set answers missing")
        assert(dv.mode == "sink" and dv.failures == 0 and not dv.busy, "no fallback: " .. dv.mode)
    end
    assert(logged("volume failed") == 0, "nothing logged as failed")
    os.remove(tmp .. "/gone")
    local done
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    assert(done.ok and done.pct == 40 and read(tmp .. "/vol"):match("^40"), "back: the sink volume again")
    dv:close()
end)

case("11. paused, the watcher sleeps; a new sink is read for its index", function()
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
    assert(#timers == 0, "idle: no timer wakes the UI (" .. #timers .. ")")
    -- Headphones back: a new index, and a level changed meanwhile.
    write(tmp .. "/index", "7\n")
    write(tmp .. "/vol", "35\n")
    write(tmp .. "/emit", "Event 'remove' on sink #3\nEvent 'new' on sink #7\n")
    pump(0.5)
    assert(#changes == 0, "nothing read while idle")
    dv:setIdle(false)
    pump(2, function() return #changes > 0 end)
    assert(changes[1] == 35 and dv.index == 7, "read on waking: 35 % on sink #7")
    write(tmp .. "/vol", "45\n")
    write(tmp .. "/emit", "Event 'change' on sink #7\n")
    pump(2, function() return #changes > 1 end)
    assert(changes[2] == 45, "changes on the new index are followed")
    dv:close()
end)

case("12. stream mode: no stream during a restart is no failure", function()
    reset(50)
    local dv = DeviceVolume.new{ sink = SINK }
    dv.mode = "input" -- after the sink fallback (case 8 covers getting there)
    write(tmp .. "/nostream", "")
    local done
    dv:set(30, function(ok, pct, why) done = { ok = ok, pct = pct, why = why } end)
    pump(5, function() return done end)
    assert(done and done.ok == false and done.why == "missing", "the set answers missing")
    assert(dv.mode == "input" and dv.failures == 0 and not dv.busy, "no fallback: " .. dv.mode)
    assert(count("^list sink%-inputs") == 1 + DeviceVolume.STREAM_WAITS, "looked again while it waited")
    assert(logged("volume failed") == 0, "nothing logged as failed")
    -- The stream is back while the set waits: the level is set.
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(0.1)
    os.remove(tmp .. "/nostream")
    pump(3, function() return done end)
    assert(done.ok and done.pct == 40 and read(tmp .. "/input"):match("^40"), "set once the stream is there")
    dv:close()
end)

case("13. stream mode: only the audio worker's own stream is written or read", function()
    reset(50)
    -- The stream listed (pid 4242) belongs to process group 777.
    DeviceVolume.PROC = tmp .. "/proc"
    os.execute("mkdir -p " .. tmp .. "/proc/4242")
    write(tmp .. "/proc/4242/stat", "4242 (paplay) S 1 777 777 0 -1 0\n")
    local dv = DeviceVolume.new{ sink = SINK }
    dv.mode = "input"
    -- After a seek the old stream is still listed and the new one is not yet.
    dv:setStreamGroup(888)
    local done
    dv:set(30, function(ok, pct, why) done = { ok = ok, pct = pct, why = why } end)
    pump(5, function() return done end)
    assert(count("^set%-sink%-input%-volume") == 0 and read(tmp .. "/input"):match("^100"),
        "the old stream was written (" .. count("^set%-sink%-input%-volume") .. " writes)")
    assert(done and done.ok == false and done.why == "missing", "the set waits for the worker's stream")
    local got, answered = nil, false
    dv:read(function(pct) got, answered = pct, true end)
    pump(3, function() return answered end)
    assert(answered and got == nil, "the old stream's level was read back (" .. tostring(got) .. ")")
    -- The worker's own stream is written.
    dv:setStreamGroup(777)
    done = nil
    dv:set(40, function(ok, pct) done = { ok = ok, pct = pct } end)
    pump(3, function() return done end)
    assert(done.ok and done.pct == 40 and read(tmp .. "/input"):match("^40"), "the worker's stream gets the level")
    dv:close()
    DeviceVolume.PROC = "/proc"
end)

print(("device volume: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
