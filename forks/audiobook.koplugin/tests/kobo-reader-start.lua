local root = assert(arg[1])
local tick, events, route, powered, power_ok, supported, connected, visible
local UI = {
    show = function(_, widget) visible = widget; events[#events + 1] = widget.title or widget.text end,
    close = function(_, widget)
        visible = nil
        events[#events + 1] = "close " .. (widget.title or widget.text)
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    tickAfterNext = function(_, job) assert(not tick); tick = job end,
    isWidgetShown = function(_, widget) return widget.shown end,
}
UI.nextTick = UI.tickAfterNext
local message = { new = function(_, options) return options end }
package.loaded.kobo_theme = {}
package.loaded["ui/widget/buttondialog"] = { new = function(_, options)
    options.onClose = function(self)
        self.tap_close_callback()
        UI:close(self)
    end
    return options
end }
local btui = { showPlaybackDevicePicker = function(_, callback, opts)
    connected = callback
    -- A radio power failure opens the picker in its power state, without a queued sentence.
    events[#events + 1] = opts and opts.initial == "power" and "picker power: " .. opts.failure or "picker"
end }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, data) return data end }
package.loaded.logger = { warn = function() end }
package.loaded.audiobook_gettext = function(s) return s end
local app = dofile(root .. "/main.lua")
local upvalues = {UIManager = UI, InfoMessage = message, BtUI = btui}
for i = 1, 20 do
    local name = debug.getupvalue(app._startReaderAudiobook, i)
    if upvalues[name] then debug.setupvalue(app._startReaderAudiobook, i, upvalues[name]) end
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
local function check(...)
    assert(table.concat(events, "|") == table.concat({...}, "|"), table.concat(events, "|"))
end

do
    local plugin = setup()
    plugin._init_ok, plugin.media_sync = true, {}
    plugin.ui.document.file = "/fixture.epub"
    plugin._audioOutputReady = function() return true end
    local panel = { shown = true }
    function plugin:_startMediaPlaybackForDocument(path, changed)
        assert(panel.modal and path == "/fixture.epub", "start inserts the player underneath the shown panel")
        changed()
    end
    local started = 0
    plugin:startMediaPlayback{ underneath = panel, on_state_changed = function() started = started + 1 end }
    step()
    assert(started == 1 and panel.modal == nil, "completion restores the panel's previous stacking rules")
end

do
    local plugin = setup()
    local entry = { audio_path = "/resume.m4b", start_time = 25 }
    plugin._getSavedAlignedPosition = function() return 25 end
    plugin._resumeEntryFromSave = function() return entry end
    local started = 0
    plugin:_promptResumeAlignedPlayback("/fixture.epub", {}, {}, function(got)
        assert(got == entry)
        started = started + 1
    end)
    assert(started == 1 and #events == 0, "Play resumes in one action without showing a confirmation")

    local remembered, played
    plugin.ui.doc_settings = {
        readSetting = function() return remembered end,
        saveSetting = function(_, _, value) remembered = value end,
    }
    plugin._hasMediaOverlays = function() return false end
    plugin._findMatchingAudiobook = function(_, _, previous)
        assert(previous == remembered)
        return "/matched.m4b"
    end
    plugin._init_ok, plugin.media_sync = true, {}
    plugin.ui.document.file = "/fixture.epub"
    plugin._audioOutputReady = function() return true end
    plugin._getSavedPosition = function() return 47 end
    plugin._startAudioFile = function(_, path, _, position)
        assert(position == 47)
        played = path
    end
    plugin:startMediaPlayback()
    step()
    assert(played == remembered and played == "/matched.m4b",
        "find, remember and play the matched file without a confirmation")
    check("Loading audiobook…", "probe route", "close Loading audiobook…")
end

local self = setup()
launch(self)
launch(self)
check("Loading audiobook…")
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

self = setup()
route = false
launch(self)
step()
check("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")

self = setup()
route, powered = false, false
launch(self)
step()
check("Loading audiobook…", "probe route", "power on")
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…", "picker")

self = setup()
route, powered, power_ok = false, false, false
launch(self)
step()
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…",
    "picker power: Could not turn Bluetooth on. Check Bluetooth on Kobo Home and try again.")
assert(connected == nil, "power failure must not queue the sentence")

self = setup()
launch(self)
self.ui.document = {}
step()
check("Loading audiobook…", "close Loading audiobook…")

self = setup()
launch(self)
local cancel = visible.buttons[1][1]
assert(cancel.text == "Cancel")
cancel.callback()
step()
check("Loading audiobook…", "close Loading audiobook…")

self = setup()
supported = false
launch(self)
check("play")

local function requestSentence(self, sentence)
    self:_startReaderAudiobook(function() events[#events + 1] = sentence end, true)
end
self = setup()
route = false
requestSentence(self, "tapped sentence")
step()
assert(connected)
check("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")
route = true
assert(connected())
assert(not connected(), "a duplicate success must not play again")
step()
assert(events[#events - 1] == "tapped sentence")

self = setup()
route = false
requestSentence(self, "old sentence")
step()
local old = connected
requestSentence(self, "new sentence")
step()
route = true
assert(not old())
assert(connected())
step()
assert(events[#events - 1] == "new sentence")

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
    assert(not connected() and not tick)
end

print("Reader startup waits for the audio route, resumes the exact queued tap once, and ignores stale requests.")

self = setup()
route, powered = false, false
launch(self)
self:holdReadAlongBluetooth(true)
step()
check("Loading audiobook…", "close Loading audiobook…")

-- A fresh manual Play can turn the radio back on. Dismissing its notice
-- while the adapter starts cancels the pending playback and picker.
self = setup()
route, powered = false, false
launch(self)
step()
assert(visible.dismissable)
visible:onClose()
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…")

self = setup()
self.ui.document, self.media_sync = nil, {}
route, powered = false, false
self._startAudioFile = function(_, path, files, position)
    assert(path == "track.m4b" and files[1] == path and position == 26)
    events[#events + 1] = "play file"
end
self:_doPlayAudioFile("track.m4b", {"track.m4b"}, 26)
step()
step()
assert(connected)
route = true
assert(connected("12:34:56:78:9A:BC"))
step()
assert(events[#events - 1] == "play file")
print("Newer manual Off cancels queued Play. Cold Play can be dismissed, and standalone Play enables audio on demand.")

do
    -- Exercise both entry points with the background worker unavailable.
    -- A cache file may exist but be unusable (for example, missing audio).
    UI.forceRePaint = function() end
    local cache_file, cached_timing, blocking_reads = false, nil, 0
    local real_dofile = dofile
    local parser = {
        hasTimingCache = function() return cache_file end,
        loadFromEpub = function(_, _, _, _, cache_only)
            if not cache_only then blocking_reads = blocking_reads + 1 end
            return cached_timing
        end,
    }
    local worker = { available = function() return false end }
    for i = 1, 20 do
        if debug.getupvalue(app._startSmilPlayback, i) == "PLUGIN_PATH" then
            debug.setupvalue(app._startSmilPlayback, i, root .. "/")
            break
        end
    end
    dofile = function(path)
        if path == root .. "/epubmediaoverlay.lua" then return { new = function() return parser end } end
        if path == root .. "/overlayloader.lua" then return worker end
        return real_dofile(path)
    end

    for _, has_cache_file in ipairs{ false, true } do
        for _, start in ipairs{ app._startSmilPlayback, app._startSmilPlaybackFromSelection } do
            self = setup()
            self.ui.document.file, self.media_sync = "/fixture.epub", {}
            cache_file = has_cache_file
            start(self, "/fixture.epub", nil, false)
            assert(blocking_reads == 0, "a cache miss must not parse on the UI thread")
            assert(visible.text == "Could not load the built-in audiobook. Try again.",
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
            assert(loaded_parser._spine_hrefs[1] == "fixture.xhtml")
            return timing[1]
        end
        plugin._matchSmilEntryFromSelection = function(_, selection, timing, loaded_parser)
            assert(selection.tapped_word and loaded_parser._spine_hrefs[1] == "fixture.xhtml")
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
            assert(path == entry.audio_path and timing[1] == entry and position == entry.start_time)
            assert(chapters[1].title == "Fixture chapter")
            self.state = "playing"
            started = started + 1
        end
        if from_selection then
            self:_startSmilPlaybackFromSelection(doc_path, { tapped_word = true }, false)
        else
            changed = 0
            self:_startSmilPlayback(doc_path, nil, false, options)
            assert(changed == 1, "a cold load reports the worker starting")
            local active_job = self._overlay_job
            cache_file, cached_timing = true, {}
            self:_startSmilPlayback(doc_path, nil, false, options)
            assert(self._overlay_job == active_job and changed == 2 and not visible,
                "Play waits for the worker callback even if the timing file has appeared")
            cached_timing = nil -- a file remains after a partial write
        end
        assert(self._overlay_job and started == 0 and blocking_reads == 0 and not visible)
        step()
        assert(card_state == "loading", "an open panel sees loading regardless of which control started it")
        done(result)
        assert(started == 1 and not self._overlay_job and blocking_reads == 0 and not visible,
            "successful worker timing must reach playback even when the disk cache write failed")
        step()
        assert(card_state == "playing", "an open panel sees playback even without a job callback")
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
        assert(self._audiobook_start_notice == notice)
        if outcome == "cancel" then notice.buttons[1][1].callback() end
        step()
        assert(pinned == 1, outcome .. " lost the idle player")
        assert(not self._audiobook_start_notice and not self._audiobook_pending_start and not connected)
        assert(not table.concat(events, "|"):find("unexpected playback"))
    end

    -- The same delay can land while Bluetooth is still powering on.
    self = prepare()
    cache_file, cached_timing, route, powered = false, nil, false, false
    self._hasMediaOverlays = function() return true end
    requestSentence(self, "on power")
    step()
    local notice = assert(self._audiobook_start_notice)
    self:_restoreAlignedOverlaySession()
    assert(self._audiobook_start_notice == notice, "preparation must preserve Play while Bluetooth powers on")
    powered = true
    step()
    route = true
    assert(connected and connected())
    step()
    assert(events[#events - 1] == "on power")
    self:_cancelOverlayLoad("test")

    -- Play from Home can reach Choose headphones before the delayed
    -- preparation of the player starts on a book with no cached timing.
    self = prepare()
    cache_file, cached_timing, route = false, nil, false
    self._hasMediaOverlays = function() return true end
    requestSentence(self, "from Home")
    step()
    local waiting = assert(connected)
    self:_restoreAlignedOverlaySession()
    assert(self._audiobook_pending_start, "preparing the player must not cancel Play")
    route = true
    assert(waiting() and not waiting(), "stereo resumes the waiting start exactly once")
    step()
    assert(events[#events - 1] == "from Home")
    self:_cancelOverlayLoad("test")

    self = prepare()
    self:_startSmilPlayback(doc_path, nil, false)
    self:_cancelOverlayLoad("test")
    done(result)
    assert(not self._overlay_job and not self._smil_timing_data and blocking_reads == 0 and not visible,
        "cancelled workers cannot restart playback")
    dofile = real_dofile

    -- The parser validates an existing cache and never opens the archive
    -- on this call, even when a cache file exists but cannot be decoded.
    local Overlay = dofile(root .. "/epubmediaoverlay.lua")
    local timing = { { audio_path = "/fixture.m4b" } }
    local valid_cache
    local real_parser = Overlay:new{
        hasTimingCache = function() return true end,
        _ensureCacheDir = function() return "/fixture-cache" end,
        _epubFingerprint = function() return "10:100" end,
        _loadTimingCache = function() return valid_cache end,
        _findOpfPath = function() error("UI-thread parse") end,
    }
    assert(not real_parser:loadFromEpub("/fixture.epub", root, nil, true))
    valid_cache = { timing = timing, chapter_titles = { "Fixture" }, spine_hrefs = { "fixture.xhtml" } }
    assert(real_parser:loadFromEpub("/fixture.epub", root, nil, true) == timing)
    assert(real_parser._chapter_titles[1] == "Fixture" and real_parser._spine_hrefs[1] == "fixture.xhtml")
    print("Fern keeps cold or unusable timing loads in the cancellable worker and reuses validated caches.")
end
