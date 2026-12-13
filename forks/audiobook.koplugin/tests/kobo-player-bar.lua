-- run-host: {fork}
-- The taller player bar (R75, playerbar.lua) in the narration player: its
-- 416 px layout on the 1264 x 1680 Kobo, what every control does, the
-- controls lock and its 500 ms hold to unlock, lock-screen mode, the corner
-- player expanding into it and back, its part refreshes, and the loading
-- bar across a rotation (R72).
-- Usage: luajit tests/kobo-player-bar.lua <audiobook.koplugin>
local root = assert(arg[1])

local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, { __index = base })
    function t:extend(o)
        local c = class(self)
        for k, v in pairs(o or {}) do c[k] = v end
        return c
    end
    function t:new(o)
        o = setmetatable(o or {}, self)
        if o.init then o:init() end
        return o
    end
    return t
end

local Geom = class()
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:combine(b)
    local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
        h = math.max(self.y + self.h, b.y + b.h) - y }
end

local Widget = class()
function Widget:free() self.freed = true end
function Widget:setText(text) self.text = text end
function Widget:setSymbol(s) self.symbol = s end
function Widget:getSize() return Geom:new{ w = self.width or 0, h = self.height or 0 } end
function Widget:paintTo(_, x, y) self.last_paint = { x, y } end

-- The Kobo Libra Colour: 1264 x 1680, KOReader's dp scale 2.107 (no DPI override).
local W, H = 1264, 1680
local Screen = {
    getWidth = function() return W end, getHeight = function() return H end,
    getRotationMode = function() return 0 end,
    scaleBySize = function(_, n) return math.ceil(n * math.min(W, H) / 600) end,
}

