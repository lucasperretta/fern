-- Paused Back/Skip and play-from-here edges. First argument: plugin dir.
--  1. Paused Back/Skip moves the clock without a sync tick; Return to
--     narration must land on the cue at the new mark, not the old one.
--  2. A paused Back/Skip whose target is in another audio part of the same
--     chapter switches parts without starting audio; Play then starts the
--     new part at the target.
--  3. Play from here leaves the reader's browsing-away state alone until the
--     start actually goes ahead.
--  4. Any seek while paused inside one part (Back/Skip, scrubber, chapter
--     pick) reconciles the screen with the new mark at once: cue, highlight
--     and Return to narration follow the mark, not the pre-seek cue. Nothing
--     navigates. Play then follows the mark unless the reader browsed away.
--  5. A paused Skip or chapter pick into another audio part shows the new
--     mark too: time, chapter title, highlight or Return. No audio starts.
--  6. Two paused jumps in a row, at least one into another audio part (two
--     chapter picks, Skip twice, Skip then Back) still leave the view behind
--     the mark as one jump does: Play turns to the mark.
--  7. With page-follow off, Play after a paused jump off the page keeps
--     the view and Return to narration.
--  8. A paused jump refreshes the full-screen line view.
local root = assert(arg[1]) .. "/"
local function noop() end
local timers, shown = {}, {}
local UI = {
    scheduleIn = function(_, delay, fn) timers[#timers + 1] = {delay = delay, fn = fn} end,
    nextTick = function(_, fn) fn() end, tickAfterNext = function(_, fn) fn() end,
    setDirty = noop, unschedule = noop, close = noop, forceRePaint = noop,
    show = function(_, w) shown[#shown + 1] = w.text end,
}
local function runTimers()
    local list = timers
    timers = {}
    for _, t in ipairs(list) do pcall(t.fn) end
end
package.loaded["ui/widget/container/widgetcontainer"] = {extend = function(_, t) return t end}
package.loaded.device = {screen = {getWidth = function() return 100 end, getHeight = function() return 120 end}}
package.loaded["ui/uimanager"] = UI
package.loaded["ffi/blitbuffer"] = {}
package.loaded["ui/geometry"] = {new = function(_, v) return v end}
package.loaded["ui/time"] = {now = function() return 1 end, s = function(n) return n end}
package.loaded["ui/widget/infomessage"] = {new = function(_, o) return o end}
package.loaded["ui/event"] = {}
package.loaded.logger = {warn = noop, dbg = noop, info = noop, err = noop}
package.loaded.audiobook_gettext = function(x) return x end
local Audiobook = dofile(root .. "main.lua")
local MediaSync = dofile(root .. "mediasync.lua")

-- 1. Return to narration after a paused skip ---------------------------------
do
    local page, clock, painted = 3, 13, nil
    local pages = {a = 1, b = 1, c = 2, d = 3}
    local doc = {getCurrentPage = function() return page end, getCurrentPos = function() return page * 100 end}
    local app = setmetatable({ui = {rolling = {}, document = doc}, _init_ok = true,
        getSetting = function(_, _, fallback) return fallback end,
        _hideReturnToReadAloudButton = noop, _showReturnToReadAloudButton = noop}, {__index = Audiobook})
    local hm = {highlightSentence = function(_, s) painted = s.fragment_id; return true end,
        _boxesMatchCurrentView = function() return true end, clearHighlights = noop}
    local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo",
        getPosition = function() return clock end, pause = noop, resume = noop}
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
    clock = 1                              -- paused Back: the clock is now in cue a (page 1)
    page = 2                               -- the reader browses to page 2
    app._readaloud_browsing_away = true
    assert(ms:returnToNarration())
    runTimers()
    assert(page == 1, "paused Return landed on page " .. page .. ", want the cue at the paused mark (page 1)")
    assert(ms._current_sentence_idx == 1 and painted == "a", "paused Return must repaint the cue at the mark")
    -- Playing: the sync tick owns the cue index; Return keeps using it.
    ms.state, clock, page, ms._current_sentence_idx = ms.STATE.PLAYING, 1, 2, 3
    assert(ms:returnToNarration())
    assert(page == 2 and ms._current_sentence_idx == 3, "playing Return must keep the ticked cue")
    timers = {}
end

-- 2. Paused skip across audio parts ------------------------------------------
do
    local plays, seeks = 0, {}
    local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo", current_path = "/a/part1.mp4",
        current_duration = 300, _clock = 290}
    function engine:getPosition()
        if self.is_paused and self._paused_position then return self._paused_position end
        return self._clock
    end
    function engine:getDuration() return 300 end
    function engine:load(p)
        self.current_path, self.is_playing, self.is_paused, self._seek_offset, self._clock = p, false, false, 0, 0
        return true
    end
    function engine:stop()
        if self._pulse_seek_paused then self._paused_position = nil end
        self._pulse_seek_paused, self.is_playing, self.is_paused = nil, false, false
    end
    function engine:play(on_complete, on_fail)
        plays = plays + 1
        self._on_complete, self._on_fail = on_complete, on_fail
        self._clock = self._seek_offset or 0
        self.is_playing, self.is_paused, self._pulse_seek_paused = true, false, nil
        return true
    end
    function engine:pause() self.is_paused = true end
    function engine:resume()
        if not (self.is_playing and self.is_paused) then return end
        if self._pulse_seek_paused then return self:play(self._on_complete, self._on_fail) end
        self.is_paused = false
    end
    function engine:seek(s) seeks[#seeks + 1] = s; self._clock = s end
    engine.setVolume = noop
    local t1 = {{start_time = 0, end_time = 300, text = "x", fragment_id = "a", text_doc = "c1.xhtml", audio_path = "/a/part1.mp4"}}
    local t2 = {{start_time = 0, end_time = 300, text = "y", fragment_id = "b", text_doc = "c1.xhtml", audio_path = "/a/part2.mp4"}}
    local app = setmetatable({ui = {rolling = {}, document = {}}, _init_ok = true,
        getSetting = function(_, _, fallback) return fallback end,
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
            "_refreshPlaybackBarTitles", "_refreshLineView", "refreshCueForView", "_updateHighlightAtTime"} do
        ms[name] = noop
    end
    ms.overlay_mode, ms.timing_data, ms._total_sentences = true, t1, 1
    ms.playlist_files = {{path = "/a/part1.mp4", name = "1"}, {path = "/a/part2.mp4", name = "2"}}
    ms.current_playlist_idx = 1
    engine.is_playing, engine.is_paused = true, true
    ms.state = ms.STATE.PAUSED
    ms:skipForward(30)                     -- headphone / corner Skip: 290 + 30 → part 2 at 20 s
    runTimers()
    assert(engine.current_path == "/a/part2.mp4", "the skip must switch to the next part")
    assert(ms.state == ms.STATE.PAUSED and plays == 0, "a paused skip across parts must not start audio")
    assert(engine:getPosition() == 20, "paused part must hold the target, got " .. tostring(engine:getPosition()))
    assert(ms.timing_data == t2, "the new part's cues must be installed")
    ms:resume()
    assert(ms.state == ms.STATE.PLAYING and plays == 1, "Play after the paused switch must start the new part")
    assert(engine._clock == 20, "Play must start at the target, got " .. tostring(engine._clock))
    -- Playing: a skip across parts still plays and seeks as before.
    ms:skipBack(30)                        -- 20 - 30 → part 1 at 290
    runTimers()
    assert(engine.current_path == "/a/part1.mp4" and ms.state == ms.STATE.PLAYING and plays == 2)
    assert(seeks[#seeks] == 290, "playing cross-part skip seeks after the switch")
end

-- 3. Play from here keeps browsing-away until the start goes ahead -------------
do
    local upvalues = {UIManager = UI, InfoMessage = {new = function(_, o) return o end},
        PLUGIN_PATH = root}
    for _, fn in ipairs({Audiobook.startAlignedAudioFromSelection, Audiobook._startSmilPlaybackFromSelection}) do
        for i = 1, 60 do
            local name = debug.getupvalue(fn, i)
            if not name then break end
            if upvalues[name] then debug.setupvalue(fn, i, upvalues[name]) end
        end
    end
    local real_dofile = dofile
    dofile = function(path)
        if path:match("epubmediaoverlay%.lua$") then return {} end
        return real_dofile(path)
    end
    local entry = {fragment_id = "f1", start_time = 5, text_doc = "c1.xhtml"}
    local hides, started_away
    local function setup()
        hides, started_away = 0, nil
        return setmetatable({
            _init_ok = true, media_sync = {}, _readaloud_browsing_away = true,
            ui = {document = {file = "/books/a.epub"}},
            _smil_parser = {}, _smil_timing_data = {entry}, _smil_doc_path = "/books/a.epub",
            _audioOutputReady = function() return true end,
            _hasMediaOverlays = function() return true end,
            _startReaderAudiobook = function(_, fn) fn() end,
            _matchSmilEntryFromSelection = function() return entry end,
            _hideReturnToReadAloudButton = function() hides = hides + 1 end,
            _startSmilPlayback = function(self) started_away = self._readaloud_browsing_away end,
        }, {__index = Audiobook})
    end
    -- Output not ready: nothing starts, the reader stays browsing away.
    local self = setup()
    self._audioOutputReady = function() return false end
    self:startAlignedAudioFromSelection({text = "x"})
    assert(self._readaloud_browsing_away == true and hides == 0, "no output: browsing-away must stay")
    -- Route check pending or refused (picker open, Cancel).
    self = setup()
    self._startReaderAudiobook = noop
    self:startAlignedAudioFromSelection({text = "x"})
    assert(self._readaloud_browsing_away == true and hides == 0, "route refused: browsing-away must stay")
    -- Double tap on a word without aligned narration.
    self = setup()
    self._matchSmilEntryFromSelection = noop
    self:startAlignedAudioFromSelection({text = "x", tapped_word = true})
    assert(self._readaloud_browsing_away == true and hides == 0, "no aligned word: browsing-away must stay")
    -- The start goes ahead: cleared before the session starts.
    self = setup()
    self:startAlignedAudioFromSelection({text = "x"})
    assert(started_away == false and self._readaloud_browsing_away == false and hides == 1,
        "a started play-from-here must clear browsing-away first")
    dofile = real_dofile
end

-- Shared by 4 and 5: a page model where each cue lives on one page, a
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
                "_followSentenceAcrossPages", "_refreshLineView", "_reserveMiniBarSpace", "showPlaybackBar"} do
            ms[name] = noop
        end
    end
    return w
end

-- 4. Paused seeks inside one part --------------------------------------------
do
    -- One part, two chapters of 30 s: cues f1-f3 on page 10, f4-f6 on page 11;
    -- page 12 holds no cue of this part.
    local function pageOf(id) return tonumber(id:sub(2)) <= 3 and 10 or 11 end
    local path = "/a/p.mp4"
    local function setup(clock, page)
        timers = {}
        local w = world(pageOf, page)
        local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo", current_path = path,
            is_playing = true, is_paused = true, plays = 0}
        w.engine = engine
        function engine:getPosition() return clock end
        function engine:getDuration() return 60 end
        function engine:seek(s) clock = s; return true end
        function engine:resume() self.plays = self.plays + 1; self.is_paused = false; return true end
        local t = {}
        for i = 1, 6 do
            t[i] = {start_time = (i - 1) * 10, end_time = i * 10, text = "s" .. i, fragment_id = "f" .. i,
                text_doc = i <= 3 and "c1.xhtml" or "c2.xhtml", audio_path = path}
        end
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, _, fallback) return fallback end,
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
    local function turn(w, app, page) w.page = page; app:_handlePageTurnFollow(); runTimers() end

    -- Skip onto a cue on another page: Return shows, the old highlight goes, nothing navigates.
    local w, ms, app = setup(25, 10)             -- paused in f3 on page 10
    ms:skipForward(20)                           -- chapter One ends at 30 s: lands on 30 → f4, page 11
    assert(ms._current_sentence_idx == 4, "the cue follows the paused mark, got " .. tostring(ms._current_sentence_idx))
    assert(w.page == 10 and #w.gotos == 0, "a paused skip must not turn the page")
    assert(w.hint == true and w.painted == nil and app._readaloud_browsing_away == true,
        "the mark is on another page: Return shows and the stale highlight is cleared")
    assert(w.engine.plays == 0 and ms.state == ms.STATE.PAUSED, "a paused skip must not start audio")
    -- The reader turns to the narrated page: Return hides, the mark is highlighted.
    turn(w, app, 11)
    assert(w.hint == false and w.painted == "f4" and app._readaloud_browsing_away == false,
        "on the narrated page Return hides and the mark is highlighted")
    -- And back to the page the narration left: Return shows again.
    turn(w, app, 10)
    assert(w.hint == true and w.painted == nil, "off the narrated page Return shows")
    -- Skip back onto the visible page: Return hides at once.
    ms:seekToTime(25)
    assert(ms._current_sentence_idx == 3 and w.hint == false and w.painted == "f3" and #w.gotos == 0,
        "a paused skip back onto the visible page highlights the mark and hides Return")

    -- Skip within the visible page: the highlight moves to the mark.
    w, ms, app = setup(5, 10)
    ms:seekToTime(15)
    assert(ms._current_sentence_idx == 2 and w.painted == "f2" and w.hint == false and w.hints == 0,
        "a paused skip on the same page moves the highlight and never shows Return")

    -- Scrubber (chapter-local fraction) and chapter pick take the same path.
    w, ms, app = setup(5, 10)
    ms:seekToOverlayChapter(2)                   -- chapter Two starts at 30 s → f4, page 11
    assert(ms._current_sentence_idx == 4 and w.hint == true and w.painted == nil and #w.gotos == 0,
        "a paused chapter pick shows Return for the new mark")
    assert(w.title == "Two", "the bar shows the picked chapter, got " .. tostring(w.title))
    assert(w.time and w.time[1] == 0 and w.time[2] == 30, "the bar shows the chapter-local mark")
    ms:seekToOverlayProgress(0.5)                -- half of chapter Two → 45 s → f5, page 11
    assert(ms._current_sentence_idx == 5 and w.hint == true and w.time[1] == 15, "a paused scrub follows the mark")
    turn(w, app, 11)
    assert(w.hint == false and w.painted == "f5", "the scrubbed mark is highlighted on its page")

    -- Play after a paused skip left the view behind: the page follows the mark,
    -- as it did before and as it does for a skip while playing.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)                            -- f5 on page 11
    assert(w.hint == true and #w.gotos == 0)
    ms:resume()
    runTimers()
    assert(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING)
    assert(w.gotos[1] == "f5" and w.page == 11, "Play after a paused skip turns to the mark")
    assert(w.hint == false and app._readaloud_browsing_away == false and w.painted == "f5",
        "following again: Return hides and the mark is highlighted")

    -- The reader had browsed away before the skip: Play keeps their page.
    w, ms, app = setup(25, 10)
    turn(w, app, 12)
    assert(w.hint == true and app._readaloud_browsing_away == true)
    ms:seekToTime(45)
    assert(w.hint == true and ms._current_sentence_idx == 5)
    ms:resume()
    runTimers()
    assert(#w.gotos == 0 and w.page == 12 and w.hint == true, "Play must not pull a browsing reader to the mark")

    -- A page turn after the skip is browsing too.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)
    turn(w, app, 12)
    assert(w.hint == true)
    ms:resume()
    runTimers()
    assert(#w.gotos == 0 and w.page == 12 and w.hint == true, "a page turn after the skip keeps the reader's page on Play")

    -- Return to narration after the skip: Play then stays quiet on the mark's page.
    w, ms, app = setup(25, 10)
    ms:seekToTime(45)
    assert(ms:returnToNarration())
    runTimers()
    assert(w.page == 11 and w.hint == false and w.painted == "f5" and #w.gotos == 1)
    ms:resume()
    runTimers()
    assert(#w.gotos == 1 and w.page == 11 and w.hint == false, "Play after Return needs no further navigation")
    timers = {}
end

-- 5. Paused Skip / chapter pick into another audio part: the new mark shows ----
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
        local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo", current_path = "/a/part1.mp4",
            current_duration = 300, plays = 0}
        w.engine = engine
        function engine:getPosition()
            if not self.is_playing then
                return math.max(0, tonumber(self._paused_position) or tonumber(self._seek_offset) or 0)
            end
            if self.is_paused and self._paused_position ~= nil then return self._paused_position end
            return self._clock or 0
        end
        function engine:getDuration() return 300 end
        function engine:load(p)
            self.current_path, self.is_playing, self.is_paused, self._seek_offset = p, false, false, 0
            return true
        end
        function engine:stop()
            if self._pulse_clock then self._pulse_clock = nil; self._paused_position = nil end
            if self._pulse_seek_paused then self._paused_position = nil end
            self._pulse_seek_paused, self.is_playing, self.is_paused = nil, false, false
        end
        function engine:play() self.plays = self.plays + 1; self.is_playing, self.is_paused = true, false; return true end
        engine.setVolume = noop
        local t1 = cues("/a/part1.mp4", 30, function() return "c1.xhtml" end)
        local t2 = cues("/a/part2.mp4", 30, function(i) return i <= 12 and "c1.xhtml" or "c2.xhtml" end)
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, _, fallback) return fallback end,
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
        engine.is_playing, engine.is_paused, engine._pulse_clock, engine._paused_position = true, true, {}, 50
        ms.state = ms.STATE.PAUSED
        ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = 6, 6, t1[6].fragment_id
        return w, ms, app, t2
    end

    -- Chapter pick onto a page the reader is not on.
    local w, ms, app, t2 = setup(10)
    ms:seekToOverlayChapter(3)                   -- chapter Two: part 2 at 120 s
    runTimers()
    assert(w.engine.current_path == "/a/part2.mp4" and ms.state == ms.STATE.PAUSED and w.engine.plays == 0,
        "the paused pick switches parts without starting audio")
    assert(w.engine:getPosition() == 120, "the new part holds the mark")
    assert(ms._position_timer == nil and ms._sync_timer == nil and #timers == 0, "nothing is left ticking while paused")
    assert(ms._current_sentence_idx == 13, "the cue comes from the mark, got " .. tostring(ms._current_sentence_idx))
    assert(w.time and w.time[1] == 0 and w.time[2] == 180, "the bar shows the new chapter's time, got "
        .. tostring(w.time and w.time[1]) .. " / " .. tostring(w.time and w.time[2]))
    assert(w.title == "Two", "the bar shows the new chapter's title, got " .. tostring(w.title))
    assert(w.page == 10 and #w.gotos == 0, "the paused pick must not turn the page")
    assert(w.hint == true and w.painted == nil and app._readaloud_browsing_away == true,
        "the mark is on another page: Return shows")
    local turn = function(page) w.page = page; app:_handlePageTurnFollow(); runTimers() end
    turn(11)
    assert(w.hint == false and w.painted == t2[13].fragment_id, "on the mark's page it is highlighted and Return hides")
    assert(w.engine.plays == 0, "still no audio")

    -- Skip into the next part of the same chapter, still on the visible page.
    w, ms, app, t2 = setup(10)
    w.engine._paused_position = 290
    ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = 30, 30, "c1-1-30"
    ms:skipForward(30)                           -- 290 + 30 → part 2 at 20 s (cue 3, chapter One, page 10)
    runTimers()
    assert(w.engine.current_path == "/a/part2.mp4" and w.engine.plays == 0 and w.engine:getPosition() == 20)
    assert(ms._current_sentence_idx == 3 and w.painted == t2[3].fragment_id and w.hint == false and w.hints == 0,
        "the new part's mark is highlighted on the visible page, without Return")
    assert(w.title == "One" and w.time[1] == 320 and w.time[2] == 420, "chapter time continues across the part, got "
        .. tostring(w.time[1]) .. " / " .. tostring(w.time[2]))

    -- Play after a pick that left the view behind: audio starts at the mark and the page follows.
    w, ms, app, t2 = setup(10)
    ms:seekToOverlayChapter(3)
    runTimers()
    function w.engine:resume() return self:play() end
    ms:resume()
    runTimers()
    assert(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING and w.engine._seek_offset == 120)
    assert(w.gotos[1] == t2[13].fragment_id and w.page == 11 and w.hint == false, "Play follows the new mark")
    timers = {}
end

-- 6-8. Several paused jumps across three audio parts ---------------------------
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
        local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo",
            current_path = "/a/part" .. start_part .. ".mp4", current_duration = 300, plays = 0}
        w.engine = engine
        function engine:getPosition()
            if not self.is_playing then
                return math.max(0, tonumber(self._paused_position) or tonumber(self._seek_offset) or 0)
            end
            if self.is_paused and self._paused_position ~= nil then return self._paused_position end
            return self._clock or 0
        end
        function engine:getDuration() return 300 end
        function engine:load(p)
            self.current_path, self.is_playing, self.is_paused, self._seek_offset = p, false, false, 0
            return true
        end
        function engine:stop()
            if self._pulse_clock then self._pulse_clock = nil; self._paused_position = nil end
            if self._pulse_seek_paused then self._paused_position = nil end
            self._pulse_seek_paused, self.is_playing, self.is_paused = nil, false, false
        end
        function engine:seek(s)
            if self.is_paused then self._paused_position = s else self._clock = s end
            return true
        end
        function engine:play()
            self.plays = self.plays + 1
            self._clock = self._paused_position or self._seek_offset or 0
            self.is_playing, self.is_paused, self._pulse_seek_paused, self._paused_position = true, false, nil, nil
            return true
        end
        function engine:resume() return self:play() end
        engine.setVolume = noop
        local by_file = {}
        for i, t in ipairs(parts) do by_file["/a/part" .. i .. ".mp4"] = {timing = t, chapters = {}} end
        local app = setmetatable({ui = {rolling = {}, document = w.doc}, _init_ok = true,
            getSetting = function(_, key, fallback)
                if settings[key] ~= nil then return settings[key] end
                return fallback
            end,
            _smil_by_file = by_file,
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
        engine.is_playing, engine.is_paused, engine._pulse_clock, engine._paused_position = true, true, {}, start_pos
        ms.state = ms.STATE.PAUSED
        ms._current_sentence_idx, ms._highlighted_sentence_idx, w.painted = idx0, idx0, id0
        return w, ms, app
    end
    local function step(w, ms, fn, want_path, want_pos)
        fn()
        runTimers()
        assert(w.engine.current_path == want_path and w.engine:getPosition() == want_pos,
            "the jump lands on " .. want_path .. " at " .. want_pos .. ", got "
            .. tostring(w.engine.current_path) .. " at " .. tostring(w.engine:getPosition()))
        assert(ms.state == ms.STATE.PAUSED and w.engine.plays == 0, "a paused jump must not start audio")
        assert(#w.gotos == 0, "a paused jump must not turn the page")
    end
    local function playFollows(w, ms, app, id, label)
        assert(w.hint == true and app._readaloud_browsing_away == true, label .. ": Return shows before Play")
        ms:resume()
        runTimers()
        assert(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING, label .. ": Play starts audio")
        assert(w.gotos[#w.gotos] == id and w.page == pageOf(id),
            label .. ": Play turns to the mark " .. id .. ", got page " .. tostring(w.page))
        assert(w.hint == false and app._readaloud_browsing_away == false and w.painted == id,
            label .. ": following again, Return hides and the mark is highlighted")
    end

    -- 6a. Two chapter picks, each into another part.
    local w, ms, app = setup(1, 50)              -- p1-6 on page 10
    step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
    step(w, ms, function() ms:seekToOverlayChapter(4) end, "/a/part3.mp4", 0)
    playFollows(w, ms, app, "p3-1", "two chapter picks")

    -- 6b. Skip twice; the second one crosses into the next part.
    w, ms, app = setup(1, 250)                   -- p1-26 on page 10
    step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 280)   -- p1-29, page 11
    step(w, ms, function() ms:skipForward(30) end, "/a/part2.mp4", 10)    -- p2-2, page 12
    playFollows(w, ms, app, "p2-2", "Skip twice across a part")

    -- 6c. Skip into the next part, then Back across it.
    w, ms, app = setup(1, 265)                   -- p1-27 on page 10
    step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 295)   -- p1-30, page 11
    step(w, ms, function() ms:skipForward(30) end, "/a/part2.mp4", 25)    -- p2-3, page 12
    step(w, ms, function() ms:skipBack(30) end, "/a/part1.mp4", 295)      -- p1-30, page 11
    playFollows(w, ms, app, "p1-30", "Skip then Back across a part")

    -- 6d. A page turn between the jumps is still browsing: Play keeps the page.
    w, ms, app = setup(1, 50)
    step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
    w.page = 13; app:_handlePageTurnFollow(); runTimers()
    step(w, ms, function() ms:seekToOverlayChapter(4) end, "/a/part3.mp4", 0)
    ms:resume()
    runTimers()
    assert(#w.gotos == 0 and w.page == 13 and w.hint == true, "a page turn between jumps keeps the reader's page")

    -- 7. Page-follow off: Play after a paused jump off the page keeps the
    -- view, and Return stays up because the view is still off the mark.
    for _, cross in ipairs{false, true} do
        w, ms, app = setup(1, 250, {media_follow_page_turn = false})
        if cross then
            step(w, ms, function() ms:seekToOverlayChapter(3) end, "/a/part2.mp4", 120)
        else
            step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 280)
        end
        assert(w.hint == true and app._readaloud_browsing_away == true)
        ms:resume()
        runTimers()
        assert(w.engine.plays == 1 and ms.state == ms.STATE.PLAYING)
        assert(#w.gotos == 0 and w.page == 10, "page-follow off: Play must not turn the page")
        assert(w.hint == true and app._readaloud_browsing_away == true,
            "page-follow off: Return stays while the view is off the mark")
    end

    -- 8. Full-screen line view follows a paused jump, in one part and across parts.
    w, ms, app = setup(1, 250)
    local lines
    ms._refreshLineView = MediaSync._refreshLineView
    w.bar.lines_mode = true
    w.bar.setLines = function(_, a, b, c) lines = {a, b, c} end
    step(w, ms, function() ms:skipForward(30) end, "/a/part1.mp4", 280)
    assert(lines and lines[2] == "p1-29" and lines[1] == "p1-28" and lines[3] == "p1-30",
        "the paused line view shows the new mark, got " .. tostring(lines and lines[2]))
    -- The cross-part start installs a new bar only through showPlaybackBar (stubbed): keep this one.
    step(w, ms, function() ms:skipForward(30) end, "/a/part2.mp4", 10)
    assert(lines[2] == "p2-2", "the paused line view follows a jump into another part, got " .. tostring(lines[2]))
    timers = {}
end

print("Paused skips, scrubs and chapter picks show the new mark at once (cue, highlight, Return, time) without audio or page turns; Play follows unless the reader browsed away, even after several jumps across parts.")
