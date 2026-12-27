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
--           engine's clock file (kept in memory) and the engine parses them.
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
-- What went wrong while time ran: errors in timers, and what the checker saw. W.case reports them at its end, so
-- neither a new session nor a helper that is not called loses one.
local timer_errors, seen_wrong = {}, {}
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
-- In KOReader's own unit, a whole number of microseconds: a time that is
-- compared with plain seconds goes as wrong here as on a Kobo.
function UI:getTime() return clock_ms * 1000 end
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
package.loaded.logger = {dbg = noop, info = noop, warn = noop, err = noop}
package.loaded["ui/time"] = {now = function() return clock_ms * 1000 end, s = function(n) return math.floor(n * 1e6) end,
    ms = function(n) return math.floor(n * 1e3) end, to_ms = function(x) return math.floor(x / 1e3 + 0.5) end,
    to_s = function(x) return x / 1e6 end}
package.loaded.audiobook_gettext = function(x) return x end
package.loaded["ui/geometry"] = {new = function(_, v) return v or {} end}
package.loaded["ui/event"] = {new = function(_, name, ...) return {name = name, args = {...}} end}
package.loaded["ui/widget/infomessage"] = {new = function(_, o) return o end}
package.loaded["ffi/util"] = {template = function(text, ...) -- as stock's
    local args = {...}
    if select("#", ...) == 0 then return text end
    return (text:gsub("%%([1-9][0-9]?)", function(i) return args[tonumber(i)] end))
end}
package.loaded.ffi = {C = {kill = function() return 0 end}, cdef = noop, new = function() return {} end,
    errno = function() return 0 end, os = "Linux"}

