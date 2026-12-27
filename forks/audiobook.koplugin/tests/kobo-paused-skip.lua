-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Back, Skip, the progress pill and a chapter pick while narration is paused.
--  1. Paused Back/Skip moves the clock without a sync tick; Return to
--     narration must land on the cue at the new mark, not the old one.
--  2. A paused Back/Skip whose target is in another audio part of the same
--     chapter switches parts without starting audio; Play then starts the
--     new part at the target.
--  3. Any seek while paused inside one part (Back/Skip, progress pill,
--     chapter pick) reconciles the screen with the new mark at once: cue, highlight
--     and Return to narration follow the mark, not the pre-seek cue. Nothing
--     navigates. Play then follows the mark unless the reader browsed away.
--  4. A paused Skip or chapter pick into another audio part shows the new
--     mark too: time, chapter title, highlight or Return. No audio starts.
--  5. Two paused jumps in a row, at least one into another audio part (two
--     chapter picks, Skip twice, Skip then Back) still leave the view behind
--     the mark as one jump does: Play turns to the mark.
--  6. With page-follow off, Play after a paused jump off the page keeps
--     the view and Return to narration.
--  7. Next and previous chapter count a chapter once, also when its recording is in two parts.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local function noop() end
local k = T.koreader{ width = 100, height = 120 }
local timers = {}
local UI = k.ui.manager
function UI:scheduleIn(_, fn) timers[#timers + 1] = fn end
function UI:nextTick(fn) fn() end
UI.tickAfterNext = UI.nextTick
local function runTimers()
    local list = timers
    timers = {}
    for _, fn in ipairs(list) do pcall(fn) end
end
T.module("ui/widget/infomessage", {})
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn = function() end -- the plugin's log
local Audiobook = dofile(T.plugin() .. "/main.lua")
local MediaSync = dofile(T.plugin() .. "/mediasync.lua")

-- The narration engine by the real one's rules (mediaengine.lua): a paused seek releases the stream and keeps
-- the mark, and Play then starts a stream at _seek_offset. Paused at `position`, 300 s long.
local function newEngine(path, position)
    local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo", current_path = path, current_duration = 300,
        is_playing = true, is_paused = true, _paused_position = position, _clock = position, _pulse_clock = {},
        plays = 0, seeks = 0, setVolume = noop}
    function engine:getPosition()
        if not self.is_playing then
            return math.max(0, tonumber(self._paused_position) or tonumber(self._seek_offset) or 0)
        end
        if self.is_paused and self._paused_position ~= nil then return self._paused_position end
        return self._clock
    end
    function engine:getDuration() return self.current_duration end
    function engine:load(p)
        self.current_path, self.is_playing, self.is_paused, self._seek_offset, self._clock = p, false, false, 0, 0
        return true
    end
    function engine:stop()
        if self._pulse_clock or self._pulse_seek_paused then self._paused_position = nil end
        self._pulse_clock, self._pulse_seek_paused, self.is_playing, self.is_paused = nil, nil, false, false
    end
    function engine:seek(s)
        self.seeks, self._seek_offset = self.seeks + 1, s
        if self.is_paused then
            self._paused_position, self._pulse_clock, self._pulse_seek_paused = s, nil, true
        else self._clock = s end
        return true
    end
    function engine:play(on_complete, on_fail)
        self.plays = self.plays + 1
        self._on_complete, self._on_fail, self._clock = on_complete, on_fail, self._seek_offset or 0
        self.is_playing, self.is_paused, self._pulse_seek_paused, self._paused_position = true, false, nil, nil
        self._pulse_clock = {}
        return true
    end
    function engine:pause() self.is_paused = true end
    function engine:resume()
        if not (self.is_playing and self.is_paused) then return end
        if self._pulse_seek_paused then return self:play(self._on_complete, self._on_fail) end
        self.is_paused, self._paused_position = false, nil
    end
    return engine
end

