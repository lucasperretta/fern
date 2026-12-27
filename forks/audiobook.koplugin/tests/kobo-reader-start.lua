-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/epubmediaoverlay.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- What happens between a tap on Play and the first word:
--  * the start waits for the route to the headphones or speaker, plays the exact sentence once when it is there,
--    and drops a request that is out of date (another book, sleep, a stop, a newer tap);
--  * "Loading audiobook…" belongs to the first start of a reading session. Playing another sentence of the same
--    book checks the route again without it;
--  * reading the narration timing of a book happens in the background, never on the interface;
--  * Play narration from here leaves "browsing away" alone until the start goes ahead;
--  * a track replaced while the headphones connect does not start.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
local tick, events, route, powered, power_ok, supported, connected, visible
local UI = k.ui.manager
function UI:show(widget) visible = widget; events[#events + 1] = widget.title or widget.text end
function UI:close(widget)
    visible = nil
    events[#events + 1] = "close " .. (widget.title or widget.text)
    if widget.dismiss_callback then widget.dismiss_callback() end
end
function UI:tickAfterNext(job) assert(not tick, "one step at a time"); tick = job end
function UI:isWidgetShown(widget) return widget.shown end
UI.nextTick = UI.tickAfterNext
local message = { new = function(_, options) return options end }
T.module("ui/widget/infomessage", message)
package.loaded.kobo_theme = {} -- with Fern's theme the notice has a Cancel button
T.module("ui/widget/buttondialog", { new = function(_, options)
    options.onClose = function(self)
        self.tap_close_callback()
        UI:close(self)
    end
    return options
end })
local btui = { showPlaybackDevicePicker = function(_, callback, opts)
    connected = callback
    -- A radio power failure opens the picker in its power state, without a queued sentence.
    events[#events + 1] = opts and opts.initial == "power" and "picker power: " .. opts.failure or "picker"
end }
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn = function() end -- the plugin's log
local app = dofile(T.plugin() .. "/main.lua")
for name, value in pairs({ UIManager = UI, InfoMessage = message, BtUI = btui }) do
    T.upvalue(app._startReaderAudiobook, name, value)
end
local radio = {
    supportsAutoReadAlongBluetooth = function() return supported end,
    readAlongPulseSink = function()
        events[#events + 1] = "probe route"
        return route
    end,
    isPowered = function() return powered end,
    cancelReadAlongBluetooth = function() end,
    powerOnReadAlong = function(_, active, done)
        events[#events + 1] = "power on"
        UI:tickAfterNext(function() if active() then done(power_ok) end end)
    end,
}

local function setup()
    tick, events, route, powered, power_ok, supported, connected, visible = nil, {}, true, true, true, true, nil, nil
    return setmetatable({
        ui = {document = {}},
        bt_manager = radio,
        getSetting = function() end,
    }, {__index = app})
end
local function step()
    local run = assert(tick)
    tick = nil
    run()
end
local function launch(self)
    self:_startReaderAudiobook(function() events[#events + 1] = "play" end)
end
-- Every notice, route check and start so far, in order.
local function happened(...)
    T.eq(table.concat(events, "|"), table.concat({...}, "|"), "what happened by line " .. debug.getinfo(2, "l").currentline)
end

do
    local plugin = setup()
    plugin._init_ok, plugin.media_sync = true, {}
    plugin.ui.document.file = "/fixture.epub"
    plugin._audioOutputReady = function() return true end
    local panel = { shown = true }
    function plugin:_startMediaPlaybackForDocument(path, changed)
        check(panel.modal and path == "/fixture.epub", "start inserts the player underneath the shown panel")
        changed()
    end
    local started = 0
    plugin:startMediaPlayback{ underneath = panel, on_state_changed = function() started = started + 1 end }
    step()
    check(started == 1 and panel.modal == nil, "completion restores the panel's previous stacking rules")
end

do
    local plugin = setup()
    local entry = { audio_path = "/resume.m4b", start_time = 25 }
    plugin._getSavedAlignedPosition = function() return 25 end
    plugin._resumeEntryFromSave = function() return entry end
    local started = 0
    plugin:_promptResumeAlignedPlayback("/fixture.epub", {}, {}, function(got)
        check(got == entry)
        started = started + 1
    end)
    check(started == 1 and #events == 0, "Play resumes in one action without showing a confirmation")

    local remembered, played
    plugin.ui.doc_settings = {
        readSetting = function() return remembered end,
        saveSetting = function(_, _, value) remembered = value end,
    }
    plugin._hasMediaOverlays = function() return false end
    plugin._findMatchingAudiobook = function(_, _, previous)
        check(previous == remembered)
        return "/matched.m4b"
    end
    plugin._init_ok, plugin.media_sync = true, {}
    plugin.ui.document.file = "/fixture.epub"
    plugin._audioOutputReady = function() return true end
    plugin._getSavedPosition = function() return 47 end
    plugin._startAudioFile = function(_, path, _, position)
        check(position == 47)
        played = path
    end
    plugin:startMediaPlayback()
    step()
    check(played == remembered and played == "/matched.m4b",
        "find, remember and play the matched file without a confirmation")
    happened("Loading audiobook…", "probe route", "close Loading audiobook…")
end

local self = setup()
launch(self)
launch(self)
happened("Loading audiobook…")
step()
happened("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

self = setup()
route = false
launch(self)
step()
happened("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")

self = setup()
route, powered = false, false
launch(self)
step()
happened("Loading audiobook…", "probe route", "power on")
step()
happened("Loading audiobook…", "probe route", "power on", "close Loading audiobook…", "picker")

self = setup()
route, powered, power_ok = false, false, false
launch(self)
step()
step()
happened("Loading audiobook…", "probe route", "power on", "close Loading audiobook…",
    "picker power: Could not turn Bluetooth on. Check Bluetooth on Kobo Home and try again.")
check(connected == nil, "power failure must not queue the sentence")

self = setup()
launch(self)
self.ui.document = {}
step()
happened("Loading audiobook…", "close Loading audiobook…")

self = setup()
launch(self)
local cancel = visible.buttons[1][1]
check(cancel.text == "Cancel")
cancel.callback()
step()
happened("Loading audiobook…", "close Loading audiobook…")

self = setup()
supported = false
launch(self)
happened("play")

local function requestSentence(self, sentence)
    self:_startReaderAudiobook(function() events[#events + 1] = sentence end, true)
end
self = setup()
route = false
requestSentence(self, "tapped sentence")
step()
check(connected)
happened("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")
route = true
check(connected())
check(not connected(), "a duplicate success must not play again")
step()
check(events[#events - 1] == "tapped sentence")

self = setup()
route = false
requestSentence(self, "old sentence")
step()
local old = connected
requestSentence(self, "new sentence")
step()
route = true
check(not old())
check(connected())
step()
check(events[#events - 1] == "new sentence")

for _, invalidate in ipairs({
    function(app) app.ui.document = {} end,
    function(app) app._bt_suspended = true end,
    function(app) app:stopReadAlong() end,
    function(app) app:_cancelOverlayLoad("stopped") end,
}) do
    self = setup()
    route = false
    requestSentence(self, "stale sentence")
    step()
    invalidate(self)
    route = true
    check(not connected() and not tick)
end


self = setup()
route, powered = false, false
launch(self)
self:holdReadAlongBluetooth(true)
step()
happened("Loading audiobook…", "close Loading audiobook…")

-- A fresh manual Play can turn the radio back on. Dismissing its notice
-- while the adapter starts cancels the pending playback and picker.
self = setup()
route, powered = false, false
launch(self)
step()
check(visible.dismissable)
visible:onClose()
step()
happened("Loading audiobook…", "probe route", "power on", "close Loading audiobook…")

self = setup()
self.ui.document, self.media_sync = nil, {}
route, powered = false, false
self._startAudioFile = function(_, path, files, position)
    check(path == "track.m4b" and files[1] == path and position == 26)
    events[#events + 1] = "play file"
end
self:_doPlayAudioFile("track.m4b", {"track.m4b"}, 26)
step()
step()
check(connected)
route = true
check(connected("12:34:56:78:9A:BC"))
step()
check(events[#events - 1] == "play file")

do
    -- Exercise both entry points with the background worker unavailable.
    -- A cache file may exist but be unusable (for example, missing audio).
    UI.forceRePaint = function() end
    local cache_file, cached_timing, blocking_reads = false, nil, 0
    local real_dofile = dofile
    local parser = {
        hasTimingCache = function() return cache_file end,
        partReady = function() return true end,
        loadFromEpub = function(_, _, _, _, cache_only)
            if not cache_only then blocking_reads = blocking_reads + 1 end
            return cached_timing
        end,
    }
    local worker = { available = function() return false end }
    T.upvalue(app._startSmilPlayback, "PLUGIN_PATH", T.plugin() .. "/")
    dofile = function(path)
        if path == T.plugin() .. "/epubmediaoverlay.lua" then return { new = function() return parser end } end
        if path == T.plugin() .. "/overlayloader.lua" then return worker end
        return real_dofile(path)
    end

    for _, has_cache_file in ipairs{ false, true } do
        for _, start in ipairs{ app._startSmilPlayback, app._startSmilPlaybackFromSelection } do
            self = setup()
            self.ui.document.file, self.media_sync = "/fixture.epub", {}
            cache_file = has_cache_file
            start(self, "/fixture.epub", nil, false)
            check(blocking_reads == 0, "a cache miss must not parse on the UI thread")
            check(visible.text == "Could not load the built-in audiobook. Try again.",
                "explain that the load failed when the worker is unavailable")
        end
    end

    -- A successful worker supplies both Play entry points even if the timing
    -- file is missing or unusable. The UI thread never reopens the EPUB.
    local doc_path = "/fixture.epub"
    local entry = {
        audio_path = "/fixture.m4b", start_time = 12, text_doc = "fixture.xhtml",
    }
    local result = {
        timing = { entry },
        chapter_titles = { ["fixture.xhtml"] = "Fixture chapter" },
        spine_hrefs = { "fixture.xhtml" },
    }
    local done
    worker.available = function() return true end
    worker.start = function(_, _, _, _, callback)
        done = callback
        return { cancel = function() end }
    end
    local function prepare()
        local plugin = setup()
        plugin.ui.document.file = doc_path
        plugin.ui.document.getXPointer = function() return "/DocFragment[1]" end
        plugin._removeOverlayCacheFor = function() end
        plugin._entryOnCurrentPage = function(_, loaded_parser, timing)
            check(loaded_parser._spine_hrefs[1] == "fixture.xhtml")
            return timing[1]
        end
        plugin._matchSmilEntryFromSelection = function(_, selection, timing, loaded_parser)
            check(selection.tapped_word and loaded_parser._spine_hrefs[1] == "fixture.xhtml")
            return timing[1]
        end
        plugin._saveAlignedPosition = function() end
        plugin._ensureBtMediaControl = function() end
        plugin.media_sync = {
            showPlaybackBar = function() end,
            _shouldKeepOverlayBar = function() return false end,
            stop = function() end,
        }
        return plugin
    end
    local changed = 0
    local options = { on_state_changed = function() changed = changed + 1 end }
    for _, from_selection in ipairs{ false, true } do
        self = prepare()
        cache_file, cached_timing = false, nil
        local started, card_state = 0
        self.ui._kobo_panel = {
            visible = true,
            refreshNarrationCard = function()
                card_state = self._overlay_job and "loading" or self.media_sync.state
            end,
        }
        function self.media_sync:start(path, timing, chapters, _, _, _, position)
            check(path == entry.audio_path and timing[1] == entry and position == entry.start_time)
            check(chapters[1].title == "Fixture chapter")
            self.state = "playing"
            started = started + 1
        end
        if from_selection then
            self:_startSmilPlaybackFromSelection(doc_path, { tapped_word = true }, false)
        else
            changed = 0
            self:_startSmilPlayback(doc_path, nil, false, options)
            check(changed == 1, "a cold load reports the worker starting")
            local active_job = self._overlay_job
            cache_file, cached_timing = true, {}
            self:_startSmilPlayback(doc_path, nil, false, options)
            check(self._overlay_job == active_job and changed == 2 and not visible,
                "Play waits for the worker callback even if the timing file has appeared")
            cached_timing = nil -- a file remains after a partial write
        end
        check(self._overlay_job and started == 0 and blocking_reads == 0 and not visible)
        step()
        check(card_state == "loading", "an open panel sees loading regardless of which control started it")
        done(result)
        check(started == 1 and not self._overlay_job and blocking_reads == 0 and not visible,
            "successful worker timing must reach playback even when the disk cache write failed")
        step()
        check(card_state == "playing", "an open panel sees playback even without a job callback")
    end

    -- Keep the audiobook bar still prepares the idle player when Play
    -- from Home is canceled or Bluetooth fails to turn on.
    for _, outcome in ipairs{ "cancel", "power failure" } do
        self = prepare()
        cache_file, cached_timing, route, powered, power_ok = true, result.timing, false, false, false
        self._hasMediaOverlays = function() return true end
        self._getSavedAlignedPosition = function() return nil end
        local pinned = 0
        self.media_sync.pinOverlayChrome = function() pinned = pinned + 1 end
        requestSentence(self, "unexpected playback")
        step()
        local notice = assert(self._audiobook_start_notice)
        self:_restoreAlignedOverlaySession()
        check(self._audiobook_start_notice == notice)
        if outcome == "cancel" then notice.buttons[1][1].callback() end
        step()
        check(pinned == 1, outcome .. " lost the idle player")
        check(not self._audiobook_start_notice and not self._audiobook_pending_start and not connected)
        check(not table.concat(events, "|"):find("unexpected playback"))
    end

    -- The same delay can land while Bluetooth is still powering on.
    self = prepare()
    cache_file, cached_timing, route, powered = false, nil, false, false
    self._hasMediaOverlays = function() return true end
    requestSentence(self, "on power")
    step()
    local notice = assert(self._audiobook_start_notice)
    self:_restoreAlignedOverlaySession()
    check(self._audiobook_start_notice == notice, "preparation must preserve Play while Bluetooth powers on")
    powered = true
    step()
    route = true
    check(connected and connected())
    step()
    check(events[#events - 1] == "on power")
    self:_cancelOverlayLoad("test")

    -- Play from Home can reach Choose a device before the delayed
    -- preparation of the player starts on a book with no cached timing.
    self = prepare()
    cache_file, cached_timing, route = false, nil, false
    self._hasMediaOverlays = function() return true end
    requestSentence(self, "from Home")
    step()
    local waiting = assert(connected)
    self:_restoreAlignedOverlaySession()
    check(self._audiobook_pending_start, "preparing the player must not cancel Play")
    route = true
    check(waiting() and not waiting(), "stereo resumes the waiting start exactly once")
    step()
    check(events[#events - 1] == "from Home")
    self:_cancelOverlayLoad("test")

    self = prepare()
    self:_startSmilPlayback(doc_path, nil, false)
    self:_cancelOverlayLoad("test")
    done(result)
    check(not self._overlay_job and not self._smil_timing_data and blocking_reads == 0 and not visible,
        "cancelled workers cannot restart playback")
    dofile = real_dofile

    -- The parser validates an existing cache and never opens the archive
    -- on this call, even when a cache file exists but cannot be decoded.
    local Overlay = dofile(T.plugin() .. "/epubmediaoverlay.lua")
    local timing = { { audio_path = "/fixture.m4b" } }
    local valid_cache
    local real_parser = Overlay:new{
        hasTimingCache = function() return true end,
        _ensureCacheDir = function() return "/fixture-cache" end,
        _epubFingerprint = function() return "10:100" end,
        _loadTimingCache = function() return valid_cache end,
        _findOpfPath = function() error("UI-thread parse") end,
    }
    check(not real_parser:loadFromEpub("/fixture.epub", T.plugin(), nil, true))
    valid_cache = { timing = timing, chapter_titles = { "Fixture" }, spine_hrefs = { "fixture.xhtml" } }
    check(real_parser:loadFromEpub("/fixture.epub", T.plugin(), nil, true) == timing)
    check(real_parser._chapter_titles[1] == "Fixture" and real_parser._spine_hrefs[1] == "fixture.xhtml")
end

do
    -- "Loading audiobook…" on the first start of a reading session only. Without Fern's theme the notice is a
    -- plain message.
    package.loaded.kobo_theme = nil
    local STATE = { STOPPED = 0, PLAYING = 1, PAUSED = 2 }

    local function session(state)
        local self = setup()
        local ms = { STATE = STATE, state = state or STATE.STOPPED, overlay_mode = true,
            media_engine = { current_path = "/book/audio/part1.mp3" } }
        self.ui.document.file, self.media_sync, self._smil_doc_path = "/books/a.epub", ms, "/books/a.epub"
        return self
    end
    local function tapSentence(self, name)
        self:_startReaderAudiobook(function() events[#events + 1] = name or "play" end, true)
    end

    -- First start of the session (nothing playing yet; also an armed restore).
    self = session(STATE.STOPPED)
    tapSentence(self)
    step()
    happened("Loading audiobook…", "probe route", "play", "close Loading audiobook…")
    check(self._audiobook_start_notice == nil)

    -- Re-position while playing: no notice, no close, nothing painted.
    self = session(STATE.PLAYING)
    tapSentence(self)
    happened()
    tapSentence(self, "ignored")   -- same-tick duplicate stays guarded
    step()
    happened("probe route", "play")
    check(self._audiobook_start_notice == nil, "quiet start must not leave a token behind")
    tapSentence(self, "next")      -- and the next tap goes through
    step()
    happened("probe route", "play", "probe route", "next")

    -- Re-position while paused: same as playing.
    self = session(STATE.PAUSED)
    tapSentence(self)
    step()
    happened("probe route", "play")

    -- Headphones gone mid-session: straight to the picker, no notice flash;
    -- the queued sentence still plays once the route comes back.
    self = session(STATE.PAUSED)
    route = false
    tapSentence(self, "queued")
    step()
    happened("probe route", "picker")
    route = true
    check(connected("AA:BB"))
    step()
    happened("probe route", "picker", "probe route", "queued")

    -- Radio off mid-session is a genuine wait: the notice appears for it and
    -- paints before the first (blocking) power-on step.
    self = session(STATE.PLAYING)
    route, powered = false, false
    tapSentence(self)
    step()
    happened("probe route", "Loading audiobook…")
    step()
    happened("probe route", "Loading audiobook…", "power on")
    step()
    happened("probe route", "Loading audiobook…", "power on", "close Loading audiobook…", "picker")
    check(self._audiobook_start_notice == nil)

    -- The deferred power-on is still guarded: a book change in between drops it.
    self = session(STATE.PLAYING)
    route, powered = false, false
    tapSentence(self)
    step()
    self.ui.document = { file = "/books/b.epub" }
    step()
    happened("probe route", "Loading audiobook…", "close Loading audiobook…")
    check(self._audiobook_start_notice == nil)

    -- A quiet start is invalidated by a book change like a loud one.
    self = session(STATE.PLAYING)
    tapSentence(self)
    self.ui.document = { file = "/books/b.epub" }
    step()
    happened()
    check(self._audiobook_start_notice == nil)

    -- After a hard stop the notice is back.
    self = session(STATE.PLAYING)
    self.media_sync.state = STATE.STOPPED
    tapSentence(self)
    step()
    happened("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

    -- After a book change (session for another book still referenced) it shows.
    self = session(STATE.PLAYING)
    self.ui.document = { file = "/books/b.epub" }
    tapSentence(self)
    step()
    happened("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

    -- Not a read-along session (plain audio file) keeps the notice.
    self = session(STATE.PLAYING)
    self.media_sync.overlay_mode = false
    tapSentence(self)
    step()
    happened("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

    -- A different plain audio file started during a live read-along session is a real load.
    self = session(STATE.PLAYING)
    self:_startReaderAudiobook(function() events[#events + 1] = "play file" end, true, nil, true)
    step()
    happened("Loading audiobook…", "probe route", "play file", "close Loading audiobook…")

    -- A route probe that throws must not strand the quiet token: the next tap still plays.
    self = session(STATE.PLAYING)
    local probe = radio.readAlongPulseSink
    radio.readAlongPulseSink = function() error("dbus gone") end
    tapSentence(self)
    step()
    radio.readAlongPulseSink = probe
    check(self._audiobook_start_notice == nil, "a failing probe must clear the quiet token")
    events = {}
    tapSentence(self, "after error")
    step()
    happened("probe route", "after error")
    package.loaded.kobo_theme = {}
end

-- Play narration from here keeps "browsing away" until the start goes ahead.
do
    local real_dofile = dofile
    dofile = function(path)
        if path:match("epubmediaoverlay%.lua$") then return {} end
        return real_dofile(path)
    end
    local entry = {fragment_id = "f1", start_time = 5, text_doc = "c1.xhtml"}
    local hides, started_away
    local function fromHere()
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
        }, {__index = app})
    end
    -- Output not ready: nothing starts, the reader stays browsing away.
    self = fromHere()
    self._audioOutputReady = function() return false end
    self:startAlignedAudioFromSelection({text = "x"})
    check(self._readaloud_browsing_away == true and hides == 0, "no output: browsing-away must stay")
    -- Route check pending or refused (picker open, Cancel).
    self = fromHere()
    self._startReaderAudiobook = function() end
    self:startAlignedAudioFromSelection({text = "x"})
    check(self._readaloud_browsing_away == true and hides == 0, "route refused: browsing-away must stay")
    -- Double tap on a word without aligned narration.
    self = fromHere()
    self._matchSmilEntryFromSelection = function() end
    self:startAlignedAudioFromSelection({text = "x", tapped_word = true})
    check(self._readaloud_browsing_away == true and hides == 0, "no aligned word: browsing-away must stay")
    -- The start goes ahead: it can still wait for its audio part, so it clears
    -- this itself when it begins (tests/kobo-play-start.lua).
    self = fromHere()
    self:startAlignedAudioFromSelection({text = "x"})
    check(started_away == true and hides == 0, "play-from-here leaves browsing-away to the start itself")
    dofile = real_dofile
end

-- A track that was replaced while the headphones connected does not start: the real Play callback of a
-- prepared, stopped track.
do
    local waiting
    local ms = dofile(T.plugin() .. "/mediasync.lua"):new{plugin = {
        _startReaderAudiobook = function(_, start, queued)
            check(queued, "Play must remember the stopped track while headphones connect")
            waiting = start
        end,
    }}
    local noop = function() end
    ms.overlay_mode = true
    ms.media_engine = {current_path = "track.m4b", getVolume = function() return 75 end}
    ms.getSpeed = function() return 1 end
    ms._refreshPlaybackBarTitles, ms._reserveMiniBarSpace = noop, noop
    local loadFile = dofile
    dofile = function(path)
        if path:find("audiobookplayer", 1, true) then
            return {new = function(_, options) options.show = noop; return options end}
        end
        return loadFile(path)
    end
    ms:showPlaybackBar()
    dofile = loadFile
    ms.playback_bar.on_play_pause()
    check(waiting and ms.state == ms.STATE.STOPPED)
    ms._chain_generation = ms._chain_generation + 1
    waiting()
    check(ms.state == ms.STATE.STOPPED, "a superseded track must stay stopped")
end
T.finish()
