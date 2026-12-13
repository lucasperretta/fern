--[[
Fern's in-book loading bar (R72): one bar along the screen's top edge for a
book's loading waits (the engine's load and re-render, the audiobook's
background load; text notices stay as they are). Full width, touching both sides, 14 px tall on the
1264 x 1680 Kobo (scaled with the screen's shorter side), square ends, no
box, text or icon. The fill is the Fern accent as Home's reading-progress bar
paints it (R70, package.loaded.fern_home_progress), else #176343; the track
is a very light grey (#E1E8E4).

- Determinate when the caller has a value (0..1): the fill grows from the left.
- Indeterminate without one: a quarter-width segment slides across and back
  in M.SLIDE_STEPS positions, one strip refresh every M.SLIDE_INTERVAL s.
- Determinate updates refresh the strip at most once every M.MIN_INTERVAL s,
  and only when the filled width changes.

Two ways to show it:
- M.start(key, value) / M.set(key, value) / M.stop(key): a toast window on top
  of the stack, for waits that let the UI run (the audiobook's background
  load). Several callers may share it: the newest caller's value shows, and
  the bar leaves when the last one stops. Page turns and other repaints
  paint it again on top; they add no refresh of their own.
- M.paintDirect(value) / M.clearDirect(): straight to the screen, for waits
  that block the UI loop (CREngine's load and re-render).
- M.setDirectTarget(rect) / M.paintTarget(value): the same, into a slot
  another widget painted. A fixed slot reserves the space without repainting.

Leaving: the windows below repaint the strip, and the strip alone gets the
clearing waveform ("flashui") as the last refresh of that repaint, past
UIManager's merging, so it never becomes a full-screen flash or a wider band.
When a flashing refresh of that same repaint already covers the strip (the
page's periodic full refresh), the strip rides on it with no flash of its own.
The toast never changes the reader's double-tap state.

Loaded by patches/2-fern-loading-bar.lua as package.loaded.fern_loading_bar.
Callers look it up there and keep their old behavior when it is absent.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")
local time = require("ui/time")
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min

local M = {}

M.HEIGHT = 14                 -- px on the 1264 x 1680 Kobo
M.DESIGN_SHORT_SIDE = 1264
M.palette = {
    fill = { 0x17, 0x63, 0x43 },  -- Fern Sage, when the R70 palette is absent
    track = { 0xE1, 0xE8, 0xE4 }, -- very light grey
}
M.SLIDE_PART = 0.25           -- indeterminate: the segment's share of the width
M.SLIDE_STEPS = 6             -- positions from left to right (and back)
M.SLIDE_INTERVAL = 1.0        -- s between positions
M.MIN_INTERVAL = 1.0          -- s between determinate strip refreshes
M.SHOW_REFRESH = "ui"         -- first paint and each update of the strip
M.CLEAR_REFRESH = "flashui"   -- the strip once the bar has gone (never merged)
M.REPAINT_REFRESH = "ui"      -- only without stock's queue: the strip's repaint

function M.now() return time.to_s(time.now()) end

-- ── Geometry and colors ─────────────────────────────────────────────────
function M.height()
    local short = min(Screen:getWidth(), Screen:getHeight())
    return max(1, floor(M.HEIGHT * short / M.DESIGN_SHORT_SIDE + 0.5))
end

function M.strip()
    return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = M.height() }
end

function M.colors()
    local home = package.loaded.fern_home_progress
    if type(home) == "table" and type(home.colors) == "function" then
        local ok, fill = pcall(home.colors)
        if ok and type(fill) == "table" and #fill == 3 then return fill, M.palette.track end
    end
    return M.palette.fill, M.palette.track
end

local function clamp(v) return max(0, min(1, v)) end

-- The filled columns [x, x + w) of a bar `width` wide: from the left for a
-- value, else the sliding segment at position `pos` (0 .. SLIDE_STEPS - 1).
function M.span(width, value, pos)
    if value then return 0, floor(width * clamp(value) + 0.5) end
    local seg = max(1, floor(width * M.SLIDE_PART + 0.5))
    local last = max(1, M.SLIDE_STEPS - 1)
    return floor((width - seg) * min(pos or 0, last) / last + 0.5), seg
end

-- Ping-pong: 0, 1, .., n-1, n-2, .., 1, 0, 1, ..
function M.slidePos(frame)
    local n = max(2, M.SLIDE_STEPS)
    local period = 2 * (n - 1)
    local p = frame % period
    if p >= n then p = period - p end
    return p
end

local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

-- Track, then fill: two rectangles, nothing else. Night mode inverts the
-- whole screen: the fill is painted as its complement (as R70 does), so it
-- keeps the accent, while the track inverts with the page and shows dark
-- instead of a bright strip over a dark page. Grayscale paints the luma.
function M.paint(bb, x, y, w, h, value, pos)
    local color = Screen.isColorEnabled and Screen:isColorEnabled()
    local night = Screen.night_mode
    local fill, track = M.colors()
    local function rect(rx, rw, c, keep)
        if rw <= 0 or h <= 0 then return end
        if night and keep then c = { 255 - c[1], 255 - c[2], 255 - c[3] } end
        if color then
            bb:paintRectRGB32(rx, y, rw, h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
        else
            bb:paintRect(rx, y, rw, h, Blitbuffer.Color8(luma(c)))
        end
    end
    rect(x, w, track, false)
    local fx, fw = M.span(w, value, pos)
    rect(x + fx, min(fw, w - fx), fill, true)
end

-- ── The toast bar ───────────────────────────────────────────────────────
local jobs, order = {}, 0
local widget                     -- the toast while shown
local frame = 0                  -- indeterminate position counter
local painted_fill               -- what the screen last got: "x:w"
local last_refresh = -math.huge
local pending_refresh, slide_task

-- The newest caller's value; false when no caller is left.
function M.value()
    local best
    for _, job in pairs(jobs) do
        if not best or job.order > best.order then best = job end
    end
    if not best then return false end
    return best.value
end

function M.shown() return widget ~= nil end

local Bar = Widget:extend{
    name = "fern_loading_bar",
    toast = true, -- always on top, never takes input
}

function Bar:init() self.dimen = M.strip() end

function Bar:paintTo(bb, x, y)
    local s = M.strip()
    self.dimen = s
    local value = M.value()
    if value == false then return end
    M.paint(bb, s.x, s.y, s.w, s.h, value, M.slidePos(frame))
end
M.Bar = Bar

local function fillKey()
    local value = M.value()
    if value == false then return nil end
    local s = M.strip()
    local fx, fw = M.span(s.w, value, M.slidePos(frame))
    return fx .. ":" .. fw
end

local function refreshStrip()
    if not widget then return end
    local key = fillKey()
    if key == painted_fill then return end
    painted_fill = key
    last_refresh = M.now()
    UIManager:setDirty(widget, function() return M.SHOW_REFRESH, M.strip() end)
end

local function unscheduleAll()
    if pending_refresh then UIManager:unschedule(pending_refresh); pending_refresh = nil end
    if slide_task then UIManager:unschedule(slide_task); slide_task = nil end
end

local function slide()
    slide_task = nil
    if not widget or M.value() ~= nil then return end
    frame = frame + 1
    refreshStrip()
    slide_task = slide
    UIManager:scheduleIn(M.SLIDE_INTERVAL, slide)
end

-- After a change of value: refresh now, or once the interval has passed;
-- start or stop the slide as the value comes and goes.
local function update()
    if not widget then return end
    local value = M.value()
    if value == nil then
        if pending_refresh then UIManager:unschedule(pending_refresh); pending_refresh = nil end
        if not slide_task then
            slide_task = slide
            UIManager:scheduleIn(M.SLIDE_INTERVAL, slide)
        end
        return
    end
    if slide_task then UIManager:unschedule(slide_task); slide_task = nil end
    if fillKey() == painted_fill or pending_refresh then return end
    local wait = M.MIN_INTERVAL - (M.now() - last_refresh)
    if wait <= 0 then return refreshStrip() end
    pending_refresh = function()
        pending_refresh = nil
        refreshStrip()
    end
    UIManager:scheduleIn(wait, pending_refresh)
end

-- ── Clearing the strip ──────────────────────────────────────────────────
-- UIManager merges queued refreshes that overlap or touch into one, with the
-- strongest waveform: a queued "flashui" of the strip turns a page turn into
-- a full-screen flash and a highlight just below the bar into a flashing
-- band. So the clearing waveform never goes through that merge. A refresh
-- function runs in the repaint that redraws the strip from the windows below;
-- it moves itself behind every other refresh function of that repaint, so
-- when it runs, everything else of that repaint is queued and nothing more
-- will be. Then:
-- - a flashing refresh already queued covers the whole strip (the page's
--   periodic full refresh): the strip rides on it, nothing of its own;
-- - else it appends "flashui" of the strip alone as the queue's last entry,
--   past the merge: the page's own refreshes go out unchanged, then the
--   strip's. Also with "Avoid mandatory black flashes" on (the maintainer
--   asked for a clearing refresh; it is 14 px). The queue is never empty
--   after it, so UIManager adds no whole-screen refresh for the repaint.
local FLASHING = { full = true, flashpartial = true, flashui = true }

local function covers(outer, inner)
    return outer.x <= inner.x and outer.y <= inner.y
        and outer.x + outer.w >= inner.x + inner.w and outer.y + outer.h >= inner.y + inner.h
end

local clear_queued = false

local function clearingRefresh()
    local moved = false
    local function refresh()
        -- Stock _repaint walks this list with ipairs, so an entry added now
        -- still runs in this repaint, after the others have queued theirs.
        local funcs = UIManager._refresh_func_stack
        if not moved and type(funcs) == "table" then
            moved = true
            funcs[#funcs + 1] = refresh
            return
        end
        clear_queued = false
        local region = M.strip()
        local queued = UIManager._refresh_stack
        if type(queued) ~= "table" then
            -- Not stock's queue: flash the strip directly, queue a plain repaint.
            Screen:refreshFlashUI(region.x, region.y, region.w, region.h)
            return M.REPAINT_REFRESH, region
        end
        for _, r in ipairs(queued) do
            if FLASHING[r.mode] and r.region and covers(r.region, region) then return end
        end
        queued[#queued + 1] = { mode = M.CLEAR_REFRESH, region = region, dither = false }
    end
    return refresh
end

-- `repaint_all`: every window repaints (the engine painted over them);
-- else the toast was just closed, which marks the windows below.
local function clearStrip(repaint_all)
    if clear_queued then
        if repaint_all then UIManager:setDirty("all") end
        return
    end
    clear_queued = true
    UIManager:setDirty(repaint_all and "all" or nil, clearingRefresh())
end

local function hide(quiet)
    unscheduleAll()
    local bar = widget
    widget, painted_fill, frame = nil, nil, 0
    if not bar then return end
    -- The windows below repaint the strip; clearStrip's refresh covers it.
    UIManager:close(bar)
    if not quiet then clearStrip(false) end
end

--- Show the bar for `key` (any value; one per caller). `value` 0..1, or nil
--- while the caller has no value.
function M.start(key, value)
    order = order + 1
    jobs[key] = { value = value and clamp(value) or nil, order = order }
    if not widget then
        widget = Bar:new{}
        frame = 0
        painted_fill = fillKey()
        last_refresh = M.now()
        -- Stock show sets double tap and the tap interval from the shown
        -- widget (an absent flag disables double tap). Hand it the current
        -- state so nothing changes, then drop the flags so later closes take
        -- them from the windows below, as if the bar weren't there.
        local input = Device.input
        if type(input) == "table" then
            widget.disable_double_tap = input.disable_double_tap and true or false
            widget.tap_interval_override = input.tap_interval_override
        end
        UIManager:show(widget, M.SHOW_REFRESH, M.strip())
        widget.disable_double_tap, widget.tap_interval_override = nil, nil
    end
    update()
end

--- Change `key`'s value (nil: indeterminate). Starts the bar when needed.
function M.set(key, value)
    local job = jobs[key]
    if not job then return M.start(key, value) end
    job.value = value and clamp(value) or nil
    update()
end

--- `key` is done; the bar leaves with the last caller.
function M.stop(key)
    if jobs[key] == nil then return end
    jobs[key] = nil
    if next(jobs) == nil then hide() else update() end
end

--- Drop every caller. `quiet`: no clearing refresh (the whole screen is about
--- to be repainted, as when the reader closes).
function M.stopAll(quiet)
    jobs = {}
    hide(quiet)
end

-- ── Straight to the screen (the UI loop is blocked) ─────────────────────
local direct_painted = false

--- Paint the bar at `value` straight to the screen and refresh its strip.
function M.paintDirect(value)
    local s = M.strip()
    M.paint(Screen.bb, s.x, s.y, s.w, s.h, value and clamp(value) or 0, 0)
    Screen:refreshUI(s.x, s.y, s.w, s.h)
    direct_painted = true
end

--- The wait is over: once the UI loop runs again, repaint every window and
--- clear the strip. Nothing happens when the bar was never painted.
function M.clearDirect()
    if not direct_painted then return end
    direct_painted = false
    -- Two ticks on: never inside the repaint that is still drawing the page.
    UIManager:tickAfterNext(function()
        -- "all" repaints every window, the toast bar too when one is up.
        clearStrip(true)
    end)
end

function M.directPainted() return direct_painted end

-- ── Into a slot of a blocking notice (the book-opening card, R86) ───────
-- A fixed slot keeps the card's reading progress intact during a blocking
-- load. When loading ends, later engine work uses the top edge again.
local direct_target

--- Route the next direct paints into `rect` ({ x, y, w, h }, screen
--- coordinates); nil goes back to the top edge.
function M.setDirectTarget(rect)
    if type(rect) == "table" and rect.w and rect.h and rect.w > 0 and rect.h > 0 then
        direct_target = { x = rect.x, y = rect.y, w = rect.w, h = rect.h, fixed = rect.fixed }
    else
        direct_target = nil
    end
end

function M.directTarget() return direct_target end

--- Paint the bar at `value` into the target and refresh the target alone.
--- Sets nothing for clearDirect: the window that owns the slot covers it.
function M.paintTarget(value)
    local t = direct_target
    if not t or t.fixed then return false end
    M.paint(Screen.bb, t.x, t.y, t.w, t.h, value and clamp(value) or 0, 0)
    Screen:refreshUI(t.x, t.y, t.w, t.h)
    return true
end

-- Tests: forget all state.
function M._reset()
    unscheduleAll()
    jobs, order, widget, frame, painted_fill = {}, 0, nil, 0, nil
    last_refresh, direct_painted, clear_queued = -math.huge, false, false
    direct_target = nil
end

package.loaded.fern_loading_bar = M
return M
