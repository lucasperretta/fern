-- run-host:
-- covers: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/icons/player-bar/*.svg
-- tier: read-along
-- A tap on Skip in one chapter should not briefly display the whole audio part.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
local W = T.use("speed-world")
local S = dofile(root .. "/tests/support/start-world.lua").load(root, W)

W.case("Skip during playback keeps the bottom player's chapter duration and progress", function()
    local s = S.session{form = "bottom"}
    s:play()
    s:run(3.82)
    local bar = s.ms.playback_bar
    local chapter_len = s.book.cue_by_id.b1.start_time
    W.check(bar:isExpanded() and s.ms:isPlaying() and bar._clock_scope == "chapter"
        and math.abs(bar._clock_dur - chapter_len) < 0.01, "a running bottom player with the chapter clock")
    s:tapPlayer("forward")
    local elapsed, duration, progress, text = bar._clock_pos, bar._clock_dur, bar.progress, bar.current_time_str
    local expected = math.floor(elapsed / chapter_len * 100)
    s:run(1.05)
    W.check(math.abs(bar._clock_dur - chapter_len) < 0.01 and bar._clock_scope == "chapter",
        "the position poll has restored the chapter clock")
    T.check(math.abs(duration - chapter_len) < 0.01 and progress == expected,
        ("Skip showed %s and %d%% for %.2f of %.2f s, expected %.2f s and %d%%")
            :format(text, progress, elapsed, duration, chapter_len, expected))
end)
for _, paused in ipairs{false, true} do
    W.case("Moving to another chapter " .. (paused and "paused" or "playing"), function()
        local s = S.session{form = "bottom"}
        s:play()
        s:run(3.82)
        if paused then s:tapPlayer("play") end
        local bar, writes = s.ms.playback_bar, 0
        T.eq(bar.chapter_title, "Chapter One", "initial chapter")
        local update = bar.updateTimeDisplay
        function bar:updateTimeDisplay(pos, dur, force, scope)
            writes = writes + 1
            T.eq(scope, "chapter", "every clock update uses the chapter")
            return update(self, pos, dur, force, scope)
        end
        s.ms:seekToTime(s.book.cue_by_id.b1.start_time + 3, true)
        T.check(writes > 0 and math.abs(bar._clock_pos - 3) < 0.01, "immediate time in the new chapter")
        T.eq(bar.chapter_title, "Chapter Two", "the title changes with the clock")
        T.eq(bar.progress, math.floor(300 / bar._clock_dur), "immediate progress in the new chapter")
    end)
end
W.case("The decoder still reports the old time during a playing seek", function()
    local s = S.session{form = "bottom"}
    s:play()
    s:run(3.82)
    local bar = s.ms.playback_bar
    local old = s.engine:getPosition()
    function s.engine:getPosition() return old end
    s.ms:seekToTime(s.book.cue_by_id.b1.start_time + 3, true)
    T.eq(bar.chapter_title, "Chapter Two", "title at the target")
    T.check(math.abs(bar._clock_pos - 3) < 0.01, "elapsed time at the target")
    T.eq(bar.progress, math.floor(300 / bar._clock_dur), "progress at the target")
end)
T.finish()
