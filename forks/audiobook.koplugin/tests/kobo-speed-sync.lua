-- run-host: {fork} {tmp}
-- Read-along stays in sync through narration speed changes on the reference
-- Kobo's audio path. Arguments: the plugin dir and an empty temporary directory.
--
-- Every case runs the real MediaEngine and MediaSync on a virtual clock with
-- a simulated PulseAudio output (tests/support/speed-world.lua). A speed
-- change goes through the bar's on_speed, MediaSync:setSpeed: the path every
-- speed control reaches once its delay is over (button, dial, chips, panel).
-- After each change the case checks, every 10 ms, that:
--   - the new speed is what the listener hears (within 1.5 s);
--   - the engine clock matches the audio heard (no drift);
--   - the highlighted sentence is the one being heard and only moves
--     forward; the page is the sentence's page, including the automatic
--     turn inside a sentence that spans two pages;
--   - no audio is replayed or skipped across the pipeline restart, and none
--     plays while paused or after exit.
-- kobo-speed-request covers the bar's delayed apply; kobo-speed-elapsed the
-- other Kobo outputs, whose clock is estimated from elapsed time.
--
-- Every case runs twice: with the restart player, and with the live-speed
-- player (setting live_speed_player), where the simulated ffmpeg keeps a
-- decoder lead and takes timed tempo commands. There a change while playing
-- must not restart the stream, and is heard after about the engine's lead.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("speed sync")
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end

local LIVE = false
local function session(opts)
    opts = opts or {}
    if LIVE then
        opts.settings = opts.settings or {}
        opts.settings.live_speed_player = true
    end
    local s = W.session(book, opts)
    s:start()
    s.ms.playlist_files = nil
    return s
end
-- Seconds until a change while playing is heard.
local function heardWithin() return LIVE and 2.0 or 1.5 end
-- Live: a change while playing restarts nothing.
local function noRestart(s, spawned, what)
    if not LIVE then return end
    if #s.streams ~= spawned then
        s.violate(string.format("%s: %d restart(s) for a change while playing, want none", what, #s.streams - spawned))
    end
    local ctl = s.engine._speed_ctl
    if not (s.engine._sim_stream and s.engine._sim_stream.live and ctl and ctl.sent > 0) then
        s.violate(what .. ": the change did not go through the live player")
    end
end
local function case(name, fn)
    R.case((LIVE and "live " or "") .. name, fn)
end

local function cases()

case("1. playing, mid-sentence", function()
    local s = session()
    s:run(7.33)                                  -- inside a3
    local before = s:heard()
    local spawned = #s.streams
    s.ms:setSpeed(1.5)
    assert(s.label == 1.5, "the bar shows the new speed at once")
    s:expectSpeed(1.5, heardWithin())
    s:run(12)
    noRestart(s, spawned, "mid-sentence")                                    -- through a8, the sentence across pages 2-3
    s:expectView("after 12 s at 1.5×")
    assert(s:heard() > before + 12, "the narration moved on")
    assert(s.settings.playback_speed == 1.5, "the speed is saved for the next start")
    s:assertSync("1. playing, mid-sentence")
end)

case("2. paused, then resumed", function()
    local s = session()
    s:run(5.2)
    s.ms:pause()
    s:run(1)
    local mark = s:heard()
    s.ms:setSpeed(2.0)
    s:run(1.5)
    assert(s:heard() == mark, "nothing plays while paused")
    s:expectView("paused after the change")
    s.ms:resume()
    s:expectSpeed(2.0, 1.5, "after Play")
    s:run(8)
    s:expectView("8 s after Play")
    s:assertSync("2. paused, then resumed")
end)

case("3. right at a sentence boundary", function()
    local s = session()
    s:runTo(cue("a4").start_time)                 -- a3 just ended, a4 starts now
    s.paint_from = W.now()
    local spawned = #s.streams
    s.ms:setSpeed(1.25)
    s:expectSpeed(1.25, heardWithin())
    noRestart(s, spawned, "at a sentence boundary")
    s:run(6)
    s:expectView("6 s after the change")
    s:assertSync("3. right at a sentence boundary")
end)

case("4a. right at a chapter boundary", function()
    local s = session()
    s:runTo(cue("b1").start_time)                 -- chapter Two starts now, on a new page
    local spawned = #s.streams
    s.ms:setSpeed(0.8)
    s:expectSpeed(0.8, heardWithin())
    noRestart(s, spawned, "at a chapter boundary")
    s:run(5)
    s:expectView("in chapter Two")
    s:assertSync("4a. right at a chapter boundary")
end)

case("4b. just before a chapter boundary", function()
    local s = session()
    s:runTo(cue("b1").start_time - 0.2)           -- the restart straddles the chapter change
    local spawned = #s.streams
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, heardWithin())
    noRestart(s, spawned, "before a chapter boundary")
    s:run(5)
    s:expectView("in chapter Two")
    s:assertSync("4b. just before a chapter boundary")
end)

case("5. just before the next audio part", function()
    local s = session()
    s.ms.playlist_files = {{path = "/b/one.mp4", name = "1"}, {path = "/b/two.mp4", name = "2"}}
    s.ms.current_playlist_idx = 1
    s:runTo(book.by_path["/b/one.mp4"].duration - 0.3)
    s.ms:setSpeed(1.5)
    s:run(1.5)
    assert(s.engine.current_path == "/b/two.mp4", "the next part started")
    s:expectSpeed(1.5, 1.5, "in the next part")
    s:run(5)
    s:expectView("in the next part")
    s:assertSync("5. just before the next audio part")
end)

case("6. several changes in quick succession", function()
    local s = session()
    s:run(4)
    local spawned = #s.streams
    for _, v in ipairs{1.1, 1.3, 1.5, 2.0} do
        s.ms:setSpeed(v)
        s:run(0.2)
    end
    s:expectSpeed(2.0, heardWithin())
    noRestart(s, spawned, "quick changes")
    s:run(6)
    s:expectView("after the last change")
    s:assertSync("6. several changes in quick succession")
end)

case("7. change, then pause at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:pause()                                 -- inside the pipeline restart
    s:run(2)
    s:expectView("paused right after the change")
    s.ms:resume()
    s:expectSpeed(1.5, heardWithin(), "after Play")
    s:run(5)
    s:assertSync("7. change, then pause at once")
end)

case("8. change, then exit at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    local heard = s:heard()
    s.ms:stop(nil, {drop_chrome = true})         -- closing the book
    s:run(2)
    assert(s:heard() == heard and not s.engine._sim_stream, "no audio after exit")
    assert(s.settings.playback_speed == 1.5, "the new speed is saved for the next start")
    assert(#W.timers() == 0, #W.timers() .. " timer(s) left running after exit")
    s:assertSync("8. change, then exit at once")
end)

case("9. change, then a book change at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:stop(nil, {drop_chrome = true})
    local other = s:openBook("/c/other.mp4")
    assert(s.ms:start(other.path, other.timing, {}, nil, nil, other.path))
    local first = #s.streams
    s:run(2)
    assert(s.streams[first].file == other.path and #s.streams == first,
        "one start for the new book and no late restart from the old one")
    s:expectSpeed(1.5, 0.1, "the new book")
    s:run(5)
    s:expectView("in the new book")
    s:assertSync("9. change, then a book change at once")
end)

end

for _, live in ipairs{false, true} do
    LIVE = live
    cases()
end

R.finish()
