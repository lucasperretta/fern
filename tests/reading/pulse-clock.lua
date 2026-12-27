-- run-host:
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/utils.lua
-- tier: everyday
-- The audio clock (mediaengine.lua): the position the listener hears, from the audio server's own report of
-- played time. It holds still while paused, starts again without a jump and follows a seek.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()
T.module("audiobook_gettext", function(text) return text end)
package.path = T.plugin() .. "/?.lua;" .. package.path
local MediaEngine = dofile(T.plugin() .. "/mediaengine.lua")

local clock = T.folder() .. "/clock.log" -- what the player's status line is written to
local function report(text)
    local file = assert(io.open(clock, "a"))
    file:write(text)
    file:close()
end
local player = MediaEngine:new{}
player.backend = player.BACKENDS.FFMPEG_PIPE
player._cleanupIpc = function() end -- no player process to clean up after
player._pulse_clock = { path = clock, start = 20, last = 20, speed = 1.5 }
player._seek_offset, player.current_duration, player.is_playing = 20, 90, true
-- For a position that resuming works out again: the sum may round.
local function near(got, want, message) check(math.abs(got - want) < 0.001, message .. ": got " .. tostring(got)) end

eq(player:getPosition(), 20, "before the first report: where playback started")
report("Time: 0.400 sec; Latency: 800000 usec.\rTime: 2.000 sec; Latency: 250000 usec.\r")
eq(player:getPosition(), 23, "the last report, at 1.5 times the speed: its latency is already in the time")
player:pause()
report("Time: 2.400 sec; Latency: 0 usec.\r") -- what was buffered still plays out
eq(player:getPosition(), 23, "paused: it holds still")
player:resume()
near(player:getPosition(), 23.6, "playing again: what played out counts")
player:pause()
player:resume()
near(player:getPosition(), 23.6, "a second pause and resume moves nothing")
player:pause()
check(player:seek(40, "absolute"), "a seek while paused is taken")
eq(player:getPosition(), 40, "a seek while paused: the new position")
local started_at
function player:play() started_at = self._seek_offset end
player:resume()
eq(started_at, 40, "playing after that seek starts there")
-- Count just the audio clock, including the checks between paplay reports.
local open, reads = io.open, 0
io.open = function(path, mode)
    if path == clock and mode == "rb" then reads = reads + 1 end
    return open(path, mode)
end
local function replace(text)
    local f = assert(open(clock, "wb"))
    f:write(text)
    f:close()
end
local sink = "bluez_sink.01_02_03_04_05_06"
player._pulse_clock = player:_newPulseClock(clock, 10)
player._pulse_clock.speed, player._pulse_sink = 2, sink
player.is_playing, player.is_paused, player._paused_position = true, false, nil
replace("Time: 1.0 sec;\rTime: 2.")
for _ = 1, 20 do eq(player:getPosition(), 12, "a split sample holds") end
eq(reads, 20, "one open per position request")
report("5 sec;")
eq(player:getPosition(), 15, "complete sample before the line ends")
report("\rStream moved to device wire")
eq(player:getPosition(), 15, "partial move")
eq(player._pulse_clock.route, sink, "wait for the rest of the route")
report("d\nTime: 4.0 sec;\r")
eq(player:getPosition(), 18, "sample after the move")
eq(player._pulse_clock.move.heard, 15, "time before the move")
report("Stream moved to device " .. sink .. "\n")
eq(player:getPosition(), 18, "the stream returns")
eq(player._pulse_clock.move, nil, "pending move canceled")
replace("Time: 5.0 sec;\r")
eq(player:getPosition(), 20, "shorter log")
replace("Time: 6.0 sec;\r")
eq(player:getPosition(), 22, "same length, new sample")
report("Time: 5.0 sec;\rTime: 99.0 sec;\r" .. string.rep("x", 512))
eq(player:getPosition(), 22, "only the last 512 bytes count toward position")
report("\rTime: 50.0 sec;\r")
eq(player:getPosition(), 90, "cap at duration")
io.open = open
T.finish()
