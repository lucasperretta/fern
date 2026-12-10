-- run-host: {fork} {tmp}
-- A narration volume change is heard on the reference Kobo's audio path and
-- keeps read-along in sync. The volume is baked into the decode pipeline, so
-- a change restarts it at the audible position, the same way a speed change
-- does (tests/kobo-speed-sync.lua). Arguments: the plugin dir and an empty
-- temporary directory.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("volume sync")
local book = W.sampleBook()

local function session()
    local s = W.session(book)
    s:start()
    s.ms.playlist_files = nil
    return s
end

local function audibleVolume(s)
    local st = s.engine._sim_stream
    if st and s.engine.is_playing and not s.engine.is_paused then return st.volume end
end

local function expectVolume(s, v, within, what)
    local waited = 0
    while waited <= (within or 1.5) do
        local heard = audibleVolume(s)
        if heard and math.abs(heard - v) < 0.001 then return end
        s:run(0.05)
        waited = waited + 0.05
    end
    error(("%s: volume %s not heard (now %s)"):format(what or "volume", v, tostring(audibleVolume(s))))
end

R.case("1. playing, mid-sentence", function()
    local s = session()
    s:run(7.33)
    local restarts = #s.streams
    s.ms:setVolume(60)
    expectVolume(s, 0.6, 1.5, "while playing")
    assert(#s.streams == restarts + 1, "one restart for one change")
    s:run(10)
    s:expectView("10 s after the change")
    s:assertSync("1. playing, mid-sentence")
end)

R.case("2. paused, then resumed", function()
    local s = session()
    s:run(5.2)
    s.ms:pause()
    s:run(1)
    local mark = s:heard()
    s.ms:setVolume(40)
    s:run(1.5)
    assert(s:heard() == mark, "nothing plays while paused")
    s.ms:resume()
    expectVolume(s, 0.4, 1.5, "after Play")
    s:run(8)
    s:expectView("8 s after Play")
    s:assertSync("2. paused, then resumed")
end)

R.finish()
