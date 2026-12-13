-- run-host: {fork} {tmp}
-- The live-speed player's real worker command with the host's ffmpeg.
-- Arguments: the plugin dir and an empty temporary directory. Passes without
-- checking anything (and says so) when the host has no ffmpeg.
--
-- The real MediaEngine builds and spawns the live command for a file whose
-- name has $, backticks, quotes and spaces. Only paplay is replaced: a small
-- LuaJIT script reads the PCM at about real time and prints paplay's
-- "Time:" lines from the bytes it read. A speed change while playing goes
-- through the control FIFO; the test then checks, on real ffmpeg output:
--   - the name reached ffmpeg unchanged and the shell ran nothing (W1);
--   - ffmpeg read the command (one prompt, no refusal) and nothing restarted;
--   - the piecewise clock ends at the file's duration, so the change landed
--     where the clock put it (within 0.15 s);
--   - the FIFO, its log and the worker record are gone after the end.
-- Host ffmpeg differs from the Kobo's 7.0.2 build; the device checks in the
-- live-speed notes cover that one.
local root = assert(arg[1], "pass the plugin dir")
local dir = assert(arg[2], "pass an empty temporary directory")
local ffi = require("ffi")
local noop = function() end

local function sh(s) return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'" end
local probe = io.popen("command -v ffmpeg 2>/dev/null")
local ffmpeg = probe and probe:read("*l")
if probe then probe:close() end
if not ffmpeg or ffmpeg == "" then
    print("SKIP  no ffmpeg on this host: nothing checked")
    os.exit(0)
end

ffi.cdef[[int fork(void); int setpgid(int,int); int kill(int,int); int waitpid(int,int*,int);
int usleep(unsigned int); int execl(const char*, const char*, ...); void _exit(int);
struct lst_timeval { long tv_sec; long tv_usec; }; int gettimeofday(struct lst_timeval *tv, void *tz);]]
local C = ffi.C
local tv = ffi.new("struct lst_timeval")
local function now() C.gettimeofday(tv, nil); return tonumber(tv.tv_sec) + tonumber(tv.tv_usec) / 1e6 end
local scopedC = setmetatable({WNOHANG = 1, EINTR = 4}, {__index = C})
package.loaded.ffi = setmetatable({C = scopedC}, {__index = ffi})