-- Clock files --------------------------------------------------------------------
-- A stream writes its clock file every 10 ms of virtual time. Their text stays
-- in memory: io.open and os.remove answer for these paths only (W.tmp ..
-- "/pulse-time-..."), as for a file whose writes are flushed at once: every
-- handle on a path shares its text, each has its own position, "a" writes at the
-- end, "w" empties the file for all of them, and a removed file lives on in the
-- handles it has. W.session compares that with a real file once. Any other mode,
-- read or function that takes a path is an error, so a new way of reading the
-- clock shows up here.
local CLOCK_NAME = "/pulse-time-"
local clock_files = {}  -- path -> {size, chunks = {{from = offset, text}, ...}}
local real_open, real_remove = io.open, os.remove
local function isClock(path)
    return type(path) == "string" and W.tmp and path:sub(1, #W.tmp + #CLOCK_NAME) == W.tmp .. CLOCK_NAME
end
local ClockFile = {}
ClockFile.__index = ClockFile
local function open(self, reads)
    if self.closed then error("attempt to use a closed file", 3) end
    if reads ~= nil and self.reads ~= reads then
        error("a clock file opened for " .. (self.reads and "reading" or "writing"), 3)
    end
    return self.file
end
function ClockFile:seek(whence, offset)
    local file = open(self)
    local base = assert(({set = 0, cur = self.at, ["end"] = file.size})[whence or "cur"], "seek: " .. tostring(whence))
    assert(base + (offset or 0) >= 0, "seek before the start")
    self.at = base + (offset or 0)
    return self.at
end
function ClockFile:read(what, ...)
    local file = open(self, true)
    assert(select("#", ...) == 0 and (what == "*a" or type(what) == "number" and what > 0), "read: " .. tostring(what))
    local stop = what == "*a" and file.size or math.min(file.size, self.at + what)
    if self.at >= stop then return what == "*a" and "" or nil end
    local chunks, i = file.chunks, #file.chunks
    while chunks[i].from > self.at do i = i - 1 end
    local first, parts = chunks[i].from, {}
    for k = i, #chunks do
        if chunks[k].from >= stop then break end
        parts[#parts + 1] = chunks[k].text
    end
    local text = table.concat(parts):sub(self.at - first + 1, stop - first)
    self.at = stop
    return text
end
function ClockFile:write(...)
    local file = open(self, false)
    local text = table.concat({...}) -- strings and numbers, as a file takes them
    if #text == 0 then return true end
    if self.appends then self.at = file.size end
    if self.at ~= file.size then
        -- Another handle emptied the file or wrote to it: over what is there, zeros up to it.
        local parts = {}
        for i, chunk in ipairs(file.chunks) do parts[i] = chunk.text end
        local all = table.concat(parts)
        all = all .. ("\0"):rep(self.at - #all)
        file.chunks = {{from = 0, text = all:sub(1, self.at) .. text .. all:sub(self.at + #text + 1)}}
        file.size = #file.chunks[1].text
    else
        file.chunks[#file.chunks + 1] = {from = file.size, text = text}
        file.size = file.size + #text
    end
    self.at = self.at + #text
    return true
end
function ClockFile:flush() open(self); return true end
function ClockFile:close() open(self); self.closed = true; return true end
io.open = function(path, mode, ...)
    if not isClock(path) then return real_open(path, mode, ...) end
    mode = (mode or "r"):gsub("b", "")
    assert(mode == "r" or mode == "w" or mode == "a", "a clock file opened as " .. mode)
    local file = clock_files[path]
    if mode == "r" and not file then return nil, path .. ": No such file or directory", 2 end
    if not file then
        file = {size = 0, chunks = {}}
        clock_files[path] = file
    elseif mode == "w" then
        file.size, file.chunks = 0, {}
    end
    return setmetatable({file = file, at = 0, reads = mode == "r", appends = mode == "a"}, ClockFile)
end
os.remove = function(path)
    if not isClock(path) then return real_remove(path) end
    if not clock_files[path] then return nil, path .. ": No such file or directory", 2 end
    clock_files[path] = nil
    return true
end
for _, at in ipairs{{io, "lines"}, {io, "input"}, {io, "output"}, {os, "rename"}} do
    local real = at[1][at[2]]
    at[1][at[2]] = function(path, ...)
        if isClock(path) or isClock((...)) then error("a clock file is in memory: no " .. at[2] .. " for it", 2) end
        return real(path, ...)
    end
end

-- What a file at `path` does while several handles are on it.
local function clockFileStory(path)
    local story = {}
    local function note(what, ...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = ("%q"):format(tostring((select(i, ...)))) end
        story[#story + 1] = what .. ": " .. table.concat(parts, " ")
    end
    local function write(f, ...) note("write", f:write(...)); f:flush() end
    local function contents(what)
        local f = io.open(path, "rb")
        note(what, f:seek("end"), f:seek("set"), f:read("*a"), f:read("*a"), f:read(1))
        f:close()
    end
    local first = io.open(path, "w")
    write(first, "o", "ld", 1)
    local reader, writer = io.open(path, "r"), io.open(path, "a")
    io.open(path, "w"):close()
    write(writer, "new")
    note("a reader from before the file was emptied", reader:read("*a"))
    contents("a new reader")
    write(writer, " and", " more")
    note("the first reader goes on", reader:read(4), reader:read("*a"), reader:seek())
    io.open(path, "w"):close()
    note("a reader past the end", reader:read(1), reader:read("*a"), reader:seek())
    contents("emptied")
    write(first, "x") -- still at its own position, 4
    contents("written past the end")
    note("remove", os.remove(path))
    write(writer, "y")
    note("the removed file", reader:seek("set", 4), reader:read("*a"), io.open(path, "r") == nil, (os.remove(path)))
    note("close", first:close(), reader:close(), writer:close(), pcall(writer.close, writer))
    return table.concat(story, "\n")
end
local clock_checked
local function checkClockFiles()
    if clock_checked or not W.tmp then return end
    clock_checked = true
    local real, memory = clockFileStory(W.tmp .. "/clock-check"), clockFileStory(W.tmp .. CLOCK_NAME .. "check")
    assert(real == memory, "a clock file in memory is not a file:\n" .. real .. "\n--- in memory:\n" .. memory)
end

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
function W.timerErrors() return timer_errors end

-- A book: parts of cues. Each cue: {id, dur, doc, page, page_to?, frag?, gap?}.
-- `gap`: seconds without a cue before it (narration goes on there). `tail` of a
-- part: seconds of its audio file after its last cue.
-- Times are kept on the 10 ms grid so boundaries fall exactly on a step.
-- `id` names the cue in a test and is the only one of its kind; `frag` is the
-- identifier in the book, which real books repeat in every chapter file (the
-- same as `id` when left out). book.cueOf finds the cue of one of the app's
-- own entries: by its chapter file and identifier together. A chapter file
-- outside OPS/text/ is named with its folder ("one/chapter.xhtml").
function W.book(parts)
    local book = {parts = {}, by_path = {}, cue_by_id = {}, chapters = {}}
    local by_ref = {}
    local function ref(doc, frag) return tostring(doc):gsub("^OPS/", ""):gsub("^text/", "") .. "#" .. tostring(frag) end
    function book.cueOf(entry)
        if entry.text_doc then return by_ref[ref(entry.text_doc, entry.fragment_id)] end
        return book.cue_by_id[entry.fragment_id]
    end
    local order = 0
    for _, part in ipairs(parts) do
        local t, timing = 0, {}
        for i, c in ipairs(part.cues) do
            local dur_ms = math.floor(c.dur * 1000 + 0.5)
            t = t + math.floor((c.gap or 0) * 1000 + 0.5)
            local e = {start_time = t / 1000, end_time = (t + dur_ms) / 1000, text = c.id, id = c.id,
                fragment_id = c.frag or c.id, text_doc = c.doc, audio_path = part.path, page = c.page, page_to = c.page_to, idx = i,
                order = order + i}
            timing[i] = e
            book.cue_by_id[c.id] = e
            assert(not by_ref[ref(c.doc, e.fragment_id)], "one identifier twice in a chapter file")
            by_ref[ref(c.doc, e.fragment_id)] = e
            t = t + dur_ms
        end
        order = order + #part.cues
        local p = {path = part.path, timing = timing, duration = t / 1000 + (part.tail or 0)}
        book.parts[#book.parts + 1] = p
        book.by_path[part.path] = p
    end
    return book
end

-- Media position `T` output seconds into a stream, and its speed.
local function mediaAt(st, T)
    return st.start + T * st.speed, st.speed
end

-- Cue i's page at content position pos (a spanning cue turns at its middle).
local function cuePage(e, pos)
    if e.page_to and pos >= (e.start_time + e.end_time) / 2 then return e.page_to end
    return e.page
end
local function onPage(e, page)
    return page >= e.page and page <= (e.page_to or e.page)
end
-- Outside every cue: the last one that has started, or the first one.
local function findCue(timing, pos)
    for i = #timing, 2, -1 do
        if pos >= timing[i].start_time then return timing[i], i end
    end
    return timing[1], 1
end

-- A session: engine + sync + view for one book ----------------------------------
-- opts: mode ("pulse" | "wall"), latency (wall only), speed (saved setting),
--       settings (plugin settings), start (part index), at (start position).
function W.session(book, opts)
    opts = opts or {}
    checkClockFiles()
    timers = {}
    local mode = opts.mode or "pulse"
    local tmp = assert(W.tmp, "set W.tmp to a temporary directory")
    local settings = {playback_speed = opts.speed or 1.0}
    for k, v in pairs(opts.settings or {}) do settings[k] = v end

    local s = {book = book, mode = mode, settings = settings, streams = {}, events = {},
        gotos = 0, page = 1, painted = nil, label = nil, violations = {}, paint_log = {}, mark_from = 1}
    local function violate(msg)
        msg = string.format("t=%.2f %s", now(), msg)
        if #s.violations < 40 then s.violations[#s.violations + 1] = msg end
        if #seen_wrong < 40 then seen_wrong[#seen_wrong + 1] = msg end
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
        _smil_by_file = {}, _smil_parser = {partReady = function() return true end},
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
            local e = book.cueOf(cue)
            if e and onPage(e, s.page) then
                s.painted = e.id
                local last = s.paint_log[#s.paint_log]
                if not last or last.id ~= e.id then
                    s.paint_log[#s.paint_log + 1] = {id = e.id, t = now(), order = e.order}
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
        -- The gain the real decode command carries (unity with the volume on the device).
        local gain = self._decodeGain and self:_decodeGain() or self._volume or 1
        local st = {file = self.current_path, start = offset, speed = self._playback_speed or 1, volume = gain,
            played = 0, played_ms = 0, gen = gen, spawned_at = now(), latency = 0}
        if mode == "pulse" then
            -- As _playFfmpegPipe's PulseAudio branch: clock from the stream time.
            st.clock = tmp .. "/pulse-time-" .. gen .. "-" .. #s.streams
            self._pulse_clock = self._newPulseClock and self:_newPulseClock(st.clock, offset)
                or {path = st.clock, start = offset, last = offset, speed = self._playback_speed or 1}
            os.remove(st.clock)
            self.position_latency_s = 0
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
            "_cacheResolvedXPointer", "_refreshPlaybackBarTitles", "_startPositionPoller"} do
        ms[name] = noop
    end
    ms._shouldKeepOverlayBar = function() return false end
    ms._gotoSmilFragment = function(_, text_doc, id)
        local e = book.cueOf{text_doc = text_doc, fragment_id = id}
        if not e then return false end
        s.gotos = s.gotos + 1
        s.page = e.page
        return true
    end
    ms._sentencePageBreakFraction = function(_, sentence)
        local e = book.cueOf(sentence)
        if e and e.page_to and s.page == e.page then return 0.5 end
        return nil
    end
    -- As main.lua's overlay branch: opts.paused_at holds the part paused
    -- there, opts.start_at starts it playing there.
    app._playAudioFile = function(_, path, playlist, _, o)
        local p = book.by_path[path]
        local paused_at = o and o.paused_at
        ms:start(path, p.timing, {}, nil, playlist or ms.playlist_files, path,
            paused_at or (o and o.start_at), paused_at and {start_paused = true} or nil)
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
        -- A failed worker produces no more audio while the watcher catches up.
        if st.process and st.process.ended then return end
        local dur = book.by_path[st.file].duration
        local decode_before = (mediaAt(st, st.played))
        if decode_before >= dur and not st.ended then return end
        -- Whole milliseconds, so the clock feed and the truth agree exactly.
        st.played_ms = st.played_ms + math.floor(dt * 1000 + 0.5)
        st.played = st.played_ms / 1000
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
            -- The process exits. With a process of its own (start-world.lua)
            -- the app's watcher finds that out; without one nothing would, so
            -- playback completes here.
            if st.process then st.process.ended = true; return end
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
        if s.painted and s.painted ~= cue.id then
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
    -- The app is busy: time passes and the audio plays on, but no timer runs.
    function s:hold(seconds)
        for _ = 1, math.floor(seconds * 1000 / STEP_MS + 0.5) do
            clock_ms = clock_ms + STEP_MS
            stepAudio(STEP_MS / 1000)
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
                                a.id, b.id)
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
        W.counted()
        lim = lim or {}
        local errs = {}
        for _, v in ipairs(self.violations) do errs[#errs + 1] = v end
        for _, v in ipairs(self:continuity()) do errs[#errs + 1] = v end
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
        W.counted()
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
        W.counted()
        local _, c, page = self:heard()
        if self.painted ~= c.id or self.page ~= page then
            violate(string.format("%s: hearing %s on page %d, view shows %s on page %d", what,
                c.id, page, tostring(self.painted), self.page))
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

-- On Fern's shared library: T.use("speed-world") is this world with the plugin under
-- test loaded and an empty folder in W.tmp, and with
--   W.check(ok, message)  a counted check; the first one that fails ends its case
--   W.case(name, fn)      one scenario; after a failure the next one still runs. It fails when it checked
--                         nothing, when a timer ended in an error, and when the checker saw something wrong
--                         (s.violate), whether or not the case asks. assertSync, expectSpeed and expectView
--                         count as checks. An error in a timer outside a case fails the test at its end.
-- The world replaces LuaJIT's ffi: take T.stock() and T.use("process") before it.
return setmetatable(W, {__call = function(_, T)
    W.tmp = T.folder()
    W.load(T.plugin())
    function W.counted() T.checks = T.checks + 1 end
    function W.check(ok, message)
        W.counted()
        if not ok then error(tostring(message or "a check failed"), 2) end
        return ok
    end
    local function takeTimerErrors()
        local found = timer_errors
        timer_errors = {}
        for i, err in ipairs(found) do found[i] = "error in a timer: " .. tostring(err) end
        return found
    end
    local outside = {} -- errors of timers that ran in no case
    local function keepOutside()
        for _, err in ipairs(takeTimerErrors()) do outside[#outside + 1] = err end
    end
    function W.case(name, fn)
        keepOutside()
        seen_wrong = {}
        local before = T.checks
        local ok, err = xpcall(fn, function(e)
            if type(e) == "string" and e:find("\n", 1, true) then return e end
            return debug.traceback(e, 2)
        end)
        local wrong = takeTimerErrors()
        if not ok then
            table.insert(wrong, 1, tostring(err))
        else
            for _, seen in ipairs(seen_wrong) do wrong[#wrong + 1] = seen end
            if T.checks == before then wrong[#wrong + 1] = "the case checked nothing" end
        end
        if #wrong > 0 then T.failed(name .. ": " .. table.concat(wrong, "\n    ")) end
    end
    T.atexit(function()
        keepOutside()
        for _, err in ipairs(outside) do T.failed("outside a case: " .. err) end
    end)
    return W
end})
