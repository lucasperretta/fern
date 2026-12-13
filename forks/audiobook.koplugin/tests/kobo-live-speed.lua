-- run-host: {fork} {tmp}
-- The live-speed player (setting live_speed_player) on the reference Kobo's
-- PulseAudio path. Arguments: the plugin dir and an empty temporary directory.
--
-- Uses the speed world (tests/support/speed-world.lua): the real MediaEngine
-- and MediaSync on a virtual clock, with a simulated ffmpeg that keeps a
-- decoder lead and takes timed tempo commands. kobo-speed-sync and
-- kobo-speed-request run their read-along cases with this player too; this
-- file covers what is particular to it:
--   C  the piecewise clock: each boundary where ffmpeg reports the change
--      landed, in order, one per change; a change the part's end would
--      overtake; sleep or a seek before a boundary; the clock file kept small
--      (M3), the control log too between commands
--   L  landings: a change ffmpeg takes seconds late (the Kobo with Bluetooth,
--      2026-12-12) keeps the text on the voice; a landing reported after it
--      is heard is corrected; a landing never reported ends in a restart near
--      the heard position; the real log parser (reply, then probe frame)
--   F  each failure ends in the restart player at the heard position: no
--      FIFO (F1), a failed write (F2), ffmpeg reading nothing (F3) or
--      refusing (F4); the switch read at each start
--   V  the fallback gain changes live
--   B  the command for every format and with the session recording:
--      quoting (W1), one atempo, the FIFO and appended logs; the duration
--      probes, chapters, cover art and the aligner run nothing from a name
--   E  the startup cleanup of a worker a crash left (E1)
-- kobo-live-speed-ffmpeg runs the real command with the host's ffmpeg.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("live speed")
local book = W.sampleBook()
local Engine = W.MediaEngine
Engine.PULSE_WORKER_FILE = W.tmp .. "/koreader-pulse-worker.pid"
Engine.PULSE_TMP = W.tmp
local LEAD = 1.5

local function session(opts)
    opts = opts or {}
    opts.settings = opts.settings or {}
    if opts.settings.live_speed_player == nil then opts.settings.live_speed_player = true end
    local s = W.session(book, opts)
    s:start()
    s.ms.playlist_files = nil
    return s
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end
local function engineSegs(s) return s.engine._pulse_clock.segs end
local function streamSegs(s) return s.engine._sim_stream.segs end

-- C. The clock ---------------------------------------------------------------

