-- Headphone next / previous track keys skip like the corner player's
-- Back / Skip controls.  Run: luajit tests/kobo-media-buttons.lua "$PWD"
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
local plugin = {}
function plugin:getSetting(k, d) local v = settings[k]; if v == nil then return d end; return v end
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

-- Defaults come from the player: corner_skip_* default 15 both ways.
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

print("kobo-media-buttons: ok")