-- Real-time UIManager: timers run from the test loop.
local timers = {}
local UI = {}
function UI:scheduleIn(delay, fn) timers[#timers + 1] = {due = now() + (tonumber(delay) or 0), fn = fn}; return fn end
function UI:unschedule(fn) for i = #timers, 1, -1 do if timers[i].fn == fn then table.remove(timers, i) end end end
function UI:getTime() return now() end
UI.nextTick = function(self, fn) return UI.scheduleIn(self, 0, fn) end
local function runTimers()
    local t = now()
    for i = #timers, 1, -1 do
        local timer = timers[i]
        if timer and timer.due <= t then
            table.remove(timers, i)
            timer.fn()
        end
    end
end
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = {s = function(n) return n end, to_ms = function(x) return x * 1000 end}
local log = {}
package.loaded.logger = setmetatable({}, {__index = function()
    return function(...) log[#log + 1] = table.concat({...}, " ", 1, select("#", ...)) end
end})
package.loaded.device = {isKobo = function() return true end, isAndroid = function() return false end}
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = {runInSubProcess = function(fn)
    local pid = C.fork(); assert(pid >= 0)
    if pid == 0 then fn(); C._exit(0) end
    return tonumber(pid)
end}
local original_dofile = dofile
dofile = function(path)
    if path:match("/utils.lua$") then return {isLegacyKindleModel = function() return false end} end
    return original_dofile(path)
end
local Engine = dofile(root .. "/mediaengine.lua")
Engine.PULSE_TMP = dir
Engine.PULSE_WORKER_FILE = dir .. "/koreader-pulse-worker.pid"

local failures = 0
local function check(what, ok, detail)
    print((ok and "ok    " or "FAIL  ") .. what .. ((not ok and detail) and ("\n      " .. detail) or ""))
    if not ok then failures = failures + 1 end
end

-- An 8 s AAC file with an awkward name.
local name = "The $100 `touch INJECTED` 'Story' (1).m4a"
local path = dir .. "/" .. name
assert(os.execute(sh(ffmpeg) .. " -loglevel error -f lavfi -i sine=frequency=440:duration=8 -ac 2 -c:a aac "
    .. sh(path)) == 0 or io.open(path, "r"), "could not make the test file")

-- paplay's stand-in: paces the PCM at about real time, prints Time lines.
local fake = dir .. "/fake-paplay.lua"
local f = assert(io.open(fake, "w"))
f:write([[
local ffi = require("ffi")
ffi.cdef("int usleep(unsigned int);")
local bytes = 0
while true do
    local chunk = io.stdin:read(17640)
    if not chunk then break end
    bytes = bytes + #chunk
    io.stderr:write(string.format("Time: %.3f sec; Latency: 0 usec.  \r", bytes / 176400))
    io.stderr:flush()
    ffi.C.usleep(math.floor(#chunk / 176400 * 1e6))
end
]])
f:close()
local luajit = arg[-1]

local settings = {live_speed_player = true, live_speed_lead_ms = 2500}
-- plugin_dir: no bin/ here, so every ffmpeg use is the host's.
local e = Engine:new{plugin_dir = dir, plugin = {getSetting = function(_, k, d) if settings[k] ~= nil then return settings[k] end return d end,
    setSetting = function(_, k, v) settings[k] = v end}}
e.backend = e.BACKENDS.FFMPEG_PIPE
e.backend_cmd = ffmpeg
e._isKindle = function() return false end
e._kindleNeedsPipelineRestartOnResume = e._isKindle
e.commandExists = function() return false end
e._attachDeviceVolume = function(self) self._volume_mode = "device" end
e._findFfprobe = function() return nil end      -- the Kobo has no ffprobe: the banner probe
e.current_path = path
e.current_duration = e:probeDuration(path)
check("duration probed", (e.current_duration or 0) > 7.9, tostring(e.current_duration))
e._seek_offset = 1.0

local spawned, real_spawn = 0, Engine._spawnPulseWorker
e._spawnPulseWorker = function(self, cmd, gen)
    spawned = spawned + 1
    -- Keep the clock and failure files here, and swap paplay for the stand-in.
    cmd = cmd:gsub("/tmp/koreader%-pulse", dir .. "/pulse")
        :gsub("/usr/bin/paplay", function() return sh(luajit) .. " " .. sh(fake) end)
    self._pulse_clock.path = self._pulse_clock.path:gsub("^/tmp/koreader%-pulse", dir .. "/pulse")
    self._pulse_error_file = self._pulse_error_file:gsub("^/tmp/koreader%-pulse", dir .. "/pulse")
    self.spawned_cmd = cmd
    return real_spawn(self, cmd, gen)
end

local done, failed
assert(e:play(function() done = true end, function(why) failed = why end, "test_sink"))
local ctl = e._speed_ctl
check("the live player started", ctl ~= nil and e._pulse_clock.segs ~= nil, table.concat(log, "\n"))
if not ctl then os.exit(1) end

local started, changed = now(), false
while not done and not failed and now() - started < 20 do
    C.usleep(20000)
    runTimers()
    e:getPosition()
    if not changed and now() - started > 1.0 then
        changed = true
        e:setSpeed(2.0)
    end
end
check("played to the end", done, failed or "timed out")
check("no restart for the change", spawned == 1, spawned .. " spawns")
check("ffmpeg read the command", ctl.prompts == 1 and not ctl.failed and not e._live_speed_broken,
    string.format("prompts %d of %d, failed %s", ctl.prompts, ctl.sent, tostring(ctl.failed)))
local clock = e._pulse_clock
local segs = clock and clock.segs or {}
local last = segs[#segs]
local final = last and last.p + (clock.t - last.t) * last.s or -1
check("one boundary, at 2×", #segs == 2 and last.s == 2.0)
check("the clock ends at the file's end (the change landed where the clock put it)",
    math.abs(final - e.current_duration) < 0.15,
    string.format("clock %.3f s, file %.3f s", final, e.current_duration))
check("the file name reached ffmpeg unchanged", not failed and done)
check("the shell ran nothing from the name",
    not io.open(dir .. "/INJECTED", "r") and not io.open("INJECTED", "r"))
check("FIFO and its log removed", not io.open(ctl.path, "r") and not io.open(ctl.log, "r"))
check("worker record removed", not io.open(Engine.PULSE_WORKER_FILE, "r"))
e:stop()
print(failures == 0 and "live speed with ffmpeg: passed" or ("live speed with ffmpeg: " .. failures .. " failed"))
os.exit(failures == 0 and 0 or 1)
