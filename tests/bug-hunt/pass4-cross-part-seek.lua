-- Bug hunt reproduction (pass 4, read-along N2): a chapter jump or skip onto another
-- audio part while narration plays first starts the new part at 0:00 and turns the page
-- to the part's first sentence, then seeks ~0.2 s later and turns the page again.
--   mediasync.lua:3745-3776  _seekToOverlayFileTime, playing branch: _playAudioFile with no
--                            position, then scheduleIn(0.2, seekToTime(local_time))
--   main.lua:3011-3020       _playAudioFile SMIL branch: start_position = paused_at (nil)
--   mediasync.lua:833-840    start(): resume_pos = engine._seek_offset, which load() reset to 0
--   mediasync.lua:2238-2258  the tick maps clock 0 to cue 1 and jumps the page there
-- The real MediaEngine and MediaSync run on the fork's speed-world virtual clock (Pulse
-- clock, Kobo: the Kindle A2DP bridge calls back at once). The session's _playAudioFile
-- stand-in calls MediaSync:start with no position, as main.lua's SMIL branch does.
-- Run: luajit tests/bug-hunt/pass4-cross-part-seek.lua <audiobook fork> <empty temp dir>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir"):gsub("/?$", "/")
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("pass 4 · cross-part seek while playing")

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
    assert(s.engine.current_path == "/b/two.mp4" and s.ms.state == s.ms.STATE.PLAYING, "setup: playing part two")
    for k in pairs(visits) do visits[k] = nil end
    s.first_stream = #s.streams + 1
    return s, book, visits
end

local function check(s, book, visits, target_id, label)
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
    if #errs > 0 then error(label .. ":\n    " .. table.concat(errs, "\n    "), 0) end
end

R.case("Chapter list: pick a chapter in another part while playing", function()
    local s, book, visits = playingInPartTwo()
    local b1 = book.cue_by_id.b1                  -- chapter Two starts in /b/one.mp4 at b1 (page 4)
    s.app._smil_overlay_chapters = {
        {audio_path = "/b/one.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
        {audio_path = "/b/one.mp4", start_time = b1.start_time, text_doc = "c2.xhtml", title = "Two"},
    }
    s.ms:seekToOverlayChapter(2)
    s:run(3)
    check(s, book, visits, "b1", "chapter jump")
end)

R.case("Skip back 30 s across the part boundary while playing", function()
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
    check(s, book, visits, e.fragment_id, "skip back")
end)

R.finish()
