-- Bug hunt reproduction (pass 4, read-along N3): with a sync offset set (mini bar - / +,
-- or the "Overlay sync offset" menu), the sync tick maps the clock to a cue with the
-- offset applied, but pause, paused seeks and resume map the raw clock. The highlight
-- steps forward on pause and back one cue after Play.
--   mediasync.lua:2084-2089  tick: _updateHighlightAtTime(pos - latency - offset)
--   mediasync.lua:1442-1447  pause(): _findSentenceAtTime(pos), raw
--   mediasync.lua:1633       _reconcilePausedMark (paused seek): raw
--   mediasync.lua:1508-1512  resume(): raw
-- The real MediaEngine and MediaSync run on the fork's speed-world virtual clock (Pulse
-- clock, no latency), offset +0.5 s.
-- Run: luajit tests/bug-hunt/pass4-sync-offset-paused.lua <audiobook fork> <empty temp dir>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir"):gsub("/?$", "/")
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("pass 4 · sync offset on paused paths")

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
    if #back > 0 then
        error(string.format("%s: highlight stepped back (%s); paint order %s", label,
            table.concat(back, ", "), table.concat(seq, " ")), 0)
    end
end

R.case("Pause within the offset after a cue boundary, then Play", function()
    local s, book = session()
    local a2 = book.cue_by_id.a2
    s:runTo(a2.start_time + 0.2)                  -- raw clock in a2; offset clock still in a1
    s:run(0.05)
    assert(s.painted == "a1", "setup: the tick shows a1 with the offset, got " .. tostring(s.painted))
    s.ms:pause()
    s:run(0.3)
    local on_pause = s.painted
    s.ms:resume()
    s:run(1.5)
    if on_pause ~= "a1" then
        noStepBack(s, string.format("pause moved the highlight from a1 to %s", tostring(on_pause)))
    end
    noStepBack(s, "pause then Play")
end)

R.case("Paused chapter or Back jump to a cue start, then Play", function()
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

R.finish()
