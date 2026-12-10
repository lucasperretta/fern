-- run-host: {fork} {tmp}
-- A skip that lands inside a speed or volume restart keeps narration playing.
-- Speed and volume are baked into the decode pipeline, so a change stops it
-- and restarts it 0.5 s later (tests/kobo-speed-sync.lua). A skip, sentence
-- tap, scrubber or chapter pick in that gap must replace the pending restart
-- with one at the new target, at the current speed and volume; a pause in the
-- gap still holds. Arguments: the plugin dir and an empty temporary directory.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("restart gap seek")
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end

local function session()
    local s = W.session(book)
    s:start()
    s.ms.playlist_files = nil
    return s
end

-- Narration must be heard within `within` seconds while the UI says playing.
local function expectAudible(s, within, what)
    local waited = 0
    while waited < within do
        if s:audibleSpeed() then return end
        s:run(0.05)
        waited = waited + 0.05
    end
    error(("%s: UI says %s but nothing plays"):format(what, tostring(s.ms.state)), 0)
end

local function expectStartedAt(s, target, what)
    local st = s.engine._sim_stream
    assert(st and math.abs(st.start - target) < 0.6,
        ("%s: restarted at %s, want %s"):format(what, tostring(st and st.start), target))
end

for _, gap in ipairs{0.1, 0.3, 0.45} do
    R.case("1. speed change, skip " .. gap .. " s later", function()
        local s = session()
        s:run(6.4)
        s.ms:setSpeed(1.5)
        s:run(gap)
        local target = cue("a6").start_time
        s.ms:seekToTime(target)
        expectAudible(s, 1.5, "skip in the speed gap")
        expectStartedAt(s, target, "skip in the speed gap")
        s:expectSpeed(1.5, 0.5, "skip in the speed gap")
        s:run(4)
        s:expectView("4 s after the skip")
    end)
end

R.case("2. volume change, skip 0.3 s later", function()
    local s = session()
    s:run(6.4)
    s.ms:setVolume(60)
    s:run(0.3)
    local target = cue("a6").start_time
    s.ms:seekToTime(target)
    expectAudible(s, 1.5, "skip in the volume gap")
    expectStartedAt(s, target, "skip in the volume gap")
    local st = s.engine._sim_stream
    assert(math.abs(st.volume - 0.6) < 0.001, "volume heard " .. tostring(st.volume))
    s:run(4)
    s:expectView("4 s after the skip")
end)

R.case("3. skip, second skip 0.3 s later", function()
    local s = session()
    s:run(6.4)
    s.ms:seekToTime(cue("a5").start_time)
    s:run(0.3)
    local target = cue("a6").start_time
    s.ms:seekToTime(target)
    expectAudible(s, 1.5, "second skip in the first skip's gap")
    expectStartedAt(s, target, "second skip")
    s:run(4)
    s:expectView("4 s after the second skip")
end)

R.case("4. speed change, pause in the gap, skip: stays paused", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.2)
    s.ms:pause()
    s:run(0.1)
    local heard = s:heard()
    s.ms:seekToTime(cue("a6").start_time)
    s:run(2)
    assert(not s:audibleSpeed() and s:heard() == heard, "nothing plays while paused")
    s.ms:resume()
    expectAudible(s, 1.5, "Play after the paused skip")
    s:expectSpeed(1.5, 0.5, "Play after the paused skip")
end)

R.finish()
