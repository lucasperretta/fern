-- Read-along world for the speed tests: the real MediaEngine and MediaSync on
-- a virtual clock, with a simulated audio output in place of the processes.
--
-- What is real: MediaEngine play/pause/resume/seek/stop/setSpeed/getPosition
-- (including the PulseAudio clock parser) and MediaSync's sync loop,
-- highlight, page follow, pause, resume, stop and part transitions.
-- What is simulated: the decode pipeline. Each start of the pipeline (the
-- fake _playFfmpegPipe) creates a "stream" that plays the file from the
-- engine's offset at the speed baked into it at spawn, as the real ffmpeg
-- atempo filter does. A stopped (SIGSTOP) or killed stream plays nothing.
--
-- Two output clocks, as on Kobo:
--   "pulse" (the reference device): paplay --verbose prints the server's
--           stream time; the stream appends "Time: N sec" lines to the
--           engine's clock file and the engine parses them.
--   "wall"  (BlueALSA/aplay Kobos): no clock feed; the engine estimates the
--           position from elapsed time and its speed. Audio reaches the ear
--           position_latency_s (content seconds) after the decode position.
--
-- The checker compares, every 10 ms of virtual time, what the listener hears
-- with the engine clock, the highlighted sentence and the page, and keeps a
-- log of every stretch of audio heard so a replay or a skip shows up.
local W = {}

local STEP_MS = 10
local function noop() end

