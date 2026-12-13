-- Bug hunt reproduction (audiobook batch): after KOReader is killed during
-- narration, the Kobo PulseAudio worker (sh -c "(ffmpeg ...) | (paplay ...)",
-- spawned in its own process group by mediaengine.lua:1615-1633) keeps
-- running, and the next session's startup cleanup never addresses it.
--   main.lua:4197-4300  _killOrphanProcessesFromPreviousSession
--   main.lua:124-134    init-time ffmpeg kill, Kindle only
-- Part 1 records every command the startup cleanup runs on a Kobo and checks
-- that one of them targets paplay or the Pulse ffmpeg pipe. Part 2 spawns a
-- stand-in worker through the real _spawnPulseWorker from a child "KOReader"
-- process, SIGKILLs that process, and checks the worker survives it.
-- Run: luajit tests/bug-hunt/audiobook-orphan-pulse-worker.lua <audiobook fork> <empty tmp dir>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local dir = assert(arg[2], "pass an empty temporary directory")
local ffi = require("ffi")
local noop = function() end

ffi.cdef[[int fork(void); int setpgid(int,int); int kill(int,int); int waitpid(int,int*,int);
int usleep(unsigned int); int execl(const char*, const char*, ...); void _exit(int); int getpid(void);]]
local C = ffi.C
local scopedC = setmetatable({ WNOHANG = 1, EINTR = 4 }, { __index = C })
package.loaded.ffi = setmetatable({ C = scopedC }, { __index = ffi })
package.loaded['ui/uimanager'] = { getTime = function() return 1 end, unschedule = noop,
    scheduleIn = noop, nextTick = noop }
package.loaded['ui/time'] = { to_ms = function(v) return v * 1000 end }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
local Device = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end }
package.loaded['device'] = Device
for _, k in ipairs({ 'ui/event', 'ui/geometry', 'ui/widget/infomessage' }) do package.loaded[k] = {} end
package.loaded['ui/widget/container/widgetcontainer'] = { extend = function(_, t) return t end }
package.loaded['audiobook_gettext'] = function(s) return s end
package.loaded['ffi/util'] = { runInSubProcess = function(fn)
    local pid = C.fork(); assert(pid >= 0)
    if pid == 0 then fn(); C._exit(0) end
    return tonumber(pid)
end }
local original_dofile = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return original_dofile(path) end
local Engine = dofile(root .. '/mediaengine.lua')
local Plugin = dofile(root .. '/main.lua')

local failures = 0
local function check(what, ok, detail)
    print((ok and "ok   " or "FAIL ") .. what .. (detail and ("\n       " .. detail) or ""))
    if not ok then failures = failures + 1 end
end

-- Part 1: what the Kobo startup cleanup runs ---------------------------------
for i = 1, 40 do
    local name = debug.getupvalue(Plugin._killOrphanProcessesFromPreviousSession, i)
    if not name then break end
    if name == "Device" then debug.setupvalue(Plugin._killOrphanProcessesFromPreviousSession, i, Device) end
end
local commands = {}
local real_popen, real_execute = io.popen, os.execute
io.popen = function(cmd)
    commands[#commands + 1] = cmd
    -- Pretend a previous session's Pulse worker is still running.
    return { read = function() return "1" end, lines = function() return function() end end, close = noop }
end
os.execute = function(cmd) commands[#commands + 1] = cmd; return 0 end
local ok, err = pcall(Plugin._killOrphanProcessesFromPreviousSession, setmetatable({}, { __index = Plugin }))
io.popen, os.execute = real_popen, real_execute
assert(ok, err)
local targets = false
for _, cmd in ipairs(commands) do
    if cmd:find("paplay", 1, true) or cmd:find("pulse", 1, true) or cmd:find("ffmpeg", 1, true) then
        targets = true
    end
end
check("Kobo startup cleanup targets an orphaned paplay/ffmpeg Pulse worker", targets,
    "commands run: " .. table.concat(commands, " ; "))

-- Part 2: the worker outlives a killed KOReader --------------------------------
local beat = dir .. "/beat"
local q = function(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
-- Stand-in for "(ffmpeg ...) | (paplay ...)": appends a line every 20 ms.
local worker_cmd = "(while :; do echo x >> " .. q(beat) .. "; sleep 0.02; done) | cat > /dev/null"
local pidfile = dir .. "/worker.pgid"
local koreader = C.fork(); assert(koreader >= 0)
if koreader == 0 then
    local e = Engine:new{}
    e._startCompletionWatcher = noop
    assert(e:_spawnPulseWorker(worker_cmd, 1))
    local f = io.open(pidfile, "w"); f:write(tostring(e.audio_pid)); f:close()
    while true do C.usleep(100000) end
end
for _ = 1, 100 do if io.open(pidfile, "r") then break end; C.usleep(20000) end
C.usleep(100000)
local pgid = tonumber(io.open(pidfile, "r"):read("*a"))
C.kill(koreader, 9); C.waitpid(koreader, nil, 0)      -- KOReader is SIGKILLed / crashes
local function size() local f = io.open(beat, "r"); if not f then return 0 end; local s = f:seek("end"); f:close(); return s end
local before = size(); C.usleep(300000); local after = size()
check("Pulse worker stops when KOReader dies", after == before,
    ("worker group %d still running %0.1f s after KOReader was killed"):format(pgid, 0.3))
C.kill(-pgid, 9)
C.usleep(50000)

print(failures == 0 and "PASS (bug not reproduced)" or ("BUG REPRODUCED: " .. failures .. " check(s) failed"))
os.exit(failures == 0 and 0 or 1)
