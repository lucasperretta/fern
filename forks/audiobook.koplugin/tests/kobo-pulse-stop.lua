-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/devicevolume.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- The audio worker, a shell with ffmpeg and paplay in a process group of their own, as real processes.
--   * A pause stops them, Play lets them go on, and closing the book or Fern ends them, also while they are stopped or
--     when they take no TERM. Nothing else is signaled and nothing is left behind.
--   * Sleep releases a paused worker; Play starts again from the mark, once there is an output.
--   * The end of the stream is seen within a second, and a worker that failed never counts as the end of the book.
--   * The next start ends the worker of a Fern that was killed, and removes the files it left.
-- A process has 20 s to start; what the plugin does to it has 2 s.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local Children = T.use("children")
local collected, wait, read, quote = Children.collected, Children.wait, Children.read, Children.quote
T.use("dialogs").plain()
require("logger").warn = function() end
local ffi, dir, root = require("ffi"), T.folder(), T.plugin()
local C = ffi.C
local function noop() end

-- The plugin's signal numbers are Linux's; on macOS stop and continue have others.
local STOP, CONT = ffi.os == "OSX" and 17 or 19, ffi.os == "OSX" and 19 or 18
local signals = {} -- what the plugin sent
local own_c = setmetatable({ kill = function(pid, signal)
    signals[#signals + 1] = pid .. ":" .. signal
    return C.kill(pid, signal == 19 and STOP or signal == 18 and CONT or signal)
end }, { __index = C })
T.module("ffi", setmetatable({ C = own_c }, { __index = ffi }))

local late -- with it, a child does not run yet
require("ffi/util").runInSubProcess = function(fn) return Children.start(fn, late) end
local Engine, Sync, Plugin = dofile(root .. "/mediaengine.lua"), dofile(root .. "/mediasync.lua"), dofile(root .. "/main.lua")
Engine.PULSE_WORKER_FILE, Engine.PULSE_TMP = dir .. "/worker.pid", dir
T.upvalue(Plugin.onSuspend, "Device", k.device)

local function newSession()
    local engine = Engine:new{}
    engine.backend = engine.BACKENDS.FFMPEG_PIPE
    engine._isKindle = function() return false end
    engine._kindleNeedsPipelineRestartOnResume = engine._isKindle
    engine._cleanupIpc = noop
    engine.getPosition = function() return 2 end
    local sync = setmetatable({ state = Sync.STATE.PAUSED, _chain_generation = 0, media_engine = engine }, { __index = Sync })
    local plugin = setmetatable({ _init_ok = true, media_sync = sync }, { __index = Plugin })
    sync.plugin = plugin
    return engine, plugin
end
local function spawn(engine, command) return engine:_spawnPulseWorker(command, engine.play_generation) end

-- A stand-in for ffmpeg or paplay: it counts in the file <label>, which it also locks. As a player, it quits on TERM by
-- its own code, which a stopped process does not run.
ffi.cdef[[ typedef void (*client_handler)(int); client_handler signal(int, client_handler); int flock(int, int); ]]
Children.write(dir .. "/client.lua", [[
local ffi = require("ffi")
ffi.cdef"typedef void (*handler)(int); handler signal(int, handler); int getpid(void); void _exit(int);"
ffi.cdef"int open(const char *, int, ...); int flock(int, int); int usleep(unsigned int);"
ffi.C.signal(15, ffi.C._exit)
local path = arg[1]
local pid = assert(io.open(path .. ".pid", "w")); pid:write(ffi.C.getpid()); pid:close()
local beat = assert(io.open(path, "w"))
assert(ffi.C.flock(ffi.C.open(path, 2), 2) == 0)
for count = 1, 6000 do -- a minute at most
    beat:seek("set"); beat:write(("%010d\n"):format(count)); beat:flush()
    ffi.C.usleep(10000)
end
]])
local function client(label)
    return table.concat({ quote(os.getenv("LUAJIT") or arg[-1]), quote(dir .. "/client.lua"), quote(dir .. "/" .. label) }, " ")
end
local function heartbeat(label) return tonumber((read(dir .. "/" .. label) or ""):match("%d+")) end
local function unlocked(label)
    local fd = C.open(dir .. "/" .. label, 2)
    local got = C.flock(fd, 2 + 4) == 0 -- exclusive, without waiting
    C.close(fd)
    return got
end
local function ready(...)
    for _, label in ipairs({ ... }) do
        if not wait(20, function() return heartbeat(label) end) then error("the client did not start: " .. label, 2) end
    end
end
local function released(what, ...)
    for _, label in ipairs({ ... }) do
        check(wait(2, function() return unlocked(label) end), what .. ": the worker lets go of " .. label)
    end
end
local function stopped(label) -- as the system says
    return wait(2, function() return Children.sh("ps -o stat= -p " .. read(dir .. "/" .. label .. ".pid")):match("^%s*T") end)
end
local function goesOn(label, from) return wait(2, function() return (heartbeat(label) or 0) > from end) end
local function runTimers()
    local due = {}
    for i, task in ipairs(k.ui.manager._task_queue) do due[#k.ui.manager._task_queue + 1 - i] = task.action end
    k.ui.reset()
    for _, action in ipairs(due) do action() end
end
local function timersLeft() return #k.ui.manager._task_queue end

-- ── Closing the book, and closing Fern ──
for _, close in ipairs({ { "onCloseDocument", "exit" }, { "onCloseWidget", "widget" } }) do
    local hook, name = close[1], close[2]
    k.ui.reset()
    local engine, plugin = newSession()
    engine.is_playing = true
    local other = name .. "-unrelated"
    Children.start(function() C.execl("/bin/sh", "sh", "-c", "exec " .. client(other), ffi.cast("char *", nil)) end)
    ready(other)
    local left, right = name .. "-decode", name .. "-play"
    check(spawn(engine, client(left) .. " | " .. client(right)), name .. ": the worker starts")
    local leader = engine.audio_pid
    ready(left, right)
    check(not Children.groupGone(leader), name .. ": the worker put itself in a group of its own")
    check(not unlocked(left) and not unlocked(right), name .. ": both clients hold their file")
    engine:pause()
    check(stopped(left) and stopped(right), name .. ": the pause stops both")
    local a, b = heartbeat(left), heartbeat(right)
    C.usleep(60000)
    check(heartbeat(left) == a and heartbeat(right) == b, name .. ": neither goes on while paused")
    engine:resume()
    check(goesOn(left, a) and goesOn(right, b), name .. ": Play lets both go on")
    engine:pause()
    check(stopped(left) and stopped(right), name .. ": paused again")
    signals = {}
    plugin[hook](plugin)
    -- macOS ends stopped processes that a TERM leaves alone on a Kobo, so the signal is looked at too.
    eq(table.concat(signals, " "), -leader .. ":9", name .. ": one KILL to the group, which a stopped process cannot put off")
    if hook == "onCloseWidget" then k.ui.reset() end -- Fern's exit drops every timer
    released(name, left, right)
    if hook == "onCloseWidget" then
        check(wait(2, function() return collected(leader) end), "widget: the shell ends")
    else
        check(wait(2, function() runTimers(); return timersLeft() == 0 end), "exit: the close has nothing left to do")
        eq(C.waitpid(leader, nil, 1), -1, "exit: no zombie is left in KOReader")
    end
    check(not unlocked(other), name .. ": another program goes on")
    signals = {}
    plugin[hook](plugin)
    eq(#signals, 0, name .. ": closing twice signals nothing")
end

-- An error while narration stops goes no further: the bar goes, and what may still hold the headphones is killed.
for _, state in ipairs({ Sync.STATE.PLAYING, Sync.STATE.STOPPED }) do
    for _, hook in ipairs({ "onCloseDocument", "onCloseWidget" }) do
        local _, plugin = newSession()
        local what, stops, rest = hook .. ", narration " .. tostring(state), 0, {}
        plugin.media_sync.state = state
        plugin.media_sync.stop = function() stops = stops + 1; error("boom") end
        plugin.sync_controller = { stop = noop, hidePlaybackBar = function() rest[#rest + 1] = "bar" end }
        plugin.tts_engine = { forceKillAll = function() rest[#rest + 1] = "players" end }
        local ok, err = pcall(plugin[hook], plugin)
        check(ok, what .. ": the close goes on: " .. tostring(err))
        eq(stops, 1, what .. ": narration is told to stop")
        eq(table.concat(rest, " "), "bar players", what .. ": what follows the stop")
        k.ui.reset()
    end
end

-- ── Sleep while paused ──
-- Both clients are stopped then, and MediaSync:pause does nothing: suspend itself releases them.
k.device.isKobo = function() return false end -- no radio in this part
local engine, plugin = newSession()
local sync = plugin.media_sync
engine.getPosition, engine.is_playing = nil, true
engine._pulse_clock = { path = dir .. "/sleep-clock", start = 20, last = 20, speed = 1.5 }
Children.write(engine._pulse_clock.path, "Time: 4.000 sec;")
check(spawn(engine, client("sleep-decode") .. " | " .. client("sleep-play")), "sleep: the worker starts")
local leader = engine.audio_pid
ready("sleep-decode", "sleep-play")
engine:pause()
local function complete() end
local function fail() end
engine._on_complete, engine._on_fail = complete, fail
plugin:onSuspend()
check(plugin._paused_by_suspend and not plugin._media_was_playing, "sleep: narration was paused, not playing")
check(engine.is_paused and engine:getPosition() == 26 and not engine._pulse_clock, "sleep: the mark is what was heard")
check(not engine.audio_pid and not engine._pulse_worker, "sleep: the worker is released")
check(not Children.exists(Engine.PULSE_WORKER_FILE), "sleep: its record goes")
released("sleep", "sleep-decode", "sleep-play")
check(wait(2, function() return collected(leader) end), "sleep: the shell ends")

local published, picker, sink
plugin.getSetting = function() return "12:34:56:78:9A:BC" end
plugin._startReaderAudiobook = function(_, start, resume_after_connect)
    check(resume_after_connect, "Play resumes once the headphones are there")
    picker = start
end
plugin.bt_manager = {
    supportsAutoReadAlongBluetooth = function() return true end,
    readAlongPulseSink = function() return sink end,
}
sync._publishPlayState = function(_, playing) published = playing end
sync._startSyncLoop, sync._startPositionPoller = noop, noop
engine.play = function(self, on_complete, on_fail)
    check(self._seek_offset == 26 and on_complete == complete and on_fail == fail, "the start is at the mark")
    self.is_paused = false
    return true
end
sync:resume(true)
check(sync:isPaused() and not published and not picker, "wake must stay quiet when there is no route")
sync:resume()
check(sync:isPaused() and not published and picker, "manual resume waits for the picker")
sink = "bluez_sink.12_34_56_78_9A_BC.a2dp_sink"
picker()
check(sync:isPlaying() and published and not engine.is_paused, "with an output, it plays")

-- ── Other ends of a worker ──
-- Two commands that run until they are killed. Each notes when it runs: macOS can miss a process that is just being
-- made when it signals a group, which the case is not about.
local function pair(name)
    local file = quote(dir .. "/" .. name)
    return ("(echo > %s-1; exec sleep 60) | (echo > %s-2; exec sleep 60)"):format(file, file)
end
local function pairRuns(name)
    return wait(20, function() return Children.exists(dir .. "/" .. name .. "-1") and Children.exists(dir .. "/" .. name .. "-2") end)
end
k.ui.reset()
engine, plugin = newSession()
check(spawn(engine, "sleep 60 | sleep 60"), "the worker starts")
leader = engine.audio_pid
plugin:onCloseDocument()
k.ui.reset()
check(wait(2, function() return collected(leader) end), "a playing worker ends with the book")

engine, plugin = newSession()
check(spawn(engine, "trap '' TERM; " .. pair("deaf")), "the worker starts")
leader = engine.audio_pid
check(pairRuns("deaf"), "it runs, and takes no TERM")
plugin:onCloseDocument()
k.ui.reset()
check(wait(2, function() return collected(leader) end) and wait(2, function() return Children.groupGone(leader) end),
    "a worker that takes no TERM ends with the book")

engine = newSession()
check(spawn(engine, "exit 0"), "the worker starts")
C.waitpid(engine.audio_pid, nil, 0)
signals = {}
engine:stop()
eq(#signals, 0, "a process ID that is no longer the worker's is not signaled")

-- A tap on Pause or a close right after the start, before the child has run.
local held = dir .. "/held"
Children.write(held, "")
late = function() return Children.exists(held) end
engine = newSession()
engine.is_playing = true
check(spawn(engine, "echo > " .. quote(dir .. "/early")), "the worker starts")
leader = engine.audio_pid
check(not Children.groupGone(leader), "its group is there before the child has run")
engine:pause()
engine:stop()
late = nil
os.remove(held)
check(wait(2, function() return collected(leader) end), "it ends before it did anything")
check(wait(2, function() return Children.groupGone(leader) end) and not Children.exists(dir .. "/early"),
    "nothing played after the close")

-- ── The end of the stream ──
local function endOfStream(command, failure)
    k.ui.reset()
    local ended = newSession()
    ended.is_playing = true
    local completed, failed = 0, nil
    ended._on_complete = function() completed = completed + 1 end
    ended._on_fail = function(message) failed = message end
    check(spawn(ended, command), "the worker starts")
    local pid, start = ended.audio_pid, Children.wall()
    if not wait(20, function() runTimers(); return completed > 0 or failed end) then
        error("the end of the stream was not seen: " .. command)
    end
    local took = Children.wall() - start
    if failure then
        check(completed == 0 and failed and failed:find(failure, 1, true), command .. ": a failed worker never advances the book")
    else
        check(completed == 1 and not failed, command .. ": the end of the narration is reported once")
    end
    check(not ended.audio_pid and not ended._pulse_worker, command .. ": the worker is forgotten")
    eq(C.waitpid(pid, nil, 1), -1, command .. ": no zombie is left")
    return took
end
for _, stream in ipairs({
    { "exit 0" },
    { "true | true" },
    { "exit 126", "could not start audio worker" },
    { "exit 127", "could not start audio worker" },
    { "exit 1", "audio worker exited unexpectedly" },
    { "true | false", "audio worker exited unexpectedly" },
}) do
    local best = Children.quickest(1, function() return endOfStream(stream[1], stream[2]) end)
    check(best < 1, ("%s: the end is seen within 1 s, took %.2f s"):format(stream[1], best))
end

-- ── After Fern was killed ──
-- The worker outlives it: it has a group of its own. The next start finds it by the record and ends it, but never a
-- worker of its own. The system's process list stands in for /proc, which macOS lacks.
Engine._readProc = function(pid, name)
    if name == "cmdline" then return (Children.sh("ps -o command= -p " .. pid):gsub(" ", "\0")) end
    local parent = Children.sh("ps -o ppid= -p " .. pid):match("%d+")
    return parent and pid .. " (sh) S " .. parent .. " " .. pid or ""
end
local function marked(name)
    return "echo $$ > " .. quote(dir .. "/" .. name) .. "; : paplay --verbose --latency-msec=100; " .. pair(name)
end
local killed = Children.start(function()
    local before = newSession()
    if not spawn(before, marked("orphan")) then C._exit(1) end
    C.kill(C.getpid(), 9)
end)
C.waitpid(killed, nil, 0)
check(pairRuns("orphan"), "the worker of the killed Fern runs")
local orphan = tonumber(read(dir .. "/orphan"))
T.atexit(function() C.kill(-orphan, 9) end)
eq(tonumber(read(Engine.PULSE_WORKER_FILE)), orphan, "the record names it")
-- The plugin's own start, without the other programs it looks for: those commands would act on this computer.
local commands, run, popen, open, load = {}, os.execute, io.popen, io.open, dofile
os.execute = function(command) commands[#commands + 1] = command; return 0 end
io.popen = function(command)
    commands[#commands + 1] = command
    return { read = function() return nil end, lines = function() return noop end, close = noop }
end
io.open = function(path, ...) return not path:find("^/tmp/[ap][ui]") and open(path, ...) or nil end -- audiobook_, piper_
dofile = function(path)
    local module = load(path)
    if path:find("/mediaengine.lua", 1, true) then
        module.PULSE_WORKER_FILE, module.PULSE_TMP, module._readProc = Engine.PULSE_WORKER_FILE, dir, Engine._readProc
    end
    return module
end
k.device.isKobo = function() return true end
local start = Plugin._killOrphanProcessesFromPreviousSession
for name, value in pairs({ Device = k.device, UIManager = k.ui.manager, PLUGIN_PATH = root .. "/" }) do T.upvalue(start, name, value) end
start(plugin)
os.execute, io.popen, io.open, dofile = run, popen, open, load
check(#commands > 0, "the start looked for what a killed Fern left")
check(wait(2, function() return Children.groupGone(orphan) end), "the next start ends it")
check(not Children.exists(Engine.PULSE_WORKER_FILE), "the record is gone")
engine = newSession()
check(spawn(engine, marked("own")), "a worker of this Fern starts")
check(pairRuns("own"), "it runs")
leader, signals = engine.audio_pid, {}
for _, name in ipairs({ "koreader-pulse-time-3", "koreader-pulse-failure-3" }) do Children.write(dir .. "/" .. name, "x") end
Engine.cleanupPulseLeftovers()
for _, name in ipairs({ "koreader-pulse-time-3", "koreader-pulse-failure-3" }) do
    check(not Children.exists(dir .. "/" .. name), name .. " is removed")
end
check(#signals == 0 and not collected(leader), "a cleanup leaves this Fern's own worker alone")
engine:stop()
check(wait(2, function() runTimers(); return Children.groupGone(leader) end), "a stop ends it")
check(not Children.exists(Engine.PULSE_WORKER_FILE), "and its record goes")

-- The number in the record can belong to another program by now, or to none.
local other = Children.start(function() C.setpgid(0, 0); C.execl("/bin/sh", "sh", "-c", "exec sleep 60", ffi.cast("char *", nil)) end)
C.setpgid(other, other)
T.atexit(function() C.kill(-other, 9) end)
signals = {}
for _, pid in ipairs({ other, leader }) do
    Children.write(Engine.PULSE_WORKER_FILE, pid .. "\n")
    Engine.cleanupPulseLeftovers()
    check(not Children.exists(Engine.PULSE_WORKER_FILE), "the old record is gone")
end
check(#signals == 0 and not collected(other), "a number reused by another program is not signaled")

T.finish()
