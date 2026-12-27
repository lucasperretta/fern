-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/btmediacontrol.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- What a press does: the headset media buttons (the next and previous track choices, the separate seek keys,
-- play and pause, volume), then two actions of the page buttons on narration that plays: Bookmark sentence and
-- the default Button press, Sentence.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
T.use("widgets")
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn, package.loaded.logger.err = function() end, function() end -- the plugin's log
local UI, Input = k.ui.manager, k.device.input
UI.event_handlers = {}
-- KOReader's Input: event_map and event_map_adapter, and isEvKeyPress is value == 1 (frontend/device/input.lua).
Input.event_map, Input.event_map_adapter, Input.opened_devices = {}, {}, {}
function Input:isEvKeyPress(ev) return ev.value == 1 end

local Player = dofile(T.plugin() .. "/audiobookplayer.lua")
local Media = dofile(T.plugin() .. "/btmediacontrol.lua")

-- ── Fixtures ─────────────────────────────────────────────────────────
local settings = {}
local log = {}
local App = dofile(T.plugin() .. "/main.lua")
local Sync = dofile(T.plugin() .. "/mediasync.lua")
local buttons = dofile(T.plugin() .. "/pagebuttons.lua")
local plugin = setmetatable({ _init_ok = true, _page_buttons = buttons }, { __index = App })
local flushes = 0
G_reader_settings = {
    readSetting = function(_, key) if key == "audiobook_settings" then return settings end end,
    saveSetting = function(_, key, value) T.eq(key, "audiobook_settings", "the setting saved"); settings = value end,
    flush = function() flushes = flushes + 1 end,
}
function plugin:pauseReadAlong() log[#log + 1] = "pause"; self.media_sync.state = "paused" end
function plugin:resumeReadAlong() log[#log + 1] = "resume"; self.media_sync.state = "playing" end
function plugin:stopReadAlong() log[#log + 1] = "stop" end

local function newMediaSync(state)
    local ms = { state = state }
    function ms:skipBack(s) log[#log + 1] = "back:" .. tostring(s) end
    function ms:skipForward(s) log[#log + 1] = "fwd:" .. tostring(s) end
    function ms:nextChapter() log[#log + 1] = "nextChapter" end
    function ms:prevChapter() log[#log + 1] = "prevChapter" end
    -- The real player bar, wired as MediaSync wires it (mediasync.lua).
    ms.playback_bar = setmetatable({
        plugin = plugin,
        on_skip_back = function(s) ms:skipBack(s) end,
        on_skip_forward = function(s) ms:skipForward(s) end,
    }, { __index = Player })
    return ms
end

-- KOReader's key path for adapter-mapped keys:
-- event_map[code] -> event_map_adapter[name](ev) -> event_handlers[string]().
local KEY_NEXTSONG, KEY_PLAYPAUSE, KEY_PREVIOUSSONG = 163, 164, 165
local KEY_PLAYCD, KEY_FASTFORWARD, KEY_REWIND = 200, 208, 168
local function key(code, value)
    local name = Input.event_map[code]
    if not name then return end
    local adapter = Input.event_map_adapter[name]
    local out = adapter and adapter({ type = 1, code = code, value = value })
    if out then UI.event_handlers[out](out) end
end
local function click(code) key(code, 1); key(code, 0) end
local function reset(state)
    for k in pairs(log) do log[k] = nil end
    for k in pairs(settings) do settings[k] = nil end
    plugin.media_sync = state and newMediaSync(state) or nil
    plugin.sync_controller = nil
end
local function expect(list, what)
    T.eq(table.concat(log, ","), table.concat(list, ","), what)
end

Media._plugin = plugin
Media._mergeMediaKeyMap()
check(Input.event_map[KEY_NEXTSONG] == "MediaNext" and Input.event_map[KEY_PREVIOUSSONG] == "MediaPrev")

-- A stale highlight must not drive the step. Use the real time lookup,
-- seek and paused mark, with an inert engine and no actual playback.
local function timed(state, pos)
    reset(state)
    local ms = setmetatable(plugin.media_sync, { __index = Sync })
    ms.plugin, ms.overlay_mode, ms._current_sentence_idx = plugin, true, 3
    ms.timing_data = {
        { start_time = 1, end_time = 6 },
        { start_time = 7, end_time = 13 },
        { start_time = 13, end_time = 19 },
    }
    ms._entry_cue_group = { 1, 1, 2 }
    ms.media_engine = {
        current_path = "middle", is_playing = true, position_latency_s = 2,
        is_paused = state == "paused", _paused_position = state == "paused" and pos or nil,
        getPosition = function(self) return self._paused_position or pos + self.position_latency_s end,
        getDuration = function() return 0 end,
        seek = function(self, target, mode)
            T.eq(mode, "absolute", "the kind of seek")
            log[#log + 1] = "seek:" .. target
            if self.is_paused then self._paused_position = target else pos = target end
        end,
    }
    return ms
end
-- Adding and then subtracting stream latency can put a seek target a
-- fraction of a nanosecond before the start or the three-second boundary.
for _, latency in ipairs{ 2.7, 3.2 } do
    local sync = timed("playing", 2)
    sync.media_engine.position_latency_s = latency
    click(KEY_NEXTSONG)
    click(KEY_NEXTSONG)
    expect({ "seek:7", "seek:13" }, "advance twice with fractional latency")
    for _, at in ipairs{ 6.999999, 7, 7.000001 } do
        sync = timed("playing", at)
        sync.media_engine.position_latency_s = latency
        sync.timing_data[1].end_time = 4
        sync.timing_data[2].start_time = 4
        click(KEY_PREVIOUSSONG)
        expect({ at < 7 and "seek:1" or "seek:4" }, "three seconds with fractional latency")
    end
end
timed("playing", 9.999)
click(KEY_PREVIOUSSONG)
click(KEY_NEXTSONG)
expect({ "seek:1", "seek:7" }, "before three audible seconds, previous even inside a highlight group")
timed("playing", 10)
click(KEY_PREVIOUSSONG)
click(KEY_PREVIOUSSONG)
expect({ "seek:7", "seek:1" }, "at three seconds restart, then previous")
local ms = timed("paused", 10)
ms.playback_bar = nil
click(KEY_PREVIOUSSONG)
check(ms._current_sentence_idx == 2 and ms.state == "paused")
click(KEY_NEXTSONG)
click(KEY_NEXTSONG)
expect({ "seek:7", "seek:13" }, "paused mark, no latency deducted, no wrap at end")
check(ms._current_sentence_idx == 3 and ms.state == "paused")
timed("playing", 0)
click(KEY_NEXTSONG)
click(KEY_PREVIOUSSONG)
expect({ "seek:1", "seek:1" }, "lead-in and book start")
timed("playing", 6.5)
settings.headphone_buttons = "obsolete"
click(KEY_NEXTSONG)
expect({ "seek:7" }, "gap and unknown setting")
ms = timed("paused", 2)
ms.playlist_files = { {path="before"}, {path="middle"}, {path="after"} }
ms.current_playlist_idx = 2
plugin._smil_by_file = {
    before = { timing = { {start_time=24}, {start_time=2} } },
    after = { timing = { {start_time=8}, {start_time=3} } },
}
function plugin:_playAudioFile(path, files, _, opts)
    check(files == ms.playlist_files and ms.state == "paused")
    log[#log + 1] = path .. ":" .. opts.paused_at
end
click(KEY_PREVIOUSSONG)
ms.media_engine._paused_position = 14
click(KEY_NEXTSONG)
expect({ "before:24", "after:3" }, "paused across parts")
plugin._smil_by_file, plugin._playAudioFile = nil, nil

-- Build the stock menu without starting the plugin's services.
T.upvalue(App.addToMainMenu, "MenuBuilder", {})
timed("paused", 10)
settings.page_buttons_audio = false
local menus, row = {}
plugin:addToMainMenu(menus)
for _, section in ipairs(menus.audiobook.sub_item_table) do
    if section.text == "General settings" then
        for i, item in ipairs(section.sub_item_table) do
            if item.text == "Page buttons control audio" then row = section.sub_item_table[i + 4] end
        end
    end
end
check(row and row.enabled_func() and row.text_func() == "Headphone buttons (Sentence)")
local choices = row.sub_item_table_func()
check(#choices == 3 and choices[1].checked_func())
choices[2].callback()
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
choices[3].callback()
check(flushes == 2 and settings.headphone_buttons == "skip30" and choices[3].checked_func())
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
click(KEY_FASTFORWARD); click(KEY_REWIND)
expect({ "fwd:15", "back:15", "fwd:30", "back:30", "fwd:15", "back:15" }, "saved skips, independent seek keys")
check(plugin.media_sync.state == "paused")
timed("loading", 10)
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({}, "loading session")

-- Untimed books retain the existing corner skips in Sentence mode.
reset("playing")
local bar = plugin.media_sync.playback_bar
check(bar:_cornerSkipSeconds("back") == 15 and bar:_cornerSkipSeconds("forward") == 15)
click(KEY_NEXTSONG)
click(KEY_PREVIOUSSONG)
expect({ "fwd:15", "back:15" }, "default seconds")

-- Same numbers as the corner tap: it calls onSkipX(_cornerSkipSeconds(dir)).
reset("playing")
settings.corner_skip_back, settings.corner_skip_forward = 15, 30
click(KEY_NEXTSONG)
bar = plugin.media_sync.playback_bar
bar:onSkipForward(bar:_cornerSkipSeconds("forward")) -- what a tap does
click(KEY_PREVIOUSSONG)
bar:onSkipBack(bar:_cornerSkipSeconds("back"))
expect({ "fwd:30", "fwd:30", "back:15", "back:15" }, "matches on-screen tap")

-- Changing the setting mid-session applies at the next press.
settings.corner_skip_back, settings.corner_skip_forward = 30, 15
for k in pairs(log) do log[k] = nil end
click(KEY_NEXTSONG)
click(KEY_PREVIOUSSONG)
expect({ "fwd:15", "back:30" }, "setting change stays in sync")

-- Press, autorepeat, release: one skip per press.
reset("playing")
key(KEY_NEXTSONG, 1); key(KEY_NEXTSONG, 2); key(KEY_NEXTSONG, 2); key(KEY_NEXTSONG, 0)
key(KEY_PREVIOUSSONG, 1); key(KEY_PREVIOUSSONG, 2); key(KEY_PREVIOUSSONG, 0)
key(KEY_NEXTSONG, 0) -- stray release
expect({ "fwd:15", "back:15" }, "repeat/release do not double-skip")

-- Two separate presses are two skips (AirPods double press twice).
reset("playing")
click(KEY_NEXTSONG); click(KEY_NEXTSONG)
expect({ "fwd:15", "fwd:15" }, "two presses, two skips")

-- No session: ignored, and nothing breaks.
reset(nil)
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG); click(KEY_PLAYPAUSE)
expect({}, "no session")
reset("stopped")
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({}, "stopped session")

-- Paused: seeks and stays paused, as the corner tap does (no resume).
reset("paused")
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({ "fwd:15", "back:15" }, "paused seeks")
check(plugin.media_sync.state == "paused", "paused stays paused")

-- While the player shows its loading state a tap does nothing; so do keys.
reset("playing")
plugin.media_sync.playback_bar._loading_text = "Loading"
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({}, "ignored while loading")

-- No bar (headless media session): same setting, direct seek.
reset("playing")
plugin.media_sync.playback_bar = nil
settings.corner_skip_forward = 30
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({ "fwd:30", "back:15" }, "no bar fallback")

-- Seek keys, if a headset sends them, use the same seconds.
reset("playing")
settings.corner_skip_forward = 30
click(KEY_FASTFORWARD); click(KEY_REWIND)
expect({ "fwd:30", "back:15" }, "fast-forward / rewind")

-- Play/pause unchanged (Kobo: PLAYCD is a toggle).
reset("playing")
click(KEY_PLAYPAUSE); click(KEY_PLAYPAUSE); click(KEY_PLAYCD); click(KEY_PLAYCD)
expect({ "pause", "resume", "pause", "resume" }, "play/pause")

-- text-to-speech keeps sentence steps, as its on-screen controls do.
reset(nil)
local tts = { playing = true }
function tts:isPlaying() return self.playing end
function tts:isPaused() return not self.playing end
function tts:nextSentence() log[#log + 1] = "nextSentence" end
function tts:prevSentence() log[#log + 1] = "prevSentence" end
plugin.sync_controller = tts
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG); click(KEY_FASTFORWARD); click(KEY_REWIND)
expect({ "nextSentence", "prevSentence", "nextSentence", "prevSentence" }, "tts")

-- Stop then start again (headset reconnect): keys still skip once.
Media._stopEvdev()
Media._mergeMediaKeyMap()
reset("playing")
click(KEY_NEXTSONG)
expect({ "fwd:15" }, "after reinstall")

-- A skip that throws is logged; the key handler survives for the next press.
reset("playing")
function plugin.media_sync:skipForward() error("seek failed") end
local ok = pcall(click, KEY_NEXTSONG)
check(ok, "a failing headphone skip must not escape the key handler")
click(KEY_PREVIOUSSONG)
expect({ "back:15" }, "next press after a failed skip")

-- Headset volume keys (headsets without absolute volume send them): one
-- step through the player's volume path; nothing without narration.
reset("playing")
bar = plugin.media_sync.playback_bar
local steps = {}
bar.on_volume = function() end
bar._applyVolume = function(_, delta) steps[#steps + 1] = delta end
click(115)
click(114)
check(Input.event_map[115] == "MediaVolumeUp" and Input.event_map[114] == "MediaVolumeDown", "volume keys mapped")
check(steps[1] == 10 and steps[2] == -10 and #steps == 2, "up and down one step each")
plugin.media_sync.state = "stopped"
click(115)
check(#steps == 2, "no narration: nothing")

-- Bookmark sentence shows the page's dog-ear at once, as the reader's own bookmark toggle does: one refresh of
-- the dog-ear, only when the mark changes. From here on the world is the speed tests': the real sync loop and
-- engine on a virtual clock.
local W = T.use("speed-world")
local case, MediaSync = W.case, W.MediaSync
check = W.check

local function bookmarkWorld(on_current_page)
    local dirty = {}
    W.UI.setDirty = function(_, widget, fn)
        local mode, region = fn()
        dirty[#dirty + 1] = { widget = widget, mode = mode, region = region }
    end
    local view = { dialog = "reader", dogear_visible = false, footer_updates = 0 }
    view.dogear = { getRefreshRegion = function() return "dogear" end }
    view.footer = { maybeUpdateFooter = function() view.footer_updates = view.footer_updates + 1 end }
    local events = {}
    local ui = {
        view = view,
        document = { getNormalizedXPointer = function(_, link) return "/body/p[" .. link .. "]" end },
        annotation = { annotations = {} },
        handleEvent = function(_, e) events[#events + 1] = e.name end,
    }
    function ui.annotation:addItem(item)
        self.annotations[#self.annotations + 1] = item
        return #self.annotations
    end
    ui.bookmark = { setDogearVisibility = function()
        view.dogear_visible = on_current_page and #ui.annotation.annotations > 0
    end }
    local ms = setmetatable({
        plugin = { ui = ui },
        overlay_mode = true,
        timing_data = { { fragment_id = "s1" }, { fragment_id = "s2" } },
        _current_sentence_idx = 1,
    }, { __index = MediaSync })
    return ms, view, dirty, events
end

case("Bookmark sentence shows the dog-ear at once, with one refresh", function()
    local ms, view, dirty, events = bookmarkWorld(true)
    check(ms:bookmarkCurrentSentence() == true, "bookmarked")
    check(events[1] == "AnnotationsModified", "the annotation event")
    check(view.dogear_visible == true, "the dog-ear is on")
    check(#dirty == 1 and dirty[1].widget == "reader" and dirty[1].mode == "ui"
        and dirty[1].region == "dogear", "one dog-ear refresh")
    check(view.footer_updates == 1, "the footer count")
    -- A second sentence on the same page: the mark is already there.
    ms._current_sentence_idx = 2
    check(ms:bookmarkCurrentSentence() == true)
    check(#dirty == 1 and view.footer_updates == 1, "no refresh when the dog-ear does not change")
    check(ms:bookmarkCurrentSentence() == false, "the same sentence twice: no duplicate")
end)

case("Bookmark sentence on another page: no dog-ear refresh", function()
    local ms, view, dirty = bookmarkWorld(false)
    check(ms:bookmarkCurrentSentence() == true)
    check(view.dogear_visible == false and #dirty == 0, "the shown page has no mark")
end)

case("the default Button press seeks and updates the highlight without a full refresh", function()
    local s = W.session(W.sampleBook())
    s:start()
    s:run(0.5)
    local dirty_all = 0
    W.UI.setDirty = function(_, widget, mode)
        if widget == "all" and mode == "ui" then dirty_all = dirty_all + 1 end
    end
    local press = buttons.selects.press.choices[1]
    check(press.id == "sentence", "sentence is the default press")
    local player = { plugin = s.app }
    local timing = s.book.parts[1].timing
    press.run(player, { forward = true })
    s:run(0.5)
    check(s.painted == timing[2].fragment_id, "the highlight advanced")
    press.run(player, { forward = false })
    s:run(0.5)
    check(s.painted == timing[1].fragment_id, "the highlight moved back")
    check(dirty_all == 0, "sentence steps queued " .. dirty_all .. " full refreshes")
    s.ms:seekToTime(timing[2].start_time)
    check(dirty_all == 1, "a direct seek still requests the full refresh")

    local book = s.book
    local next_part = book.parts[2]
    local at = timing[#timing].start_time + 0.3
    local cross = W.session(book, { at = at })
    cross:start()
    cross:run(0.3)
    dirty_all = 0
    press.run({ plugin = cross.app }, { forward = true })
    cross:run(0.8)
    check(cross.engine.current_path == next_part.path, "the next audio part started")
    check(cross.painted == next_part.timing[1].fragment_id, "the highlight followed across parts")
    check(dirty_all == 0, "the delayed sentence seek also skips the full refresh")
end)

T.finish()
