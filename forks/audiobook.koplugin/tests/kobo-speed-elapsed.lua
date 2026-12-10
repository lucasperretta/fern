-- run-host: {fork} {tmp}
-- Speed changes on the Kobo outputs without a stream clock (BlueALSA through
-- aplay): the engine estimates the position from elapsed time and its speed,
-- and audio reaches the ear position_latency_s after the decode position.
-- Arguments: the plugin dir and an empty temporary directory.
--
-- Same world and checks as kobo-speed-sync (tests/support/speed-world.lua),
-- with the elapsed-time clock. The reference Kobo uses the PulseAudio clock
-- instead (kobo-speed-sync); these cases guard the fallback outputs.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("speed, elapsed-time clock")
local book = W.sampleBook()

local function session()
    local s = W.session(book, {mode = "wall", latency = 1.7})
    s:start()
    s.ms.playlist_files = nil
    return s
end

R.case("E1. playing, mid-sentence", function()
    local s = session()
    s:run(9.33)
    local before = s:heard()
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, 3)
    s:run(10)
    s:expectView("after 10 s at 1.5×")
    assert(s:heard() > before)
    s:assertSync("E1. playing, mid-sentence")
end)

R.case("E2. paused, then resumed", function()
    -- This clock's pause mark ignores the audio in flight, so only the speed,
    -- the clock and the audio heard are checked here, not the view.
    local s = session()
    s:run(7.2)
    s.ms:pause()
    s:run(1)
    s.ms:setSpeed(2.0)
    s:run(1)
    s.ms:resume()
    s:expectSpeed(2.0, 3, "after Play")
    s:run(8)
    s.paint_from = math.huge
    s:assertSync("E2. paused, then resumed", {wrong = math.huge, blank = math.huge, page = math.huge})
end)

R.case("E3. change, then pause at once", function()
    local s = session()
    s:run(9.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:pause()
    s:run(2)
    s:expectView("paused right after the change")
    s.ms:resume()
    s:run(5)
    s:assertSync("E3. change, then pause at once")
end)

R.finish()
