-- Bug hunt reproduction (audiobook batch): the PulseAudio clock file
-- /tmp/koreader-pulse-time-<gen> (paplay --verbose stderr, mediaengine.lua:1928-1936)
-- is only removed on stop, pause release or restart; nothing bounds it while
-- one stream plays. paplay's verbose timer (PulseAudio pacat.c,
-- TIME_EVENT_USEC = 50 ms) writes one "Time: ... sec; Latency: ... usec.        \r"
-- status per tick. This feeds 10 simulated minutes of such output (the rate
-- is from the upstream source, not measured on the device) while the real
-- getPosition() polls once a second, and checks the file stays bounded.
-- Run: luajit tests/bug-hunt/audiobook-pulse-clock-growth.lua <audiobook fork> <empty tmp dir>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local dir = assert(arg[2], "pass an empty temporary directory")
local noop = function() end
package.loaded.device = {}
package.loaded["ui/uimanager"] = { getTime = function() return 10 end, scheduleIn = noop }
package.loaded.logger = setmetatable({}, { __index = function() return noop end })
package.loaded["ui/time"] = { to_ms = function(x) return x * 1000 end }
package.loaded.audiobook_gettext = function(x) return x end
package.loaded.ffi = { C = { kill = noop }, cdef = noop }
local orig = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return orig(path) end
local M = dofile(root .. "/mediaengine.lua")
local m = M:new{}
m.backend = m.BACKENDS.FFMPEG_PIPE
m._isKindle = function() return false end
m._kindleNeedsPipelineRestartOnResume = m._isKindle
m._cleanupIpc = noop
local path = dir .. "/koreader-pulse-time-1"
m._pulse_clock = { path = path, start = 0, last = 0, speed = 1 }
m._seek_offset = 0; m.current_duration = 36000; m.is_playing = true

local out = assert(io.open(path, "w"))     -- paplay holds its stderr open (O_WRONLY, no append)
local minutes = 10
for second = 1, minutes * 60 do
    local chunk = {}
    for tick = 1, 20 do
        local t = (second - 1) + tick * 0.05
        chunk[#chunk + 1] = ("Time: %0.3f sec; Latency: %0.0f usec.        \r"):format(t, 120000)
    end
    out:write(table.concat(chunk)); out:flush()
    m:getPosition()
end
out:close()
local f = io.open(path, "rb"); local size = f:seek("end"); f:close()
local pos = m:getPosition()
print(("after %d simulated minutes: clock file %d KB, position %.2f s (~%.1f MB per hour)"):format(
    minutes, math.floor(size / 1024), pos, size * (60 / minutes) / 1048576))
local ok = size <= 256 * 1024
print(ok and "PASS (bug not reproduced)" or "BUG REPRODUCED: the clock file grows without bound while one stream plays")
os.exit(ok and 0 or 1)
