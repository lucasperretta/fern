--[[--
PlayerBar draws the bottom player in a book and on the listening lock screen.

The bottom player replaces the full-screen player. Four rows on the
book's paper, 416 px tall on the 1264 x 1680 Kobo:

    ≡ 8. Chapter Eight · 8 of 31 ›                 ⌄   ✕
    12:04 ━━━━━━━●──────────────────────────────── 41:10
           ⏮    ↺15    (  ❚❚  )    15↻    ⏭
    ( ◔ 1.15× ) ( ☾ 28 min ) ( − 🔈 60% + ) (   🔓 Lock   )

The title row opens the chapter list; ⌄ collapses the bottom player (the
Return to narration control takes its place while the page shows another
part of the book); ✕ stops. The green pill plays or pauses. The progress
pill seeks (tap or drag). Chips: speed (tap: next quick speed, hold:
Playback speed), sleep timer (tinted fill and heavy type while it runs), volume
− level +, and Lock.

Lock disables touch controls: only what can be tapped fades and ignores taps;
the title, the times and the progress stay in full ink and keep updating.
The chip turns solid, "Hold to unlock"; holding it 500 ms unlocks, with the
chip half filled at 250 ms (one extra small refresh of that chip only).

One component for the book and the listening lock screen: lock-screen mode hides ⌄
(the bar cannot collapse there) and changes nothing else.

The bar draws and hit-tests itself; its host owns the window. The state it
shows and the actions it calls belong to its `player` (AudiobookPlayer):
see "Player interface" below. Sizes are the mock's CSS px. The mock is a
632 px wide screen, so they scale with the screen's short side: exactly
twice on the 1264 px Kobo, text included (KOReader's own dp scale is
2.107 there, which would make the bar 442 px).

API for the book and the listening lock screen:
    bar = PlayerBar:new{ player = p, width = w, lock_screen = false,
                         dirty = function(mode, rect) end }  -- dirty optional
    bar:getSize()            -> Geom (w, h)
    bar:paintTo(bb, x, y)    paints and remembers bar.dimen (screen rect)
    bar:onGesture(ges)       -> true when the bar took the gesture
    bar:handleEvent(event)   the same for an "onGesture" Event
    bar:setLockScreenMode(on), bar:isLockScreenMode()
    bar:refresh(part[, mode, force]) part: "time", "progress", "loading", "play",
                             "speed", "sleep", "volume", "title", "lock", "all"
    bar:cancelHold()         drop a hold-to-unlock in progress
    bar:free()

@module koplugin.audiobook.playerbar
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local PlayerBar = {
    ICON_DIR = plugin_dir .. "icons/player-bar/",
    --- Sizes in the mock's CSS px (see px below). The bar's height is the
    --- sum of its rows: 1 + 2 + 50 + 26 + 62 + 4 + 54 + 9 = 208, 416 px on
    --- the Kobo.
    DP = {
        border = 1, radius = 16, pad_top = 2, pad_x = 16, pad_bottom = 9,
        r1 = 50, r2 = 26, r3 = 62, r4_gap = 4, r4 = 54,
        -- Title row
        row1_gap = 6, title_pad = 6, title_gap = 8, title_font = 17,
        list_icon = 24, chevron_icon = 18, ib_w = 54, row1_icon = 26,
        -- Progress row
        r2_pad = 6, r2_gap = 12, time_font = 13, track_h = 8, track_edge = 1,
        knob = 16, knob_ring = 2, knob_edge = 1,
        -- Transport row
        tb_w = 64, tb_h = 58, tb_icon = 30, skip_icon = 40,
        play_w = 132, play_h = 58, play_icon = 30, r3_gap = 12,
        -- Chips
        chip_h = 50, chip_border = 1.5, chip_font = 15, chip_icon = 20,
        chip_pad = 15, chip_gap = 7, vol_pm = 48, vol_lv = 62, vol_icon = 17,
        vol_gap = 5, lock_w = 176, lock_pad = 12, chip_min_gap = 4,
    },
    --- Colors from the mock; the accent follows Fern's palette (the Home
    --- progress bar's colors, as the loading bar does), the tints mix it
    --- toward white as the mock's greens do.
    palette = {
        accent = { 0x17, 0x63, 0x43 },
        ink = { 0x25, 0x2a, 0x24 },
        muted = { 0x52, 0x58, 0x49 },
        edge = { 0xc3, 0xc1, 0xb5 },
        mid = { 0x77, 0x76, 0x6c },
        track = { 0xe3, 0xe1, 0xd6 },
        track_edge = { 0xbd, 0xbb, 0xb0 },
    },
    TINT = { sleep = 0.80, play_locked = 0.67, knob_edge = 0.55, night_shade = 0.45 },
    --- Locked controls keep 28 % of their ink (the mock's opacity .28).
    FADE = 0.72,
    --- Hold to unlock: half filled at 250 ms, unlocked at 500 ms of the
    --- finger really down (input times, not the timer alone).
    HOLD_FILL_AT = 0.25,
    HOLD_UNLOCK = 0.5,
    --- The finger still looked down at HOLD_UNLOCK: decide after this much
    --- more, once input waiting in the queue (a lift) has been read.
    HOLD_CONFIRM = 0.05,
}
PlayerBar.__index = PlayerBar

--- Device px per mock px: the mock's 632 px wide screen is the device's
--- short side. Set by _layout.
local U = 2
local function S(n) return floor(n * U + 0.5) end
--- A font size for Font:getFace, which scales by KOReader's dp factor, so
--- the text comes out at the mock's size times U too.
local function F(n)
    local k = Screen:scaleBySize(1000) / 1000
    return n * U / k - 0.001
end

local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

--- A color mixed `k` of the way toward white.
function PlayerBar.mix(c, k)
    return { floor(c[1] + (255 - c[1]) * k + 0.5), floor(c[2] + (255 - c[2]) * k + 0.5),
        floor(c[3] + (255 - c[3]) * k + 0.5) }
end

--- A color darkened `k` of the way toward black.
function PlayerBar.shade(c, k)
    return { floor(c[1] * (1 - k) + 0.5), floor(c[2] * (1 - k) + 0.5), floor(c[3] * (1 - k) + 0.5) }
end

--- The accent: Fern's palette when the Home progress patch is loaded (as
--- the loading bar reads it), else the mock's #176343.
function PlayerBar.accent()
    local home = package.loaded.fern_home_progress
    if type(home) == "table" and type(home.colors) == "function" then
        local ok, fill = pcall(home.colors)
        if ok and type(fill) == "table" and #fill == 3 then return fill end
    end
    return PlayerBar.palette.accent
end

local function rect(x, y, w, h) return { x = x, y = y, w = w, h = h } end

local function inside(r, x, y)
    return r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

--- Whether the bar is on screen, kept per player (the host builds a new
--- bar on a rotation, and that is no open). A paint while it was closed is
--- an open: expand from the minified player, reopen after ⌄, the player's
--- show() at book start or after a hide, the listening lock screen opening it from a
--- smaller form. A paint while it was open (a new layout: a rotation, the
--- listening lock screen's mode switch, the status bar) is not. The bar is told
--- nothing when it closes: it reads its host's state at each call the host
--- makes on it (_noteShown). The host calls cancelHold before each form
--- change (AudiobookPlayer:_changeForm), on hide() and on a rebuild, and
--- refresh on every clock tick while playing (also while suppressed).
local open_on = setmetatable({}, { __mode = "k" })

function PlayerBar:new(o)
    o = setmetatable(o or {}, self)
    o.width = o.width or Screen:getWidth()
    o.lock_screen = o.lock_screen and true or false
    o._fill = 0
    o._icons, o._texts = {}, {}
    o:_layout()
    return o
end

-- ── Player interface ────────────────────────────────────────────────────
-- What the bar reads from its player and calls on it. Everything is
-- optional, so a stand-in player in a test or on another screen works.

function PlayerBar:_p() return self.player or {} end

function PlayerBar:_call(name, ...)
    local p = self.player
    if p and type(p[name]) == "function" then return p[name](p, ...) end
end

function PlayerBar:controlsLocked()
    local p = self:_p()
    return p._controls_locked and true or false
end

function PlayerBar:_paper()
    local p = self.player
    if p and p._getThemeBackground and not (self.lock_screen and p.lock_screen_dark) then return p:_getThemeBackground() end
    return Blitbuffer.COLOR_WHITE
end

function PlayerBar:_titleText()
    local p = self:_p()
    local t = p.chapter_title
    if not t or t == "" then t = p.output_name end
    if not t or t == "" then t = p.title end
    if not t or t == "" then t = _("Audiobook") end
    return t
end

--- " · 8 of 31", or "" when the player cannot say.
function PlayerBar:_positionText()
    local p = self:_p()
    if type(p.chapter_position) ~= "function" then return "" end
    local ok, idx, total = pcall(p.chapter_position)
    idx, total = ok and tonumber(idx), ok and tonumber(total)
    if not (idx and total and total > 0) then return "" end
    return " · " .. T(_("%1 of %2"), idx, total)
end

--- Elapsed and total as shown, split from the player's "a / b" line.
function PlayerBar:_times()
    local s = self:_p().current_time_str or ""
    local a, b = s:match("^%s*(.-)%s*/%s*(.-)%s*$")
    return a or "", b or ""
end

function PlayerBar:_loadingText()
    return self:_p()._loading_text
end

function PlayerBar:_progress()
    if self._scrub_pct then return self._scrub_pct end
    return max(0, min(1, (tonumber(self:_p().progress) or 0) / 100))
end

--- The progress pill's fill in pixels at `percent` (0..100): the player
--- repaints the pill only when this changes.
function PlayerBar:fillWidth(percent)
    local f = max(0, min(1, (tonumber(percent) or 0) / 100))
    return floor(self.L.track.w * f + 0.5)
end

function PlayerBar:_speedText()
    local p = self.player
    return p and p._speedText and p:_speedText() or "1×"
end

function PlayerBar:_sleep()
    local p = self:_p()
    local active = p._sleep_timer_active and (tonumber(p._sleep_timer_remaining) or 0) > 0
    if not active then return false, _("Sleep") end
    local m = max(1, math.ceil((tonumber(p._sleep_timer_remaining) or 0) / 60))
    return true, T(_("%1 min"), m)
end

function PlayerBar:_volumeText()
    return string.format("%d%%", tonumber(self:_p().volume_pct) or 100)
end

function PlayerBar:_skipSeconds(direction)
    local p = self.player
    local s = p and p._cornerSkipSeconds and p:_cornerSkipSeconds(direction)
    return s == 30 and 30 or 15
end

--- ⌄, or the return-to-narration target while the page is browsed away.
function PlayerBar:_collapseIcon()
    return self:_p()._return_hint_active and "my-location" or "chevron-down"
end

-- ── Layout ──────────────────────────────────────────────────────────────

function PlayerBar:_measure(text, size, bold)
    local tw = TextWidget:new{ text = text, face = Font:getFace("cfont", F(size)), bold = bold }
    local w = tw:getSize().w
    tw:free()
    return w
end

--- The clock labels are as wide as the total's digits ("88:88" or
--- "8:88:88"), so a ticking clock never moves the progress pill.
function PlayerBar:_timeShape()
    local _a, total = self:_times()
    local shape = total:gsub("%d", "8")
    if #shape < #"88:88" then shape = "88:88" end
    return shape
end

function PlayerBar:_layout()
    self._curves_cache = nil
    U = min(Screen:getWidth(), Screen:getHeight()) / 632
    local D = self.DP
    local W = self.width
    local L = { w = W }
    L.border = S(D.border)
    L.radius = S(D.radius)
    local pad_x = S(D.pad_x)
    L.pad_x = pad_x
    local y = L.border + S(D.pad_top)
    L.r1 = rect(0, y, W, S(D.r1)); y = y + L.r1.h
    L.r2 = rect(0, y, W, S(D.r2)); y = y + L.r2.h
    L.r3 = rect(0, y, W, S(D.r3)); y = y + L.r3.h + S(D.r4_gap)
    L.r4 = rect(0, y, W, S(D.r4)); y = y + L.r4.h + S(D.pad_bottom)
    L.h = y

    -- Title row: [≡ title · n of m ›] [⌄] [✕]
    local ib_w = S(D.ib_w)
    local right = W - pad_x
    L.close = rect(right - ib_w, L.r1.y, ib_w, L.r1.h)
    right = right - ib_w
    if not self.lock_screen then
        right = right - S(D.row1_gap)
        L.collapse = rect(right - ib_w, L.r1.y, ib_w, L.r1.h)
        right = right - ib_w
    end
    right = right - S(D.row1_gap)
    L.title = rect(pad_x, L.r1.y, right - pad_x, L.r1.h)
    L.list_icon = rect(pad_x + S(D.title_pad), 0, S(D.list_icon), S(D.list_icon))
    L.list_icon.y = L.r1.y + floor((L.r1.h - L.list_icon.h) / 2)
    L.chevron = rect(0, 0, S(D.chevron_icon), S(D.chevron_icon))
    L.chevron.y = L.r1.y + floor((L.r1.h - L.chevron.h) / 2)
    L.text_x = L.list_icon.x + L.list_icon.w + S(D.title_gap)
    -- Room for the title text and its count (the chevron follows them).
    L.text_max = max(0, L.title.x + L.title.w - S(D.title_pad) - L.chevron.w - S(D.title_gap) - L.text_x)

    -- Progress row: elapsed · pill · total
    self._time_shape = self:_timeShape()
    local tw = self:_measure(self._time_shape, D.time_font) + S(2)
    local inner_l, inner_r = pad_x + S(D.r2_pad), W - pad_x - S(D.r2_pad)
    L.time_left = rect(inner_l, L.r2.y, tw, L.r2.h)
    L.time_right = rect(inner_r - tw, L.r2.y, tw, L.r2.h)
    local track_h = S(D.track_h)
    local tx = inner_l + tw + S(D.r2_gap)
    L.track = rect(tx, L.r2.y + floor((L.r2.h - track_h) / 2), max(1, inner_r - tw - S(D.r2_gap) - tx), track_h)
    L.knob_r = floor(S(D.knob) / 2)
    L.knob_reach = L.knob_r + S(D.knob_ring) + S(D.knob_edge)
    -- The scrubber answers to the whole row between the labels.
    L.seek = rect(L.track.x - L.knob_reach, L.r2.y, L.track.w + 2 * L.knob_reach, L.r2.h)

    -- Transport row: ⏮ ↺15 (play) 15↻ ⏭, centred
    local tb_w, tb_h, gap = S(D.tb_w), S(D.tb_h), S(D.r3_gap)
    local play_w, play_h = S(D.play_w), S(D.play_h)
    local total = 4 * tb_w + play_w + 4 * gap
    local x = floor((W - total) / 2)
    local function item(w, h)
        local r = rect(x, L.r3.y + floor((L.r3.h - h) / 2), w, h)
        -- Hit box: the whole row height and half the gap on each side.
        r.hit = rect(x - floor(gap / 2), L.r3.y, w + gap, L.r3.h)
        x = x + w + gap
        return r
    end
    L.prev = item(tb_w, tb_h)
    L.back = item(tb_w, tb_h)
    L.play = item(play_w, play_h)
    L.forward = item(tb_w, tb_h)
    L.next = item(tb_w, tb_h)

    -- Chips: speed, sleep, volume, Lock, spread across the row
    local chip_h = S(D.chip_h)
    local bw = S(D.chip_border)
    L.chip_bw = bw
    local function contentW(text) -- icon, gap, text, padding, border
        return 2 * S(D.chip_pad) + S(D.chip_icon) + S(D.chip_gap) + self:_measure(text, D.chip_font, true) + 2 * bw
    end
    local speed_w = contentW("8.88×")
    local sleep_w = max(contentW("888 min"), contentW(_("Sleep")))
    local lv_w = max(S(D.vol_lv), S(D.vol_icon) + S(D.vol_gap) + self:_measure("100%", D.chip_font, true))
    local vol_w = 2 * S(D.vol_pm) + lv_w + 2 * bw
    local lock_w = max(S(D.lock_w), 2 * S(D.lock_pad) + S(D.chip_icon) + S(D.chip_gap)
        + self:_measure(_("Hold to unlock"), D.chip_font, true) + 2 * bw)
    local avail = W - 2 * pad_x
    local min_gap = S(D.chip_min_gap)
    local spare = avail - (speed_w + sleep_w + vol_w + lock_w)
    if spare < 3 * min_gap then
        -- A narrow screen: the Lock chip gives up its extra width first.
        lock_w = max(contentW(_("Lock")), lock_w + spare - 3 * min_gap)
        spare = avail - (speed_w + sleep_w + vol_w + lock_w)
    end
    local chip_gap = max(0, floor(spare / 3))
    local cy = L.r4.y + floor((L.r4.h - chip_h) / 2)
    x = pad_x
    local function chip(w)
        local r = rect(x, cy, w, chip_h)
        r.hit = rect(x - floor(chip_gap / 2), L.r4.y, w + chip_gap, L.r4.h)
        x = x + w + chip_gap
        return r
    end
    L.speed = chip(speed_w)
    L.sleep = chip(sleep_w)
    L.volume = chip(vol_w)
    L.lock = rect(W - pad_x - lock_w, cy, lock_w, chip_h)
    L.lock.hit = rect(L.lock.x - floor(chip_gap / 2), L.r4.y, lock_w + floor(chip_gap / 2) + pad_x, L.r4.h)
    -- The outer chips reach the bar's edges.
    L.speed.hit = rect(0, L.r4.y, L.speed.x + L.speed.w + floor(chip_gap / 2), L.r4.h)
    local pm = S(D.vol_pm)
    L.vol_down = rect(L.volume.x, L.volume.y, bw + pm, chip_h)
    L.vol_up = rect(L.volume.x + L.volume.w - bw - pm, L.volume.y, bw + pm, chip_h)
    L.vol_level = rect(L.vol_down.x + L.vol_down.w, L.volume.y, L.vol_up.x - L.vol_down.x - L.vol_down.w, chip_h)
    self.L = L
end

function PlayerBar:getSize()
    return Geom:new{ w = self.L.w, h = self.L.h }
end

function PlayerBar:setLockScreenMode(on)
    self:_noteShown()
    on = on and true or false
    if on == self.lock_screen then return false end
    self.lock_screen = on
    self:_layout()
    self:refresh("title")
    return true
end

function PlayerBar:isLockScreenMode() return self.lock_screen end

-- ── Painting ────────────────────────────────────────────────────────────

-- Stock draws RGB corners and the progress dot one pixel at a time. That
-- gets expensive when LuaJIT stops compiling the pixel setters. Ask stock
-- for the shape once, then paint its horizontal runs with the current ink.
-- Only geometry survives a paint, never colors, paper or framebuffer data.
local function curveRuns(bb, r, bw, n)
    local rows = {}
    local pen = { canUseCbb = function() return false end }
    function pen:setPixelClamped(x, y)
        local row = rows[y]
        if not row then row = {}; rows[y] = row end
        row[x] = true
    end
    if bw then
        bb.paintRoundedCorner(pen, 0, 0, n, n, bw, r, Blitbuffer.COLOR_BLACK)
    else
        bb.paintCircle(pen, r, r, r)
    end
    local runs = {}
    for y, row in pairs(rows) do
        local x = 0
        while x < n do
            if row[x] then
                local start = x
                repeat x = x + 1 until not row[x]
                runs[#runs + 1], runs[#runs + 2], runs[#runs + 3] = start, y, x - start
            else
                x = x + 1
            end
        end
    end
    return runs
end

function PlayerBar:_curves(bb, color, accent)
    -- A wrapper may bind the drawing methods to its own buffer.
    if type(bb) ~= "cdata" then return bb end
    local cache = self._curves_cache
    -- The temporary Hold to unlock layer shares the current paint's runs.
    if accent then
        local appearance = table.concat({ bb:getType(), bb:getRotation(), bb:getInverse(),
            color and 1 or 0, Screen.night_mode and 1 or 0, self._time_paper,
            accent[1], accent[2], accent[3] }, "/")
        if not cache or cache.appearance ~= appearance then
            cache = { appearance = appearance }
            self._curves_cache = cache
        end
    elseif not cache then
        return bb
    end
    local function draw(x, y, r, c, bw, w, h)
        -- Stock fills one pixel past the radius. Leave a gap beyond that
        -- so each run can follow its own corner as the progress pill grows.
        local n = 2 * r + 3
        local dx, dy = bw and w - n or 0, bw and h - n or 0
        local key = r .. "/" .. (bw or "circle")
        local runs = cache[key]
        if not runs then
            runs = curveRuns(bb, r, bw, n)
            cache[key] = runs
        end
        local fill = Blitbuffer.isColor8(c) and bb.paintRect or bb.paintRectRGB32
        for i = 1, #runs, 3 do
            local u, v = runs[i], runs[i + 1]
            fill(bb, x + u + (u > r and dx or 0), y + v + (v > r and dy or 0), runs[i + 2], 1, c)
        end
    end
    -- Keep stock's straight edges, radius limits and native grayscale corners.
    local pen = {
        paintBorder = bb.paintBorder, paintBorderRGB32 = bb.paintBorderRGB32,
        paintRoundedRect = bb.paintRoundedRect, paintRoundedRectRGB32 = bb.paintRoundedRectRGB32,
        paintRect = function(_, ...) bb:paintRect(...) end,
        paintRectRGB32 = function(_, ...) bb:paintRectRGB32(...) end,
    }
    function pen:paintRoundedCorner(x, y, w, h, bw, r, c)
        if Blitbuffer.isColor8(c) and bb:canUseCbb() then
            return bb:paintRoundedCorner(x, y, w, h, bw, r, c, 0)
        end
        draw(x, y, r, c, bw, w, h)
    end
    function pen:paintCircle(x, y, r, c)
        draw(x - r, y - r, r, c)
    end
    return pen
end

--- Rectangles in a palette color: RGB on a color screen, the luma in
--- grayscale. Night mode inverts the screen: `keep` paints the complement
--- so an accent stays green (as the loading bar and Home's marks do);
--- neutral grays invert with the page.
function PlayerBar:_painter(bb, accent)
    local color = Screen.isColorEnabled and Screen:isColorEnabled() and bb.paintRectRGB32 and true or false
    local night = Screen.night_mode
    local curves = self:_curves(bb, color, accent)
    local P = { curves = curves }
    function P.color(c, keep)
        if night and keep then c = { 255 - c[1], 255 - c[2], 255 - c[3] } end
        if color then return Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF) end
        return Blitbuffer.Color8(luma(c))
    end
    function P.rect(x, y, w, h, c, keep)
        if w <= 0 or h <= 0 then return end
        local v = P.color(c, keep)
        if color then bb:paintRectRGB32(x, y, w, h, v) else bb:paintRect(x, y, w, h, v) end
    end
    function P.rrect(x, y, w, h, r, c, keep)
        if w <= 0 or h <= 0 then return end
        local v = P.color(c, keep)
        if color then curves:paintRoundedRectRGB32(x, y, w, h, v, r) else curves:paintRoundedRect(x, y, w, h, v, r) end
    end
    function P.border(x, y, w, h, bw, r, c, keep)
        local v = P.color(c, keep)
        if color then curves:paintBorderRGB32(x, y, w, h, bw, v, r) else curves:paintBorder(x, y, w, h, bw, v, r) end
    end
    return P
end

function PlayerBar:_icon(name, size)
    local key = name .. "@" .. size
    local icon = self._icons[key]
    if not icon then
        icon = ImageWidget:new{
            file = self.ICON_DIR .. name .. ".svg", is_icon = true, alpha = true,
            width = size, height = size,
        }
        self._icons[key] = icon
    end
    return icon
end

--- A text widget kept between paints; rebuilt only when what it shows changes.
function PlayerBar:_text(key, text, size, bold, fg, max_w)
    local t = self._texts[key]
    -- Colors are compared by gray level (each Color8 is a new object).
    local fg_key = fg and fg.a or 0
    if t and t._k_text == text and t._k_size == size and t._k_bold == bold
            and t._k_fg == fg_key and t._k_max == max_w then
        return t
    end
    if t then t:free() end
    t = TextWidget:new{
        text = text, face = Font:getFace("cfont", F(size)), bold = bold,
        fgcolor = fg or Blitbuffer.COLOR_BLACK, max_width = max_w,
    }
    t._k_text, t._k_size, t._k_bold, t._k_fg, t._k_max = text, size, bold, fg_key, max_w
    self._texts[key] = t
    return t
end

local function centerIn(bb, widget, r, x0, y0)
    local s = widget:getSize()
    widget:paintTo(bb, x0 + r.x + floor((r.w - s.w) / 2), y0 + r.y + floor((r.h - s.h) / 2))
end

--- Faded: paper blended over the control at FADE (its ink keeps 28 %).
function PlayerBar:_fade(bb, x, y, w, h)
    if w > 0 and h > 0 and bb.lightenRect then bb:lightenRect(x, y, w, h, self.FADE) end
end

--- Paint what Night mode shows on a screen in Light mode: `paint` draws with
--- Night mode's choices into the buffer it is given, at 0, 0. That is inverted,
--- as Night mode inverts the screen, and copied to `bb` when finished: any refresh
--- shows what stands in `bb`, so nothing light may stand there meanwhile.
--- The buffer starts as the inverted screen: the pixels that `paint` doesn't
--- touch (outside the round corners) stay as they were.
function PlayerBar.paintDark(bb, x, y, w, h, paint)
    local night = Screen.night_mode
    local layer = Blitbuffer.new(w, h, bb:getType())
    layer:blitFrom(bb, 0, 0, x, y, w, h)
    layer:invertRect(0, 0, w, h)
    Screen.night_mode = true
    local ok, err = pcall(paint, layer)
    Screen.night_mode = night
    if ok then
        layer:invertRect(0, 0, w, h)
        bb:blitFrom(layer, x, y, 0, 0, w, h)
    end
    layer:free()
    if not ok then error(err, 0) end
end

local function paperGray(paper)
    return type(paper) == "number" and paper or paper.a
end

function PlayerBar:paintTo(bb, x, y)
    -- The clock labels follow the total's shape; a longer total lays out again.
    if self._time_shape ~= self:_timeShape() then self:_layout() end
    local L = self.L
    self.dimen = Geom:new{ x = x, y = y, w = L.w, h = L.h }
    self._paints = (self._paints or 0) + 1
    -- A paint while the bar was closed is its open (see _noteShown).
    local owner = self:_owner()
    local opening = not open_on[owner]
    open_on[owner] = true
    if opening then
        self._clean_fill = nil
        self:_openRefresh()
    end
    self:invalidateTime()
    -- The listening lock screen without a cover is black in Light mode too.
    if self.lock_screen and self:_p().lock_screen_dark and not Screen.night_mode then
        self.paintDark(bb, x, y, L.w, L.h, function(layer) self:_paint(layer, 0, 0) end)
    else
        self:_paint(bb, x, y)
    end
    -- Remember only a completed paint in the current screen context.
    if not self:_loadingText() and bb == rawget(Screen, "bb") then
        self._time_layout, self._time_screen = L, bb
        self._time_x, self._time_y = x, y
        self._time_night, self._time_dark = Screen.night_mode, self:_p().lock_screen_dark
    end
end

-- Only the active Play or Pause and the dot need a lighter Night color.
-- The painter takes visible RGB, so undo the buffer inversion here.
function PlayerBar:activeAccent(accent, locked)
    local theme = package.loaded.kobo_theme
    if not self.lock_screen and not locked and not self:_p()._loading_text
            and Screen.night_mode and Screen.isColorEnabled and Screen:isColorEnabled()
            and theme and theme.primaryFill and theme.display then
        local c = theme.display(theme.primaryFill())
        return { 255 - c[1], 255 - c[2], 255 - c[3] }
    end
    return accent
end

function PlayerBar:_paint(bb, x, y)
    local L = self.L
    local pal = self.palette
    local accent = self.accent()
    local paper = self:_paper()
    self._time_paper = paperGray(paper)
    local P = self:_painter(bb, accent)
    local locked = self:controlsLocked()

    -- Paper with a rounded top edge: the edge color as a rounded band, the
    -- paper inset by the border, then the rest of the bar.
    local r, bw = L.radius, L.border
    P.rrect(x, y, L.w, 2 * r + bw, r, pal.edge)
    P.curves:paintRoundedRect(x + bw, y + bw, L.w - 2 * bw, 2 * r, paper, max(0, r - bw))
    bb:paintRect(x, y + r + bw, L.w, L.h - r - bw, paper)

    self:_paintTitleRow(bb, x, y, P, locked)
    local active = self:activeAccent(accent, locked)
    self:_paintProgressRow(bb, x, y, P, accent, active)
    self:_paintTransport(bb, x, y, P, active, locked)
    self:_paintChips(bb, x, y, P, accent, paper, locked)
end

function PlayerBar:_paintTitleRow(bb, x, y, P, locked)
    local L, D = self.L, self.DP
    local ink, muted = Blitbuffer.COLOR_BLACK, Blitbuffer.Color8(luma(self.palette.muted))
    local list = self:_icon("list", L.list_icon.w)
    list:paintTo(bb, x + L.list_icon.x, y + L.list_icon.y)
    if locked then self:_fade(bb, x + L.list_icon.x, y + L.list_icon.y, L.list_icon.w, L.list_icon.h) end
    -- Title, then its count in the muted ink; the count stays whole and the
    -- title gives way with an ellipsis.
    local count = self:_positionText()
    -- Save battery on repeated paints: measure the widget we will draw.
    local c = count ~= "" and self:_text("count", count, D.title_font, false, muted)
    local cs = c and c:getSize()
    local count_w = cs and cs.w or 0
    local title_max = max(S(40), L.text_max - count_w)
    local title = self:_text("title", self:_titleText(), D.title_font, true, ink, title_max)
    local ts = title:getSize()
    local ty = y + L.r1.y + floor((L.r1.h - ts.h) / 2)
    title:paintTo(bb, x + L.text_x, ty)
    local cx = L.text_x + ts.w
    if c then
        c:paintTo(bb, x + cx, y + L.r1.y + floor((L.r1.h - cs.h) / 2))
        cx = cx + cs.w
    end
    cx = cx + S(D.title_gap)
    local chev = self:_icon("chevron-right", L.chevron.w)
    chev:paintTo(bb, x + cx, y + L.chevron.y)
    if locked then self:_fade(bb, x + cx, y + L.chevron.y, L.chevron.w, L.chevron.h) end
    local size = S(D.row1_icon)
    for _i, item in ipairs{ { L.collapse, self:_collapseIcon() }, { L.close, "close" } } do
        local box, name = item[1], item[2]
        if box then
            centerIn(bb, self:_icon(name, size), box, x, y)
            if locked then self:_fade(bb, x + box.x, y + box.y, box.w, box.h) end
        end
    end
end

function PlayerBar:_paintProgressRow(bb, x, y, P, accent, active)
    local L, D = self.L, self.DP
    local loading = self:_loadingText()
    if loading then
        -- The loading line where the clock and progress sit (the top loading
        -- bar shows how far it is).
        local t = self:_text("loading", loading, D.time_font, false, Blitbuffer.COLOR_BLACK,
            L.w - 2 * L.pad_x)
        centerIn(bb, t, L.r2, x, y)
        return
    end
    local elapsed, total = self:_times()
    local left = self:_text("elapsed", elapsed, D.time_font, false, Blitbuffer.COLOR_BLACK, nil)
    local ls = left:getSize()
    left:paintTo(bb, x + L.time_left.x, y + L.r2.y + floor((L.r2.h - ls.h) / 2))
    local right = self:_text("total", total, D.time_font, false, Blitbuffer.COLOR_BLACK, nil)
    local rs = right:getSize()
    right:paintTo(bb, x + L.time_right.x + L.time_right.w - rs.w, y + L.r2.y + floor((L.r2.h - rs.h) / 2))

    local t = L.track
    local tr = floor(t.h / 2)
    local edge = S(D.track_edge)
    P.rrect(x + t.x, y + t.y, t.w, t.h, tr, self.palette.track_edge)
    P.rrect(x + t.x + edge, y + t.y + edge, t.w - 2 * edge, t.h - 2 * edge, max(0, tr - edge), self.palette.track)
    local fw = floor(t.w * self:_progress() + 0.5)
    self._painted_fill = fw
    if fw > 0 then P.rrect(x + t.x, y + t.y, fw, t.h, min(tr, floor(fw / 2)), accent, true) end
    -- Knob: accent dot in a paper ring with a thin tinted edge.
    local cx, cy = x + t.x + fw, y + t.y + tr
    local kr = L.knob_r
    P.curves:paintCircle(cx, cy, L.knob_reach, P.color(self.mix(accent, self.TINT.knob_edge), true))
    P.curves:paintCircle(cx, cy, kr + S(D.knob_ring), self:_paper())
    P.curves:paintCircle(cx, cy, kr, P.color(active, true))
end

function PlayerBar:_paintTransport(bb, x, y, P, accent, locked)
    local L, D = self.L, self.DP
    local p = self:_p()
    local items = {
        { L.prev, "prev", S(D.tb_icon) },
        { L.back, "back-" .. self:_skipSeconds("back"), S(D.skip_icon) },
        { L.forward, "forward-" .. self:_skipSeconds("forward"), S(D.skip_icon) },
        { L.next, "next", S(D.tb_icon) },
    }
    for _i, it in ipairs(items) do
        centerIn(bb, self:_icon(it[2], it[3]), it[1], x, y)
        if locked then self:_fade(bb, x + it[1].x, y + it[1].y, it[1].w, it[1].h) end
    end
    local pl = L.play
    local fill = locked and self.mix(accent, self.TINT.play_locked) or accent
    P.rrect(x + pl.x, y + pl.y, pl.w, pl.h, floor(pl.h / 2), fill, true)
    local glyph = p._loading_text and "hourglass-white" or (p.is_playing and "pause-white" or "play-white")
    centerIn(bb, self:_icon(glyph, S(D.play_icon)), pl, x, y)
end

--- One chip: rounded, a 3 px mid-ink border on the paper.
function PlayerBar:_chipFrame(bb, x, y, r, P, paper, style, accent)
    local L = self.L
    local rad = floor(r.h / 2)
    if style == "solid" then
        P.rrect(x + r.x, y + r.y, r.w, r.h, rad, self.palette.ink)
    elseif style == "active" then
        -- The tint is light on paper; in night mode (light text on a dark
        -- page) a dark green, so the inverted label stays readable.
        local tint = Screen.night_mode and self.shade(accent, self.TINT.night_shade)
            or self.mix(accent, self.TINT.sleep)
        P.rrect(x + r.x, y + r.y, r.w, r.h, rad, accent, true)
        P.rrect(x + r.x + L.chip_bw, y + r.y + L.chip_bw, r.w - 2 * L.chip_bw, r.h - 2 * L.chip_bw,
            max(0, rad - L.chip_bw), tint, true)
    else
        P.curves:paintRoundedRect(x + r.x, y + r.y, r.w, r.h, paper, rad)
        P.border(x + r.x, y + r.y, r.w, r.h, L.chip_bw, rad, self.palette.mid)
    end
end

--- Icon and label centred together in `r`.
function PlayerBar:_chipContent(bb, x, y, r, icon_name, text, fg, key)
    local D = self.DP
    local icon = self:_icon(icon_name, S(D.chip_icon))
    local label = self:_text(key, text, D.chip_font, true, fg, nil)
    local ls = label:getSize()
    local w = S(D.chip_icon) + S(D.chip_gap) + ls.w
    local x0 = x + r.x + floor((r.w - w) / 2)
    icon:paintTo(bb, x0, y + r.y + floor((r.h - S(D.chip_icon)) / 2))
    label:paintTo(bb, x0 + S(D.chip_icon) + S(D.chip_gap), y + r.y + floor((r.h - ls.h) / 2))
end

function PlayerBar:_paintChips(bb, x, y, P, accent, paper, locked)
    local L, D = self.L, self.DP
    local ink, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    -- Speed
    self:_chipFrame(bb, x, y, L.speed, P, paper, nil, accent)
    self:_chipContent(bb, x, y, L.speed, "gauge", self:_speedText(), ink, "speed")
    -- Sleep timer: tinted fill and heavy type while it runs.
    local running, sleep_text = self:_sleep()
    self:_chipFrame(bb, x, y, L.sleep, P, paper, running and "active" or nil, accent)
    -- Text takes a gray level: the mock's dark green (#0f4a31) as its luma.
    local sleep_fg = running and Blitbuffer.Color8(luma({ floor(accent[1] * 0.65),
        floor(accent[2] * 0.75), floor(accent[3] * 0.73) })) or ink
    self:_chipContent(bb, x, y, L.sleep, running and "moon-heavy" or "moon", sleep_text, sleep_fg, "sleep")
    -- Volume: − level +
    self:_chipFrame(bb, x, y, L.volume, P, paper, nil, accent)
    centerIn(bb, self:_icon("minus", S(D.chip_icon)), L.vol_down, x, y)
    centerIn(bb, self:_icon("plus", S(D.chip_icon)), L.vol_up, x, y)
    local spk = self:_icon("speaker", S(D.vol_icon))
    local lv = self:_text("volume", self:_volumeText(), D.chip_font, true, ink, nil)
    local ls = lv:getSize()
    local w = S(D.vol_icon) + S(D.vol_gap) + ls.w
    local vx = x + L.vol_level.x + floor((L.vol_level.w - w) / 2)
    spk:paintTo(bb, vx, y + L.vol_level.y + floor((L.vol_level.h - S(D.vol_icon)) / 2))
    lv:paintTo(bb, vx + S(D.vol_icon) + S(D.vol_gap), y + L.vol_level.y + floor((L.vol_level.h - ls.h) / 2))
    if locked then
        for _i, c in ipairs{ L.speed, L.sleep, L.volume } do
            self:_fade(bb, x + c.x, y + c.y, c.w, c.h)
        end
    end
    self:_paintLock(bb, x, y, P, paper, locked, accent)
end

function PlayerBar:_paintLock(bb, x, y, P, paper, locked, accent)
    local L = self.L
    local r = L.lock
    if not locked then
        self:_chipFrame(bb, x, y, r, P, paper, nil, accent)
        self:_chipContent(bb, x, y, r, "lock-open", _("Lock"), Blitbuffer.COLOR_BLACK, "lock")
        return
    end
    self:_chipFrame(bb, x, y, r, P, paper, "solid", accent)
    self:_chipContent(bb, x, y, r, "lock-closed-white", _("Hold to unlock"), Blitbuffer.COLOR_WHITE, "lock")
    local fw = floor(r.w * (self._fill or 0) + 0.5)
    if fw <= 0 then return end
    -- The hold fills the chip with paper from the left: draw the outlined
    -- chip on a copy of what is there, then put back only its left part.
    local layer = Blitbuffer.new(r.w, r.h, bb:getType())
    if layer.setInverse and bb.getInverse then layer:setInverse(bb:getInverse()) end
    layer:blitFrom(bb, 0, 0, x + r.x, y + r.y, r.w, r.h)
    local LP = self:_painter(layer)
    self:_chipFrame(layer, -r.x, -r.y, r, LP, paper, nil, accent)
    self:_chipContent(layer, -r.x, -r.y, r, "lock-open", _("Hold to unlock"), Blitbuffer.COLOR_BLACK, "lock_fill")
    bb:blitFrom(layer, x + r.x, y + r.y, 0, 0, fw, r.h)
    layer:free()
end

-- ── Refresh ─────────────────────────────────────────────────────────────

function PlayerBar:invalidateTime()
    self._time_layout, self._time_screen = nil, nil
end

--- The screen rectangle of a part, from the last paint (nil before it).
function PlayerBar:partRect(part, tick)
    local d, L = self.dimen, self.L
    if not d then return nil end
    local r
    -- A total with more digits moves the progress pill: the whole row.
    if part == "time" and self._time_shape ~= self:_timeShape() then part = "loading" end
    if part == "time" then
        local a, b = L.time_left, L.time_right
        local left = Geom:new{ x = d.x + a.x, y = d.y + a.y, w = a.w, h = a.h }
        -- Save battery only on an elapsed-only tick. Forced paints, loading,
        -- changes of paper and a new layout still get both labels.
        if tick and self._time_layout == L and self._time_screen == rawget(Screen, "bb")
                and self._time_x == d.x and self._time_y == d.y
                and self._time_night == Screen.night_mode and self._time_dark == self:_p().lock_screen_dark
                and not self:_loadingText() and self._time_paper == paperGray(self:_paper()) then
            local elapsed, total = self:_times()
            if self._texts.elapsed._k_text ~= elapsed and self._texts.total._k_text == total then
                return { left }
            end
        end
        return { left, Geom:new{ x = d.x + b.x, y = d.y + b.y, w = b.w, h = b.h } }
    elseif part == "progress" then r = L.seek
    elseif part == "loading" then r = L.r2
    elseif part == "play" then r = L.play
    elseif part == "speed" then r = L.speed
    elseif part == "sleep" then r = L.sleep
    elseif part == "volume" then r = L.volume
    elseif part == "lock" then r = L.lock
    elseif part == "title" then r = L.r1
    else r = { x = 0, y = 0, w = L.w, h = L.h } end
    return { Geom:new{ x = d.x + r.x, y = d.y + r.y, w = r.w, h = r.h } }
end

--- Ask the host to refresh a part. The clock's tick, a drag on the pill
--- and the hold's fill use the fast mode on e-ink; the rest "ui". The
--- playing pill's move is "ui" too: its region already holds the old and
--- the new knob, and the fast mode (black and white only) left a faint
--- trail of the knob's grey edge behind on the Kobo.
--- A knob that jumps back over its own fill (a seek back, the page keys'
--- previous sentence, a new chapter) gets REAGL on that same region, and
--- so does each step after it until the knob has left the spot it landed
--- on (see _knobSettling): with "ui" (AUTO, partial update) the fill drawn
--- back over the knob's paper ring kept a faint trail of rings on the
--- Kobo. REAGL does not flash (see _queueREAGL). Plain playing and jumps
--- forward stay "ui", except for one GC16 of the row now and then (see
--- _knobTrailDue): "ui" steps left a faint dashed trail of the knob's paper
--- ring in the fill behind it on the Kobo.
function PlayerBar:refresh(part, mode, force)
    self:_noteShown()
    if part == "loading" then self:invalidateTime() end
    local eink = not mode and Device.hasEinkScreen and Device:hasEinkScreen()
    local rects = self:partRect(part or "all", part == "time" and eink and not force)
    if not rects then return end
    if not mode then
        local tick = part == "time" or part == "lock_fill" or (part == "progress" and self._scrubbing)
        mode = (eink and tick) and "fast" or "ui"
        -- The host still repaints the bar (mode nil: no refresh of its
        -- own); the REAGL entry is the row's only refresh.
        if eink and part == "progress" and not self._scrubbing then
            local settling = self:_knobSettling()
            local clean = self:_knobTrailDue()
            if clean then
                -- With "Avoid flashing UI" on, REAGL instead of the flash.
                clean = (G_reader_settings and G_reader_settings:isTrue("avoid_flashing_ui"))
                    and "partial" or "full"
            end
            if (settling or clean) and self:_queueREAGL(rects[1], self._paints or 0, nil, clean or nil) then
                mode = nil
            end
        end
    end
    for _i, r in ipairs(rects) do
        if self.dirty then
            self.dirty(mode, r)
        else
            UIManager:setDirty(self.show_parent or "all", function() return mode, r end)
        end
    end
end

--- True when the coming paint of the progress row needs REAGL: the knob
--- jumps back over its own fill, or it is still leaving the spot such a
--- jump put it on. There its paper ring was drawn over fill; the steps
--- that turn those pixels back into fill (until the knob's back edge has
--- passed the ring's front edge, two knob reaches on) left the trail.
function PlayerBar:_knobSettling()
    local was = self._painted_fill
    if not was or self:_loadingText() then
        self._settle_to = nil
        return false
    end
    local now = self:fillWidth(self:_p().progress)
    if now < was then
        self._settle_to = now + 2 * self.L.knob_reach
        return true
    end
    local to = self._settle_to
    if to and was < to then
        if now >= to then self._settle_to = nil end
        return now ~= was
    end
    self._settle_to = nil
    return false
end

--- True when the coming paint of the progress row should clear the trail:
--- the knob has moved three knob reaches (66 px on the Kobo) forward since
--- the row was last cleared (this GC16, the bar's open, or a jump back,
--- which starts the count again from where the knob lands). The row's
--- refresh is then one GC16 ("full") of the row alone, a short flash of
--- the 1030 x 52 row and nothing else. In a 30-minute chapter that is
--- about once every 2 minutes of play.
function PlayerBar:_knobTrailDue()
    local was = self._painted_fill
    if not was or self:_loadingText() then
        self._clean_fill = nil
        return false
    end
    local now = self:fillWidth(self:_p().progress)
    local from = self._clean_fill or was
    if now < was then
        self._clean_fill = now
        return false
    end
    if now - from >= 3 * self.L.knob_reach then
        self._clean_fill = now
        return true
    end
    self._clean_fill = from
    return false
end

-- ── Open state ──────────────────────────────────────────────────────────
-- (open_on, the state itself, is declared at the top of the file.)

--- The key the open state is kept under: the player of its own bar.
function PlayerBar:_owner()
    local p = self.player
    if p and type(p.getTallBar) == "function" and p:getTallBar() == self then return p end
    return self
end

--- Whether the host shows the bar now (a host that can't say: yes).
function PlayerBar:_hostShows()
    local p = self.player
    if not p then return true end
    if p.visible == false or p.suppressed then return false end
    if type(p.isExpanded) == "function" then return p:isExpanded() and true or false end
    return true
end

--- A host that no longer shows the bar has closed it.
function PlayerBar:_noteShown()
    if not self:_hostShows() then
        self:invalidateTime()
        open_on[self:_owner()] = nil
    end
end

--- The bar's paint at an open: REAGL of the bar's rectangle after the
--- host's refresh of it. The host refreshes the open in "ui" (AUTO, partial
--- update: the old form and the bar, or the whole screen on show()), which
--- left the page's text as a faint ghost inside the bar's dark fills (the
--- play pill, the progress fill) on the Kobo. Not when a GC16 ("full")
--- refresh in the same repaint already covers the bar (the listening lock screen's
--- own full refresh): that one drives every pixel already.
function PlayerBar:_openRefresh()
    if not (Device.hasEinkScreen and Device:hasEinkScreen()) then return end
    self:_queueREAGL(self.dimen:copy(), self._paints - 1, true)
end

local function covers(a, b)
    return a.x <= b.x and a.y <= b.y and a.x + a.w >= b.x + b.w and a.y + a.h >= b.y + b.h
end

--- Queue REAGL of `r` for this repaint, after every other refresh in it,
--- if the bar paints in it (more paints than `since`). Returns false
--- without KOReader's refresh queue (the caller keeps its own mode).
--- `mode` "full" queues GC16 instead, the same way (unmerged, uncounted,
--- last): the knob trail's clearing flash, of the row alone.
---
--- REAGL is KOReader's "partial" waveform on REAGL panels: GLR16 on the
--- Kobo MTK panels, GLRC16 when the repaint is dithered on a colour one,
--- GLKW16 in night mode, always sent in full update mode; it drives every
--- pixel of the rectangle and does not flash (stock ffi/framebuffer_mxcfb.lua
--- :1027-1028, :370-386, :401-407, :415-419; frontend/ui/uimanager.lua
--- :503-505). It goes into UIManager's refresh stack directly, not through
--- setDirty or UIManager:_refresh, because those would:
---   * count a "partial" towards the every-FULL_REFRESH_COUNT flash and
---     promote it to "flashui" (uimanager.lua:1163-1175);
---   * downgrade a regional "partial" to "ui", and "flashpartial" to a
---     counted "partial", with "Avoid flashing UI" on (:1141-1150);
---   * merge it with any overlapping refresh into the stronger mode over
---     the combined region (:1188-1201).
--- The entry is appended from a refresh function queued by a refresh
--- function, so it runs after every refresh function of this repaint
--- (_repaint's ipairs, :1279-1287, also reaches functions appended during
--- the loop) and lands last in the stack: the panel gets the host's
--- refresh first, then this one (:1297-1314), and the driver waits for the
--- previous update to complete before a REAGL one (framebuffer_mxcfb.lua
--- :341-352). The stack's own pass still applies the dithering hint and
--- drops it without hardware dithering (:1299-1304). On a panel without
--- REAGL it is that panel's partial update, which does not flash either.
function PlayerBar:_queueREAGL(r, since, unless_full, mode)
    if type(UIManager._refresh_stack) ~= "table" then return false end
    local region = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
    local function last()
        local stack = UIManager._refresh_stack
        if type(stack) ~= "table" or (self._paints or 0) <= since then return end
        if unless_full then
            for _i, q in ipairs(stack) do
                if q.mode == "full" and q.region and covers(q.region, region) then return end
            end
        end
        table.insert(stack, { mode = mode or "partial", region = region, dither = false })
    end
    UIManager:setDirty(nil, function() UIManager:setDirty(nil, last) end)
    return true
end

-- ── Gestures ────────────────────────────────────────────────────────────

--- The control at bar-relative (x, y), or "bar" for the rest of the bar.
function PlayerBar:hitAt(x, y)
    local L = self.L
    if x < 0 or y < 0 or x >= L.w or y >= L.h then return nil end
    if inside(L.close, x, y) then return "close" end
    if L.collapse and inside(L.collapse, x, y) then return "collapse" end
    if inside(L.title, x, y) then return "chapters" end
    if inside(L.seek, x, y) then return "seek" end
    if inside(L.time_left, x, y) or inside(L.time_right, x, y) then return "times" end
    for _i, id in ipairs{ "prev", "back", "play", "forward", "next" } do
        if inside(L[id].hit, x, y) then return id end
    end
    if inside(L.vol_down, x, y) then return "vol_down" end
    if inside(L.vol_up, x, y) then return "vol_up" end
    if inside(L.volume, x, y) then return "vol_level" end
    if inside(L.lock.hit, x, y) then return "lock" end
    if inside(L.speed.hit, x, y) then return "speed" end
    if inside(L.sleep.hit, x, y) then return "sleep" end
    return "bar"
end

function PlayerBar:contains(pos)
    local d = self.dimen
    return d and pos and pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h or false
end

function PlayerBar:_seekPct(screen_x)
    local t = self.L.track
    return max(0, min(1, (screen_x - self.dimen.x - t.x) / t.w))
end

function PlayerBar:handleEvent(event)
    if event and event.handler == "onGesture" then
        return self:onGesture(event.args and event.args[1])
    end
    return false
end

local RELEASES = { tap = true, double_tap = true, hold_release = true, pan_release = true, swipe = true }

--- Take a gesture on the bar. Returns true when the bar took it: anything
--- on the bar, and the rest of a touch, hold or drag that began on it.
function PlayerBar:onGesture(ges)
    if not (ges and ges.pos and self.dimen) then return false end
    local on_bar = self:contains(ges.pos)
    if not on_bar and not self._captured then return false end
    local kind = ges.ges
    local id = on_bar and self:hitAt(ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y) or nil
    if kind == "touch" or kind == "hold" or kind == "pan" or kind == "hold_pan" then
        self._captured = true
    end
    local done = RELEASES[kind]
    local ok, err = pcall(self._gesture, self, kind, id, ges)
    if done then self._captured = nil end
    if not ok then
        local logger = require("logger")
        logger.warn("PlayerBar: gesture failed:", err)
    end
    return true
end

function PlayerBar:_gesture(kind, id, ges)
    -- A new contact starts afresh; the rest of the hold that just unlocked
    -- (its hold, drag and lift, or a late tap) does nothing.
    if kind == "touch" then self._unlocked_by_hold = nil end
    if self._unlocked_by_hold then
        if RELEASES[kind] then self._unlocked_by_hold = nil end
        return
    end
    -- Hold to unlock: the only control that answers while the controls are locked.
    if self:controlsLocked() then
        if kind == "touch" and id == "lock" then
            self:_startHold(ges)
        elseif kind == "hold" and id == "lock" and not self._hold_tasks then
            -- No touch seen (a host that drops it): unlock on the hold.
            self:_finishHold()
        elseif RELEASES[kind] and self._hold_tasks then
            -- The lift, often late (the double-tap wait, a busy loop): its
            -- own time says how long the finger was down.
            if self:_heldLongEnough(ges and ges.time) then
                self:_finishHold()
                self._unlocked_by_hold = nil -- this was the hold's own lift
            else
                self:cancelHold()
            end
        elseif RELEASES[kind] or ((kind == "pan" or kind == "hold_pan") and id ~= "lock") then
            self:cancelHold()
        end
        return
    end
    -- Drag on the progress pill: preview, then seek on the lift.
    if (kind == "pan" or kind == "hold_pan") and (self._scrubbing or id == "seek") then
        self._scrubbing = true
        self._scrub_pct = self:_seekPct(ges.pos.x)
        self:refresh("progress")
        return
    end
    if self._scrubbing and (kind == "pan_release" or kind == "hold_release" or kind == "swipe" or kind == "tap") then
        local pct = self._scrub_pct
        if kind == "tap" and id == "seek" then pct = self:_seekPct(ges.pos.x) end
        self._scrubbing, self._scrub_pct = nil, nil
        if pct then self:_call("onSeek", pct) end
        return
    end
    local p = self:_p()
    if kind == "hold" then
        if id == "speed" then self:_call("_openSpeedDial") end
        if id == "seek" then
            self._scrubbing = true
            self._scrub_pct = self:_seekPct(ges.pos.x)
            self:refresh("progress")
        end
        return
    end
    if kind ~= "tap" and kind ~= "double_tap" then return end
    local double = kind == "double_tap"
    if id == "chapters" then
        self:_call("onChapterList")
    elseif id == "collapse" then
        if p._return_hint_active then self:_call("onRefocus") else self:_call("collapse") end
    elseif id == "close" then
        self:_call("onClose")
    elseif id == "seek" then
        self:_call("onSeek", self:_seekPct(ges.pos.x))
    elseif id == "times" then
        self:_call("toggleTimeDisplay")
    elseif id == "play" then
        self:_call("onPlayPause")
    elseif id == "back" or id == "forward" then
        if p._loading_text then return end
        if id == "back" then
            self:_call("onSkipBack", self:_skipSeconds("back"))
        else
            self:_call("onSkipForward", self:_skipSeconds("forward"))
        end
    elseif id == "prev" then
        self:_call("onPrevChapter")
    elseif id == "next" then
        self:_call("onNextChapter")
    elseif id == "speed" then
        if p._hasNarrationSpeed and p:_hasNarrationSpeed() then
            self:_call("_onSpeedTap", double and 2 or 1)
        else
            self:_call("onSpeed")
        end
    elseif id == "sleep" then
        self:_call("onSleepTimer")
    elseif id == "vol_down" or id == "vol_up" then
        local step = p.VOLUME_STEP or 10
        self:_call("_applyVolume", id == "vol_up" and step or -step)
    elseif id == "lock" then
        self:_call("setControlsLocked", true)
    end
end

-- ── Hold to unlock ──────────────────────────────────────────────────────

--- Whether a lift at input time `t` (KOReader's fixed-point time, µs)
--- ends a hold of at least HOLD_UNLOCK since the touch.
function PlayerBar:_heldLongEnough(t)
    local t0 = self._hold_t0
    t = tonumber(t)
    return t0 ~= nil and t ~= nil and t - t0 >= math.floor(self.HOLD_UNLOCK * 1e6)
end

--- The finger as KOReader's gesture detector has read it: "down", or "up"
--- with the lift's input time when it still knows it; nil without a
--- detector (the timer decides there).
function PlayerBar:_fingerState()
    local input = Device.input
    local gd = input and input.gesture_detector
    local contacts = gd and gd.active_contacts
    if type(contacts) ~= "table" then return nil end
    local lift
    for _k, c in pairs(contacts) do
        if c.down then return "down" end
        lift = c.current_tev and c.current_tev.timev or lift
    end
    return "up", lift
end

--- HOLD_UNLOCK after the touch: unlock only on the real finger state, not
--- on the timer alone (a lift still in the queue would lose to it).
function PlayerBar:_holdDue()
    local state, lift = self:_fingerState()
    if state == nil then return self:_finishHold() end
    if state == "up" then
        if self:_heldLongEnough(lift) then return self:_finishHold() end
        return self:cancelHold()
    end
    local confirm
    confirm = function()
        if not (self._hold_tasks and self._hold_tasks.confirm == confirm) then return end
        self._hold_tasks.confirm = nil
        local now_state, now_lift = self:_fingerState()
        if now_state == "up" and not self:_heldLongEnough(now_lift) then return self:cancelHold() end
        self:_finishHold()
    end
    self._hold_tasks.confirm = confirm
    UIManager:scheduleIn(self.HOLD_CONFIRM, confirm)
end

function PlayerBar:_startHold(ges)
    self:cancelHold()
    self._hold_t0 = ges and tonumber(ges.time) or nil
    local fill, unlock
    fill = function()
        if not (self._hold_tasks and self._hold_tasks.fill == fill) then return end
        self._hold_tasks.fill = nil
        self._fill = 0.5
        self:refresh("lock", (Device.hasEinkScreen and Device:hasEinkScreen()) and "fast" or "ui")
    end
    unlock = function()
        if not (self._hold_tasks and self._hold_tasks.unlock == unlock) then return end
        self._hold_tasks.unlock = nil
        self:_holdDue()
    end
    self._hold_tasks = { fill = fill, unlock = unlock }
    UIManager:scheduleIn(self.HOLD_FILL_AT, fill)
    UIManager:scheduleIn(self.HOLD_UNLOCK, unlock)
end

function PlayerBar:_dropHoldTasks()
    local tasks = self._hold_tasks
    self._hold_tasks = nil
    if tasks then
        if tasks.fill then UIManager:unschedule(tasks.fill) end
        if tasks.unlock then UIManager:unschedule(tasks.unlock) end
        if tasks.confirm then UIManager:unschedule(tasks.confirm) end
    end
end

--- A hold that ended early: the chip goes back to solid (a repaint only
--- when the half fill was shown).
function PlayerBar:cancelHold(quiet)
    self:_noteShown()
    self:_dropHoldTasks()
    local filled = (self._fill or 0) > 0
    self._fill = 0
    if filled and not quiet then self:refresh("lock") end
end

function PlayerBar:_finishHold()
    self:_dropHoldTasks()
    self._fill = 0
    self._unlocked_by_hold = true
    self:_call("setControlsLocked", false)
end

function PlayerBar:free()
    self._curves_cache = nil
    self:invalidateTime()
    self:cancelHold(true)
    for _k, icon in pairs(self._icons) do if icon.free then icon:free() end end
    for _k, t in pairs(self._texts) do if t.free then t:free() end end
    self._icons, self._texts = {}, {}
end

return PlayerBar
