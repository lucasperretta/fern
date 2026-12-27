-- run-host:
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- With a sync offset set (the mini player's - and +, or the "Overlay sync offset" menu), pausing, jumping while
-- paused and Play show the same sentence as the sync tick. The tick maps the clock to a cue with the offset
-- applied; the others once mapped the raw clock, so the highlight stepped forward on pause and back after Play:
--   mediasync.lua:2084-2089  tick: _updateHighlightAtTime(pos - latency - offset)
--   mediasync.lua:1442-1447  pause(): _findSentenceAtTime(pos), raw
--   mediasync.lua:1633       _reconcilePausedMark (paused seek): raw
--   mediasync.lua:1508-1512  resume(): raw
-- The real MediaEngine and MediaSync run on the fork's speed-world virtual clock (Pulse
-- clock, no latency), offset +0.5 s.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local check, case = W.check, W.case

local OFFSET = 0.5

local function session()
    local book = W.sampleBook()
    local s = W.session(book, {settings = {smil_sync_offset_ms = OFFSET * 1000}})
    s:start()
    return s, book
end

-- The highlight must never step back to an earlier cue.
local function noStepBack(s, label)
    local back = {}
    for i = 2, #s.paint_log do
        local a, b = s.paint_log[i - 1], s.paint_log[i]
        if b.order < a.order then
            back[#back + 1] = string.format("%s -> %s at t=%.2f", a.id, b.id, b.t)
        end
    end
    local seq = {}
    for _, p in ipairs(s.paint_log) do seq[#seq + 1] = p.id end
    check(#back == 0, string.format("%s: highlight stepped back (%s); paint order %s", label,
        table.concat(back, ", "), table.concat(seq, " ")))
end

case("Pause within the offset after a cue boundary, then Play", function()
    local s, book = session()
    local a2 = book.cue_by_id.a2
    s:runTo(a2.start_time + 0.2)                  -- raw clock in a2; offset clock still in a1
    s:run(0.05)
    check(s.painted == "a1", "setup: the tick shows a1 with the offset, got " .. tostring(s.painted))
    s.ms:pause()
    s:run(0.3)
    local on_pause = s.painted
    s.ms:resume()
    s:run(1.5)
    check(on_pause == "a1", "pause moved the highlight from a1 to " .. tostring(on_pause))
    noStepBack(s, "pause then Play")
end)

case("Paused chapter or Back jump to a cue start, then Play", function()
    local s, book = session()
    local a5 = book.cue_by_id.a5
    s:runTo(book.cue_by_id.a2.start_time + 1)
    s:run(0.6)
    s.ms:pause()
    s:run(0.3)
    s.ms:seekToTime(a5.start_time)                -- chapter starts and skips land on cue starts
    s:run(0.3)
    s.ms:resume()
    s:run(1.5)
    noStepBack(s, "paused jump then Play")
end)

-- Review of the M2 fix (4.4): a jump lands exactly on a cue start, so looking
-- the mark up at start - offset showed the cue before the target.
local PageButtons = dofile(T.plugin() .. "/pagebuttons.lua")
local function painted(s) return tostring(s.painted) end
-- The sentence the paused mark points at (painted only when it is on screen).
local function marked(s)
    local e = s.ms.timing_data[s.ms._current_sentence_idx]
    return e and e.fragment_id or "none"
end

case("Paused sentence steps show the target sentence", function()
    local s, book = session()
    s.app.media_sync = s.ms
    s:runTo(book.cue_by_id.a2.start_time + 1)
    s:run(0.6)
    s.ms:pause()
    s:run(0.3)
    local seen = {}
    for _, want in ipairs({"a3", "a4", "a5"}) do
        PageButtons.stepSentence({plugin = s.app}, true)
        s:run(0.3)
        seen[#seen + 1] = marked(s)
        check(marked(s) == want, string.format("step to %s at %.2f marked %s (steps so far: %s)", want,
            book.cue_by_id[want].start_time, marked(s), table.concat(seen, " ")))
    end
    PageButtons.stepSentence({plugin = s.app}, false)
    s:run(0.3)
    check(marked(s) == "a4", "a step back to a4 marked " .. marked(s))
    s.ms:resume()
    s:run(1.5)
    noStepBack(s, "paused steps then Play")
end)

case("Paused chapter jump shows the chapter's first sentence", function()
    local s, book = session()
    s:runTo(book.cue_by_id.a2.start_time + 1)
    s:run(0.6)
    s.ms:pause()
    s:run(0.3)
    s.ms:seekToTime(book.cue_by_id.a7.start_time)
    s:run(0.3)
    check(marked(s) == "a7", "the paused mark is on " .. marked(s))
end)

case("Playing jump never shows the cue before the target", function()
    local s, book = session()
    s:runTo(book.cue_by_id.a2.start_time + 1)
    s:run(0.6)
    local from = #s.paint_log
    s.ms:seekToTime(book.cue_by_id.a5.start_time)
    s:run(1.5)
    for i = from + 1, #s.paint_log do
        check(s.paint_log[i].id ~= "a4", string.format("showed a4 at t=%.2f after the jump to a5",
            s.paint_log[i].t))
    end
    check(s.painted == "a5", "after the jump the highlight is " .. painted(s))
end)

-- Review of the 4.4 fixes (pass 2): a playing jump onto another part started
-- the part at the target with no mark, so the tick showed the cue before it.
case("Playing jump onto another part never shows the cue before the target", function()
    local book = W.sampleBook()
    local s = W.session(book, {start = 2, at = 4, settings = {smil_sync_offset_ms = OFFSET * 1000}})
    s:start()
    s:run(1.5)
    check(s.engine.current_path == "/b/two.mp4", "setup: playing part two")
    local from = #s.paint_log
    s.ms:_seekToOverlayFileTime("/b/one.mp4", book.cue_by_id.b1.start_time)
    s:run(1.5)
    local seq = {}
    for i = from + 1, #s.paint_log do seq[#seq + 1] = s.paint_log[i].id end
    check(seq[1] == "b1", "after the jump to b1 the highlight showed " .. table.concat(seq, " "))
end)

-- resyncAfterRelayout (rotation while playing) looked the cue up at
-- pos - offset itself and ignored a jump's mark.
case("A relayout right after a playing jump keeps the target cue", function()
    local s, book = session()
    s:runTo(book.cue_by_id.a2.start_time + 1)
    s:run(0.6)
    s.ms:seekToTime(book.cue_by_id.a5.start_time)
    s:run(0.1)
    local from = #s.paint_log
    s.ms:resyncAfterRelayout()
    s:run(0.1)
    for i = from + 1, #s.paint_log do
        check(s.paint_log[i].id ~= "a4", "the relayout showed a4 after the jump to a5")
    end
    check(s.painted == "a5", "after the relayout the highlight is " .. painted(s))
end)

case("Paused offset change keeps the mark until Play", function()
    local s, book = session()
    local ms = s.ms
    ms._startPositionPoller, ms._refreshPlaybackTimeUi, ms._refreshPlaybackBarTitles = nil, nil, nil
    ms:_startPositionPoller(ms._chain_generation)
    local t, d
    function s.bar:updateTimeDisplay(pos, dur) t, d = pos, dur end
    s:runTo(book.cue_by_id.a2.start_time + 0.2)
    ms:pause()
    local frozen = s.engine:getPosition()
    s.settings.smil_sync_offset_ms = 0
    s:run(2)
    check(not ms._position_timer and t == frozen and s.painted == "a1", "no idle poll or highlight move")
    -- A duration supplied with a refresh (as when loading ends) still
    -- reaches the player, even though no more clock ticks are due.
    s.engine.current_duration = 120
    ms:_refreshPlaybackTimeUi()
    check(t == frozen and d == 120 and not ms._position_timer, "duration refresh at the held mark")
    ms:resume()
    s:run(0.1)
    check(s.painted == "a2" and ms._position_timer, "Play uses the new offset")
end)

T.finish()
