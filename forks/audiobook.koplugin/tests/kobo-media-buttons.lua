-- Headphone track choices and the separate seek keys.
-- Run: luajit tests/kobo-media-buttons.lua "$PWD"
local root = assert(arg[1])

local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, { __index = base })
    function t:extend(o)
        local c = class(self)
        for k, v in pairs(o) do c[k] = v end
        return c
    end
    function t:new(o)
        o = setmetatable(o or {}, self)
        if o.init then o:init() end
        return o
    end
    return t
end
local Widget = class()

local UI = { event_handlers = {} }
function UI:setDirty() end
function UI:scheduleIn() end
function UI:unschedule() end

-- Mirrors KOReader's Input: event_map + event_map_adapter, and
-- isEvKeyPress is value == 1 (frontend/device/input.lua).
local Input = { event_map = {}, event_map_adapter = {}, opened_devices = {} }
function Input:isEvKeyPress(ev) return ev.value == 1 end

local Device = {
    input = Input,
    screen = { scaleBySize = function(_, n) return n end },
    isKobo = function() return true end,
    isAndroid = function() return false end,
    isKindle = function() return false end,
}

package.loaded["logger"] = setmetatable({}, { __index = function() return function() end end })
package.loaded["device"] = Device
package.loaded["ui/uimanager"] = UI
package.loaded["ui/size"] = { border = { thin = 1 }, padding = {} }
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = 255 }
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return Widget end end
end)

local Player = dofile(root .. "/audiobookplayer.lua")
local Media = dofile(root .. "/btmediacontrol.lua")

-- ── Fixtures ─────────────────────────────────────────────────────────
local settings = {}
local log = {}
local App = dofile(root .. "/main.lua")
local Sync = dofile(root .. "/mediasync.lua")
local buttons = dofile(root .. "/pagebuttons.lua")
local plugin = setmetatable({ _init_ok = true, _page_buttons = buttons }, App)
local flushes = 0
G_reader_settings = {
    readSetting = function(_, key) if key == "audiobook_settings" then return settings end end,
    saveSetting = function(_, key, value) assert(key == "audiobook_settings"); settings = value end,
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
    local got = table.concat(log, ",")
    local want = table.concat(list, ",")
    assert(got == want, what .. ": expected [" .. want .. "] got [" .. got .. "]")
end

Media._plugin = plugin
Media._mergeMediaKeyMap()
assert(Input.event_map[KEY_NEXTSONG] == "MediaNext" and Input.event_map[KEY_PREVIOUSSONG] == "MediaPrev")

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
            assert(mode == "absolute")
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
assert(ms._current_sentence_idx == 2 and ms.state == "paused")
click(KEY_NEXTSONG)
click(KEY_NEXTSONG)
expect({ "seek:7", "seek:13" }, "paused mark, no latency deducted, no wrap at end")
assert(ms._current_sentence_idx == 3 and ms.state == "paused")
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
    assert(files == ms.playlist_files and ms.state == "paused")
    log[#log + 1] = path .. ":" .. opts.paused_at
end
click(KEY_PREVIOUSSONG)
ms.media_engine._paused_position = 14
click(KEY_NEXTSONG)
expect({ "before:24", "after:3" }, "paused across parts")
plugin._smil_by_file, plugin._playAudioFile = nil, nil

-- Build the stock menu without starting the plugin's services.
for i = 1, 60 do
    local name = debug.getupvalue(App.addToMainMenu, i)
    if not name then break end
    if name == "MenuBuilder" then debug.setupvalue(App.addToMainMenu, i, {}) end
end
timed("paused", 10)
settings.page_buttons_audio = false
local menus, row = {}
plugin:addToMainMenu(menus)
for _, section in ipairs(menus.audiobook.sub_item_table) do
    if section.text == "General settings" then
        for i, item in ipairs(section.sub_item_table) do
            if item.text == "Page buttons control audio" then row = section.sub_item_table[i + 3] end
        end
    end
end
assert(row and row.enabled_func() and row.text_func() == "Headphone buttons (Sentence)")
local choices = row.sub_item_table_func()
assert(#choices == 3 and choices[1].checked_func())
choices[2].callback()
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
choices[3].callback()
assert(flushes == 2 and settings.headphone_buttons == "skip30" and choices[3].checked_func())
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
click(KEY_FASTFORWARD); click(KEY_REWIND)
expect({ "fwd:15", "back:15", "fwd:30", "back:30", "fwd:15", "back:15" }, "saved skips, independent seek keys")
assert(plugin.media_sync.state == "paused")
timed("loading", 10)
click(KEY_NEXTSONG); click(KEY_PREVIOUSSONG)
expect({}, "loading session")

-- Untimed books retain the existing corner skips in Sentence mode.
reset("playing")
local bar = plugin.media_sync.playback_bar
assert(bar:_cornerSkipSeconds("back") == 15 and bar:_cornerSkipSeconds("forward") == 15)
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
assert(plugin.media_sync.state == "paused", "paused stays paused")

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

-- TTS keeps sentence steps, as its on-screen controls do.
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
assert(ok, "a failing headphone skip must not escape the key handler")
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
assert(Input.event_map[115] == "MediaVolumeUp" and Input.event_map[114] == "MediaVolumeDown", "volume keys mapped")
assert(steps[1] == 10 and steps[2] == -10 and #steps == 2, "up and down one step each")
plugin.media_sync.state = "stopped"
click(115)
assert(#steps == 2, "no narration: nothing")

-- Use the real Play callback with an already prepared, stopped track.
do
    local waiting
    local ms = Sync:new{plugin = {
        _startReaderAudiobook = function(_, start, queued)
            assert(queued, "Play must remember the stopped track while headphones connect")
            waiting = start
        end,
    }}
    local noop = function() end
    ms.overlay_mode = true
    ms.media_engine = {current_path = "track.m4b", getVolume = function() return 75 end}
    ms.getSpeed = function() return 1 end
    ms._refreshLineView, ms._refreshPlaybackBarTitles, ms._reserveMiniBarSpace = noop, noop, noop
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
    assert(waiting and ms.state == ms.STATE.STOPPED)
    ms._chain_generation = ms._chain_generation + 1
    waiting()
    assert(ms.state == ms.STATE.STOPPED, "a superseded track must stay stopped")
end

print("kobo-media-buttons: ok")
