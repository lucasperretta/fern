-- run-host:
-- covers: forks/audiobook.koplugin/mediaengine.lua
-- tier: reproduction
-- The standard player's clock file grows as long as one stream plays.
-- FAULT: paplay writes its time to /tmp/koreader-pulse-time-<n> (mediaengine.lua, `_playFfmpegPipe`), 20 times a
-- second by PulseAudio's source, and only a stop, a seek or a sleep removes the file. Nothing shortens it before that:
-- 572 KB after ten minutes, about 3.4 MB an hour, in the Kobo's memory. The rate was not measured on the Kobo.
-- ONCE FIXED: this passes. Then it belongs in forks/audiobook.koplugin/tests/kobo-output-loss.lua, which reads the
-- same file.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "..") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
T.module("audiobook_gettext", function(text) return text end)
local Engine = dofile(T.plugin() .. "/mediaengine.lua")
local engine = Engine:new{}
engine.backend = engine.BACKENDS.FFMPEG_PIPE
engine._isKindle = function() return false end
engine._kindleNeedsPipelineRestartOnResume = engine._isKindle
engine._cleanupIpc = function() end
local path = T.folder() .. "/clock"
engine._pulse_clock = engine:_newPulseClock(path, 0)
engine._seek_offset, engine.current_duration, engine.is_playing = 0, 36000, true

-- paplay keeps the file open. The plugin reads the position once a second here.
local clock = assert(io.open(path, "ab"))
for second = 1, 600 do
    for tick = 1, 20 do
        clock:write(("Time: %0.3f sec; Latency: 120000 usec.        \r"):format(second - 1 + tick * 0.05))
    end
    clock:flush()
    k.ui.advance(1)
    engine:getPosition()
end
clock:close()
local file = assert(io.open(path, "rb"))
local size = file:seek("end")
file:close()
check(math.abs(engine:getPosition() - 600) < 1, "the clock was read to its end")
check(size <= 256 * 1024, ("the clock file stays small, not %d KB after ten minutes"):format(size / 1024))

T.finish()
