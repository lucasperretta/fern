-- run-host: {fork} {stock}
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/lockscreen.lua
-- covers: forks/audiobook.koplugin/miniicon.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/playerbar.lua forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- The taller bar's e-ink refreshes (R75 follow-up), through KOReader's real
-- UIManager (frontend/ui/uimanager.lua of the pinned stock tree: setDirty,
-- the refresh queue and its merging, the every-6th refresh counter, the
-- "Avoid flashing UI" downgrade, dithering hints) and a panel that maps each
-- refresh call to the waveform the Kobo Libra Colour's driver code would
-- send (ffi/framebuffer_mxcfb.lua, ported below). The real player, bar,
-- listening lock screen and page buttons; a stand-in MediaSync.
--   * No new flash but one: no "full", "flashui" or GC16-family waveform
--     from the bar, and the refresh counter never moves for it, except the
--     knob trail's clearing GC16 of the progress row alone (below).
--   * Opening the bar (expand from the minified player, reopen after ⌄, the
--     player's show(), un-suppressed, at book start): the host's "ui",
--     then REAGL of the bar's own rectangle, last, in the same repaint.
--     Not on a re-layout, a rotation, a clock tick or the Lock button. The
--     listening lock screen's own full refresh covers an open there: no REAGL.
--   * A knob jump back (the page buttons' previous sentence on the
--     listening lock screen, Back, a new chapter): REAGL of the progress row, and
--     on each step until the knob has left the spot it landed on; then
--     "ui" again. Jumps forward and plain playing: "ui". "Avoid flashing
--     UI" on: unchanged. A dithered repaint: GLRC16 (colour REAGL).
--   * The knob trail: playing on, every three knob reaches of travel since
--     the row was last cleared (a jump back, the bar's open, or this one),
--     the row's refresh is one GC16 of the progress row alone, last and
--     uncounted; "ui" between. "Avoid flashing UI" on: REAGL instead.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local S = T.use("player"){ ui = "stock" }
local UI, Screen, Geom, BB, Widget, settings = S.UI, S.Screen, S.Geom, S.BB, S.Widget, S.k.settings
local W, H = Screen:getWidth(), Screen:getHeight()

-- ── The panel: the Kobo Libra Colour (MTK, Kaleido), 1264 x 1680 ──
local panel = {}
-- ffi/framebuffer_mxcfb.lua, the MTK branch of framebuffer:init
-- (:1023-1043) and the refresh*Imp methods (:779-811): each UIManager mode
-- is a flashing flag and a waveform.
local IMP = {
    A2 = { false, "A2" }, Fast = { false, "DU" }, UI = { false, "AUTO" }, FlashUI = { true, "AUTO" },
    Partial = { false, "GLR16" }, FlashPartial = { true, "GLR16" }, Full = { true, "GC16" },
    NoMergeUI = { false, "AUTO" }, NoMergePartial = { false, "GLR16" },
}
Screen.beforePaint, Screen.afterPaint = function() end, function() end
Screen.hw_dithering, Screen.night_mode, Screen.bb = true, false, S.canvas()
for name, imp in pairs(IMP) do
    Screen["refresh" .. name .. "Imp"] = function(_, x, y, w, h, dither)
        -- mxc_update (ffi/framebuffer_mxcfb.lua:273-470), MTK, colour on:
        local flashing, wfm = imp[1], imp[2]
        local update = flashing and "FULL" or "PARTIAL"                         -- :353
        if dither then                                                          -- :370-386
            if wfm == "GLR16" then wfm = "GLRC16" elseif wfm == "GC16" then wfm = "GCC16" end
        end
        if Screen.night_mode and wfm ~= "GLRC16" and wfm ~= "GCC16" then       -- :388-413
            if wfm == "GLR16" then wfm, update = "GLKW16", "FULL"
            elseif wfm == "GC16" or flashing then wfm = "GCK16" end
        end
        if wfm == "GLR16" or wfm == "GLRC16" or wfm == "GCC16" then update = "FULL" end -- :415-419
        panel[#panel + 1] = { method = name, x = x, y = y, w = w, h = h, dither = dither and true or false,
            wfm = wfm, update = update }
    end
end
local GC16_FAMILY = { GC16 = true, GCC16 = true, GCK16 = true }
local REAGL = { GLR16 = true, GLRC16 = true, GLKW16 = true }

-- ── The rest of the device ──
local clock = 0
local eink = true
local Device, powerd = S.Device, S.Device.powerd
powerd.isFrontlightOn = function() return true end
powerd.getCapacity = function() return 72 end
powerd.isCharging = function() return false end
powerd.setIntensityHW, powerd._startRampUp, powerd._startRampDown = function() end, function() end, function() end -- the light itself: kobo-lock-screen-light
powerd.fl_min, powerd.fl_intensity = 0, 10
Device.hasEinkScreen = function() return eink end
Device.input.inhibitInput = function() end
UI.event_handlers = { __default__ = function(ev) UI:sendEvent(ev) end }
check(UI.FULL_REFRESH_COUNT == 6, "stock's every-6th refresh counter")
local Event = require("ui/event")
local share = { pause_auto_suspend = false }
T.module("pluginshare", share)

local LockScreen = S.load("lockscreen.lua")
T.module("audiobook_lockscreen", LockScreen)
LockScreen.deps.now = function() return 1765532460 + math.floor(clock) end
LockScreen.deps.clockText = function() return "09:41" end
LockScreen.deps.coverImage = function() return nil end
LockScreen.deps.pluginShare = function() return share end
LockScreen.deps.pausedSleep = function() return nil end
local Player = S.load("audiobookplayer.lua")
check(Player.speedModule("playerbar"), "playerbar.lua loads")
local PageButtons = S.load("pagebuttons.lua")
check(PageButtons.install(), "the page buttons hook UIManager's input")

-- ── The world: a reader, a stand-in MediaSync with sentence timing ──
local reader = Widget:new{ covers_fullscreen = true, name = "reader", document = {} }
local TOTAL = 600
local ms = { state = "playing", overlay_mode = true, timing_data = {} }
for i = 0, 199 do ms.timing_data[#ms.timing_data + 1] = { start_time = i * 3 } end
ms.media_engine = { pos = 0, is_playing = true, is_paused = false, position_latency_s = 0 }
function ms.media_engine:getPosition() return self.pos end
function ms:isPlaying() return self.state == "playing" end
function ms:isPaused() return self.state == "paused" end
function ms:_findSentenceAtTime(t)
    local idx
    for i, e in ipairs(self.timing_data) do if e.start_time <= t then idx = i end end
    return idx
end
local plugin = {
    _init_ok = true, ui = reader, media_sync = ms,
    getSetting = function(_, _k, default) return default end, setSetting = function() end,
}
ms.plugin = plugin

local function newPlayer(tiny)
    local p = setmetatable({
        width = W, height = H, dimen = Geom:new{ x = 0, y = 0, w = W, h = H },
        visible = true, start_minimized = true, plugin = plugin, ui_widget = reader, _plugin_chrome = true,
        is_playing = true, volume_pct = 60, playback_speed = 1.0, progress = 0,
        current_time_str = "0:00 / 10:00", title = "Book", chapter_title = "8. Chapter Eight",
        _corner_button = Widget:new{ width = 60, height = 60, image_size = 36 },
        _mini_height = 88, _mini_bar = Widget:new{},
        chapter_position = function() return 8, 31 end,
        _getThemeBackground = function() return BB.COLOR_WHITE end,
        _isEink = function() return true end,
    }, Player)
    p._hasNarrationSpeed = function() return true end
    p._speedText = function() return "1×" end
    p._tiny = tiny
    p:_buildTallBar()
    p._tall = not tiny
    p:_applyMinimizedGeometry()
    return p
end

local p = newPlayer(true)
ms.playback_bar = p
local turn_pages = false
local function seekTo(t)
    ms.media_engine.pos = t
    p:updateTimeDisplay(t, TOTAL)
    p:updateProgress(t / TOTAL * 100)
    -- The reader turns the page under the bar (its partial, counted).
    if turn_pages then UI:setDirty(reader, "partial") end
end
function ms:seekToTime(t) seekTo(t) end
p.on_skip_back = function(s) seekTo(math.max(0, ms.media_engine.pos - s)) end

UI:show(reader)
UI:show(p, "ui")

-- ── Helpers ──
--- One stock repaint; returns the panel calls it made (and clears them).
local function repaint()
    panel = {}
    UI:_repaint()
    local out = panel
    panel = {}
    return out
end
local function describe(out)
    local s = {}
    for _, c in ipairs(out) do
        s[#s + 1] = string.format("%s(%s/%s%s) %d,%d %dx%d", c.method, c.wfm, c.update,
            c.dither and ",dither" or "", c.x, c.y, c.w, c.h)
    end
    return "[" .. table.concat(s, "; ") .. "]"
end
local function same(c, r) return c.x == r.x and c.y == r.y and c.w == r.w and c.h == r.h end
local function noFlash(out, what)
    for _, c in ipairs(out) do
        if c.method == "Full" or c.method == "FlashUI" or GC16_FAMILY[c.wfm] then
            check(false, what .. ": no flash, got " .. describe(out))
            return
        end
    end
end
local function reagls(out)
    local t = {}
    for _, c in ipairs(out) do if REAGL[c.wfm] then t[#t + 1] = c end end
    return t
end
local function barRect()
    local d = p:getTallBar().dimen
    return { x = d.x, y = d.y, w = d.w, h = d.h }
end
local SCREEN = { x = 0, y = 0, w = W, h = H }

--- An open: the host's refreshes, then REAGL of the bar alone, last.
local function checkOpen(out, what, host_region)
    noFlash(out, what)
    local last = out[#out]
    check(#out >= 2 and last and last.method == "Partial" and last.wfm == "GLR16" and last.update == "FULL"
        and same(last, barRect()), what .. ": REAGL (GLR16, full update) of the bar, last, got " .. describe(out))
    check(#reagls(out) == 1, what .. ": one REAGL, got " .. describe(out))
    if host_region then
        check(out[1].method == "UI" and same(out[1], host_region),
            what .. ": the host's ui first, got " .. describe(out))
    end
end

repaint() -- the minified player shows
local count0 = 3
UI.refresh_count = count0

-- ── Opens ──
check(p:expand() and p:isExpanded(), "the bar opens from the corner player")
local out = repaint()
checkOpen(out, "expand from the corner player")
check(out[1].method == "UI" and out[1].y <= barRect().y and out[1].h >= barRect().h,
    "expand: the host's ui holds the corner and the bar, got " .. describe(out))
check(UI.refresh_count == count0, "expand: the refresh counter is unchanged")

local function timeTicks(start)
    local bar = p:getTallBar()
    local labels = bar:partRect("time")
    local left, right = 0, 0
    for t = start, start + 59 do
        p:updateTimeDisplay(t, TOTAL)
        for _, c in ipairs(repaint()) do
            if c.method == "Fast" and same(c, labels[1]) then left = left + 1
            elseif c.method == "Fast" and same(c, labels[2]) then right = right + 1
            else check(false, "unexpected clock refresh " .. describe({c})) end
        end
        check(bar._texts.elapsed.text == string.format("%d:%02d", math.floor(t / 60), t % 60)
            and bar._texts.total.text == "10:00", "both times painted")
    end
    check(left == 60 and right == 0, "60 ticks, elapsed " .. left .. ", total " .. right)
end
timeTicks(1)
do
    local bar = p:getTallBar()
    local labels = bar:partRect("time")
    p:updateTimeDisplay(61, TOTAL + 1)
    local both = repaint()
    check(#both == 2 and same(both[1], labels[1]) and same(both[2], labels[2]), "both times change")
    p:updateTimeDisplay(61, TOTAL + 1, true)
    check(#repaint() == 2, "force the same labels")
    p:updateTimeDisplay(62, TOTAL + 1, true)
    local forced = repaint()
    check(#forced == 2 and same(forced[1], labels[1]) and same(forced[2], labels[2])
        and forced[1].method == "Fast" and forced[2].method == "Fast", "force both labels after a seek")
    bar:refresh("time", "ui")
    check(#repaint() == 2, "explicit refresh")
    p:updateTimeDisplay(62, 3600)
    local wide = repaint()
    check(#wide == 1 and same(wide[1], bar:partRect("loading")[1]), "hour moves the pill")
    p:updateTimeDisplay(63, TOTAL)
    repaint()
    Screen.night_mode = true
    p:updateTimeDisplay(64, TOTAL)
    check(#repaint() == 2, "Night mode changes the paper")
    Screen.night_mode = false
end
p:updateTimeDisplay(1, TOTAL)
out = repaint()
check(#reagls(out) == 0, "a clock tick after the open: no REAGL, got " .. describe(out))
noFlash(out, "a clock tick")

check(p:collapse() and not p:isExpanded(), "⌄ collapses")
out = repaint()
check(#reagls(out) == 0, "the collapse: no REAGL, got " .. describe(out))
noFlash(out, "the collapse")
check(p:expand(), "reopen after ⌄")
checkOpen(repaint(), "reopen after ⌄")

-- A window above the player that queues its own refresh while it paints
-- (after the bar's paint): the REAGL still comes last, unmerged.
do
    p:collapse()
    repaint()
    local above = Widget:new{ name = "above", toast = true }
    function above:paintTo()
        UI:setDirty(self, function() return "ui", Geom:new{ x = 0, y = barRect().y - 40, w = 300, h = 80 } end)
    end
    UI:show(above)
    p:expand()
    out = repaint()
    checkOpen(out, "an open under a window that refreshes as it paints")
    UI:close(above, "ui")
    repaint()
end

-- A re-layout while open (the status bar, the footer): no REAGL.
p:_applyMinimizedGeometry()
UI:setDirty(p, "ui")
out = repaint()
check(#reagls(out) == 0, "a re-layout while open: no REAGL, got " .. describe(out))

-- The Lock button: one ui of the bar, as before.
p:setControlsLocked(true)
out = repaint()
check(#out == 1 and out[1].method == "UI" and same(out[1], barRect()), "the Lock chip: one ui of the bar, got " .. describe(out))
p:setControlsLocked(false)
repaint()

-- A rotation while open: the host rebuilds the bar; no open.
W, H, rotation = H, W, 1
p:onSetDimensions(nil, 1)
out = repaint()
check(p:isExpanded() and #reagls(out) == 0, "a rotation while open: no REAGL, got " .. describe(out))
noFlash(out, "the rotation's own repaint")
W, H, rotation = H, W, 0
p:onSetDimensions(nil, 0)
out = repaint()
check(#reagls(out) == 0, "rotated back: no REAGL, got " .. describe(out))
SCREEN = { x = 0, y = 0, w = W, h = H }

-- hide() and show(): the show's whole-screen ui, then REAGL of the bar.
-- (The hide's own whole-screen full resets the counter, as before.)
p:hide()
out = repaint()
check(#reagls(out) == 0, "the hide: no REAGL")
UI.refresh_count = count0
p:show()
checkOpen(repaint(), "show() after a hide", SCREEN)

-- Suppressed while playing (the bar visibility "paused only"), back on pause.
p:setSuppressed(true)
repaint()
p:updateTimeDisplay(2, TOTAL)
repaint()
p:setSuppressed(false)
checkOpen(repaint(), "un-suppressed", SCREEN)
check(UI.refresh_count == count0, "opens: the refresh counter is unchanged")

-- Book start: a new player opening as the bottom player.
do
    local q = newPlayer(false)
    q:show()
    local o = repaint()
    noFlash(o, "book start")
    local d = q:getTallBar().dimen
    check(#o == 2 and o[1].method == "UI" and same(o[1], SCREEN) and o[2].method == "Partial"
        and o[2].wfm == "GLR16" and same(o[2], { x = d.x, y = d.y, w = d.w, h = d.h }),
        "book start: the show's ui, then REAGL of the bar, got " .. describe(o))
    UI:close(q, "ui")
    repaint()
end

-- "Avoid flashing UI" on: the same REAGL (no downgrade to ui).
settings.avoid_flashing_ui = true
p:collapse()
repaint()
p:expand()
checkOpen(repaint(), "reopen, Avoid flashing UI on")
settings.avoid_flashing_ui = nil
check(UI.refresh_count == count0, "the refresh counter is unchanged after the opens")

-- ── The listening lock screen ──
-- Locked from the minified player: the lock's one full refresh covers the
-- bar's open (no REAGL); locked with the bar open: the same.
p:collapse()
repaint()
check(LockScreen.lock(plugin, "power"), "locks from the corner player")
out = repaint()
check(#out == 1 and out[1].method == "Full" and same(out[1], SCREEN),
    "locking from the corner: one full refresh, no REAGL, got " .. describe(out))
timeTicks(70)
p:updateTimeDisplay(130, TOTAL, true)
check(#repaint() == 2, "force both labels on the listening lock screen")
LockScreen.unlock("test")
out = repaint()
check(#out == 1 and out[1].method == "Full", "the unlock: one full refresh, got " .. describe(out))
p:expand()
repaint()
check(LockScreen.lock(plugin, "power"), "locks with the bar open")
out = repaint()
check(#out == 1 and out[1].method == "Full" and same(out[1], SCREEN),
    "locking with the bar open: one full refresh, got " .. describe(out))

-- ── The knob: page buttons on the listening lock screen ──
-- Each sentence seek also turns the reader's page underneath (a counted
-- partial); the listening lock screen keeps it off the panel.
turn_pages = true
local bar = p:getTallBar()
local L = bar.L
local SEEK = { x = barRect().x + L.seek.x, y = barRect().y + L.seek.y, w = L.seek.w, h = L.seek.h }
UI.refresh_count = count0

local function press(key)
    check(PageButtons.player() == p, "the page buttons drive the player while locked")
    local k = { key = key, modifiers = {} }
    local down = Event:new("KeyPress", k)
    down._kobo_page_time = 0
    UI:handleInputEvent(down)
    local up = Event:new("KeyRelease", k)
    up._kobo_page_time = 100000
    UI:handleInputEvent(up)
    return repaint()
end
--- The progress row's refreshes in `out`.
local function rowCalls(o)
    local t = {}
    for _, c in ipairs(o) do
        if c.y < SEEK.y + SEEK.h and c.y + c.h > SEEK.y and c.x < SEEK.x + SEEK.w and c.x + c.w > SEEK.x then
            t[#t + 1] = c
        end
    end
    return t
end
local function rowMode(o, what)
    noFlash(o, what)
    local row = rowCalls(o)
    if not check(#row == 1 and same(row[1], SEEK), what .. ": one refresh of the progress row, got " .. describe(o)) then
        return nil
    end
    if REAGL[row[1].wfm] then
        check(row[1] == o[#o] and row[1].update == "FULL", what .. ": the REAGL is last, full update, got " .. describe(o))
        return "reagl"
    end
    return row[1].method == "UI" and "ui" or row[1].method
end

-- From the start of sentence 50 (150 s): next, next, previous.
seekTo(150)
repaint()
local fill0 = bar._painted_fill
check(rowMode(press("RPgFwd"), "next sentence") == "ui", "next sentence: ui")
check(rowMode(press("RPgFwd"), "next sentence again") == "ui", "next sentence again: ui")
local before = bar._painted_fill
check(before > fill0, "the knob moved forward")
local back = press("RPgBack")
check(rowMode(back, "previous sentence") == "reagl", "previous sentence: REAGL of the row")
check(ms.media_engine.pos == 153, "previous sentence landed on 153 s")
local landed = bar._painted_fill
check(landed < before, "the knob moved back")
check(UI.refresh_count == count0, "previous sentence: the refresh counter is unchanged ("
    .. tostring(UI.refresh_count) .. ")")
-- The reader's own page-turn partial was kept off the screen by the lock.
for _, c in ipairs(back) do check(not same(c, SCREEN), "no whole-screen refresh under the lock") end

-- Playing on, a pixel at a time: REAGL until the knob has left the spot.
local track_w = L.track.w
local function stepTo(px)
    local t = px / track_w * TOTAL
    ms.media_engine.pos = t
    p:updateProgress(t / TOTAL * 100)
    return repaint()
end
local settle = landed + 2 * L.knob_reach
local px = landed
local modes = {}
while px < settle + 3 do
    px = px + 1
    local m = rowMode(stepTo(px), "playing on from " .. (px - 1))
    modes[#modes + 1] = m
    if px <= settle then
        check(m == "reagl", "playing on at " .. px .. " (leaving " .. landed .. "): REAGL")
    else
        check(m == "ui", "playing on at " .. px .. " (left the spot): ui")
    end
end
check(bar._painted_fill == px, "the knob followed")
check(UI.refresh_count == count0, "playing on: the refresh counter is unchanged")

-- A jump forward and plain playing: ui.
check(rowMode(press("RPgFwd"), "a jump forward") == "ui", "a jump forward after settling: ui")

-- "Avoid flashing UI" on: still REAGL, still uncounted.
settings.avoid_flashing_ui = true
check(rowMode(press("RPgBack"), "previous sentence, Avoid flashing UI on") == "reagl",
    "Avoid flashing UI: the previous sentence's REAGL is kept")
check(UI.refresh_count == count0, "Avoid flashing UI: the refresh counter is unchanged")
settings.avoid_flashing_ui = nil

-- A dithered repaint (a dithered window on screen): colour REAGL, GLRC16.
local lock_win = LockScreen.state().win
lock_win.dithered = true
UI:setDirty(lock_win, function() return "ui", Geom:new{ x = 0, y = 0, w = 10, h = 10 } end)
out = press("RPgBack")
local row = rowCalls(out)
check(#row == 1 and row[1].wfm == "GLRC16" and row[1].dither, "dithered: GLRC16, got " .. describe(out))
Screen.hw_dithering = false
UI:setDirty(lock_win, function() return "ui", Geom:new{ x = 0, y = 0, w = 10, h = 10 } end)
out = press("RPgBack")
row = rowCalls(out)
check(#row == 1 and row[1].wfm == "GLR16" and not row[1].dither, "no hardware dithering: GLR16, got " .. describe(out))
Screen.hw_dithering = true
lock_win.dithered = nil

-- Night mode: the night REAGL (GLKW16), no flash.
Screen.night_mode = true
out = press("RPgBack")
row = rowCalls(out)
check(#row == 1 and row[1].wfm == "GLKW16" and row[1].update == "FULL", "night: GLKW16, got " .. describe(out))
noFlash(out, "night")
Screen.night_mode = false
check(UI.refresh_count == count0, "the lock screen's presses: the refresh counter is unchanged")

-- The Lock button on the listening lock screen: one ui of the bar.
p:setControlsLocked(true)
out = repaint()
check(#out == 1 and out[1].method == "UI" and same(out[1], barRect()), "the Lock chip locked: one ui, got " .. describe(out))
p:setControlsLocked(false)
repaint()
LockScreen.unlock("test")
repaint()

-- ── In the book: the bar's ↺15 tap, and a new chapter ──
turn_pages = false
UI.refresh_count = count0
seekTo(300)
repaint()
local b = L.back
local tap = { ges = "tap", pos = Geom:new{ x = barRect().x + b.x + b.w / 2, y = barRect().y + b.y + b.h / 2 }, time = 0 }
check(bar:onGesture(tap), "the bar takes the ↺15 tap")
check(ms.media_engine.pos == 285, "skipped back 15 s")
check(rowMode(repaint(), "↺15") == "reagl", "a skip back in the book: REAGL")
seekTo(TOTAL - 1)
repaint()
seekTo(0)
check(rowMode(repaint(), "a new chapter") == "reagl", "a new chapter (the knob back at the start): REAGL")
check(UI.refresh_count == count0, "in the book: the refresh counter is unchanged")

-- Back that also turns the page: the reader's partial (counted
-- once, its own cadence) and the row's REAGL, last and uncounted.
turn_pages = true
seekTo(300)
repaint()
UI.refresh_count = count0
check(bar:onGesture(tap), "↺15 again")
out = repaint()
noFlash(out, "↺15 with a page turn")
check(#out == 2 and out[1].method == "Partial" and same(out[1], SCREEN) and out[2].method == "Partial"
    and same(out[2], SEEK), "↺15 with a page turn: the reader's partial, then the row's REAGL, got " .. describe(out))
check(UI.refresh_count == count0 + 1, "the reader's partial counts once; the REAGL adds nothing")
turn_pages = false
UI.refresh_count = count0

-- ── The knob trail: one GC16 of the row every three knob reaches ──
-- Plain playing in the book, a pixel at a time (the poller's steps).
do
    local every = 3 * L.knob_reach
    --- The row's one refresh in `o`: "gc16" (GC16 of the row alone, last),
    --- "reagl" or "ui"; never anything whole-screen.
    local function kind(o, what)
        local row = rowCalls(o)
        for _, c in ipairs(o) do check(not same(c, SCREEN), what .. ": nothing whole-screen, got " .. describe(o)) end
        if not check(#row == 1 and same(row[1], SEEK), what .. ": one refresh of the progress row, got " .. describe(o)) then
            return nil
        end
        local c = row[1]
        if c.method == "Full" then
            check(c.wfm == "GC16" and c.update == "FULL" and c == o[#o] and not c.dither,
                what .. ": GC16 of the row, last, got " .. describe(o))
            return "gc16"
        end
        noFlash(o, what)
        if REAGL[c.wfm] then return "reagl" end
        return c.method == "UI" and "ui" or c.method
    end

    -- Back up five pixels just before a clearing flash. The landing is
    -- still ahead of the last clear, and starts a fresh three reaches.
    seekTo(400)
    repaint()
    seekTo(100)
    repaint()
    local start = bar._painted_fill
    stepTo(start + every - 1)
    local back = start + every - 6
    check(kind(stepTo(back), "short seek back") == "reagl", "short seek back: REAGL")
    for d = 1, every do
        local k = kind(stepTo(back + d), "after the short seek at " .. d)
        local want = d == every and "gc16" or d <= 2 * L.knob_reach and "reagl" or "ui"
        check(k == want, string.format("short seek +%d: expected %s, got %s", d, want, tostring(k)))
    end

    -- From a jump back (the count starts where the knob lands), 8 * every px.
    seekTo(400)
    repaint()
    seekTo(100)
    check(kind(repaint(), "the jump back") == "reagl", "the trail: the jump back is REAGL, as before")
    local landed = bar._painted_fill
    UI.refresh_count = count0
    local flashes, steps = 0, 8 * every
    for px = landed + 1, landed + steps do
        local k = kind(stepTo(px), "playing at " .. px)
        local d = px - landed
        local want = (d % every == 0) and "gc16" or (d <= 2 * L.knob_reach) and "reagl" or "ui"
        check(k == want, string.format("playing at %d (%d px on): %s, got %s", px, d, want, tostring(k)))
        if k == "gc16" then flashes = flashes + 1 end
    end
    check(flashes == 8, "the trail: one GC16 every " .. every .. " px, got " .. flashes .. " in " .. steps .. " px")
    check(UI.refresh_count == count0, "the trail's GC16s: the refresh counter is unchanged")

    -- A jump forward over three reaches: the row's GC16 at once; a short
    -- one after it: ui.
    local px = bar._painted_fill + every + 5
    check(kind(stepTo(px), "a long jump forward") == "gc16", "a jump forward over three reaches: GC16 of the row")
    check(kind(stepTo(px + 3), "a short step after it") == "ui", "a short step after the GC16: ui")

    -- The bar's open starts the count again from where it opens.
    p:collapse()
    repaint()
    p:expand()
    repaint()
    local open_at = bar._painted_fill
    for q = open_at + 1, open_at + every - 1 do
        check(kind(stepTo(q), "after the open at " .. q) == "ui", "after the open, " .. (q - open_at) .. " px on: ui")
    end
    check(kind(stepTo(open_at + every), "three reaches after the open") == "gc16",
        "three reaches after the open: GC16 of the row")

    -- "Avoid flashing UI" on: REAGL of the row where the GC16 would be.
    settings.avoid_flashing_ui = true
    local from = bar._painted_fill
    for q = from + 1, from + every - 1 do stepTo(q) end
    check(kind(stepTo(from + every), "Avoid flashing UI, three reaches on") == "reagl",
        "Avoid flashing UI: REAGL of the row instead of the GC16")
    settings.avoid_flashing_ui = nil
    check(UI.refresh_count == count0, "the trail: the refresh counter is unchanged at the end")
end

-- ── Not e-ink: ui only ──
eink = false
out = (function() seekTo(200); return repaint() end)()
out = (function() seekTo(100); return repaint() end)()
check(rowMode(out, "no e-ink: a jump back") == "ui", "no e-ink: a jump back stays ui")
p:collapse()
repaint()
p:expand()
out = repaint()
check(#reagls(out) == 0, "no e-ink: an open adds nothing, got " .. describe(out))
eink = true

T.finish()