-- 1. Return to narration after a paused skip ---------------------------------
do
    local page, painted = 3, nil
    local pages = {a = 1, b = 1, c = 2, d = 3}
    local doc = {getCurrentPage = function() return page end, getCurrentPos = function() return page * 100 end}
    local app = setmetatable({ui = {rolling = {}, document = doc}, _init_ok = true,
        getSetting = function(_, _, fallback) return fallback end,
        _hideReturnToReadAloudButton = noop, _showReturnToReadAloudButton = noop}, {__index = Audiobook})
    local hm = {highlightSentence = function(_, s) painted = s.fragment_id; return true end,
        _boxesMatchCurrentView = function() return true end, clearHighlights = noop}
    local engine = newEngine(nil, 1)            -- paused Back: the clock is in cue a (page 1)
    local ms = MediaSync:new{plugin = app, media_engine = engine, highlight_manager = hm}
    app.media_sync = ms
    ms.overlay_mode = true
    ms.timing_data = {}
    for i, id in ipairs({"a", "b", "c", "d"}) do
        ms.timing_data[i] = {start_time = (i - 1) * 4, end_time = i * 4, text = "t" .. i, fragment_id = id}
    end
    ms._gotoSmilFragment = function(_, _, id) page = pages[id]; return true end
    ms._withAutoPageTurn = function(_, fn, ...) return fn(...) end
    ms._current_sentence_idx = 4           -- narration on cue d (page 3)
    ms.state = ms.STATE.PAUSED
    page = 2                               -- the reader browses to page 2
    app._readaloud_browsing_away = true
    check(ms:returnToNarration())
    runTimers()
    check(page == 1, "paused Return landed on page " .. page .. ", want the cue at the paused mark (page 1)")
    check(ms._current_sentence_idx == 1 and painted == "a", "paused Return must repaint the cue at the mark")
    -- Playing: the sync tick owns the cue index; Return keeps using it.
    engine.is_paused = false
    ms.state, page, ms._current_sentence_idx = ms.STATE.PLAYING, 2, 3
    check(ms:returnToNarration())
    check(page == 2 and ms._current_sentence_idx == 3, "playing Return must keep the ticked cue")
    timers = {}
end

