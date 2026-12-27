-- run-host:
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- A skip that lands inside a speed or volume restart keeps narration playing.
-- Speed and volume are baked into the decode pipeline, so a change stops it
-- and restarts it 0.5 s later (tests/kobo-speed-sync.lua). A skip, sentence
-- tap, progress pill or chapter pick in that gap must replace the pending restart
-- with one at the new target, at the current speed and volume; a pause in the
-- gap still holds.
--
-- A chapter jump or Back onto another audio part while narration plays starts
-- that part once, at the target, and turns the page once, to the target. It used
-- to start the part at 0:00 and turn to its first sentence 0.2 s before the seek.
--
-- A start that ends without a sentence of its own takes the last one off the page: until then it stays painted,
-- for the next one to replace.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local check = W.check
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
        if s:audibleSpeed() then break end
        s:run(0.05)
        waited = waited + 0.05
    end
    check(waited < within, ("%s: UI says %s but nothing plays"):format(what, tostring(s.ms.state)))
end

local function expectStartedAt(s, target, what)
    local st = s.engine._sim_stream
    check(st and math.abs(st.start - target) < 0.6,
        ("%s: restarted at %s, want %s"):format(what, tostring(st and st.start), target))
end

for _, gap in ipairs{0.1, 0.3, 0.45} do
    W.case("1. speed change, skip " .. gap .. " s later", function()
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

W.case("2. volume change, skip 0.3 s later", function()
    local s = session()
    s:run(6.4)
    s.ms:setVolume(60)
    s:run(0.3)
    local target = cue("a6").start_time
    s.ms:seekToTime(target)
    expectAudible(s, 1.5, "skip in the volume gap")
    expectStartedAt(s, target, "skip in the volume gap")
    local st = s.engine._sim_stream
    check(math.abs(st.volume - 0.6) < 0.001, "volume heard " .. tostring(st.volume))
    s:run(4)
    s:expectView("4 s after the skip")
end)

W.case("3. skip, second skip 0.3 s later", function()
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

W.case("4. speed change, pause in the gap, skip: stays paused", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.2)
    s.ms:pause()
    s:run(0.1)
    local heard = s:heard()
    s.ms:seekToTime(cue("a6").start_time)
    s:run(2)
    check(not s:audibleSpeed() and s:heard() == heard, "nothing plays while paused")
    s.ms:resume()
    expectAudible(s, 1.5, "Play after the paused skip")
    s:expectSpeed(1.5, 0.5, "Play after the paused skip")
end)

-- Another audio part ----------------------------------------------------------------
-- Start in /b/two.mp4 (pages 7-8), playing, and log every page jump and stream.
local function playingInPartTwo()
    local book = W.sampleBook()
    local s = W.session(book, {start = 2, at = 4})
    local visits = {}
    local goto_fn = s.ms._gotoSmilFragment
    s.ms._gotoSmilFragment = function(self, doc, id, ...)
        visits[#visits + 1] = id
        return goto_fn(self, doc, id, ...)
    end
    s:start()
    s:run(1.5)
    check(s.engine.current_path == "/b/two.mp4" and s.ms.state == s.ms.STATE.PLAYING, "setup: playing part two")
    for k in pairs(visits) do visits[k] = nil end
    s.first_stream = #s.streams + 1
    return s, book, visits
end

local function checkJump(s, book, visits, target_id, label)
    local errs = {}
    local target = book.cue_by_id[target_id]
    for _, id in ipairs(visits) do
        if id ~= target_id then
            errs[#errs + 1] = string.format("page jumped to %s (page %d) before %s (page %d)",
                id, book.cue_by_id[id].page, target_id, target.page)
        end
    end
    local streams = 0
    for i = s.first_stream, #s.streams do
        local st = s.streams[i]
        if st.file == "/b/one.mp4" then
            streams = streams + 1
            if st.heard_from and math.abs(st.heard_from - target.start_time) > 0.05 then
                errs[#errs + 1] = string.format("part one played from %.2f s (target %.2f s)",
                    st.heard_from, target.start_time)
            end
        end
    end
    if streams ~= 1 then errs[#errs + 1] = string.format("%d audio streams started for part one, expected 1", streams) end
    if s.page ~= target.page then errs[#errs + 1] = string.format("view ended on page %d, not %d", s.page, target.page) end
    check(#errs == 0, label .. ":\n    " .. table.concat(errs, "\n    "))
end

W.case("5. Chapter list: pick a chapter in another part while playing", function()
    local s, book, visits = playingInPartTwo()
    local b1 = book.cue_by_id.b1                  -- chapter Two starts in /b/one.mp4 at b1 (page 4)
    s.app._smil_overlay_chapters = {
        {audio_path = "/b/one.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
        {audio_path = "/b/one.mp4", start_time = b1.start_time, text_doc = "c2.xhtml", title = "Two"},
    }
    s.ms:seekToOverlayChapter(2)
    s:run(3)
    checkJump(s, book, visits, "b1", "chapter jump")
end)

W.case("6. Back 30 s across the part boundary while playing", function()
    local s, book, visits = playingInPartTwo()
    -- What _skipOverlayBy resolves a -30 s skip at 5.5 s of part two into.
    local dur = book.by_path["/b/one.mp4"].duration
    local t = dur - 24.5
    local e
    for _, c in ipairs(book.by_path["/b/one.mp4"].timing) do
        if t >= c.start_time and t < c.end_time then e = c end
    end
    -- Aim at the start of that cue so the check above can compare start times.
    s.ms:_seekToOverlayFileTime("/b/one.mp4", e.start_time)
    s:run(3)
    checkJump(s, book, visits, e.fragment_id, "Back")
end)

for _, start in ipairs({
    { "7. A start that only prepares the player", opts = { prepare_only = true }, result = true },
    { "8. A start whose audio cannot be loaded", load = function() return false end, result = false },
}) do
    W.case(start[1], function()
        local s = playingInPartTwo()
        check(s.painted, "a sentence is highlighted while the narration plays")
        local part = s.book.by_path["/b/one.mp4"]
        s.engine.load = start.load -- nil: the engine's own
        local ok = s.ms:start(part.path, part.timing, {}, nil, nil, part.path, 2, start.opts)
        check(ok == start.result and s.ms.state == s.ms.STATE.STOPPED, "nothing plays")
        check(s.painted == nil, "the old part's sentence is gone, got " .. tostring(s.painted))
    end)
end

T.finish()