-- Virtual time and UIManager ---------------------------------------------------
local clock_ms = 0
local function now() return clock_ms / 1000 end
local timers, seq = {}, 0
local timer_errors = {}
local UI = {}
function UI:scheduleIn(delay, fn)
    seq = seq + 1
    timers[#timers + 1] = {due = clock_ms + math.floor((tonumber(delay) or 0) * 1000 + 0.5), fn = fn, seq = seq}
end
function UI:nextTick(fn) return UI.scheduleIn(self, 0, fn) end
UI.tickAfterNext = UI.nextTick
function UI:unschedule(fn)
    for i = #timers, 1, -1 do
        if timers[i].fn == fn then table.remove(timers, i) end
    end
end
function UI:getTime() return now() end
UI.setDirty, UI.show, UI.forceRePaint = noop, noop, noop
function UI:close(widget)
    if type(widget) == "table" and widget.onCloseWidget then pcall(widget.onCloseWidget, widget) end
end

local function runDue()
    while true do
        local best
        for i, t in ipairs(timers) do
            if t.due <= clock_ms and (not best or t.due < timers[best].due
                    or (t.due == timers[best].due and t.seq < timers[best].seq)) then
                best = i
            end
        end
        if not best then return end
        local t = table.remove(timers, best)
        local ok, err = xpcall(t.fn, debug.traceback)
        if not ok then timer_errors[#timer_errors + 1] = err end
    end
end

-- Stubs (before loading the plugin modules) ------------------------------------
local Device = setmetatable({
    screen = setmetatable({getWidth = function() return 600 end, getHeight = function() return 800 end,
        scaleBySize = function(_, n) return n end, getDPI = function() return 300 end},
        {__index = function() return function() return 0 end end}),
    isKobo = function() return true end,
}, {__index = function() return function() return false end end})
package.loaded.device = Device
package.loaded["ui/uimanager"] = UI
package.loaded.logger = setmetatable({}, {__index = function() return noop end})
package.loaded["ui/time"] = {now = now, s = function(n) return n end, ms = function(n) return n / 1000 end,
    to_ms = function(x) return x * 1000 end, to_s = function(x) return x end}
package.loaded.audiobook_gettext = function(x) return x end
package.loaded["ui/geometry"] = {new = function(_, v) return v or {} end}
package.loaded["ui/event"] = {new = function(_, name, ...) return {name = name, args = {...}} end}
package.loaded["ui/widget/infomessage"] = {new = function(_, o) return o end}
package.loaded["ffi/util"] = {template = function(s) return s end}
package.loaded.ffi = {C = {kill = function() return 0 end}, cdef = noop, new = function() return {} end,
    errno = function() return 0 end, os = "Linux"}

local MediaEngine, MediaSync
function W.load(root)
    root = root:gsub("/?$", "/")
    MediaEngine = dofile(root .. "mediaengine.lua")
    MediaSync = dofile(root .. "mediasync.lua")
    W.MediaEngine, W.MediaSync, W.UI = MediaEngine, MediaSync, UI
    return W
end
W.now = now
function W.timers() return timers end

-- A book: parts of cues. Each cue: {id, dur, doc, page, page_to?}.
-- Times are kept on the 10 ms grid so boundaries fall exactly on a step.
function W.book(parts)
    local book = {parts = {}, by_path = {}, cue_by_id = {}, chapters = {}}
    local order = 0
    for _, part in ipairs(parts) do
        local t, timing = 0, {}
        for i, c in ipairs(part.cues) do
            local dur_ms = math.floor(c.dur * 1000 + 0.5)
            local e = {start_time = t / 1000, end_time = (t + dur_ms) / 1000, text = c.id, fragment_id = c.id,
                text_doc = c.doc, audio_path = part.path, page = c.page, page_to = c.page_to, idx = i,
                order = order + i}
            timing[i] = e
            book.cue_by_id[c.id] = e
            t = t + dur_ms
        end
        order = order + #part.cues
        local p = {path = part.path, timing = timing, duration = t / 1000}
        book.parts[#book.parts + 1] = p
        book.by_path[part.path] = p
    end
    return book
end

-- Live-speed streams (setting live_speed_player) ---------------------------------
-- A stream keeps segments {t = output time, p = media position, s = speed};
-- a restart-player stream has one. A live stream's decoder runs `lead`
-- output seconds ahead of what is heard. An immediate command "Catempo -1
-- tempo s" switches where the decoder is when ffmpeg takes it: at once, or
-- `take_delay` seconds later (faults: ffmpeg busy, as the Kobo with
-- Bluetooth was), and the probe reports that point `report_delay` seconds
-- after (never with no_landing). A timed command "Catempo t tempo s" read
-- before the decoder reaches media time start + t switches there exactly;
-- one read later switches where the decoder is (a late landing).
local function mediaAt(st, T)
    local seg = st.segs[1]
    for i = 2, #st.segs do
        if st.segs[i].t <= T then seg = st.segs[i] else break end
    end
    return seg.p + (T - seg.t) * seg.s, seg.s
end

local function switchAt(st, T, s_new)
    local p = mediaAt(st, T)
    local last = st.segs[#st.segs]
    if math.abs(last.p - p) < 1e-9 then
        last.s = s_new
    else
        st.segs[#st.segs + 1] = {t = T, p = p, s = s_new}
    end
    return p
end

local function landQueued(st)
    while st.queue[1] do
        local q = st.queue[1]
        if mediaAt(st, st.played + st.lead) < q.p - 1e-9 then return end
        table.remove(st.queue, 1)
        local last = st.segs[#st.segs]
        if math.abs(last.p - q.p) < 1e-9 then
            last.s = q.s
        else
            st.segs[#st.segs + 1] = {t = last.t + (q.p - last.p) / last.s, p = q.p, s = q.s}
        end
    end
end

-- Immediate commands ffmpeg takes now (their time has come).
local function takeImmediate(st)
    local pending = st.immediate
    while pending and pending[1] and pending[1].at <= now() + 1e-9 do
        local c = table.remove(pending, 1)
        local p = switchAt(st, st.played + st.lead, c.s)
        if c.rec then
            st.reports[#st.reports + 1] = {rec = c.rec, pts = p - st.start, at = now() + (c.report_delay or 0)}
        end
    end
end

local function readCommand(st, line, rec, faults)
    local t, s = line:match("^Catempo (%S+) tempo (%S+)\n$")
    if t and tonumber(t) < 0 then
        st.immediate = st.immediate or {}
        st.immediate[#st.immediate + 1] = {s = tonumber(s), rec = type(rec) == "table" and rec or nil,
            at = now() + (faults.take_delay or 0), report_delay = faults.report_delay}
        takeImmediate(st)
        return true
    elseif t then
        landQueued(st)
        local p, s_new = st.start + tonumber(t), tonumber(s)
        local decoder = st.played + st.lead
        if mediaAt(st, decoder) <= p + 1e-9 then
            local i = #st.queue + 1
            while i > 1 and st.queue[i - 1].p > p do i = i - 1 end
            table.insert(st.queue, i, {p = p, s = s_new})
        else
            st.late = (st.late or 0) + 1
            st.segs[#st.segs + 1] = {t = decoder, p = mediaAt(st, decoder), s = s_new}
        end
        return true
    end
    local v = line:match("^cvolume %-1 volume (%S+)\n$")
    if v then
        st.volume = tonumber(v)
        st.volume_changes = (st.volume_changes or 0) + 1
        return true
    end
    return false
end

-- The control FIFO and ffmpeg's log, simulated. faults: write_fails (F2),
-- ignores (ffmpeg reads nothing, F3), refuses (F4), refuses_after = n (F4
-- from the command after the nth), take_delay and report_delay (seconds),
-- no_landing (the probe never reports a landing).
local function simControl(st, faults)
    faults = faults or {}
    st.reports = st.reports or {}
    local ctl = {sent = 0, prompts = 0, sim = true, lines = {}, landed = {}}
    function ctl:send(line, rec)
        if faults.write_fails then return false end
        self.sent = self.sent + 1
        self.lines[#self.lines + 1] = line
        local refused = faults.refuses_after and self.sent > faults.refuses_after
        if not (faults.ignores or faults.refuses or refused) then
            assert(readCommand(st, line, rec, faults), "the stream cannot read " .. line)
        end
        return true
    end
    function ctl:poll()
        if faults.ignores then return end
        self.prompts = self.sent
        if faults.refuses and self.sent > 0 then self.failed = "queue" end
        if faults.refuses_after and self.sent > faults.refuses_after then self.failed = "queue" end
        takeImmediate(st)
        if faults.no_landing then
            -- ffmpeg replied (it took the change); the probe shows nothing after.
            self.awaiting = #st.reports > 0 or nil
            return
        end
        while st.reports[1] and st.reports[1].at <= now() + 1e-9 do
            local r = table.remove(st.reports, 1)
            r.rec.pts = r.pts
            self.landed[#self.landed + 1] = r.rec
        end
    end
    function ctl:pending() return #st.reports > 0 or (st.immediate ~= nil and #st.immediate > 0) end
    function ctl:close() self.closed = true end
    return ctl
end
W.mediaAt = mediaAt

-- Cue i's page at content position pos (a spanning cue turns at its middle).
local function cuePage(e, pos)
    if e.page_to and pos >= (e.start_time + e.end_time) / 2 then return e.page_to end
    return e.page
end
local function onPage(e, page)
    return page >= e.page and page <= (e.page_to or e.page)
end
local function findCue(timing, pos)
    for i, e in ipairs(timing) do
        if pos >= e.start_time and pos < e.end_time then return e, i end
    end
    return timing[#timing], #timing
end

-- A session: engine + sync + view for one book ----------------------------------
-- opts: mode ("pulse" | "wall"), latency (wall only), speed (saved setting),
--       settings (plugin settings), start (part index), at (start position),
--       decoder_lead and faults (live-speed streams, see simControl).
-- FERN_LIVE_SPEED=1 in the environment turns the live-speed player on for
-- every session that does not set it, to run any world-based test with it.
function W.session(book, opts)
    opts = opts or {}
    timers, timer_errors = {}, {}
    local mode = opts.mode or "pulse"
    local tmp = assert(W.tmp, "set W.tmp to a temporary directory")
    local settings = {playback_speed = opts.speed or 1.0}
    if os.getenv("FERN_LIVE_SPEED") == "1" then settings.live_speed_player = true end
    for k, v in pairs(opts.settings or {}) do settings[k] = v end

    local s = {book = book, mode = mode, settings = settings, streams = {}, events = {}, controls = {},
        faults = opts.faults,
        gotos = 0, page = 1, painted = nil, label = nil, violations = {}, paint_log = {}, mark_from = 1}
    local function violate(msg)
        if #s.violations < 40 then
            s.violations[#s.violations + 1] = string.format("t=%.2f %s", now(), msg)
        end
    end
    s.violate = violate

    -- Plugin, view and highlighter.
    local app = {
        _init_ok = true,
        getSetting = function(_, k, fallback) if settings[k] ~= nil then return settings[k] end return fallback end,
        setSetting = function(_, k, v) settings[k] = v end,
        _hideReturnToReadAloudButton = noop, _showReturnToReadAloudButton = noop,
        notifyAudioPlaying = noop, notifyAudioPaused = noop, _ensureBtMediaControl = noop,
        _saveCurrentAlignedProgress = noop, _flushSmilXPointerCache = noop, _cancelOverlayLoad = noop,
        _smil_by_file = {},
    }
    for path, p in pairs(book.by_path) do app._smil_by_file[path] = {timing = p.timing, chapters = {}} end
    s.app = app
    local doc = {getCurrentPage = function() return s.page end, getCurrentPos = function() return s.page * 1000 end}
    app.ui = {rolling = {}, document = doc,
        handleEvent = function(_, ev)
            if ev.name == "GotoViewRel" then s.page = s.page + (ev.args[1] or 1) end
            return true
        end}
    local hm = {
        highlightSentence = function(_, cue)
            local e = book.cue_by_id[cue.fragment_id]
            if e and onPage(e, s.page) then
                s.painted = cue.fragment_id
                local last = s.paint_log[#s.paint_log]
                if not last or last.id ~= cue.fragment_id then
                    s.paint_log[#s.paint_log + 1] = {id = cue.fragment_id, t = now(), order = e.order}
                end
                return true
            end
            s.painted = nil
            return false
        end,
        clearHighlights = function() s.painted = nil end,
        _boxesMatchCurrentView = function()
            local e = s.painted and book.cue_by_id[s.painted]
            return e ~= nil and onPage(e, s.page)
        end,
    }
    s.hm = hm

    -- The engine: real code, simulated pipeline.
    local engine = MediaEngine:new{plugin = app}
    s.engine = engine
    engine.detectBackend = function(self) self.backend = self.BACKENDS.FFMPEG_PIPE; return self.backend end
    engine.probeDuration = function(_, path) return book.by_path[path] and book.by_path[path].duration or 0 end
    engine._isKindle = function() return false end
    engine._kindleNeedsPipelineRestartOnResume = engine._isKindle
    engine._cleanupIpc = noop
    engine._stopMtkDiscovery = noop
    engine.backend = engine.BACKENDS.FFMPEG_PIPE
    local real_stop = MediaEngine.stop
    engine.stop = function(self)
        if self._sim_stream then self._sim_stream.killed_at = now() end
        self._sim_stream = nil
        return real_stop(self)
    end
    engine._playFfmpegPipe = function(self, gen)
        local offset = self._seek_offset or 0
        -- The gain the real decode command carries (unity with device volume).
        local gain = self._decodeGain and self:_decodeGain() or self._volume or 1
        local st = {file = self.current_path, start = offset, speed = self._playback_speed or 1, volume = gain,
            played = 0, played_ms = 0, gen = gen, spawned_at = now(), latency = 0, lead = 0, queue = {}}
        st.segs = {{t = 0, p = offset, s = st.speed}}
        if mode == "pulse" then
            -- As _playFfmpegPipe's PulseAudio branch: clock from the stream time.
            st.clock = tmp .. "/pulse-time-" .. gen .. "-" .. #s.streams
            self._pulse_clock = self._newPulseClock and self:_newPulseClock(st.clock, offset)
                or {path = st.clock, start = offset, last = offset, speed = self._playback_speed or 1}
            os.remove(st.clock)
            self.position_latency_s = 0
            -- The live-speed player: a control on the stream and a piecewise clock.
            if self._liveSpeedEnabled and self:_liveSpeedEnabled() then
                self:_startLiveClock(self._pulse_clock)
                st.live, st.lead = true, opts.decoder_lead or 1.2
                self._speed_ctl = simControl(st, s.faults)
                self._speed_ctl.has_volume = self._volume_mode ~= "device"
                s.controls[#s.controls + 1] = self._speed_ctl
            end
        else
            self.position_latency_s = opts.latency or 1.7
            st.latency = self.position_latency_s
        end
        s.streams[#s.streams + 1] = st
        self._sim_stream = st
        return true
    end

    local ms = MediaSync:new{plugin = app, media_engine = engine, highlight_manager = hm}
    s.ms = ms
    app.media_sync = ms
    s.bar = {
        isVisible = function() return true end, setPlaying = noop, updateProgress = noop,
        updateTimeDisplay = noop, updateChapterTitle = noop, setReturnHint = noop, hide = noop,
        updateSpeed = function(_, v) s.label = v end,
    }
    ms.showPlaybackBar = function(self) self.playback_bar = s.bar_override or s.bar end
    for _, name in ipairs{"_reserveMiniBarSpace", "_releaseMiniBarSpace", "_refreshPlaybackTimeUi",
            "_cacheResolvedXPointer", "_refreshLineView", "_refreshPlaybackBarTitles", "_startPositionPoller"} do
        ms[name] = noop
    end
    ms._shouldKeepOverlayBar = function() return false end
    ms._gotoSmilFragment = function(_, _, id)
        local e = book.cue_by_id[id]
        if not e then return false end
        s.gotos = s.gotos + 1
        s.page = e.page
        return true
    end
    ms._sentencePageBreakFraction = function(_, sentence)
        local e = book.cue_by_id[sentence.fragment_id]
        if e and e.page_to and s.page == e.page then return 0.5 end
        return nil
    end
    app._playAudioFile = function(_, path, playlist)
        local p = book.by_path[path]
        ms:start(path, p.timing, {}, nil, playlist or ms.playlist_files, path)
    end
    local playlist = {}
    for i, p in ipairs(book.parts) do playlist[i] = {path = p.path, name = tostring(i)} end
    s.playlist = playlist

    -- Ground truth: the last position heard, per file.
    local first = book.parts[opts.start or 1]
    s.truth = {file = first.path, pos = opts.at or 0}
    local first_cue = findCue(first.timing, s.truth.pos)
    s.page = first_cue.page
    s.max = {drift = 0, wrong = 0, blank = 0, page = 0}
    local runs = {wrong = 0, blank = 0, page = 0}

    function s:start()
        local p = book.parts[opts.start or 1]
        assert(ms:start(p.path, p.timing, {}, nil, playlist, p.path, opts.at), "session start")
        self.label = engine:getSpeed()
    end

    -- Heard audio of the running stream for one step.
    local paused_audio = 0
    local function stepAudio(dt)
        local st = engine._sim_stream
        if not (st and engine.is_playing and not engine.is_paused) then return end
        local dur = book.by_path[st.file].duration
        local decode_before = (mediaAt(st, st.played))
        if decode_before >= dur and not st.ended then return end
        -- Whole milliseconds, so the clock feed and the truth agree exactly.
        st.played_ms = st.played_ms + math.floor(dt * 1000 + 0.5)
        st.played = st.played_ms / 1000
        landQueued(st)
        if st.immediate then takeImmediate(st) end
        local decode = math.min(dur, (mediaAt(st, st.played)))
        if mode == "pulse" then
            local f = assert(io.open(st.clock, "a"))
            f:write(string.format("Time: %.3f sec; Latency: 0 usec.\r", st.played))
            f:close()
        end
        -- What reaches the ear: the decode position minus the content in flight.
        local a = math.max(st.start, decode_before - st.latency)
        local b = math.max(st.start, decode - st.latency)
        if decode >= dur then b = dur end   -- the tail drains at the end of a file
        if b > a then
            st.heard_from = st.heard_from or a
            st.heard_to = b
            s.truth = {file = st.file, pos = b}
            if ms.state == ms.STATE.PAUSED then
                if paused_audio == 0 then
                    violate(string.format("audio plays while paused, from %.2f s of %s", a, st.file))
                end
                paused_audio = paused_audio + dt
            end
        end
        if decode >= dur and not st.ended then
            st.ended = true
            -- The completion watcher: the process exits, playback completes.
            UI:scheduleIn(0.2, function()
                if engine._sim_stream ~= st or not engine.is_playing then return end
                engine.is_playing, engine.is_paused, engine._sim_stream = false, false, nil
                local cb = engine._on_complete
                if cb then cb() end
            end)
        end
    end

    -- Compare what is heard with the clock, the highlight and the page.
    local function check(dt)
        if ms.state ~= ms.STATE.PLAYING and ms.state ~= ms.STATE.PAUSED then return end
        if engine.current_path ~= s.truth.file then return end
        local p = book.by_path[s.truth.file]
        local cue = findCue(p.timing, s.truth.pos)
        local st = engine._sim_stream
        local running = st and engine.is_playing and not engine.is_paused
        if running and st.heard_to and math.abs((st.heard_to or 0) - s.truth.pos) < 1e-9 then
            local pos = engine:getPosition() - (engine.position_latency_s or 0)
            local d = math.abs(pos - s.truth.pos)
            if d > s.max.drift then s.max.drift = d end
        end
        -- Highlight: a wrong sentence, or none at all.
        if s.painted and s.painted ~= cue.fragment_id then
            runs.wrong = runs.wrong + dt
        else
            runs.wrong = 0
        end
        if not s.painted then runs.blank = runs.blank + dt else runs.blank = 0 end
        if cuePage(cue, s.truth.pos) ~= s.page then runs.page = runs.page + dt else runs.page = 0 end
        for k, v in pairs(runs) do
            if v > s.max[k] then s.max[k] = v end
        end
    end

    function s:run(seconds)
        local target = clock_ms + math.floor(seconds * 1000 + 0.5)
        while clock_ms < target do
            clock_ms = clock_ms + STEP_MS
            stepAudio(STEP_MS / 1000)
            runDue()
            check(STEP_MS / 1000)
        end
    end
    -- Run until the heard position reaches pos (in the current file).
    function s:runTo(pos, limit)
        local stop_at = clock_ms + math.floor((limit or 120) * 1000)
        while s.truth.pos < pos - 1e-9 and clock_ms < stop_at do self:run(STEP_MS / 1000) end
        assert(s.truth.pos >= pos - 1e-9, string.format("never reached %.2f s (at %.2f)", pos, s.truth.pos))
    end

    -- The speed the listener hears now (nil when nothing plays).
    function s:audibleSpeed()
        local st = engine._sim_stream
        if st and engine.is_playing and not engine.is_paused then
            local _, speed = mediaAt(st, st.played)
            return speed
        end
        return nil
    end

    -- Every jump between consecutive heard stretches: a replay (negative) or a skip.
    function s:continuity()
        local issues, prev = {}, nil
        for i = self.mark_from, #self.streams do
            local st = self.streams[i]
            if st.heard_from then
                if prev then
                    if prev.file == st.file then
                        local jump = st.heard_from - prev.heard_to
                        if math.abs(jump) > 0.05 then
                            local p = book.by_path[st.file]
                            local a = findCue(p.timing, math.min(st.heard_from, prev.heard_to))
                            local b = findCue(p.timing, math.max(st.heard_from, prev.heard_to))
                            issues[#issues + 1] = string.format("%s %.2f s at %.2f s (%s..%s)",
                                jump < 0 and "replayed" or "skipped", math.abs(jump), prev.heard_to,
                                a.fragment_id, b.fragment_id)
                        end
                    else
                        local prev_dur = book.by_path[prev.file].duration
                        if math.abs(prev.heard_to - prev_dur) > 0.05 or st.heard_from > 0.05 then
                            issues[#issues + 1] = string.format("part change lost audio: %s ended at %.2f of %.2f, %s began at %.2f",
                                prev.file, prev.heard_to, prev_dur, st.file, st.heard_from)
                        end
                    end
                end
                prev = st
            end
        end
        return issues
    end

    -- Sync assertions after a scenario. label: scenario name.
    function s:assertSync(label, lim)
        lim = lim or {}
        local errs = {}
        for _, v in ipairs(self.violations) do errs[#errs + 1] = v end
        for _, v in ipairs(self:continuity()) do errs[#errs + 1] = v end
        for _, e in ipairs(timer_errors) do errs[#errs + 1] = "error in a timer: " .. e end
        -- The highlight only moves forward (a replayed sentence would light up again).
        for i = 2, #self.paint_log do
            local a, b = self.paint_log[i - 1], self.paint_log[i]
            if b.t >= (self.paint_from or 0) and b.order < a.order then
                errs[#errs + 1] = string.format("highlight went back from %s to %s at t=%.2f", a.id, b.id, b.t)
            end
        end
        if self.max.drift > (lim.drift or 0.06) then
            errs[#errs + 1] = string.format("engine clock drifted %.2f s from the audio", self.max.drift)
        end
        if self.max.wrong > (lim.wrong or 0.11) then
            errs[#errs + 1] = string.format("a wrong sentence stayed highlighted for %.2f s", self.max.wrong)
        end
        if self.max.blank > (lim.blank or 0.5) then
            errs[#errs + 1] = string.format("no sentence highlighted for %.2f s", self.max.blank)
        end
        if self.max.page > (lim.page or 0.6) then
            errs[#errs + 1] = string.format("the page lagged the audio for %.2f s", self.max.page)
        end
        if app._readaloud_browsing_away then errs[#errs + 1] = "the reader was left browsing away (Return shown)" end
        if #errs > 0 then error(label .. ":\n    " .. table.concat(errs, "\n    "), 0) end
    end

    -- Where the listener is now, for assertions.
    function s:heard()
        local p = book.by_path[s.truth.file]
        local cue = findCue(p.timing, s.truth.pos)
        return s.truth.pos, cue, cuePage(cue, s.truth.pos)
    end

    -- The speed heard must become v within `within` seconds (else a violation).
    function s:expectSpeed(v, within, what)
        local waited = 0
        while waited < (within or 1.5) do
            local heard = self:audibleSpeed()
            if heard and math.abs(heard - v) < 0.001 then return true end
            self:run(0.05)
            waited = waited + 0.05
        end
        violate(string.format("%s: still hearing %s× %.1f s after asking for %s× (label %s, engine %s×)",
            what or "speed", tostring(self:audibleSpeed()), within or 1.5, v,
            tostring(self.p and self.p.playback_speed or self.label), tostring(engine:getSpeed())))
        return false
    end
    -- What the reader sees now is what they hear: sentence and page.
    function s:expectView(what)
        local _, c, page = self:heard()
        if self.painted ~= c.fragment_id or self.page ~= page then
            violate(string.format("%s: hearing %s on page %d, view shows %s on page %d", what,
                c.fragment_id, page, tostring(self.painted), self.page))
        end
    end
    -- Switch to another book's file: it opens on its first page, from its start.
    function s:openBook(path)
        local p = book.by_path[path]
        self.mark_from, self.paint_log = #self.streams + 1, {}
        self.page, self.truth = p.timing[1].page, {file = path, pos = 0}
        return p
    end
    return s
end

-- The shared test book. Chapter One (c1.xhtml, pages 1-3; a8 runs from page 2
-- onto page 3) and chapter Two from page 4 (c2.xhtml) in /b/one.mp4; chapter
-- Two continues in /b/two.mp4 (pages 7-8). /c/other.mp4 is another book.
function W.sampleBook()
    local pattern = {2.4, 3.1, 1.7, 2.8, 3.5, 2.2}
    local function cues(prefix, n, doc, first_page, per_page, span, from)
        local t = {}
        for i = 1, n do
            local k = (from or 0) + i
            local c = {id = prefix .. k, dur = pattern[(k - 1) % #pattern + 1], doc = doc,
                page = first_page + math.floor((i - 1) / per_page)}
            if span and i == span then c.page_to = c.page + 1 end
            t[i] = c
        end
        return t
    end
    local one = cues("a", 12, "c1.xhtml", 1, 4, 8)
    for _, c in ipairs(cues("b", 12, "c2.xhtml", 4, 4)) do one[#one + 1] = c end
    return W.book{
        {path = "/b/one.mp4", cues = one},
        {path = "/b/two.mp4", cues = cues("b", 8, "c2.xhtml", 7, 4, nil, 12)},
        {path = "/c/other.mp4", cues = cues("x", 10, "x1.xhtml", 1, 4)},
    }
end

-- Collect scenario results; print a summary; exit 1 when one failed.
function W.runner(title)
    local r = {failed = {}, passed = 0, skipped = {}}
    function r.case(name, fn)
        local ok, err = xpcall(fn, function(e)
            if type(e) == "string" and e:find("\n", 1, true) then return e end
            return debug.traceback(e, 2)
        end)
        if ok then
            r.passed = r.passed + 1
            print("ok    " .. name)
        else
            r.failed[#r.failed + 1] = name
            print("FAIL  " .. name .. "\n    " .. tostring(err))
        end
    end
    function r.skip(name, why)
        r.skipped[#r.skipped + 1] = name
        print("SKIP  " .. name .. ": " .. why)
    end
    function r.finish()
        print(string.format("%s: %d passed, %d failed, %d skipped", title, r.passed, #r.failed, #r.skipped))
        if #r.failed > 0 then os.exit(1) end
    end
    return r
end

return W