-- 2. Paused skip across audio parts ------------------------------------------
do
    local engine = newEngine("/a/part1.mp4", 290)
    local t1 = {{start_time = 0, end_time = 300, text = "x", fragment_id = "a", text_doc = "c1.xhtml", audio_path = "/a/part1.mp4"}}
    local t2 = {{start_time = 0, end_time = 300, text = "y", fragment_id = "b", text_doc = "c1.xhtml", audio_path = "/a/part2.mp4"}}
    local app = setmetatable({ui = {rolling = {}, document = {}}, _init_ok = true,
        getSetting = function(_, _, fallback) return fallback end,
        _smil_parser = {partReady = function() return true end},
        _smil_by_file = {["/a/part1.mp4"] = {timing = t1, chapters = {}}, ["/a/part2.mp4"] = {timing = t2, chapters = {}}},
        _smil_overlay_chapters = {
            {audio_path = "/a/part1.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
            {audio_path = "/a/part2.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"}},
        _ensureBtMediaControl = noop, _hideReturnToReadAloudButton = noop, _showReturnToReadAloudButton = noop,
    }, {__index = Audiobook})
    local ms = MediaSync:new{plugin = app, media_engine = engine,
        highlight_manager = {clearHighlights = noop, highlightSentence = function() return true end}}
    app.media_sync = ms
    for _, name in ipairs{"showPlaybackBar", "_reserveMiniBarSpace", "_refreshPlaybackTimeUi", "_startSyncLoop",
            "_startPositionPoller", "_publishPlayState", "_cacheResolvedXPointer", "_followSentenceAcrossPages",
            "_refreshPlaybackBarTitles", "refreshCueForView", "_updateHighlightAtTime"} do
        ms[name] = noop
    end
    ms.overlay_mode, ms.timing_data, ms._total_sentences = true, t1, 1
    ms.playlist_files = {{path = "/a/part1.mp4", name = "1"}, {path = "/a/part2.mp4", name = "2"}}
    ms.current_playlist_idx = 1
    ms.state = ms.STATE.PAUSED
    ms:skipForward(30)                     -- headphone / corner Skip: 290 + 30 → part 2 at 20 s
    runTimers()
    check(engine.current_path == "/a/part2.mp4", "the skip must switch to the next part")
    check(ms.state == ms.STATE.PAUSED and engine.plays == 0, "a paused skip across parts must not start audio")
    check(engine:getPosition() == 20, "paused part must hold the target, got " .. tostring(engine:getPosition()))
    check(ms.timing_data == t2, "the new part's cues must be installed")
    ms:resume()
    check(ms.state == ms.STATE.PLAYING and engine.plays == 1, "Play after the paused switch must start the new part")
    check(engine._clock == 20, "Play must start at the target, got " .. tostring(engine._clock))
    -- Playing: a skip across parts starts the part at the target (no
    -- start at 0:00 and seek after the switch).
    local seeks_before = engine.seeks
    ms:skipBack(30)                        -- 20 - 30 → part 1 at 290
    runTimers()
    check(engine.current_path == "/a/part1.mp4" and ms.state == ms.STATE.PLAYING and engine.plays == 2)
    check(engine._clock == 290, "playing cross-part skip starts at the target, got " .. tostring(engine._clock))
    check(engine.seeks == seeks_before, "no seek after the switch")
end

-- Shared by 3 to 7: a page model where each cue lives on one page, a
-- highlighter that only paints cues on the visible page, and a bar that
-- records what it was told to show.
local function world(pageOf, first_page)
    local w = {page = first_page, painted = nil, gotos = {}, hint = false, hints = 0, title = nil, time = nil}
    w.hm = {
        clearHighlights = function() w.painted = nil end,
        highlightSentence = function(_, s)
            if pageOf(s.fragment_id) == w.page then w.painted = s.fragment_id; return true end
            w.painted = nil
            return false
        end,
        _boxesMatchCurrentView = function() return w.painted ~= nil and pageOf(w.painted) == w.page end,
    }
    w.bar = {isVisible = function() return true end, setPlaying = noop, updateProgress = noop,
        updateTimeDisplay = function(_, pos, dur) w.time = {pos, dur} end,
        updateChapterTitle = function(_, title) w.title = title end,
        setReturnHint = function(_, on)
            if on ~= w.hint then w.hints = w.hints + 1 end
            w.hint = on
        end}
    w.doc = {getCurrentPage = function() return w.page end, getCurrentPos = function() return w.page * 100 end}
    function w.attach(ms)
        ms.playback_bar = w.bar
        ms._gotoSmilFragment = function(_, _, id) w.gotos[#w.gotos + 1] = id; w.page = pageOf(id); return true end
        ms._withAutoPageTurn = function(_, fn, ...) return fn(...) end
        for _, name in ipairs{"_startSyncLoop", "_startPositionPoller", "_cacheResolvedXPointer",
                "_followSentenceAcrossPages", "_reserveMiniBarSpace", "showPlaybackBar"} do
            ms[name] = noop
        end
    end
    return w
end

-- 3. Paused seeks inside one part --------------------------------------------
do
    -- One part, two chapters of 30 s: cues f1-f3 on page 10, f4-f6 on page 11;
    -- page 12 holds no cue of this part.
    local function pageOf(id) return tonumber(id:sub(2)) <= 3 and 10 or 11 end
    local path = "/a/p.mp4"
    local function setup(clock, page)
        timers = {}
        local w = world(pageOf, page)
        local engine = newEngine(path, clock)
        engine.current_duration = 60
        w.engine = engine
        local t = {}
        for i = 1, 6 do
            t[i] = {start_time = (i - 1) * 10, end_time = i * 10, text = "s" .. i, fragment_id = "f" .. i,
                text_doc = i <= 3 and "c1.xhtml" or "c2.xhtml", audio_path = path}
        end
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, _, fallback) return fallback end,
            _smil_parser = {partReady = function() return true end},
            _smil_by_file = {[path] = {timing = t, chapters = {}}},
            _smil_overlay_chapters = {
                {audio_path = path, start_time = 0, text_doc = "c1.xhtml", title = "One"},
                {audio_path = path, start_time = 30, text_doc = "c2.xhtml", title = "Two"}},
            notifyAudioPaused = noop, notifyAudioPlaying = noop,
        }, {__index = Audiobook})
        local ms = MediaSync:new{plugin = app, media_engine = engine, highlight_manager = w.hm}
        app.media_sync = ms
        w.attach(ms)
        ms.overlay_mode, ms.timing_data = true, t
        ms:_buildSentenceIndex()
        ms.playlist_files, ms.current_playlist_idx = {{path = path, name = "1"}}, 1
        ms.state = ms.STATE.PAUSED
        local idx = ms:_findSentenceAtTime(clock)
        ms._current_sentence_idx = idx
        if pageOf("f" .. idx) == page then
            ms._highlighted_sentence_idx, w.painted = idx, "f" .. idx
        end
        return w, ms, app
    end
    do
        local w, sync = setup(25, 10)
        sync._startPositionPoller = nil
        local resolutions, fill, row = 0, nil, 1
        function w.bar:updateProgress(pct) fill = pct end
        function sync:_resolveOverlayChapter(...)
            resolutions = resolutions + 1
            return MediaSync._resolveOverlayChapter(self, ...)
        end
        sync._chapter_menu = { item_table = { current = 1 }, fern_current = function() return row end,
            updateItems = noop }
        sync.state, w.engine.is_paused = sync.STATE.PLAYING, false
        sync:_startPositionPoller(sync._chain_generation)
        row = 2
        sync:pause()
        T.eq(sync._chapter_menu.item_table.current, 2, "pause updates the open list")
        check(w.title == "One" and w.time[1] == 25 and w.time[2] == 30 and fill == 83 and w.painted == "f3",
            "the pause mark, title, progress pill and visible cue")
        resolutions = 0
        for _ = 1, 60 do runTimers() end
        T.eq(resolutions, 0, "chapter lookups in one minute paused")
        sync:seekToTime(15, true)
        check(w.time[1] == 15 and w.time[2] == 30 and fill == 50 and w.painted == "f2", "paused seek")
        sync:resume()
        check(sync._position_timer and sync.state == sync.STATE.PLAYING, "resume starts the timer")
    end
    local function turn(w, app, page) w.page = page; app:_handlePageTurnFollow(); runTimers() end

    -- Skip onto a cue on another page: Return shows, the old highlight goes, nothing navigates.
    local w, ms, app = setup(25, 10)             -- paused in f3 on page 10
    ms:skipForward(20)                           -- chapter One ends at 30 s: lands on 30 → f4, page 11
    check(ms._current_sentence_idx == 4, "the cue follows the paused mark, got " .. tostring(ms._current_sentence_idx))
    check(w.page == 10 and #w.gotos == 0, "a paused skip must not turn the page")
    check(w.hint == true and w.painted == nil and app._readaloud_browsing_away == true,
        "the mark is on another page: Return shows and the stale highlight is cleared")
    check(w.engine.plays == 0 and ms.state == ms.STATE.PAUSED, "a paused skip must not start audio")
    -- The reader turns to the narrated page: Return hides, the mark is highlighted.
    turn(w, app, 11)
    check(w.hint == false and w.painted == "f4" and app._readaloud_browsing_away == false,
        "on the narrated page Return hides and the mark is highlighted")
    -- And back to the page the narration left: Return shows again.
    turn(w, app, 10)
    check(w.hint == true and w.painted == nil, "off the narrated page Return shows")
    -- Back onto the visible page: Return hides at once.
    ms:seekToTime(25)
    check(ms._current_sentence_idx == 3 and w.hint == false and w.painted == "f3" and #w.gotos == 0,
        "a paused skip back onto the visible page highlights the mark and hides Return")

    -- Skip within the visible page: the highlight moves to the mark.
    w, ms, app = setup(5, 10)
    ms:seekToTime(15)
    check(ms._current_sentence_idx == 2 and w.painted == "f2" and w.hint == false and w.hints == 0,
        "a paused skip on the same page moves the highlight and never shows Return")

    -- The progress pill (chapter-local fraction) and chapter pick take the same path.
    w, ms, app = setup(5, 10)
    ms:seekToOverlayChapter(2)                   -- chapter Two starts at 30 s → f4, page 11
    check(ms._current_sentence_idx == 4 and w.hint == true and w.painted == nil and #w.gotos == 0,
        "a paused chapter pick shows Return for the new mark")
    check(w.title == "Two", "the bar shows the picked chapter, got " .. tostring(w.title))
    check(w.time and w.time[1] == 0 and w.time[2] == 30, "the bar shows the chapter-local mark")
    ms:seekToOverlayProgress(0.5)                -- half of chapter Two → 45 s → f5, page 11
    check(ms._current_sentence_idx == 5 and w.hint == true and w.time[1] == 15, "a paused scrub follows the mark")
    turn(w, app, 11)
    check(w.hint == false and w.painted == "f5", "the scrubbed mark is highlighted on its page")

    -- Play after a paused skip left the view behind: the page follows the mark,
    -- as it did before and as it does for a skip while playing.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)                            -- f5 on page 11
    check(w.hint == true and #w.gotos == 0)
    ms:resume()
    runTimers()
    check(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING)
    check(w.gotos[1] == "f5" and w.page == 11, "Play after a paused skip turns to the mark")
    check(w.hint == false and app._readaloud_browsing_away == false and w.painted == "f5",
        "following again: Return hides and the mark is highlighted")

    -- The reader had browsed away before the skip: Play keeps their page.
    w, ms, app = setup(25, 10)
    turn(w, app, 12)
    check(w.hint == true and app._readaloud_browsing_away == true)
    ms:seekToTime(45)
    check(w.hint == true and ms._current_sentence_idx == 5)
    ms:resume()
    runTimers()
    check(#w.gotos == 0 and w.page == 12 and w.hint == true, "Play must not pull a browsing reader to the mark")

    -- A page turn after the skip is browsing too.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)
    turn(w, app, 12)
    check(w.hint == true)
    ms:resume()
    runTimers()
    check(#w.gotos == 0 and w.page == 12 and w.hint == true, "a page turn after the skip keeps the reader's page on Play")

    -- Return to narration after the skip: Play then stays quiet on the mark's page.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)
    check(ms:returnToNarration())
    runTimers()
    check(w.page == 11 and w.hint == false and w.painted == "f5" and #w.gotos == 1)
    ms:resume()
    runTimers()
    check(#w.gotos == 1 and w.page == 11 and w.hint == false, "Play after Return needs no further navigation")
    timers = {}
end

-- 4. Paused Skip / chapter pick into another audio part: the new mark shows ----
do
    -- Part 1 holds chapter One (c1, page 10). Part 2 opens with the last
    -- 120 s of chapter One and then chapter Two (c2, from 120 s, page 11).
    local function pageOf(id) return id:sub(1, 2) == "c2" and 11 or 10 end
    local function cues(path, n, docOf)
        local t = {}
        for i = 1, n do
            local doc = docOf(i)
            t[i] = {start_time = (i - 1) * 10, end_time = i * 10, text = path .. i,
                fragment_id = doc:sub(1, 2) .. "-" .. path:sub(-5, -5) .. "-" .. i, text_doc = doc, audio_path = path}
        end
        return t
    end
    local function setup(page)
        timers = {}
        local w = world(pageOf, page)
        local engine = newEngine("/a/part1.mp4", 50)
        w.engine = engine
        local t1 = cues("/a/part1.mp4", 30, function() return "c1.xhtml" end)
        local t2 = cues("/a/part2.mp4", 30, function(i) return i <= 12 and "c1.xhtml" or "c2.xhtml" end)
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, _, fallback) return fallback end,
            _smil_parser = {partReady = function() return true end},
            _smil_by_file = {["/a/part1.mp4"] = {timing = t1, chapters = {}}, ["/a/part2.mp4"] = {timing = t2, chapters = {}}},
            _smil_overlay_chapters = {
                {audio_path = "/a/part1.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
                {audio_path = "/a/part2.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
                {audio_path = "/a/part2.mp4", start_time = 120, text_doc = "c2.xhtml", title = "Two"}},
            _ensureBtMediaControl = noop, notifyAudioPaused = noop, notifyAudioPlaying = noop,
        }, {__index = Audiobook})
        local ms = MediaSync:new{plugin = app, media_engine = engine, highlight_manager = w.hm}
        app.media_sync = ms
        w.attach(ms)
        ms.overlay_mode, ms.timing_data = true, t1
        ms:_buildSentenceIndex()
        ms.playlist_files = {{path = "/a/part1.mp4", name = "1"}, {path = "/a/part2.mp4", name = "2"}}
        ms.current_playlist_idx = 1
        ms.state = ms.STATE.PAUSED
        ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = 6, 6, t1[6].fragment_id
        return w, ms, app, t2
    end

    -- Chapter pick onto a page the reader is not on.
    local w, ms, app, t2 = setup(10)
    ms:seekToOverlayChapter(3)                   -- chapter Two: part 2 at 120 s
    runTimers()
    check(w.engine.current_path == "/a/part2.mp4" and ms.state == ms.STATE.PAUSED and w.engine.plays == 0,
        "the paused pick switches parts without starting audio")
    check(w.engine:getPosition() == 120, "the new part holds the mark")
    check(ms._position_timer == nil and ms._sync_timer == nil and #timers == 0, "nothing is left ticking while paused")
    check(ms._current_sentence_idx == 13, "the cue comes from the mark, got " .. tostring(ms._current_sentence_idx))
    check(w.time and w.time[1] == 0 and w.time[2] == 180, "the bar shows the new chapter's time, got "
        .. tostring(w.time and w.time[1]) .. " / " .. tostring(w.time and w.time[2]))
    check(w.title == "Two", "the bar shows the new chapter's title, got " .. tostring(w.title))
    check(w.page == 10 and #w.gotos == 0, "the paused pick must not turn the page")
    check(w.hint == true and w.painted == nil and app._readaloud_browsing_away == true,
        "the mark is on another page: Return shows")
    local turn = function(page) w.page = page; app:_handlePageTurnFollow(); runTimers() end
    turn(11)
    check(w.hint == false and w.painted == t2[13].fragment_id, "on the mark's page it is highlighted and Return hides")
    check(w.engine.plays == 0, "still no audio")

    -- Skip into the next part of the same chapter, still on the visible page.
    w, ms, app, t2 = setup(10)
    w.engine._paused_position = 290
    ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = 30, 30, "c1-1-30"
    ms:skipForward(30)                           -- 290 + 30 → part 2 at 20 s (cue 3, chapter One, page 10)
    runTimers()
    check(w.engine.current_path == "/a/part2.mp4" and w.engine.plays == 0 and w.engine:getPosition() == 20)
    check(ms._current_sentence_idx == 3 and w.painted == t2[3].fragment_id and w.hint == false and w.hints == 0,
        "the new part's mark is highlighted on the visible page, without Return")
    check(w.title == "One" and w.time[1] == 320 and w.time[2] == 420, "chapter time continues across the part, got "
        .. tostring(w.time[1]) .. " / " .. tostring(w.time[2]))

    -- Play after a pick that left the view behind: audio starts at the mark and the page follows.
    w, ms, app, t2 = setup(10)
    ms:seekToOverlayChapter(3)
    runTimers()
    ms:resume()
    runTimers()
    check(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING and w.engine._seek_offset == 120)
    check(w.gotos[1] == t2[13].fragment_id and w.page == 11 and w.hint == false, "Play follows the new mark")
    timers = {}
end

-- 5-8. Several paused jumps across three audio parts ---------------------------
do
    -- Chapter One: part 1 (cues 1-28 on page 10, 29-30 on page 11) and the
    -- first 120 s of part 2 (cues 1-3 on page 12, 4-12 on page 13). Chapter
    -- Two: rest of part 2 (page 20). Chapter Three: part 3 (page 30).
    local pages = {}
    local function cues(part, docOf, pageOf)
        local path = "/a/part" .. part .. ".mp4"
        local t = {}
        for i = 1, 30 do
            local id = "p" .. part .. "-" .. i
            pages[id] = pageOf(i)
            t[i] = {start_time = (i - 1) * 10, end_time = i * 10, text = id, fragment_id = id,
                text_doc = docOf(i), audio_path = path}
        end
        return t
    end
    local parts = {
        cues(1, function() return "c1.xhtml" end, function(i) return i <= 28 and 10 or 11 end),
        cues(2, function(i) return i <= 12 and "c1.xhtml" or "c2.xhtml" end,
            function(i) return i <= 3 and 12 or i <= 12 and 13 or 20 end),
        cues(3, function() return "c3.xhtml" end, function() return 30 end),
    }
    local function pageOf(id) return pages[id] end
    local function setup(start_part, start_pos, settings)
        timers = {}
        settings = settings or {}
        local idx0 = math.floor(start_pos / 10) + 1
        local id0 = "p" .. start_part .. "-" .. idx0
        local w = world(pageOf, pages[id0])
        local engine = newEngine("/a/part" .. start_part .. ".mp4", start_pos)
        w.engine = engine
        local by_file = {}
        for i, t in ipairs(parts) do by_file["/a/part" .. i .. ".mp4"] = {timing = t, chapters = {}} end
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, key, fallback)
                if settings[key] ~= nil then return settings[key] end
                return fallback
            end,
            _smil_parser = {partReady = function() return true end}, _smil_by_file = by_file,
            _smil_overlay_chapters = {
                {audio_path = "/a/part1.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
                {audio_path = "/a/part2.mp4", start_time = 0, text_doc = "c1.xhtml", title = "One"},
                {audio_path = "/a/part2.mp4", start_time = 120, text_doc = "c2.xhtml", title = "Two"},
                {audio_path = "/a/part3.mp4", start_time = 0, text_doc = "c3.xhtml", title = "Three"}},
            _ensureBtMediaControl = noop, notifyAudioPaused = noop, notifyAudioPlaying = noop,
        }, {__index = Audiobook})
        local ms = MediaSync:new{plugin = app, media_engine = engine, highlight_manager = w.hm}
        app.media_sync = ms
        w.attach(ms)
        ms.overlay_mode, ms.timing_data = true, parts[start_part]
        ms:_buildSentenceIndex()
        ms.playlist_files = {{path = "/a/part1.mp4", name = "1"}, {path = "/a/part2.mp4", name = "2"},
            {path = "/a/part3.mp4", name = "3"}}
        ms.current_playlist_idx = start_part
        ms.state = ms.STATE.PAUSED
        ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = idx0, idx0, id0
        return w, ms, app
    end
    local function step(w, ms, fn, want_path, want_pos)
        fn()
        runTimers()
        check(w.engine.current_path == want_path and w.engine:getPosition() == want_pos,
            "the jump lands on " .. want_path .. " at " .. want_pos .. ", got "
            .. tostring(w.engine.current_path) .. " at " .. tostring(w.engine:getPosition()))
        check(ms.state == ms.STATE.PAUSED and w.engine.plays == 0, "a paused jump must not start audio")
        check(#w.gotos == 0, "a paused jump must not turn the page")
    end
    local function playFollows(w, ms, app, id, label)
        check(w.hint == true and app._readaloud_browsing_away == true, label .. ": Return shows before Play")
        ms:resume()
        runTimers()
        check(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING, label .. ": Play starts audio")
        check(w.gotos[#w.gotos] == id and w.page == pageOf(id),
            label .. ": Play turns to the mark " .. id .. ", got page " .. tostring(w.page))
        check(w.hint == false and app._readaloud_browsing_away == false and w.painted == id,
            label .. ": following again, Return hides and the mark is highlighted")
    end

    -- 5a. Two chapter picks, each into another part.
    local w, ms, app = setup(1, 50)              -- p1-6 on page 10
    step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
    step(w, ms, function() ms:seekToOverlayChapter(4) end, "/a/part3.mp4", 0)
    playFollows(w, ms, app, "p3-1", "two chapter picks")

    -- 5b. Skip twice; the second one crosses into the next part.
    w, ms, app = setup(1, 250)                   -- p1-26 on page 10
    step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 280)   -- p1-29, page 11
    step(w, ms, function() ms:skipForward(30) end, "/a/part2.mp4", 10)    -- p2-2, page 12
    playFollows(w, ms, app, "p2-2", "Skip twice across a part")

    -- 5c. Skip into the next part, then Back across it.
    w, ms, app = setup(1, 265)                   -- p1-27 on page 10
    step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 295)   -- p1-30, page 11
    step(w, ms, function() ms:skipForward(30) end, "/a/part2.mp4", 25)    -- p2-3, page 12
    step(w, ms, function() ms:skipBack(30) end, "/a/part1.mp4", 295)      -- p1-30, page 11
    playFollows(w, ms, app, "p1-30", "Skip then Back across a part")

    -- 5d. A page turn between the jumps is still browsing: Play keeps the page.
    w, ms, app = setup(1, 50)
    step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
    w.page = 13; app:_handlePageTurnFollow(); runTimers()
    step(w, ms, function() ms:seekToOverlayChapter(4) end, "/a/part3.mp4", 0)
    ms:resume()
    runTimers()
    check(#w.gotos == 0 and w.page == 13 and w.hint == true, "a page turn between jumps keeps the reader's page")

    -- 6. Page-follow off: Play after a paused jump off the page keeps the
    -- view, and Return stays up because the view is still off the mark.
    for _, cross in ipairs{false, true} do
        w, ms, app = setup(1, 250, {media_follow_page_turn = false})
        if cross then
            step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
        else
            step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 280)
        end
        check(w.hint == true and app._readaloud_browsing_away == true)
        ms:resume()
        runTimers()
        check(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING)
        check(#w.gotos == 0 and w.page == 10, "page-follow off: Play must not turn the page")
        check(w.hint == true and app._readaloud_browsing_away == true,
            "page-follow off: Return stays while the view is off the mark")
    end

    -- 7. Next and previous chapter: One is in parts 1 and 2, Two in part 2, Three in part 3.
    w, ms, app = setup(1, 50)
    local list = {}
    for _, u in ipairs(ms:_uniqueOverlayChapters()) do
        list[#list + 1] = ("%s at %d, %d s"):format(u.ch.title, u.index, u.duration)
    end
    T.eq(table.concat(list, "; "), "One at 1, 420 s; Two at 3, 180 s; Three at 4, 300 s", "the chapters, each once")
    local function next_() ms:nextChapter() end
    local function prev() ms:prevChapter() end
    step(w, ms, next_, "/a/part2.mp4", 120)     -- from part 1 past the rest of chapter One
    step(w, ms, next_, "/a/part3.mp4", 0)
    step(w, ms, next_, "/a/part3.mp4", 0)       -- the last chapter: stays
    step(w, ms, prev, "/a/part2.mp4", 120)
    step(w, ms, prev, "/a/part1.mp4", 0)        -- the start of chapter One, not of its second part
    step(w, ms, prev, "/a/part1.mp4", 0)        -- the first chapter: stays
    w, ms = setup(2, 50)                        -- chapter One, in its second part
    step(w, ms, next_, "/a/part2.mp4", 120)
    timers = {}
end

T.finish()