-- Text: about 0.55 em wide per character at the face's device size.
local texts = {}
local TextWidget = class(Widget)
function TextWidget:init()
    local px = self.face.size
    self.width = math.floor(#self.text * px * 0.55)
    if self.max_width and self.width > self.max_width then self.width = self.max_width end
    self.height = math.floor(px * 1.3)
    texts[#texts + 1] = self
end
function TextWidget:paintTo(_, x, y) self.last_paint = { x, y }; self.painted = true end
local icons = {}
local ImageWidget = class(Widget)
function ImageWidget:init() icons[#icons + 1] = self end
function ImageWidget:paintTo(_, x, y) self.last_paint = { x, y } end

local dirty, scheduled = {}, {}
local UI = { _window_stack = {} }
function UI:setDirty(obj, cb)
    local m, r
    if type(cb) == "function" then m, r = cb() else m = cb end
    dirty[#dirty + 1] = { mode = m, region = r, obj = obj }
end
function UI:scheduleIn(delay, fn) scheduled[#scheduled + 1] = { delay = delay, fn = fn } end
function UI:unschedule(fn)
    for i = #scheduled, 1, -1 do if scheduled[i].fn == fn then table.remove(scheduled, i) end end
end
-- A close runs the widget's onCloseWidget (the worst case for R72: the
-- loading bar stops with it).
function UI:close(w) if type(w) == "table" and w.onCloseWidget then w:onCloseWidget() end end
function UI:show() end
function UI:isWidgetShown() return true end
local function fire(delay)
    local n = 0
    for i = #scheduled, 1, -1 do
        local t = scheduled[i]
        if t.delay == delay then
            table.remove(scheduled, i)
            t.fn()
            n = n + 1
        end
    end
    return n
end

local BB = { COLOR_WHITE = { a = 255 }, COLOR_BLACK = { a = 0 } }
function BB.Color8(v) return { a = v } end
function BB.ColorRGB32(r, g, b) return { r = r, g = g, b = b } end
function BB.gray(v) return { a = math.floor(v * 255) } end
-- A canvas that records what was drawn.
local function canvas()
    local calls = {}
    local c = { calls = calls }
    for _, m in ipairs{ "paintRect", "paintRoundedRect", "paintBorder", "paintCircle", "lightenRect",
            "blitFrom", "free", "setInverse" } do
        c[m] = function(_, ...) calls[#calls + 1] = { m, ... } end
    end
    function c:getType() return 1 end
    function c:getInverse() return 0 end
    return c
end
BB.new = function() return canvas() end

package.loaded["logger"] = setmetatable({}, { __index = function() return function() end end })
package.loaded["device"] = { screen = Screen, hasEinkScreen = function() return true end,
    isAndroid = function() return false end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/size"] = { border = { thin = 1 }, padding = { large = 10 }, line = {}, span = {} }
package.loaded["ui/font"] = { getFace = function(_, _name, size)
    return { size = Screen:scaleBySize(size) } end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/textwidget"] = TextWidget
package.loaded["ui/widget/imagewidget"] = ImageWidget
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, a, b)
    return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end }
package.loaded["ffi/blitbuffer"] = BB
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return class(Widget) end end
end)

local Player = dofile(root .. "/audiobookplayer.lua")
local PlayerBar = assert(Player.speedModule("playerbar"), "playerbar.lua loads")

-- ── Layout: 416 px on the Kobo, the mock's rows ──
local lone = PlayerBar:new{ player = {}, width = W }
local L = lone.L
assert(lone:getSize().h == 416 and lone:getSize().w == W, "416 px tall on the Kobo, got " .. lone:getSize().h)
assert(L.r1.h == 100 and L.r2.h == 52 and L.r3.h == 124 and L.r4.h == 108, "rows: 100, 52, 124, 108 px")
assert(L.chip_bw == 3, "chips: 3 px borders")
assert(L.speed.h == 100 and L.play.w == 264 and L.play.h == 116, "chips 100 px tall; the play pill 264 x 116")
assert(L.close and L.collapse and L.collapse.x + L.collapse.w <= L.close.x, "⌄ then ✕ at the top right")
assert(L.close.x + L.close.w == W - 32, "16 px (32 device px) side padding")
-- Chips in one row, inside the bar, in order, not overlapping.
local prev_end = 0
for _, id in ipairs{ "speed", "sleep", "volume", "lock" } do
    local c = L[id]
    assert(c.x >= prev_end and c.x + c.w <= W - 32, id .. " fits in order")
    prev_end = c.x + c.w
end
-- Transport centred: ⏮ ↺ play ↻ ⏭.
assert(L.prev.x < L.back.x and L.back.x < L.play.x and L.play.x < L.forward.x and L.forward.x < L.next.x)
assert(math.abs((L.play.x + L.play.w / 2) - W / 2) <= 1, "the play pill is centred")
-- Lock-screen mode: no ⌄; the title row gains its room; nothing else moves.
local ls = PlayerBar:new{ player = {}, width = W, lock_screen = true }
assert(not ls.L.collapse and ls.L.close.x == L.close.x and ls.L.title.w > L.title.w)
assert(ls:getSize().h == 416 and ls.L.play.x == L.play.x and ls.L.lock.x == L.lock.x)
assert(ls:hitAt(L.collapse.x + 5, L.collapse.y + 5) == "chapters", "⌄'s place is the title row's")
lone:free(); ls:free()

-- ── The player ──
local opts, calls = {}, {}
local function log(what) calls[#calls + 1] = what end
local function reset() calls = {} end
local plugin = {
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v end,
}
local corner = Widget:new{ width = 60, height = 60, image_size = 36 }
local mini_bar = Widget:new{}
local behind = {}
local locks = {}
local p = setmetatable({
    width = W, height = H, dimen = Geom:new{ x = 0, y = 0, w = W, h = H },
    visible = true, start_minimized = true, plugin = plugin,
    is_playing = true, volume_pct = 60, playback_speed = 1.15, progress = 30,
    current_time_str = "12:04 / 41:10", title = "Book", chapter_title = "8. Chapter Eight",
    _corner_button = corner, _mini_height = 88, _mini_bar = mini_bar,
    chapter_position = function() return 8, 31 end,
    on_play_pause = function() log("play") end,
    on_skip_back = function(s) log("back " .. s) end,
    on_skip_forward = function(s) log("forward " .. s) end,
    on_prev_chapter = function() log("prev") end,
    on_next_chapter = function() log("next") end,
    on_seek = function(pct) log(string.format("seek %.2f", pct)) end,
    on_close = function() log("close") end,
    on_chapter_list = function() log("chapters") end,
    on_volume = function(pct) log("volume " .. pct) end,
    on_refocus = function() log("refocus") end,
    on_controls_lock = function(on) locks[#locks + 1] = on end,
    _dispatchGestureBelow = function(_, e) behind[#behind + 1] = e.args[1].ges; return true end,
    _getThemeBackground = function() return BB.COLOR_WHITE end,
    _isEink = function() return true end,
}, Player)
-- Stand-ins for the speed parts (their own tests cover them).
p._hasNarrationSpeed = function() return true end
p._onSpeedTap = function(_, steps) log("speed tap " .. steps) end
p._openSpeedDial = function() log("speed dial"); return true end
p.onSleepTimer = function() log("sleep") end
p._speedText = function() return "1.15×" end

-- Starts as the corner when that was chosen; the taller bar is built.
opts.corner_audio_player = true
p._tiny = true
p:_buildTallBar()
p._tall = not p._tiny
p:_applyMinimizedGeometry()
local bar = assert(p:getTallBar(), "the taller bar is built")
assert(not p:isExpanded() and p.dimen.w < 200, "the corner shows")

local function gesture(kind, x, y)
    return p:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = x, y = y } } } }
end
local function at(r, dx, dy) return r.x + (dx or math.floor(r.w / 2)), 1680 - 416 + r.y + (dy or math.floor(r.h / 2)) end
local function tap(r, kind) local x, y = at(r); return gesture(kind or "tap", x, y) end

-- The corner's hold opens the taller bar (once, in "ui"), saved as the choice.
local n = #dirty
local cx = corner and p:_cornerButtonX() + 30
assert(gesture("hold", cx, p.dimen.y + 30) and p:isExpanded(), "the corner's hold expands")
assert(gesture("hold_release", cx, p.dimen.y + 30))
assert(opts.corner_audio_player == false and p.dimen.y == H - 416 and p.dimen.h == 416 and p.dimen.w == W)
assert(#dirty == n + 1 and dirty[n + 1].obj == "all" and dirty[n + 1].mode == "ui", "one ui refresh, no flash")
assert(dirty[n + 1].region.y == H - 416 and dirty[n + 1].region.h == 416, "the old corner and the new bar")

-- Painting: the bar at the bottom; the title row reads "title · 8 of 31".
local bb = canvas()
p:paintTo(bb, 0, 0)
assert(bar.dimen.y == H - 416 and bar.dimen.x == 0 and not mini_bar.last_paint)
local shown = {}
for _, t in ipairs(texts) do if t.painted then shown[t.text] = true end end
assert(shown["8. Chapter Eight"] and shown[" · 8 of 31"] and shown["12:04"] and shown["41:10"])
assert(shown["1.15×"] and shown["Sleep"] and shown["60%"] and shown["Lock"])
local faded = 0
for _, c in ipairs(bb.calls) do if c[1] == "lightenRect" then faded = faded + 1 end end
assert(faded == 0, "unlocked: nothing faded")

-- ── Every control ──
reset(); assert(tap(L.title) and fire(0.25) == 1 and calls[1] == "chapters", "the title row opens the chapter list")
reset(); assert(tap(L.play) and calls[1] == "play")
reset(); assert(tap(L.back) and calls[1] == "back 15")
reset(); assert(tap(L.forward) and calls[1] == "forward 15")
opts.corner_skip_back = 30
reset(); assert(tap(L.back) and calls[1] == "back 30", "skips follow the corner skip setting")
opts.corner_skip_back = nil
reset(); assert(tap(L.prev) and calls[1] == "prev")
reset(); assert(tap(L.next) and calls[1] == "next")
reset(); assert(tap(L.speed) and calls[1] == "speed tap 1")
reset(); assert(tap(L.speed, "double_tap") and calls[1] == "speed tap 2")
reset(); assert(tap(L.speed, "hold") and calls[1] == "speed dial"); tap(L.speed, "hold_release")
reset(); assert(tap(L.sleep) and calls[1] == "sleep")
-- Volume: the ten-step grid, the chip refreshes, no indicator box.
n = #dirty
reset(); assert(tap(L.vol_up) and p.volume_pct == 70 and not p:isVolumeIndicatorShown())
assert(#dirty == n + 1 and dirty[n + 1].obj == p and dirty[n + 1].region.x == L.volume.x
    and dirty[n + 1].region.w == L.volume.w, "only the volume chip repaints")
assert(fire(Player.VOLUME_APPLY_DELAY) == 1 and calls[1] == "volume 70")
reset(); assert(tap(L.vol_down) and p.volume_pct == 60)
fire(Player.VOLUME_APPLY_DELAY)
-- Seek: a tap on the pill, or a drag that seeks on the lift.
reset(); local x, y = at(L.track, 0); assert(gesture("tap", x + math.floor(L.track.w / 4), y) and calls[1] == "seek 0.25")
reset(); x, y = at(L.track, 0)
assert(gesture("touch", x + 10, y) and gesture("pan", x + math.floor(L.track.w / 2), y) and bar._scrubbing)
assert(dirty[#dirty].mode == "fast" and dirty[#dirty].region.y == H - 416 + L.r2.y, "the drag repaints the pill, fast")
p:updateProgress(80)
assert(p.progress ~= 80 or bar._scrub_pct == 0.5, "the poller waits during a drag")
assert(gesture("pan_release", x + math.floor(L.track.w / 2), y) and calls[1] == "seek 0.50" and not bar._scrubbing)
-- Outside the bar: everything goes to the book.
n = #behind
assert(gesture("tap", 600, 400) and #behind == n + 1 and behind[#behind] == "tap")
assert(gesture("swipe", 600, 400) and #behind == n + 2)

-- ── Part refreshes ──
local function last() return dirty[#dirty] end
p.progress = 30
n = #dirty; p:updateProgress(30.01); assert(#dirty == n, "under a pixel: no repaint")
-- The playing pill's move: the whole row (old and new knob), "ui", so the
-- knob's grey edge leaves no trail (the fast mode left one on the Kobo).
n = #dirty; p:updateProgress(40)
assert(#dirty == n + 1 and last().mode == "ui" and last().region.w == L.seek.w and last().region.x == L.seek.x
    and last().region.h == L.r2.h, "the pill's move: its whole row, ui")
n = #dirty; p:updateTimeDisplay(725, 2470)
assert(p.current_time_str == "12:05 / 41:10" and #dirty == n + 2 and last().mode == "fast"
    and last().region.w == L.time_right.w, "the clock: its two labels only, fast")
n = #dirty; p:setPlaying(false)
assert(#dirty == n + 1 and last().mode == "ui" and last().region.x == L.play.x and last().region.w == L.play.w)
p:setPlaying(true)
n = #dirty; p:updateSleepTimer(28 * 60 + 30, true)
assert(#dirty == n + 1 and last().region.x == L.sleep.x, "the sleep chip when it starts")
n = #dirty; p:updateSleepTimer(28 * 60 + 25, true); assert(#dirty == n, "same minute: nothing")
n = #dirty; p:updateSleepTimer(27 * 60 + 55, true); assert(#dirty == n + 1, "the next minute")
p:paintTo(canvas(), 0, 0)
shown = {}
for _, t in ipairs(texts) do if t.painted then shown[t.text .. (t.bold and "!" or "")] = true end end
assert(shown["28 min!"], "the running timer: minutes, heavy type")
p:updateSleepTimer(0, false)
n = #dirty; p:updateChapterTitle("9. Chapter Nine")
assert(#dirty == n + 1 and last().region.h == L.r1.h and last().region.y == H - 416 + L.r1.y, "the title row")

-- ── Book and chapter time: a tap on the times ──
-- No chapter known: the tap changes nothing.
n = #dirty
assert(tap(L.time_left) and p.current_time_str == "12:05 / 41:10" and #dirty == n, "no chapter: nothing")
-- One audio file with chapters (the old full player's case).
p:setCurrentChapter({ start_time = 600, end_time = 1500 })
p:updateTimeDisplay(725, 2470, nil, "book")
n = #dirty
assert(tap(L.time_right) and p.current_time_str == "2:05 / 15:00", "the chapter's elapsed and length: " .. p.current_time_str)
assert(#dirty == n + 2 and dirty[n + 1].mode == "ui" and dirty[n + 2].mode == "ui", "one ui refresh per label")
assert(dirty[n + 1].region.x == L.time_left.x and dirty[n + 1].region.w == L.time_left.w
    and dirty[n + 2].region.x == L.time_right.x and dirty[n + 2].region.w == L.time_right.w
    and dirty[n + 1].region.y == H - 416 + L.r2.y and dirty[n + 1].region.h == L.r2.h, "the two labels only")
bb = canvas(); p:paintTo(bb, 0, 0)
shown = {}
for _, t in ipairs(texts) do if t.painted then shown[t.text] = true end end
assert(shown["2:05"] and shown["15:00"], "drawn in the same labels")
n = #dirty; p:updateTimeDisplay(726, 2470, nil, "book")
assert(p.current_time_str == "2:06 / 15:00" and #dirty == n + 2 and last().mode == "fast", "it keeps ticking in that scope")
-- The choice stays for this player: a new chapter, still the chapter's.
p:setCurrentChapter({ start_time = 1500, end_time = 2470 })
p:updateTimeDisplay(1510, 2470, nil, "book")
assert(p.current_time_str == "0:10 / 16:10", "the next chapter, still in its scope: " .. p.current_time_str)
assert(tap(L.time_left) and p.current_time_str == "25:10 / 41:10", "and back to the book's")
-- Read-along: the clock already is the chapter's; the tap changes nothing.
p:updateTimeDisplay(30, 300, nil, "chapter")
n = #dirty
assert(tap(L.time_left) and p.current_time_str == "0:30 / 5:00" and #dirty == n, "read-along: nothing")
p:setCurrentChapter(nil)
p:updateTimeDisplay(725, 2470, nil, "book")

-- ── Controls lock ──
reset(); n = #dirty
assert(tap(L.lock) and p:isControlsLocked() and locks[1] == true)
assert(#dirty == n + 1 and last().region.h == 416, "locking repaints the bar once")
bb = canvas(); p:paintTo(bb, 0, 0)
faded = {}
for _, c in ipairs(bb.calls) do if c[1] == "lightenRect" then faded[#faded + 1] = c end end
-- ≡, ›, ⌄, ✕, four transport buttons, three chips.
assert(#faded == 11, "the tappable controls fade: " .. #faded)
for _, c in ipairs(faded) do
    assert(not (c[3] >= H - 416 + L.r2.y and c[3] < H - 416 + L.r2.y + L.r2.h), "times and progress keep full ink")
end
shown = {}
for _, t in ipairs(texts) do if t.painted then shown[t.text] = true end end
assert(shown["Hold to unlock"], "the chip turns solid: Hold to unlock")
-- Nothing answers but the lock; the book still gets taps outside the bar.
reset()
for _, r in ipairs{ L.title, L.play, L.back, L.forward, L.prev, L.next, L.speed, L.sleep, L.vol_up, L.vol_down, L.close, L.collapse } do
    assert(tap(r) and #calls == 0, "locked")
end
assert(p.volume_pct == 60 and p:isExpanded())
-- Still updating while locked.
n = #dirty; p:updateTimeDisplay(726, 2470); assert(#dirty == n + 2, "the clock still ticks")
-- The page buttons' path (_applyVolume) still works.
p:_applyVolume(10); assert(p.volume_pct == 70); fire(Player.VOLUME_APPLY_DELAY); p:_applyVolume(-10); fire(Player.VOLUME_APPLY_DELAY)
-- A short press does nothing: the fill shows at 250 ms, a lift before 500 ms cancels.
x, y = at(L.lock)
assert(gesture("touch", x, y) and #scheduled >= 2)
n = #dirty
assert(fire(0.25) == 1 and bar._fill == 0.5)
assert(#dirty == n + 1 and last().mode == "fast" and last().region.x == L.lock.x and last().region.w == L.lock.w,
    "one small fast refresh of the lock chip only")
bb = canvas(); p:paintTo(bb, 0, 0)
local blits = 0
for _, c in ipairs(bb.calls) do if c[1] == "blitFrom" then blits = blits + 1 end end
assert(blits == 1, "the half fill is drawn")
n = #dirty
assert(gesture("tap", x, y) and p:isControlsLocked() and bar._fill == 0 and fire(0.5) == 0)
assert(#dirty == n + 1 and last().region.x == L.lock.x, "the cancelled fill is repainted away")
-- A drag off the chip cancels too.
assert(gesture("touch", x, y)); fire(0.25)
assert(gesture("pan", 100, y) and p:isControlsLocked() and fire(0.5) == 0)
gesture("pan_release", 100, y)
-- Held 500 ms: unlocked; the rest of that press does nothing.
reset()
assert(gesture("touch", x, y)); fire(0.25)
n = #dirty
assert(fire(0.5) == 1 and not p:isControlsLocked() and locks[#locks] == false)
assert(#dirty == n + 1 and last().region.h == 416, "unlocking repaints the bar once")
assert(gesture("hold", x, y) and gesture("hold_release", x, y) and not p:isControlsLocked() and #calls == 0,
    "the hold's own release does not lock again")
assert(gesture("touch", x, y) and gesture("tap", x, y) and p:isControlsLocked(), "a new tap locks")
-- Without a touch event: the system's hold unlocks.
assert(gesture("hold", x, y) and not p:isControlsLocked())
gesture("hold_release", x, y)

-- The real finger decides, not the timer alone (Kobo: 250 and 400 ms holds
-- unlocked when their lift came late). KOReader's gesture detector, faked:
-- its contact, and gestures with their input times (µs).
local function timed(kind, t) return p:handleEvent{ handler = "onGesture",
    args = { { ges = kind, pos = { x = x, y = y }, time = t } } } end
local contact = { down = true, current_tev = { timev = 0 } }
local Device = package.loaded["device"]
Device.input = { gesture_detector = { active_contacts = { [0] = contact } } }
local T0 = 1000000000
local function press() contact.down, contact.current_tev.timev = true, T0; return timed("touch", T0) end
local function lift(ms) contact.down, contact.current_tev.timev = false, T0 + ms * 1000 end
p:setControlsLocked(true)
-- 250 ms, the lift read before the timer, its tap late (the double-tap wait).
for _, ms in ipairs{ 250, 400 } do
    assert(press()); fire(0.25)
    lift(ms)
    assert(fire(0.5) == 1 and p:isControlsLocked() and bar._fill == 0, ms .. " ms: still locked at the timer")
    assert(timed("tap", T0 + ms * 1000) and p:isControlsLocked(), ms .. " ms: the late tap changes nothing")
end
-- 400 ms, the lift still unread when the timer runs: it waits for the input.
assert(press()); fire(0.25)
assert(fire(0.5) == 1 and p:isControlsLocked(), "finger looks down: not yet")
lift(400)
assert(fire(bar.HOLD_CONFIRM) == 1 and p:isControlsLocked(), "the lift read: 400 ms, still locked")
-- The release gesture itself arrives before the confirm: its time decides.
assert(press()); fire(0.25); fire(0.5)
assert(timed("tap", T0 + 450 * 1000) and p:isControlsLocked() and fire(bar.HOLD_CONFIRM) == 0, "a 450 ms tap: locked")
-- 600 ms: still down at the confirm, unlocks; its own lift does nothing.
assert(press()); fire(0.25); fire(0.5)
assert(fire(bar.HOLD_CONFIRM) == 1 and not p:isControlsLocked(), "600 ms held: unlocked")
lift(600)
assert(timed("hold_release", T0 + 600 * 1000) and not p:isControlsLocked(), "its lift does not lock again")
-- 520 ms with the lift read late: the lift's time decides (unlocks).
p:setControlsLocked(true)
assert(press()); fire(0.25); fire(0.5)
lift(520)
assert(fire(bar.HOLD_CONFIRM) == 1 and not p:isControlsLocked(), "a 520 ms hold read late: unlocked")
-- A late hold_release carrying 510 ms, the timer still pending (a busy loop).
p:setControlsLocked(true)
assert(press()); fire(0.25)
lift(510)
assert(timed("hold_release", T0 + 510 * 1000) and not p:isControlsLocked() and fire(0.5) == 0,
    "a late release of 510 ms: unlocked")
assert(timed("touch", T0 + 2000000) and timed("tap", T0 + 2100000) and p:isControlsLocked(), "the next tap locks")
p:setControlsLocked(false)
Device.input = nil

-- ── ⌄ and the return target ──
n = #dirty
p:setReturnHint(true)
assert(#dirty == n + 1 and last().region.h == L.r1.h, "the return target: the title row only")
reset(); assert(tap(L.collapse) and calls[1] == "refocus" and p:isExpanded(), "⌄'s slot returns to narration")
p:setReturnHint(false)
n = #dirty
assert(tap(L.collapse) and p._tiny and not p:isExpanded() and opts.corner_audio_player == true)
assert(#dirty == n + 1 and last().obj == "all" and last().mode == "ui" and last().region.h == 416,
    "⌄: the corner, one ui refresh of the old bar")
-- Close.
p:expand()
reset(); assert(tap(L.close) and calls[1] == "close")

-- ── Lock-screen mode ──
p:collapse()
opts.corner_audio_player = "kept"
p:setLockScreenMode(true)
assert(p:isExpanded() and p:isLockScreenMode() and bar:isLockScreenMode() and not bar.L.collapse)
assert(opts.corner_audio_player == "kept", "lock-screen mode never saves the corner choice")
assert(not p:collapse() and p:isExpanded(), "⌄ is refused there")
x, y = at(L.collapse)
reset(); assert(gesture("tap", x, y) and fire(0.25) == 1 and calls[1] == "chapters", "⌄'s place is the title row's")
p:setLockScreenMode(false)
assert(p._tiny and not p:isExpanded() and bar.L.collapse and opts.corner_audio_player == "kept",
    "off: back to the corner it came from")
opts.corner_audio_player = false

-- ── The small bar (no corner) and a missing bar file ──
p:expand()
local saved_corner = p._corner_button
p._corner_button = nil
assert(p:collapse() and not p._tiny and not p:isExpanded() and p.dimen.h == 88, "⌄: the small bar")
mini_bar.last_paint = nil; p:paintTo(canvas(), 0, 0)
assert(mini_bar.last_paint and mini_bar.last_paint[2] == H - 88, "the small bar paints as before")
p._restore(p)
assert(p:isExpanded(), "the small bar's title opens the taller bar")
p._corner_button = saved_corner
local keep = p._tall_bar
p._tall_bar, p._tall, p._tiny = nil, false, true
p:_applyMinimizedGeometry()
assert(p:expand() and not p._tiny and p.dimen.h == 88, "without playerbar.lua the corner opens the small bar")
p._tall_bar, p._tall = keep, true
p:_applyMinimizedGeometry()
assert(p:isExpanded())

-- ── R72: the loading bar survives a rotation, stops on a real close ──
local loading = {}
package.loaded.fern_loading_bar = {
    set = function(key, value) loading[#loading + 1] = { "set", key, value } end,
    stop = function(key) loading[#loading + 1] = { "stop", key } end,
}
n = #dirty
p:setLoadingText("Loading 2 / 8")
assert(loading[1][1] == "set" and loading[1][3] == 0.25)
assert(#dirty == n + 2, "two part refreshes")
assert(dirty[n + 1].region.y == H - 416 + L.r2.y and dirty[n + 1].region.h == L.r2.h, "the loading line: row two")
assert(dirty[n + 2].region.x == L.play.x, "the play pill shows the hourglass")
n = #dirty; p:setLoadingText("Loading 3 / 8")
assert(#dirty == n + 1 and dirty[n + 1].region.h == L.r2.h, "a new count: row two only")
p:setLoadingText("Loading 2 / 8")
p.setupUI = function(self) self:_buildTallBar(); self:_applyMinimizedGeometry() end
local before = #loading
p.onSetDimensions(p, { w = H, h = W })
assert(loading[before + 1][1] == "stop", "the close of the rebuild stopped it")
local after = loading[#loading]
assert(#loading == before + 2 and after[1] == "set" and after[3] == 0.25,
    "rotated while loading: the bar is back at the same value")
assert(p:isExpanded() and p.dimen.w == H and p:getTallBar() ~= bar, "rebuilt for the new width")
bar = p:getTallBar()
p:onCloseWidget()
assert(loading[#loading][1] == "stop", "a real close stops it")
package.loaded.fern_loading_bar = nil

-- Hidden, the bar never asks for a refresh.
p.visible = false
n = #dirty; p:updateProgress(90); p:updateTimeDisplay(900, 2470); assert(#dirty == n)

print("player bar: layout, controls, lock, lock screen, forms, refreshes, rotation passed")
