-- run-host:
-- covers: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/icons/player-bar/*.svg
-- tier: read-along
-- The silent worker exits between completion polls. Pause still reaches the
-- current part's player, and no part should start again before Play.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
local W = T.use("speed-world")
local S = dofile(root .. "/tests/support/start-world.lua").load(root, W)

local function atBoundary(final)
    local book = W.book{
        {path = "/b/a.mp4", cues = {{id = "a1", dur = 2.2, doc = "c1.xhtml", page = 1}}},
        {path = "/b/b.mp4", cues = {{id = "b1", dur = 8, doc = "c2.xhtml", page = 4}}},
    }
    if final then book.part_count = 1 end
    local s = S.session{book = book}
    s:play()
    if final then s.ms.loop_enabled = false end
    s:run(2.30)
    local first = assert(s.streams[1], "first part started")
    W.check(first.process.ended and #s.streams == 1 and s.ms:isPlaying(),
        "the worker has exited and the completion poll has yet to run")
    s:tapPlayer("play")
    W.check(s.ms:isPaused(), "Pause took effect before the poll")
    return s
end

for _, delay in ipairs{0, 0.65} do
    W.case("Play after " .. delay .. " seconds at the boundary", function()
        local s = atBoundary()
        s:run(delay)
        T.check(#s.streams == 1 and s.ms:isPaused(), "Pause holds until Play")
        T.eq(s.engine:getPosition(), 2.2, "the audio clock holds the end of the first part")
        s:tapPlayer("play")
        s:run(1.1)
        T.eq(#s.streams, 2, "Play starts the next part once")
        T.eq(s.streams[2] and s.streams[2].file, s.book.parts[2].path, "Play continues in the next part")
        T.eq(s.streams[2] and s.streams[2].start, 0, "the next part starts at zero")
    end)
end

W.case("Stop at a paused boundary keeps the heard position", function()
    local s = atBoundary()
    s:run(0.65)
    s.app:stopReadAlong()
    s:run(1.1)
    T.eq(#s.streams, 1, "Stop cancels the advance")
    T.eq(s:savedPosition(), "/b/a.mp4 at 2.200, a1", "Stop saves the part that was heard")
end)

W.case("Back replaces the paused end even after release", function()
    local s = atBoundary()
    s.engine:releasePausedPulse()
    s:run(0.65)
    s:tapPlayer("back")
    s:tapPlayer("play")
    s:run(0.65)
    T.eq(#s.streams, 2, "only Play starts audio")
    T.eq(s.streams[2].file, s.book.parts[1].path, "Back stayed in the first part")
    T.eq(s.streams[2].start, 0, "Back changed the mark")
end)

W.case("Last part remains paused until Play finishes the book", function()
    local s = atBoundary(true)
    s:run(0.65)
    T.check(s.ms:isPaused(), "still paused at the end")
    if s.ms:isPaused() then s:tapPlayer("play") end
    s:run(1.1)
    T.eq(#s.streams, 1, "no replay at the end")
    T.eq(s.ms.state, "stopped", "normal completion")
end)
W.case("Pause does not turn a failed worker into a completed part", function()
    for _, failure in ipairs{"headphones", 1} do
        local s = S.session()
        s:play()
        s:run(2.3)
        s:audioFails(failure)
        s:tapPlayer("play")
        s:run(0.65)
        T.eq(#s.streams, 1, "a failure never advances")
        T.eq(s.ms.state, "stopped", "a failure still stops the session")
        T.check(s.messages[1] and s.messages[1]:find("Audio playback failed", 1, true), "failure reported")
    end
end)
for _, delay in ipairs{0, 0.65} do
    W.case("Playback speed at a paused boundary after " .. delay .. " seconds", function()
        local s = atBoundary()
        s:run(delay)
        s.ms:setSpeed(1.5)
        T.check(s.ms:isPaused() and #s.streams == 1, "the speed change leaves playback paused")
        T.eq(s.engine:getPosition(), 2.2, "the end still holds")
        s:tapPlayer("play")
        s:run(1.1)
        T.eq(#s.streams, 2, "Play starts one stream")
        T.eq(s.streams[2].file, s.book.parts[2].path, "Play continues in the next part")
        T.eq(s.streams[2].start, 0, "the next part starts at zero")
        T.eq(s.streams[2].speed, 1.5, "the new speed applies")
    end)
end
T.finish()