R.case("C1. each change: one boundary, where the stream switched", function()
    local s = session()
    s:run(3.07)
    local heard = s:heard()
    s.ms:setSpeed(1.5)
    s:run(0.6)
    s.ms:setSpeed(2.0)
    s:run(0.4)
    s.ms:setSpeed(0.8)
    s:run(6)
    local e, st = engineSegs(s), streamSegs(s)
    assert(#s.streams == 1, "no restart")
    assert(#e == 4 and #st == 4, string.format("4 segments each, got %d and %d", #e, #st))
    -- The decoder runs 1.2 s (output) ahead in this world: the switch lands there.
    assert(near(e[2].p, heard + 1.2, 0.06), string.format("the first boundary %.3f is the decoder past %.3f", e[2].p, heard))
    for _, line in ipairs(s.engine._speed_ctl.lines) do
        assert(line:match("^Catempo %-1 tempo %d"), "an immediate command: " .. line)
    end
    for i = 2, #e do
        assert(e[i].t > e[i - 1].t and e[i].p > e[i - 1].p, "boundaries in order")
        assert(near(e[i].t, st[i].t) and near(e[i].p, st[i].p) and e[i].s == st[i].s,
            string.format("boundary %d: engine t=%.4f p=%.4f s=%s, stream t=%.4f p=%.4f s=%s",
                i, e[i].t, e[i].p, e[i].s, st[i].t, st[i].p, st[i].s))
    end
    s:expectView("after three changes")
    s:assertSync("C1")
end)

R.case("C2. changes in the same instant land together; the last wins", function()
    local s = session()
    s:run(2)
    s.ms:setSpeed(1.5)
    s.ms:setSpeed(2.5)
    s:run(4)
    local e = engineSegs(s)
    assert(#e == 2 and e[2].s == 2.5, "one boundary at 2.5×")
    assert(#s.engine._speed_ctl.lines == 2, "two commands")
    assert(s:audibleSpeed() == 2.5, "2.5× is heard")
    s:assertSync("C2")
end)

R.case("C3. a change the end of the part would overtake waits for the next part", function()
    local s = session()
    s.ms.playlist_files = {{path = "/b/one.mp4", name = "1"}, {path = "/b/two.mp4", name = "2"}}
    s.ms.current_playlist_idx = 1
    s:runTo(book.by_path["/b/one.mp4"].duration - 1.2)
    s.ms:setSpeed(1.5)
    assert(#s.engine._speed_ctl.lines == 0, "no command")
    assert(s.engine:getSpeed() == 1.5 and s.settings.playback_speed == 1.5, "the speed is kept")
    s:run(2)
    assert(s.engine.current_path == "/b/two.mp4", "the next part started")
    s:expectSpeed(1.5, 0.1, "the next part")
    s:run(4)
    s:assertSync("C3")
end)

R.case("C4. sleep before the boundary: Play starts at the new speed where it paused", function()
    local s = session()
    s:run(5.3)
    s.ms:setSpeed(1.5)
    s:run(0.3)
    s.ms:pause()
    local mark = s:heard()
    s.engine:releasePausedPulse()                -- what sleep does
    assert(not s.engine._speed_ctl, "the control is closed")
    s:run(2)
    s.ms:resume()
    s:expectSpeed(1.5, 0.1, "after Play")
    assert(near(s.engine._sim_stream.start, mark, 0.02),
        string.format("Play restarts at %.2f, paused at %.2f", s.engine._sim_stream.start, mark))
    s:run(5)
    s:assertSync("C4")
end)

R.case("C5. the clock file stays small over a long stream (M3)", function()
    local s = session()
    s:run(4)
    s.ms:setSpeed(1.25)
    s:run(40)                                    -- about 180 KB of paplay output
    local f = assert(io.open(s.engine._pulse_clock.path, "rb"))
    local size = f:seek("end")
    f:close()
    assert(size <= 64 * 1024 + 1024, "the clock file is " .. size .. " bytes")
    assert(#s.streams == 1, "one stream")
    s:expectView("after 40 s")
    s:assertSync("C5")
end)

R.case("C6. control: a boundary the clock assumes, not where ffmpeg switched, shows as drift", function()
    local s = session()
    s:run(3)
    s.ms:setSpeed(2.0)
    s:run(1)                                     -- landed and placed
    local seg = engineSegs(s)[2]
    seg.t = seg.t - 0.5                          -- what an unchecked boundary did
    s:run(3)
    local ok, err = pcall(s.assertSync, s, "C6")
    assert(not ok and tostring(err):find("drifted", 1, true), "drift reported: " .. tostring(err))
end)

-- L. Landings -----------------------------------------------------------------

R.case("L1. ffmpeg takes changes seconds late (the Kobo with Bluetooth): the text stays on the voice", function()
    local s = session{faults = {take_delay = 4}, decoder_lead = 1.4}
    s:run(5)
    for _, v in ipairs{1.15, 1.5, 2.0, 1.0, 1.15, 1.5, 2.0} do
        s.ms:setSpeed(v)
        s:run(6)
        assert(s:audibleSpeed() == v, string.format("%s× heard 6 s after asking", v))
    end
    assert(#s.streams == 1 and not s.engine._live_speed_broken, "no restart, live speed still on")
    local e, st = engineSegs(s), streamSegs(s)
    assert(#e == #st, string.format("one boundary per landing: engine %d, stream %d", #e, #st))
    for i = 2, #e do
        assert(near(e[i].t, st[i].t, 1e-6) and near(e[i].p, st[i].p, 1e-6),
            string.format("boundary %d: engine t=%.3f p=%.3f, stream t=%.3f p=%.3f", i, e[i].t, e[i].p, st[i].t, st[i].p))
    end
    s:expectView("after seven late changes")
    s:assertSync("L1")
end)

R.case("L2. a landing reported after it is heard: the clock is corrected at once", function()
    local s = session{faults = {report_delay = 1.6}}
    s:run(4)
    s.ms:setSpeed(2.0)
    s:run(1.7)                                   -- reported 0.4 s after the switch was heard
    local e = engineSegs(s)
    assert(#e == 2 and e[2].s == 2.0, "the landing is placed")
    local pos, heard = s.engine:getPosition(), s:heard()
    assert(near(pos, heard, 0.06), string.format("clock %.3f, heard %.3f", pos, heard))
    s.max.drift, s.max.wrong, s.max.blank, s.max.page = 0, 0, 0, 0
    s:run(6)
    s:expectView("6 s later")
    s:assertSync("L2")
end)

R.case("L3. a landing never reported: a restart near the heard position, live speed off", function()
    local s = session{faults = {no_landing = true}}
    s:run(4)
    local spawned = #s.streams
    s.ms:setSpeed(1.5)
    s:run(3)                                     -- the probe check (2 s) and the restart gap
    assert(#s.streams == spawned + 1 and not s.engine._sim_stream.live, "restarted with the restart player")
    assert(s.engine._live_speed_broken, "live speed off until the book closes")
    local issues = s:continuity()
    for _, issue in ipairs(issues) do
        local jump = tonumber(issue:match("(%d+%.%d+) s at"))
        assert(jump and jump <= 0.8, "the restart stays near the heard position: " .. issue)
    end
    s:expectSpeed(1.5, 0.1, "after the restart")
    s.mark_from, s.paint_from = #s.streams, W.now()
    s.max.drift, s.max.wrong, s.max.blank, s.max.page = 0, 0, 0, 0
    s:run(5)
    s:assertSync("L3")
end)

R.case("L4. the log parser: a reply, then the probe's next frame, is the landing", function()
    local log = W.tmp .. "/koreader-ffmpeg-l4"
    local f = assert(io.open(log, "w"))
    local function frame(n, t)
        return string.format("[Parsed_ashowinfo_0 @ 0x1] n:%d pts:%d pts_time:%.6f fmt:s16 channels:2 chlayout:stereo "
            .. "rate:44100 nb_samples:1024 checksum:9EC30718 plane_checksums: [ 9EC30718 ]\n", n, math.floor(t * 44100), t)
    end
    f:write(frame(84, 1.972154), "\nEnter command: <target>|all <time>|-1 <command>[ <argument>]\n",
        frame(85, 1.995374), "Command reply for stream -1: ret:0 res:\n", frame(86, 2.018594), frame(87, 2.041814))
    f:close()
    local ctl = setmetatable({log = log, path = log .. "-fifo", fd = 1, sent = 0, prompts = 0, read_at = 0}, Engine._SpeedControl)
    local rec = {speed = 2.0}
    ctl.due = {"volume", rec}                    -- a gain change first: its reply is not a landing
    ctl:poll()
    assert(ctl.prompts == 1 and not ctl.failed, "one prompt, no refusal")
    assert(ctl.due[1] == rec and not ctl.landed, "the first reply was the gain change's")
    f = assert(io.open(log, "a"))
    f:write("\nEnter command: <target>|all <time>|-1 <command>[ <argument>]\n", frame(88, 2.065034),
        "Command reply for stream 0: ret:0 res:\n", frame(89, 2.088254))
    f:close()
    ctl:poll()
    assert(ctl.landed and ctl.landed[1] == rec and near(rec.pts, 2.088254), "landed at the next frame: " .. tostring(rec.pts))
    assert(not ctl:pending(), "nothing left to wait for")
    f = assert(io.open(log, "a"))
    f:write("Command reply for stream 0: ret:-22 res:\n")
    f:close()
    ctl.due = {{speed = 1.0}}
    ctl:poll()
    assert(ctl.failed == "reply", "a refused change fails the stream")
    local errors = ctl:errors()
    assert(errors and not errors:find("pts_time", 1, true), "probe lines are not ffmpeg errors: " .. tostring(errors))
    ctl.fd = -1
    ctl:close()
end)

R.case("C7. a seek while a boundary is still ahead: the restart plays at the new speed", function()
    local s = session()
    s:run(3)
    s.ms:setSpeed(1.5)
    s:run(0.4)                                   -- the boundary is about 1.1 s ahead
    local target = book.cue_by_id.a6.start_time
    s.ms:seekToTime(target)
    s:run(0.6)
    assert(#s.streams == 2 and near(s.engine._sim_stream.start, target, 0.01), "restarted at the target")
    s:expectSpeed(1.5, 0.1, "after the seek")
    -- The checks from the restarted stream on (the seek itself is a jump).
    s.mark_from, s.paint_from = #s.streams, W.now()
    s.max.drift, s.max.wrong, s.max.blank, s.max.page = 0, 0, 0, 0
    s:run(5)
    s:expectView("5 s after the seek")
    s:assertSync("C7")
end)

R.case("C8. the control log stays small with no command sent (decode errors)", function()
    local C = package.loaded.ffi.C
    local saved_waitpid = C.waitpid
    C.waitpid = function() return 0 end         -- the worker runs
    local e = Engine:new{}
    local ctl = setmetatable({fd = -1, path = W.tmp .. "/koreader-ffctl-c8", log = W.tmp .. "/koreader-ffmpeg-c8",
        sent = 0, prompts = 0, read_at = 0}, Engine._SpeedControl)
    e._speed_ctl, e.is_playing, e.play_generation = ctl, true, 77
    e.audio_pid, e._pulse_worker = 4747, {pid = 4747, status = {[0] = 0}}
    local function logSize()
        local f = assert(io.open(ctl.log, "rb")); local n = f:seek("end"); f:close(); return n
    end
    local function errors(bytes)
        local f = assert(io.open(ctl.log, "ab"))
        local line = "[aac @ 0x1] Error while decoding stream #0:0: Invalid data found when processing input\n"
        for _ = 1, math.ceil(bytes / #line) do f:write(line) end
        f:close()
    end
    local timers = W.timers()
    local function tick()                        -- the completion watcher's next check
        local t = assert(table.remove(timers), "the watcher is scheduled")
        t.fn()
    end
    local ok, err = pcall(function()
        e:_startCompletionWatcher(77)
        errors(4 * 1024)
        tick()
        assert(logSize() > 0, "a small log is kept")
        errors(70 * 1024)                        -- past 64 KiB, no command sent
        assert(logSize() > 64 * 1024)
        tick()
        assert(logSize() == 0, "the log is cut: " .. logSize() .. " bytes")
        assert(ctl.read_at == 0 and not ctl.failed and ctl.prompts == 0, "nothing taken as a refusal or a prompt")
        errors(1024)
        tick()
        assert(logSize() > 0 and logSize() < 2048, "it grows again from empty")
        e.play_generation = 78                   -- the watcher ends
        local n = #timers
        tick()
        assert(#timers == n - 1, "the watcher stops with its stream")
    end)
    C.waitpid = saved_waitpid
    os.remove(ctl.log)
    assert(ok, err)
end)

-- F. Failures end in the restart player ---------------------------------------

local function restartedOnce(s, spawned, what)
    assert(#s.streams == spawned + 1, string.format("%s: %d restart(s), want one", what, #s.streams - spawned))
    assert(not s.engine._sim_stream.live, what .. ": the new stream uses the restart player")
end

R.case("F2. a failed write restarts the stream at the heard position", function()
    local s = session{faults = {write_fails = true}}
    s:run(4.2)
    local spawned = #s.streams
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, 1.5)
    assert(#s.streams == spawned + 1, "one restart")
    assert(s.engine._sim_stream.live, "the next stream tries live speed again")
    s:run(5)
    s:assertSync("F2")
end)

for _, fault in ipairs{"ignores", "refuses"} do
    R.case("F3/F4. ffmpeg " .. fault .. " commands: restart, live speed off until the book closes", function()
        local s = session{faults = {[fault] = true}}
        s:run(4.2)
        local spawned = #s.streams
        s.ms:setSpeed(1.5)
        s:run(1.6)                               -- 1 s check, then the 0.5 s restart gap
        restartedOnce(s, spawned, fault)
        s:expectSpeed(1.5, 1.0, "after the restart")
        s:run(3)
        s.ms:setSpeed(1.0)                       -- later changes restart too
        s:expectSpeed(1.0, 1.5)
        assert(#s.streams == spawned + 2 and not s.engine._sim_stream.live, "restart player")
        s:run(4)
        s:assertSync("F3/F4 " .. fault)
    end)
end

R.case("F4b. a refusal keeps the changes ffmpeg already took", function()
    local s = session{faults = {refuses_after = 1}}
    s:run(4.2)
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, LEAD + 0.5)
    s:run(3)                                     -- checked and confirmed
    local spawned = #s.streams
    s.ms:setSpeed(1.0)                           -- refused: restart at the heard position
    s:run(1.6)
    restartedOnce(s, spawned, "refuses_after")
    s:expectSpeed(1.0, 1.0, "after the restart")
    s:run(4)
    s:assertSync("F4b")
end)

R.case("F3. paused before the check: no false alarm, the change lands after Play", function()
    local s = session()
    s:run(4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:pause()
    s:run(5)
    s.ms:resume()
    s:expectSpeed(1.5, LEAD + 0.5, "after Play")
    s:run(3)
    assert(#s.streams == 1 and not s.engine._live_speed_broken, "no restart, live speed still on")
    s:assertSync("F3 paused")
end)

R.case("F6. stop, exit and a book change close the control", function()
    local s = session()
    s:run(3)
    s.ms:setSpeed(1.5)
    local ctl = s.engine._speed_ctl
    s.ms:stop(nil, {drop_chrome = true})
    assert(ctl.closed and not s.engine._speed_ctl, "closed at stop")
    s:run(2)
    assert(#W.timers() == 0, #W.timers() .. " timer(s) left after exit")
end)

R.case("F7. the switch is read at each start", function()
    local s = session{settings = {live_speed_player = false}}
    s:run(3)
    assert(not s.engine._speed_ctl, "off: the restart player")
    s.settings.live_speed_player = true
    local spawned = #s.streams
    s.ms:setSpeed(1.5)                           -- this stream restarts...
    s:expectSpeed(1.5, 1.5)
    assert(#s.streams == spawned + 1 and s.engine._sim_stream.live, "...into the live player")
    s:run(2)
    s.ms:setSpeed(1.0)                           -- ...which changes live
    s:expectSpeed(1.0, LEAD + 0.5)
    assert(#s.streams == spawned + 1, "no restart")
    s:assertSync("F7")
end)

-- V. Volume ------------------------------------------------------------------

R.case("V1. without the device volume, the fallback gain changes live", function()
    local s = session()
    s:run(3)
    assert(s.engine:usesDeviceVolume() == false, "the world has no device volume")
    assert(s.engine:isVolumeLive(), "playing: the player applies the gain at once")
    s.engine:setVolume(70)
    s:run(2)
    local st = s.engine._sim_stream
    assert(#s.streams == 1 and st.volume == 0.7 and st.volume_changes == 1, "no restart; 70 %")
    s.ms:pause()
    assert(not s.engine:isVolumeLive(), "paused: the player waits for more presses")
    s.engine:setVolume(50)                       -- paused: the restart player's path
    s.ms:resume()
    s:run(1)
    assert(s.engine._sim_stream.volume == 0.5, "Play continues at 50 %")
    s:assertSync("V1")
end)

-- B. The command -------------------------------------------------------------

local function buildCommand(opts)
    local e = Engine:new{plugin = {getSetting = function(_, k, d)
        if k == "live_speed_player" then return opts.live ~= false end
        return d
    end}}
    e.backend = e.BACKENDS.FFMPEG_PIPE
    e.backend_cmd = "/opt/it's here/ffmpeg"
    e.current_path = opts.path or "/books/The $100 `touch X` 'Story'.m4b"
    if opts.recording then
        e.plugin.session_recorder = {isRecording = function() return true end, _session_dir = W.tmp .. "/rec"}
    end
    e._seek_offset = opts.offset or 0
    e._playback_speed = opts.speed or 1.0
    e.commandExists = function() return false end
    e._attachDeviceVolume = function(self) self._volume_mode = opts.device == false and "gain" or "device" end
    e._volume = opts.gain or 1.0
    -- The FIFO itself is made for real in kobo-live-speed-ffmpeg (this world stubs ffi).
    e._openSpeedControl = function(_, gen)
        if opts.no_fifo then return nil end
        return {path = W.tmp .. "/koreader-ffctl-" .. gen, log = W.tmp .. "/koreader-ffmpeg-" .. gen,
            sent = 0, prompts = 0, close = function() end}
    end
    local captured
    e._spawnPulseWorker = function(_, cmd) captured = cmd; return true end
    assert(e:_playFfmpegPipe(7, "bluez_sink.A_B.a2dp_sink"))
    return captured, e
end

R.case("B1. the live command: quoted paths, one atempo, FIFO and appended logs", function()
    local cmd, e = buildCommand{offset = 12.3456}
    local function has(s) assert(cmd:find(s, 1, true), "missing " .. s .. " in\n" .. cmd) end
    has([['/opt/it'\''s here/ffmpeg' -nostats -hide_banner -loglevel info -stats_period 0.1 -ss 12.346 ]])
    has([[ -i '/books/The $100 `touch X` '\''Story'\''.m4b' ]])
    has([[ -filter:a 'ashowinfo,atempo=1.0000' -ar 44100 -ac 2 -f s16le - 0<>']] .. W.tmp .. [[/koreader-ffctl-7']])
    has([[ 2>>']] .. W.tmp .. [[/koreader-ffmpeg-7' || echo decoder > '/tmp/koreader-pulse-failure-7')]])
    has([[| (LC_ALL=C /usr/bin/paplay --verbose --latency-msec=100 --server=unix:/run/pulse/native]])
    has([[ --device='bluez_sink.A_B.a2dp_sink' ]])
    has([[ 2>>'/tmp/koreader-pulse-time-7' || echo headphones > '/tmp/koreader-pulse-failure-7')]])
    local _, n = cmd:gsub("atempo", "")
    assert(n == 1, "exactly one atempo, got " .. n)
    assert(not cmd:find("volume=", 1, true), "no volume filter with the device volume")
    assert(e._pulse_clock.segs and e._pulse_clock.append, "a piecewise, appended clock")
    -- The shell hands every path over unchanged.
    local args = io.popen("sh -c " .. ("'" .. ("printf '%s\\n' " .. cmd:match("%-i ('.-') %-filter")):gsub("'", "'\\''") .. "'"))
    local got = args:read("*l")
    args:close()
    assert(got == "/books/The $100 `touch X` 'Story'.m4b", "the shell gives ffmpeg " .. tostring(got))
    e:_closeSpeedControl()
end)

R.case("B2. 3× is one atempo; the fallback gain adds a volume filter", function()
    local cmd = buildCommand{speed = 3.0, device = false, gain = 0.6}
    assert(cmd:find("-filter:a 'ashowinfo,atempo=3.0000,volume=0.600'", 1, true), cmd)
    local _, n = cmd:gsub("atempo", "")
    assert(n == 1, "exactly one atempo at 3×")
end)

R.case("B2b. every book format gets the same live command; the session recording too", function()
    for _, ext in ipairs{"m4b", "mp3", "m4a", "ogg", "opus", "flac", "wav"} do
        local cmd = buildCommand{path = "/books/a b." .. ext}
        assert(cmd:find(" -i '/books/a b." .. ext .. "' -filter:a 'ashowinfo,atempo=1.0000' -ar 44100 -ac 2 -f s16le - 0<>", 1, true),
            ext .. ": " .. cmd)
    end
    local cmd = buildCommand{recording = true}
    assert(cmd:find(" -f s16le - -f wav '" .. W.tmp .. "/rec/audio/playback.wav' 0<>", 1, true), cmd)
    -- The WAV output has no volume filter and would refuse cvolume: the gain restarts.
    local rec, e = buildCommand{recording = true, device = false, gain = 0.6}
    assert(rec:find("volume=0.600", 1, true) and e._speed_ctl.has_volume == false, "gain restarts while recording")
end)

R.case("B2c. ffmpeg's own messages reach the log when the control closes", function()
    local log = W.tmp .. "/koreader-ffmpeg-errors"
    local f = assert(io.open(log, "w"))
    f:write("\nEnter command: <target>|all <time>|-1 <command>[ <argument>]\n",
        "Command reply for stream 0: ret:0 res:\n",
        "[aac @ 0x1] Error decoding frame\n")
    f:close()
    local ctl = setmetatable({log = log, path = log .. "-fifo", fd = -1}, Engine._SpeedControl)
    assert(ctl:errors() == "[aac @ 0x1] Error decoding frame", tostring(ctl:errors()))
    f = assert(io.open(log, "w"))
    f:write("\nEnter command: <target>|all <time>|-1 <command>[ <argument>]\n")
    f:close()
    assert(ctl:errors() == nil, "prompts alone are not errors")
    ctl:close()
    assert(not io.open(log, "r"), "the log is removed")
end)

R.case("B3. no FIFO (F1) or the switch off: the restart player's command", function()
    for _, opts in ipairs{{no_fifo = true}, {live = false}} do
        local cmd, e = buildCommand(opts)
        assert(not cmd:find("0<>", 1, true) and not e._speed_ctl, "no control")
        assert(not e._pulse_clock.segs, "a one-speed clock")
        assert(cmd:find("paplay --verbose --latency-msec=100", 1, true), "still the Pulse worker")
    end
end)

R.case("B4. the duration probes at load run nothing from the name (W1)", function()
    local marker = W.tmp .. "/INJECTED"
    local path = W.tmp .. "/The $HOME `touch " .. marker .. "` 'x'.m4b"
    local seen = W.tmp .. "/ffprobe-arg"
    local fake = W.tmp .. "/fake-ffprobe"
    local f = assert(io.open(fake, "w"))
    f:write('#!/bin/sh\nfor a in "$@"; do last=$a; done\nprintf "%s" "$last" > \'' .. seen .. '\'\necho 5.5\n')
    f:close()
    os.execute("chmod +x '" .. fake .. "'")
    local e = Engine:new{}
    e._findFfprobe = function() return fake end
    assert(e:_probeDurationFfprobe(path) == 5.5, "ffprobe's answer is read")
    local g = assert(io.open(seen, "r"))
    local got = g:read("*a")
    g:close()
    assert(got == path, "ffprobe received " .. got)
    e:_probeDurationGstDiscoverer(path)          -- absent on the host: only the shell runs
    e:_probeDurationMpv(path)
    assert(not io.open(marker, "r"), "the shell ran the backticks in the name")
end)

R.case("B5. chapters, cover art and the aligner run nothing from the name (W1)", function()
    local marker = W.tmp .. "/INJECTED5"
    local path = W.tmp .. "/The $HOME `touch " .. marker .. "` $(touch " .. marker .. ") 'x'.m4b"
    local seen = W.tmp .. "/tool-args"
    -- A fake ffprobe/ffmpeg that records each argument on its own line.
    local fake = W.tmp .. "/fake-tool5"
    local f = assert(io.open(fake, "w"))
    f:write('#!/bin/sh\nfor a in "$@"; do printf "%s\\n" "$a"; done >> \'' .. seen .. '\'\n')
    f:close()
    os.execute("chmod +x '" .. fake .. "'")
    local function args()
        local g = io.open(seen, "r")
        if not g then return {} end
        local out = {}
        for line in g:lines() do out[line] = true end
        g:close()
        os.remove(seen)
        return out
    end
    local Parser = dofile(root .. "m4bparser.lua")
    local p = Parser:new{plugin_dir = W.tmp}
    p._findTool = function() return fake end
    p:parse(path)
    assert(args()[path], "ffprobe received the name as one argument")
    p:extractCoverArt(path, W.tmp)                -- also hashes the name for the cache file
    assert(args()[path], "ffmpeg received the name as one argument")
    local Aligner = dofile(root .. "mediaaligner.lua")
    local a = Aligner:new{}
    a._commandExists = function() return true end -- the host's ffmpeg/espeak-ng, or a shell error
    a:_detectSilences(path)
    a:_getEspeakPhonemes("Costs $HOME `touch " .. marker .. "`")
    assert(not io.open(marker, "r"), "the shell ran a command from the name")
end)

-- E. Startup cleanup (E1)----------------------------------------------------

R.case("E1. startup kills a worker group a crash left, and only that", function()
    local C = package.loaded.ffi.C
    local saved = {kill = C.kill, getpid = C.getpid}
    local saved_proc = Engine._readProc
    local killed = {}
    C.kill = function(pid, sig) killed[#killed + 1] = pid .. ":" .. sig; return 0 end
    C.getpid = function() return 500 end
    local procs = {
        [4242] = {cmdline = "sh\0-c\0(ffmpeg ...) | (LC_ALL=C /usr/bin/paplay --verbose --latency-msec=100 ...)\0",
            stat = "4242 (sh) S 1 4242"},
        [4343] = {cmdline = "sh\0-c\0(ffmpeg ...) | (LC_ALL=C /usr/bin/paplay --verbose --latency-msec=100 ...)\0",
            stat = "4343 (sh) S 500 4343"},
        [4444] = {cmdline = "/usr/bin/nickel\0", stat = "4444 (nickel) S 1 4444"},
    }
    Engine._readProc = function(pid, name) return procs[pid] and procs[pid][name] or "" end
    local ok, err = pcall(function()
        local function leftover(pid)
            local f = assert(io.open(Engine.PULSE_WORKER_FILE, "w")); f:write(pid .. "\n"); f:close()
            for _, name in ipairs{"koreader-ffctl-3", "koreader-ffmpeg-3", "koreader-pulse-time-3"} do
                local g = assert(io.open(W.tmp .. "/" .. name, "w")); g:write("x"); g:close()
            end
        end
        leftover(4242)
        Engine.cleanupPulseLeftovers()
        assert(killed[1] == "-4242:9" and #killed == 1, "the orphan's group is killed: " .. table.concat(killed, ","))
        assert(not io.open(Engine.PULSE_WORKER_FILE, "r"), "the record is removed")
        for _, name in ipairs{"koreader-ffctl-3", "koreader-ffmpeg-3", "koreader-pulse-time-3"} do
            assert(not io.open(W.tmp .. "/" .. name, "r"), name .. " is removed")
        end
        killed = {}
        leftover(4343)                           -- this process's own worker
        Engine.cleanupPulseLeftovers()
        leftover(4444)                           -- the pid was reused by another program
        Engine.cleanupPulseLeftovers()
        leftover(4545)                           -- gone
        Engine.cleanupPulseLeftovers()
        assert(#killed == 0, "nothing else is killed: " .. table.concat(killed, ","))
        -- Every spawn records its group; stop and sleep forget it.
        local util = package.loaded["ffi/util"]
        local saved_run = util.runInSubProcess
        util.runInSubProcess = function() return 4646 end
        C.setpgid = function() return 0 end
        C.waitpid = function(pid) return pid end      -- already collected: nothing to signal
        local e = Engine:new{}
        e._startCompletionWatcher = function() end
        assert(e:_spawnPulseWorker("true", 1))
        local f = assert(io.open(Engine.PULSE_WORKER_FILE, "r"), "recorded at spawn")
        assert(f:read("*l") == "4646"); f:close()
        e:stop()
        assert(not io.open(Engine.PULSE_WORKER_FILE, "r"), "forgotten at stop")
        assert(e:_spawnPulseWorker("true", 2))
        e.is_playing, e.is_paused, e._pulse_clock = true, true, {path = W.tmp .. "/clock", start = 0, last = 0, speed = 1}
        e:releasePausedPulse()
        assert(not io.open(Engine.PULSE_WORKER_FILE, "r"), "forgotten at sleep")
        util.runInSubProcess = saved_run
    end)
    C.kill, C.getpid, Engine._readProc = saved.kill, saved.getpid, saved_proc
    assert(ok, err)
end)

R.finish()
