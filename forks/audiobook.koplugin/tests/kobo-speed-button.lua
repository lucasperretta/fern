-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- Narration speed button on the player bar and the minified player: tap order
-- and wrap, the 0.7 s delayed apply, what happens to a waiting speed on
-- pause, resume, close and hide, and the corner's size and tap areas with
-- the button shown and hidden.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local S = T.use("player"){ width = 800, height = 600, scale = function(n) return n end }
local Geom, Widget, UI, dirty, scheduled, shown = S.Geom, S.Widget, S.UI, S.dirty, S.scheduled, S.shows
local closed = {}
function UI:close(w) closed[#closed + 1] = w end
local function runTimers() S.fire() end

local Player = S.load("audiobookplayer.lua")
local SpeedPrefs = assert(Player.speedModule("speedprefs"), "speedprefs.lua loads")

-- The dial is Part of another change: a stand-in records how it is opened.
local dials = {}
local SpeedDial = {}
function SpeedDial:new(o)
    dials[#dials + 1] = o
    function o.setSpeed(dial, v) dial.followed = v end
    return o
end
Player.speed_modules.speeddial = SpeedDial

local opts, calls = {}, {}
local function log(what) calls[#calls + 1] = what end
local plugin = S.settings(opts)
local behind = 0
local p
p = setmetatable({
    width = 800, height = 600, dimen = Geom:new{ x = 0, y = 556, w = 800, h = 44 },
    visible = true, _minimized = true, _mini_height = 44, start_minimized = true,
    _tiny = false, is_playing = true, playback_speed = 1.0, plugin = plugin,
    on_speed = function(v) log("speed " .. v); p:updateSpeed(v) end,
    on_play_pause = function() log("playpause") end,
    on_close = function() log("close") end,
    on_skip_back = function(s) log("back " .. s) end,
    on_skip_forward = function(s) log("forward " .. s) end,
    _isEink = function() return true end,
    _getThemeBackground = function() return S.BB.COLOR_WHITE end,
    _dispatchGestureBelow = function() behind = behind + 1; return true end,
    _mini_bar = Widget:new{},
    time_widget = Widget:new{},
}, Player)
local function gesture(kind, x, y)
    return S.gesture(p, kind, x, y)
end
local function reset() calls = {} end

T.check(p:_hasNarrationSpeed(), "narration bars carry the speed button")

-- ── Classic bar: tap order, wrap, delayed apply ──
p._mini_speed = p:_newSpeedPill(52, 24, 13, true)
p._mini_speed:paintTo({}, 600, 566)
T.check(p._mini_speed.text == "1×" and p._mini_speed.radius == 12 and p._mini_speed.bordersize == 1)

local d0 = #dirty
T.check(gesture("tap", 610, 590) and p.playback_speed == 1.1 and p._mini_speed.text == "1.1×")
T.check(p._mini_speed.pending and #calls == 0, "label at once, nothing applied yet")
T.check(#scheduled == 1 and scheduled[1].delay == 0.7)
local r = dirty[#dirty].region
T.check(#dirty == d0 + 1 and dirty[#dirty].mode == "fast" and r.x == 600 and r.w == 52 and r.h == 24,
    "only the button refreshes, fast")
-- The whole column of the bar counts, not just the framed label.
T.check(gesture("tap", 652, 558) and p.playback_speed == 1.3)
T.check(gesture("double_tap", 620, 597) and p.playback_speed == 2, "a double tap steps twice")
T.check(gesture("tap", 610, 590) and p.playback_speed == 0.8, "past the fastest wraps to the slowest")
T.check(#scheduled == 1 and #calls == 0, "each tap restarts the one wait")
runTimers()
T.check(#calls == 1 and calls[1] == "speed 0.8", "several taps apply once, the last speed")
T.check(not p._mini_speed.pending and p._mini_speed.text == "0.8×" and #scheduled == 0)

-- From a speed that is not a quick speed, the next faster quick speed.
reset(); p:updateSpeed(1.15)
T.check(gesture("tap", 610, 590) and p.playback_speed == 1.3)
runTimers(); T.check(calls[1] == "speed 1.3" and #calls == 1)

-- The saved list drives the order.
reset(); SpeedPrefs.add(plugin, 1.25); p:updateSpeed(1.1)
T.check(gesture("tap", 610, 590) and p.playback_speed == 1.25)
SpeedPrefs.reset(plugin); p:cancelPendingSpeed(); reset()

-- Stepping all the way round to the speed in effect cancels the wait.
p:updateSpeed(1.0)
for _ = 1, 7 do gesture("tap", 610, 590) end
T.check(p.playback_speed == 1.0 and not p._pending_speed and #scheduled == 0 and #calls == 0,
    "back to the playing speed: nothing to restart")

-- cancelPendingSpeed drops the wait and restores the label.
p:requestSpeed(1.5)
T.check(p:cancelPendingSpeed() and p.playback_speed == 1.0 and p._mini_speed.text == "1×"
    and not p._mini_speed.pending and #scheduled == 0 and #calls == 0)
T.check(not p:cancelPendingSpeed() and not p:flushSpeed(), "nothing waiting")

-- requestSpeed snaps and clamps like the dial.
p:requestSpeed(1.234); T.check(p.playback_speed == 1.25)
p:requestSpeed(9); T.check(p.playback_speed == 3)
p:flushSpeed(); T.check(calls[1] == "speed 3" and #scheduled == 0); reset()

-- A speed set elsewhere in the meantime replaces the waiting one.
p:requestSpeed(1.5); p:updateSpeed(2)
T.check(#scheduled == 0 and not p._pending_speed and p.playback_speed == 2); runTimers()
T.check(#calls == 0)

-- ── Pause, resume, close ──
p:updateSpeed(1.0); p.is_playing = true
p:requestSpeed(1.3); p:onPlayPause()
T.check(calls[1] == "playpause" and calls[2] == "speed 1.3" and #scheduled == 0,
    "pause first, then the engine only stores the speed")
reset(); p.is_playing = false
p:requestSpeed(1.5); p:onPlayPause()
T.check(calls[1] == "speed 1.5" and calls[2] == "playpause" and #scheduled == 0,
    "resume starts at the new speed")
reset(); p:onPlayPause(); T.check(#calls == 1, "no speed waiting: play/pause only")
reset(); p:requestSpeed(2); p:onClose()
T.check(calls[1] == "close" and calls[2] == "speed 2" and #scheduled == 0, "stop, then save")
reset()

-- ── Hold and onSpeed open the dial ──
T.check(gesture("hold", 610, 590) and #dials == 1 and p._hold_on_bar)
local dial = dials[1]
T.check(dial.store == plugin and dial.speed == 2 and type(dial.time_left_func) == "function")
T.check(dial.bottom() == 556, "the sheet sits above the bar")
p:updateSpeed(2.25); T.check(dial.followed == 2.25, "an open dial follows a speed set elsewhere")
p:updateSpeed(2)
T.check(gesture("hold_release", 610, 590) and not p._hold_on_bar)
dial.on_change(2.5)
T.check(p.playback_speed == 2.5 and p._pending_speed == 2.5 and #scheduled == 1, "dial changes wait too")
T.check(dial.time_left_func(1) == nil, "length unknown: no time left")
p:updateTimeDisplay(600, 1800)
T.check(dial.time_left_func(1.5) == nil, "a clock of unknown scope (one part of several): no time left")
p:updateTimeDisplay(600, 1800, nil, "chapter")
local left, scope = dial.time_left_func(1.5)
T.check(left == 800 and scope == "chapter", "read-along: the chapter's remainder, labeled chapter")
p:updateTimeDisplay(600, 1800, nil, "book")
left, scope = dial.time_left_func(1)
T.check(left == 1200 and scope == "book", "one audio file: the book's remainder")
p:updateTimeDisplay(600, 1800, nil, "chapter")
p:onSpeed(); T.check(#dials == 1, "already open")
dial.on_close(); T.check(p._speed_dial == nil)
p:onSpeed(); T.check(#dials == 2 and p._speed_dial == dials[2])

-- onCloseWidget (rotation rebuild or close): the dial goes, the waiting
-- speed applies, nothing is drawn, no timer stays.
local nd = #dirty
p:onCloseWidget()
T.check(closed[#closed] == dials[2] and p._speed_dial == nil)
T.check(calls[1] == "speed 2.5" and #scheduled == 0 and #dirty == nd, "applied quietly")
reset()

-- hide(): same, after visible goes false.
p:requestSpeed(1.1); p:onSpeed()
p.hide(p)
T.check(calls[1] == "speed 1.1" and #scheduled == 0 and p._speed_dial == nil)
p.visible, p._minimized = true, true; reset()

-- Text-to-speech keeps its own dialog and tap.
local tts = setmetatable({ tts_mode = true, playback_speed = 1.0, plugin = plugin, visible = true,
    on_speed = function() end }, Player)
T.check(not tts:_hasNarrationSpeed())
local before_dials, before_shown = #dials, #shown
tts:onSpeed()
T.check(#dials == before_dials and #shown == before_shown + 1, "TTS shows today's dialog")
UI:close(tts._speed_dialog); tts._speed_dialog = nil

-- Narration falls back to that dialog when the dial cannot load.
Player.speed_modules.speeddial = false
p:requestSpeed(1.3); p:onSpeed()
T.check(#shown == before_shown + 2 and calls[1] == "speed 1.3" and #scheduled == 0,
    "fallback applies the waiting speed first")
p._speed_dialog = nil
Player.speed_modules.speeddial = SpeedDial
reset()

-- ── Minified player ──
local function frame(w, h) return Widget:new{ width = w, height = h } end
p._corner_button = frame(30, 30)
p._corner_button.image_size = 21
p._corner_button.setSymbol = function() end
-- The pill: 4 end padding, 32 per icon segment, the 46 speed label, then a
-- 6 gap to the play/pause circle (Player.CORNER_*).
T.check(Player.CORNER_SEGMENT_WIDTH == 32 and Player.CORNER_PILL_PAD == 4 and Player.CORNER_GAP == 6)
p._corner_seek = frame(64, 30)
p._corner_seek_width, p._corner_pad, p._corner_gap = 64, 4, 6
p._corner_speed = p:_newSpeedPill(Player.CORNER_SPEED_WIDTH, 30, Player.CORNER_SPEED_FONT, false, true)
T.check(Player.CORNER_SPEED_WIDTH == 46 and Player.CORNER_SPEED_FONT == 13, "corner button: 46 dp, label 13 (Dec 9)")
T.check(p._corner_speed.bordersize == 0 and not p._corner_speed.background, "a bare label inside the pill")
p._corner_speed.paintTo = function(self, bb, x, y) self.last_paint = { x, y } end
p._corner_return = frame(32, 30)
p.refreshCornerOpacity = function(self) self.alpha = nil end

-- Hidden: today's size and tap areas.
SpeedPrefs.setCornerShown(plugin, false)
p:_readCornerSpeedShown()
p._tiny = true; p:_applyMinimizedGeometry()
T.check(p.dimen.w == 108 and p.dimen.x == 686 and p.dimen.y == 564 and p:_cornerButtonX() == 764,
    "hidden: the skip pill and the circle")
T.check(gesture("tap", 710, 580) and calls[1] == "back 15"); reset()
T.check(gesture("tap", 740, 580) and calls[1] == "forward 15"); reset()
local b0 = behind
T.check(gesture("tap", 762, 580) and behind == b0 + 1, "gap before play passes through")
T.check(gesture("tap", 684, 580) and behind == b0 + 2, "left of the corner passes through")
T.check(gesture("tap", 779, 579) and calls[1] == "playpause"); reset()
p:paintTo({}, 0, 0)
T.check(p._corner_seek.last_paint[1] == 690 and not p._corner_speed.last_paint)

-- Switch on: the corner grows leftward at once, transport keeps its place.
local nd2 = #dirty
SpeedPrefs.setCornerShown(plugin, true)
p:refreshCornerSpeed()
T.check(p.dimen.w == 154 and p.dimen.x == 640 and p:_cornerButtonX() == 764, "shown: 108 + 46")
T.check(#dirty == nd2 + 1 and dirty[#dirty].obj == "all" and dirty[#dirty].region.x == 640
    and dirty[#dirty].region.w == 154, "repaint covers the new bounds")
p:refreshCornerSpeed(); T.check(#dirty == nd2 + 1, "unchanged setting: no refresh")
p:paintTo({}, 0, 0)
T.check(p._corner_speed.last_paint[1] == 644 and p._corner_seek.last_paint[1] == 690)

p:updateSpeed(1.0); reset()
local nd3 = #dirty
T.check(gesture("tap", 660, 580) and p.playback_speed == 1.1 and #calls == 0)
local cr = dirty[#dirty].region
T.check(#dirty == nd3 + 1 and cr.x == 644 and cr.y == 564 and cr.w == 46 and cr.h == 30,
    "only the speed segment refreshes")
T.check(gesture("double_tap", 670, 580) and p.playback_speed == 1.5)
b0 = behind
T.check(gesture("tap", 691, 580) and calls[1] == "back 15" and behind == b0,
    "right of the divider after speed is skip back"); reset()
T.check(gesture("tap", 710, 580) and calls[1] == "back 15", "skip back keeps its place"); reset()
T.check(gesture("tap", 740, 580) and calls[1] == "forward 15"); reset()
p.is_playing = true
T.check(gesture("tap", 779, 579) and calls[1] == "playpause" and calls[2] == "speed 1.5",
    "pause applies the waiting speed"); reset()
T.check(gesture("hold", 660, 580) and p._speed_dial and p._hold_on_bar and p._tiny,
    "hold on speed opens the dial, the corner stays")
T.check(gesture("hold_release", 660, 580) and not p._hold_on_bar)
p:_closeSpeedDial()
T.check(gesture("hold", 779, 579) and not p._tiny, "hold on play/pause still reopens the bar")
T.check(gesture("hold_release", 779, 579))
T.check(p.dimen.w == 800, "bar: speed width not added")

-- With Return to narration leading the corner.
p._tiny = true; p._return_hint_active = true; p:_applyMinimizedGeometry()
T.check(p.dimen.w == 186 and p.dimen.x == 608 and p:_cornerButtonX() == 764)
p:paintTo({}, 0, 0)
T.check(p._corner_return.last_paint[1] == 612 and p._corner_speed.last_paint[1] == 644
    and p._corner_seek.last_paint[1] == 690)
local cr2 = p:_cornerSpeedRect(); T.check(cr2.x == 644 and cr2.w == 46)
T.check(gesture("tap", 660, 580) and p.playback_speed == 2)
T.check(gesture("tap", 710, 580) and calls[1] == "back 15"); reset()
p:flushSpeed(); reset()
p._return_hint_active = false; p:_applyMinimizedGeometry()

-- Switch off: back to today's corner.
SpeedPrefs.setCornerShown(plugin, false)
p:refreshCornerSpeed()
T.check(p.dimen.w == 108 and p.dimen.x == 686 and dirty[#dirty].region.x == 640 and dirty[#dirty].region.w == 154,
    "repaint covers the vacated area")
T.check(gesture("tap", 710, 580) and calls[1] == "back 15"); reset()
T.check(not p:_cornerSpeedRect())
-- A hidden corner button still follows the speed, without drawing.
local nd4 = #dirty
p:requestSpeed(1.3); T.check(p._corner_speed.text == "1.3×" and #dirty == nd4)
p:cancelPendingSpeed()

-- The dashed frame while a speed waits.
local rects = {}
local canvas = { paintRect = function(_, x, y, w, h) rects[#rects + 1] = { x, y, w, h } end }
local pill = p:_newSpeedPill(52, 24, 13, true)
pill:paintTo(canvas, 0, 0); T.check(#rects == 0, "solid frame when applied")
pill:setPending(true); pill:paintTo(canvas, 0, 0)
T.check(#rects > 0, "dashed frame while waiting")
for _, rc in ipairs(rects) do
    T.check(rc[1] >= 12 and rc[1] + rc[3] <= 40, "gaps stay off the rounded ends")
end
-- In the corner pill the label has no frame: dashes run under it instead.
rects = {}
local bare = p:_newSpeedPill(46, 30, 13, false, true)
bare._label.getSize = function() return { w = 30, h = 16 } end
bare:paintTo(canvas, 100, 0); T.check(#rects == 0, "no dashes when applied")
bare:setPending(true); bare:paintTo(canvas, 100, 0)
T.check(#rects >= 3, "dashed line while waiting")
for _, rc in ipairs(rects) do
    T.check(rc[1] >= 108 and rc[1] + rc[3] <= 138 and rc[2] == 19 and rc[4] == 1, "under the label, as wide as it")
end

T.check(#scheduled == 0, "no timers left")
T.finish()
