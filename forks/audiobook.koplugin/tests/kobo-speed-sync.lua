-- run-host:
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Read-along stays in sync through narration speed changes on the reference
-- Kobo's audio path, and on the outputs without a stream clock.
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
-- kobo-speed-request covers the bar's delayed apply.
--
-- Cases E1 to E3 run on the outputs without a stream clock (BlueALSA through
-- aplay): the engine estimates the position from elapsed time and its speed,
-- and audio reaches the ear position_latency_s after the decode position. The
-- reference Kobo does not use them.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local check = W.check
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end

local function session(opts)
    local s = W.session(book, opts)
    s:start()
    s.ms.playlist_files = nil
    return s
end
W.case("1. playing, mid-sentence", function()
    local s = session()
    s:run(7.33)                                  -- inside a3
    local before = s:heard()
    s.ms:setSpeed(1.5)
    check(s.label == 1.5, "the bar shows the new speed at once")
    s:expectSpeed(1.5, 1.5)
    s:run(12)                                    -- through a8, the sentence across pages 2-3
    s:expectView("after 12 s at 1.5×")
    check(s:heard() > before + 12, "the narration moved on")
    check(s.settings.playback_speed == 1.5, "the speed is saved for the next start")
    s:assertSync("1. playing, mid-sentence")
end)

W.case("2. paused, then resumed", function()
    local s = session()
    s:run(5.2)
    s.ms:pause()
    s:run(1)
    local mark = s:heard()
    s.ms:setSpeed(2.0)
    s:run(1.5)
    check(s:heard() == mark, "nothing plays while paused")
    s:expectView("paused after the change")
    s.ms:resume()
    s:expectSpeed(2.0, 1.5, "after Play")
    s:run(8)
    s:expectView("8 s after Play")
    s:assertSync("2. paused, then resumed")
end)

W.case("3. right at a sentence boundary", function()
    local s = session()
    s:runTo(cue("a4").start_time)                 -- a3 just ended, a4 starts now
    s.paint_from = W.now()
    s.ms:setSpeed(1.25)
    s:expectSpeed(1.25, 1.5)
    s:run(6)
    s:expectView("6 s after the change")
    s:assertSync("3. right at a sentence boundary")
end)

W.case("4a. right at a chapter boundary", function()
    local s = session()
    s:runTo(cue("b1").start_time)                 -- chapter Two starts now, on a new page
    s.ms:setSpeed(0.8)
    s:expectSpeed(0.8, 1.5)
    s:run(5)
    s:expectView("in chapter Two")
    s:assertSync("4a. right at a chapter boundary")
end)

W.case("4b. just before a chapter boundary", function()
    local s = session()
    s:runTo(cue("b1").start_time - 0.2)           -- the restart straddles the chapter change
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, 1.5)
    s:run(5)
    s:expectView("in chapter Two")
    s:assertSync("4b. just before a chapter boundary")
end)

W.case("5. just before the next audio part", function()
    local s = session()
    s.ms.playlist_files = {{path = "/b/one.mp4", name = "1"}, {path = "/b/two.mp4", name = "2"}}
    s.ms.current_playlist_idx = 1
    s:runTo(book.by_path["/b/one.mp4"].duration - 0.3)
    s.ms:setSpeed(1.5)
    s:run(1.5)
    check(s.engine.current_path == "/b/two.mp4", "the next part started")
    s:expectSpeed(1.5, 1.5, "in the next part")
    s:run(5)
    s:expectView("in the next part")
    s:assertSync("5. just before the next audio part")
end)

W.case("6. several changes in quick succession", function()
    local s = session()
    s:run(4)
    for _, v in ipairs{1.1, 1.3, 1.5, 2.0} do
        s.ms:setSpeed(v)
        s:run(0.2)
    end
    s:expectSpeed(2.0, 1.5)
    s:run(6)
    s:expectView("after the last change")
    s:assertSync("6. several changes in quick succession")
end)

W.case("7. change, then pause at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:pause()                                 -- inside the pipeline restart
    s:run(2)
    s:expectView("paused right after the change")
    s.ms:resume()
    s:expectSpeed(1.5, 1.5, "after Play")
    s:run(5)
    s:assertSync("7. change, then pause at once")
end)

W.case("8. change, then exit at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    local heard = s:heard()
    s.ms:stop(nil, {drop_chrome = true})         -- closing the book
    s:run(2)
    check(s:heard() == heard and not s.engine._sim_stream, "no audio after exit")
    check(s.settings.playback_speed == 1.5, "the new speed is saved for the next start")
    check(#W.timers() == 0, #W.timers() .. " timer(s) left running after exit")
    s:assertSync("8. change, then exit at once")
end)

W.case("9. change, then a book change at once", function()
    local s = session()
    s:run(6.4)
    s.ms:setSpeed(1.5)
    s:run(0.1)
    s.ms:stop(nil, {drop_chrome = true})
    local other = s:openBook("/c/other.mp4")
    check(s.ms:start(other.path, other.timing, {}, nil, nil, other.path))
    local first = #s.streams
    s:run(2)
    check(s.streams[first].file == other.path and #s.streams == first,
        "one start for the new book and no late restart from the old one")
    s:expectSpeed(1.5, 0.1, "the new book")
    s:run(5)
    s:expectView("in the new book")
    s:assertSync("9. change, then a book change at once")
end)

-- The elapsed-time clock ------------------------------------------------------------
local function elapsedSession()
    local s = W.session(book, {mode = "wall", latency = 1.7})
    s:start()
    s.ms.playlist_files = nil
    return s
end

W.case("E1. playing, mid-sentence", function()
    local s = elapsedSession()
    s:run(9.33)
    local before = s:heard()
    s.ms:setSpeed(1.5)
    s:expectSpeed(1.5, 3)
    s:run(10)
    s:expectView("after 10 s at 1.5×")
    check(s:heard() > before, "the narration moved on")
    s:assertSync("E1. playing, mid-sentence")
end)

W.case("E2. paused, then resumed", function()
    -- This clock's pause mark ignores the audio in flight, so only the speed,
    -- the clock and the audio heard are checked here, not the view.
    local s = elapsedSession()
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

W.case("E3. change, then pause at once", function()
    local s = elapsedSession()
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

T.finish()
