-- run-host:
-- covers: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/icons/player-bar/*.svg
-- tier: read-along
-- A suppressed seek must leave both the player and the saved mark on the stream.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
local W = T.use("speed-world")
local S = dofile(root .. "/tests/support/start-world.lua").load(root, W)

for _, action in ipairs{"Back", "Sentence", "progress pill"} do
    W.case(action .. " near the start", function()
        local s = S.session{form = "bottom"}
        s:play()
        s:run(action == "Sentence" and 2.02 or 1.82)
        local bar, at = s.ms.playback_bar, s.engine:getPosition()
        local duration = s.book.cue_by_id.b1.start_time
        local mark = s.ms._seek_mark
        W.check(at > 1.6 and at < 2.3 and math.abs(s:heard() - at) < 0.05, "playing near the start")
        local update = bar.updateTimeDisplay
        function bar:updateTimeDisplay(pos, ...)
            T.eq(pos, at, "no intermediate jump to the ignored target")
            return update(self, pos, ...)
        end
        if action == "Back" then
            s:tapPlayer("back")
            s:tapPlayer("back")
        elseif action == "Sentence" then
            local delta = s.book.cue_by_id.a2.start_time - at
            W.check(delta > 0 and delta < 0.6, "the next cue is close")
            s.app._page_buttons.choice(s.app, "press").run(bar, {forward = true})
        else
            bar:onSeek(0)
        end
        bar.updateTimeDisplay = update
        T.eq(bar._clock_pos, at, "time matches the audio clock")
        T.eq(bar.progress, math.floor(at / duration * 100), "progress matches the audio clock")
        T.eq(s.ms._seek_mark, mark, "no new seek mark")
        T.check(#s.streams == 1 and not s.streams[1].killed_at, "the first stream continues")
        if action ~= "Sentence" then
            s:tapPlayer("play")
            T.check(s.ms:isPaused(), "Pause holds the stream")
            T.eq(s.engine:getPosition(), at, "Pause keeps the heard time")
        end
        s.app:stopReadAlong()
        T.eq(s:savedPosition(), ("/b/one.mp4 at %.3f, a1"):format(at), "Stop saves the heard place")
    end)
end

W.case("Releasing the progress pill after a poll during the drag", function()
    local s = S.session{form = "bottom"}
    s:play()
    s:run(1.4)
    local player = s.ms.playback_bar
    local bar = player:getTallBar()
    local track = bar.L.track
    local left = bar.dimen.x + track.x
    local y = bar.dimen.y + track.y + math.floor(track.h / 2)
    local function gesture(kind, x)
        assert(player:handleEvent{handler = "onGesture", args = {{ges = kind, pos = {x = x, y = y}}}})
    end

    local middle = left + math.floor(track.w / 2)
    gesture("touch", middle)
    gesture("pan", middle)
    local before = player.progress
    s:run(0.8)
    local at = s.engine:getPosition()
    local duration = s.book.cue_by_id.b1.start_time
    local heard_pct = math.floor(at / duration * 100)
    T.eq(s.ms._last_progress_pct, heard_pct, "the poll sampled the heard progress during the drag")
    T.eq(player.progress, before, "the player kept its old progress during the drag")
    T.check(before < heard_pct, "the heard progress has moved")

    local x = left + math.floor((at - 0.35) / duration * track.w)
    gesture("pan", x)
    T.check(bar._scrubbing and math.abs(bar:_progress() * duration - at) < 0.6,
        "the preview is within the no-op threshold")
    local mark = s.ms._seek_mark
    gesture("pan_release", x)
    T.eq(player._clock_pos, at, "release shows the heard time")
    T.eq(bar:_progress(), heard_pct / 100, "release shows the heard progress before the next poll")
    T.eq(s.ms._seek_mark, mark, "release does not record the ignored seek")
    T.check(#s.streams == 1 and not s.streams[1].killed_at, "release keeps the first stream")
end)

W.case("Back near the start without chapter data", function()
    local s = S.session{form = "bottom"}
    s:play()
    s:run(1.82)
    local at = s.engine:getPosition()
    s.app._smil_overlay_chapters, s.ms.chapters = nil, nil
    s:tapPlayer("back")
    T.eq(s.ms.playback_bar._clock_pos, at, "Back shows the heard time before the next poll")
    T.check(#s.streams == 1 and not s.streams[1].killed_at, "Back keeps the first stream")
end)
T.finish()
