--[[--
Playback speed dial: a short floating sheet above the narration player.

The approved design is docs/menu-redesign/speed.html (states "Speed dial" and
"Quick speeds"). The frame, heading and lines follow the Fern reader sheets
(patches/KoboActionSheet.lua): paper, 1.5 px edge, 11 px corners, a 2 px
shadow, serif heading with a topic glyph and ×. Colors come from the shared
theme (Settings › Theme & colors) when Fern loaded it, else from its default
look (Sage at Medium).

    local SpeedDial = dofile(plugin_dir .. "speeddial.lua")
    local dial = SpeedDial:new{
        store = plugin,                 -- getSetting / setSetting (SpeedPrefs)
        speed = 1.1,                    -- current speed
        on_change = function(v) end,    -- every change; the caller debounces
        on_close = function() end,      -- once, after the sheet closed
        time_left_func = function(speed) return seconds, "chapter" or "book" end,
                                        -- optional; nil: no time-left line
        bottom = function() return y end, -- optional: the sheet sits above this
                                        -- screen y (the player bar's or the
                                        -- corner player's top edge)
    }                                   -- shown at once (show = false: not)
    dial:setSpeed(v)                    -- the speed changed elsewhere: redraw,
                                        -- no on_change
    dial:close()

Refresh rules: opening, every change and closing are regional "ui" refreshes.
A change refreshes only the parts that differ (the number, the scale, the
chips, the button...); the frame region is used only when the sheet changes
height. Closing uses the reader sheets' regional "flashui" so the page comes
back without ghosting. The sheet starts no timer and leaves no work behind.

@module speeddial
--]]

local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local SpeedPrefs = package.loaded.audiobook_speedprefs or dofile(plugin_dir .. "speedprefs.lua")
package.loaded.audiobook_speedprefs = SpeedPrefs

local LOW, HIGH, STEP = SpeedPrefs.LOW, SpeedPrefs.HIGH, SpeedPrefs.STEP
local fmt = SpeedPrefs.format

-- ── Units ────────────────────────────────────────────────────────────────
-- Design units are CSS pixels of the approved 568 px wide preview screen.
local function u(n)
    return math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 568 + 0.5)
end

local function line_w(n)
    return math.max(1, u(n))
end

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function fontSize(px)
    local font_scale = Screen:scaleBySize(100) / 100
    return math.max(8, math.floor(px / font_scale + 0.5))
end

-- file: a bundled Noto file (fonts/noto/), named by path to avoid the font
-- list scan, then by bare name, then the UI font.
local function face(px, file)
    local size = fontSize(px)
    if not file then return Font:getFace("cfont", size) end
    return Font:getFace("noto/" .. file, size) or Font:getFace(file, size) or Font:getFace("cfont", size)
end

-- ── Color ────────────────────────────────────────────────────────────────
local rgb = false

local function theme()
    return package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
end

local function triple(hex)
    return { math.floor(hex / 0x10000) % 0x100, math.floor(hex / 0x100) % 0x100, hex % 0x100 }
end

local function color(c)
    if rgb then return BB.ColorRGB32(c[1], c[2], c[3], 0xFF) end
    return BB.Color8(math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5))
end

-- a over b at opacity `alpha` (the design's disabled controls).
local function mix(a, b, alpha)
    return { math.floor(a[1] * alpha + b[1] * (1 - alpha) + 0.5),
        math.floor(a[2] * alpha + b[2] * (1 - alpha) + 0.5),
        math.floor(a[3] * alpha + b[3] * (1 - alpha) + 0.5) }
end

-- The default look of a fresh install (KoboThemeLoad.lua's fallback).
local DEFAULT_TOKENS = {
    accent = 0x3c6252, icon = 0x3c6252, label = 0x3c6252, rail_glyph = 0x243f32, tint = 0xe1eadc,
    card = 0xf2f3e9, card_line = 0xa8b19f, step = 0xf3f4eb, step_line = 0x9ca793, paper = 0xfffdf6,
}

local function palette()
    rgb = Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    local Theme = theme()
    local ok, t = false, nil
    if Theme and Theme.resolved then ok, t = pcall(Theme.resolved) end
    if not ok or type(t) ~= "table" then t = {} end
    local raw = {}
    for name, hex in pairs(DEFAULT_TOKENS) do
        local c = t[name]
        if type(c) ~= "table" then c = triple(hex) end
        if rgb and Theme and Theme.display then
            local shown_ok, shown = pcall(Theme.display, c)
            if shown_ok and type(shown) == "table" then c = shown end
        end
        raw[name] = c
    end
    raw.ink = triple(0x252a24)
    raw.muted = triple(0x525849)
    raw.edge = triple(0x31382f)
    raw.shadow = triple(0xc9cbc2)
    raw.head_line = triple(0x8e9486)
    raw.tick = triple(0x8d917f)
    raw.button_line = triple(0x77766c)
    raw.white = triple(0xffffff)
    local p = { raw = raw }
    for name, c in pairs(raw) do p[name] = color(c) end
    -- Disabled controls: the design's 35 % (− +) and 45 % (buttons) opacity.
    p.off_step = color(mix(raw.step, raw.paper, 0.35))
    p.off_step_line = color(mix(raw.step_line, raw.paper, 0.35))
    p.off_glyph = color(mix(raw.ink, raw.paper, 0.35))
    p.off_ink = color(mix(raw.ink, raw.white, 0.45))
    p.off_line = color(mix(raw.button_line, raw.paper, 0.45))
    p.off_accent = color(mix(raw.accent, raw.paper, 0.45))
    return p
end

local function fill(bb, x, y, w, h, c)
    if w <= 0 or h <= 0 then return end
    if rgb then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
end

local function fillRound(bb, x, y, w, h, c, r)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, c, r) else bb:paintRoundedRect(x, y, w, h, c, r) end
end

local function outline(bb, x, y, w, h, bw, c, r)
    if rgb then bb:paintBorderRGB32(x, y, w, h, bw, c, r) else bb:paintBorder(x, y, w, h, bw, c, r) end
end

-- ── Icons ────────────────────────────────────────────────────────────────
-- Fern's panel glyphs (patches/kobo-menu-icons) when the patches are
-- installed, else the plugin's own copies (icons/kobo-menu). A glyph found in
-- neither is left out.
local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close(); return true end
    return false
end

local icon_dirs
local function iconDirs()
    if icon_dirs then return icon_dirs end
    icon_dirs = {}
    local Theme = theme()
    if Theme and type(Theme.resolved) == "function" then
        local source = debug.getinfo(Theme.resolved, "S").source or ""
        local dir = source:match("^@(.*/)")
        if dir then icon_dirs[#icon_dirs + 1] = dir .. "kobo-menu-icons/" end
    end
    local ok, DataStorage = pcall(require, "datastorage")
    if ok and type(DataStorage) == "table" and DataStorage.getDataDir then
        local got, data = pcall(DataStorage.getDataDir, DataStorage)
        if got and data then icon_dirs[#icon_dirs + 1] = data .. "/patches/kobo-menu-icons/" end
    end
    icon_dirs[#icon_dirs + 1] = plugin_dir .. "icons/kobo-menu/"
    return icon_dirs
end

-- tone: "green" (the theme accent) or "ink".
local function icon(name, size, tone)
    local Theme = theme()
    for _, dir in ipairs(iconDirs()) do
        if tone == "green" then
            local set, tint
            if Theme and Theme.iconTone then set, tint = Theme.iconTone("green") end
            if tint and Theme.tintedIcon and exists(dir .. "ink/" .. name .. ".svg") then
                if not rgb then local l = Theme.luma(tint); tint = { l, l, l } end
                return Theme.tintedIcon(dir .. "ink/" .. name .. ".svg", size, tint)
            end
            local file = dir .. (set or "green") .. "/" .. name .. ".svg"
            if exists(file) then return IconWidget:new{ file = file, width = size, height = size, alpha = true } end
            file = dir .. "green/" .. name .. ".svg"
            if exists(file) then return IconWidget:new{ file = file, width = size, height = size, alpha = true } end
        else
            local file = dir .. tone .. "/" .. name .. ".svg"
            if exists(file) then return IconWidget:new{ file = file, width = size, height = size, alpha = true } end
        end
    end
end

-- ── Text ─────────────────────────────────────────────────────────────────
local function duration(seconds)
    local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
    if minutes < 60 then return T(_("%1 min"), minutes) end
    local hours = math.floor(minutes / 60)
    local rest = minutes % 60
    if rest == 0 then return T(_("%1 h"), hours) end
    return T(_("%1 h %2 min"), hours, rest)
end

-- ── The sheet ────────────────────────────────────────────────────────────
local SpeedDial = InputContainer:extend{
    name = "audiobook_speed_dial",
    store = nil,
    speed = 1,
    on_change = nil,
    on_close = nil,
    time_left_func = nil,
    bottom = nil,
    show = true,
    -- The reader sheets' close: a regional flashing refresh so the page
    -- underneath comes back without ghosting. Opening and changes are "ui".
    close_refresh = "flashui",
    -- Modal: the player bar re-shows itself on rotation, and a non-modal
    -- sheet would then sit under it; the bar hands what it does not use to
    -- the book. Modal windows always stay above non-modal ones.
    modal = true,
    -- Taps on − + stay taps: UIManager takes double tap from the topmost
    -- window that sets it, which was the read-along bar underneath.
    disable_double_tap = true,
}

SpeedDial.HOLD_STEP = 0.1

function SpeedDial:new(o)
    local dial = InputContainer.new(self, o)
    if dial.show ~= false then UIManager:show(dial) end
    return dial
end

function SpeedDial:init()
    self.speed = SpeedPrefs.snap(self.speed) or 1
    self.editing = false
    self.added = nil
    self.message = nil
    self.parts, self.targets, self.sections = {}, {}, {}
    -- The whole screen, read at match time so it follows a rotation.
    local function full() return rect(0, 0, Screen:getWidth(), Screen:getHeight()) end
    self.ges_events = {
        TapDial = { GestureRange:new{ ges = "tap", range = full } },
        DoubleTapDial = { GestureRange:new{ ges = "double_tap", range = full } },
        HoldDial = { GestureRange:new{ ges = "hold", range = full } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:layout()
end

function SpeedDial:quick()
    return SpeedPrefs.list(self.store)
end

-- ── Layout ───────────────────────────────────────────────────────────────
-- Parts are positioned inside the frame. Each section (readout, scale, chips,
-- ...) records its band and a signature of what it shows, so a change can
-- refresh only the sections that differ.
function SpeedDial:put(widget, x, y)
    if not widget then return { w = 0, h = 0 } end
    self.parts[#self.parts + 1] = { widget = widget, x = x, y = y }
    return widget:getSize()
end

function SpeedDial:shape(s)
    self.parts[#self.parts + 1] = s
    return s
end

function SpeedDial:target(id, x, y, w, h, run, opts)
    local t = { id = id, x = x, y = y, w = w, h = h, run = run }
    for k, v in pairs(opts or {}) do t[k] = v end
    if t.enabled == nil then t.enabled = true end
    self.targets[#self.targets + 1] = t
    return t
end

function SpeedDial:section(name, y0, y1, signature)
    self.sections[#self.sections + 1] = { name = name, y = y0, h = y1 - y0, sig = signature }
end

function SpeedDial:freeParts()
    for _, part in ipairs(self.parts or {}) do
        if part.widget and part.widget.free then part.widget:free() end
    end
    self.parts, self.targets, self.sections = {}, {}, {}
end

-- The status bar on top (patches/kobo-status-bar.lua) and what the sheet
-- must stay above at the bottom (the player bar or the corner player).
local function statusBarHeight()
    local chrome = package.loaded.kobo_reader_chrome
    local bar = chrome and chrome.StatusBar
    if bar and bar.height then
        local ok, h = pcall(bar.height)
        if ok and type(h) == "number" then return h end
    end
    return math.floor(43 * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
end

function SpeedDial:limits()
    local top = statusBarHeight() + u(8)
    local bottom = self.bottom
    if type(bottom) == "function" then bottom = bottom(self) end
    -- Default: above a classic player bar (44 dp) at the bottom of the screen.
    if type(bottom) ~= "number" then bottom = Screen:getHeight() - Screen:scaleBySize(44) end
    return top, bottom - u(8)
end

function SpeedDial:header(y)
    local p = self.p
    local glyph = u(22)
    local close = u(44)
    local x = self.pad
    local lead = icon("speed", glyph, "green")
    local title_x = x + (lead and glyph + u(10) or 0)
    local title = TextWidget:new{ text = _("Playback speed"), face = face(u(25), "NotoSerif-Bold.ttf"),
        fgcolor = p.ink, max_width = self.inner_w - (title_x - x) - close }
    local th = title:getSize().h
    local line_h = math.max(th, u(32))
    y = y + u(15)
    self:put(lead, x, y + math.floor((line_h - glyph) / 2))
    self:put(title, title_x, y + math.floor((line_h - th) / 2))
    local close_x = self.width - self.pad - close + u(10)
    local close_y = y + math.floor((line_h - close) / 2)
    local x_glyph = u(21)
    self:put(icon("x", x_glyph, "ink"), close_x + math.floor((close - x_glyph) / 2),
        close_y + math.floor((close - x_glyph) / 2))
    self:target("close", close_x, close_y, close, close, function() self:close() end)
    y = y + line_h + u(11)
    self:shape{ kind = "rect", x = self.pad, y = y, w = self.inner_w, h = line_w(1), color = p.head_line }
    return y + line_w(1)
end

--- "25 min left in this chapter at 1.15× · 29 min at 1×". `func(speed)`
--- returns seconds and what they cover ("chapter" or "book"); nil (no line)
--- when it knows neither. Shared with the panel's Playback speed page.
function SpeedDial.timeLeftLine(speed, func)
    if not func then return nil end
    local ok, seconds, scope = pcall(func, speed)
    if not ok or type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 then return nil end
    local text
    if scope == "chapter" then
        text = T(_("%1 left in this chapter at %2"), duration(seconds), fmt(speed))
    elseif scope == "book" then
        text = T(_("%1 left in this book at %2"), duration(seconds), fmt(speed))
    else
        return nil
    end
    if not SpeedPrefs.same(speed, 1) then
        local got, at_one = pcall(func, 1)
        if got and type(at_one) == "number" and at_one > 0 then
            text = text .. " · " .. T(_("%1 at 1×"), duration(at_one))
        end
    end
    return text
end

function SpeedDial:timeLeftText()
    return SpeedDial.timeLeftLine(self.speed, self.time_left_func)
end

-- Large value between the round − and + buttons; the time-left line under
-- the value when the caller knows the length.
function SpeedDial:readout(y)
    local p = self.p
    local y0 = y
    y = y + u(17)
    local size = u(60)
    local at_low = self.speed <= LOW + 0.001
    local at_high = self.speed >= HIGH - 0.001
    local value = TextWidget:new{ text = fmt(self.speed), face = face(u(57), "NotoSerif-Regular.ttf"),
        fgcolor = p.ink }
    local left = self:timeLeftText()
    local mid_w = self.inner_w - 2 * size - 2 * u(17)
    local sub = left and TextWidget:new{ text = left, face = face(u(13)), fgcolor = p.muted, max_width = mid_w }
    local vs = value:getSize()
    local block_h = vs.h + (sub and u(6) + sub:getSize().h or 0)
    local label_h = 0
    local labels = {}
    for i = 1, 2 do
        labels[i] = TextWidget:new{ text = "0.05", face = face(u(11)), fgcolor = p.muted }
        label_h = labels[i]:getSize().h
    end
    local buttons_h = size + u(1) + label_h
    local h = math.max(block_h, buttons_h)
    local cy = y + math.floor((h - size) / 2)
    if buttons_h > block_h then cy = y end
    for i, spec in ipairs({ { "minus", -1, at_low }, { "plus", 1, at_high } }) do
        local bx = i == 1 and self.pad or (self.width - self.pad - size)
        local disabled = spec[3]
        self:shape{ kind = "round", x = bx, y = cy, w = size, h = size, r = math.floor(size / 2),
            fill = disabled and p.off_step or p.step, line = disabled and p.off_step_line or p.step_line,
            bw = line_w(1.5) }
        local bar = math.floor(size * 0.3)
        local thick = math.max(2, u(2.4))
        local gx = bx + math.floor((size - bar) / 2)
        local gy = cy + math.floor((size - thick) / 2)
        local glyph_color = disabled and p.off_glyph or p.ink
        self:shape{ kind = "rect", x = gx, y = gy, w = bar, h = thick, color = glyph_color }
        if spec[1] == "plus" then
            self:shape{ kind = "rect", x = bx + math.floor((size - thick) / 2), y = cy + math.floor((size - bar) / 2),
                w = thick, h = bar, color = glyph_color }
        end
        local lw = labels[i]:getSize().w
        self:put(labels[i], bx + math.floor((size - lw) / 2), cy + size + u(1))
        local direction = spec[2]
        self:target(spec[1], bx - u(6), cy - u(6), size + u(12), size + u(12) + label_h,
            function() self:step(direction * STEP) end,
            { hold = function() self:step(direction * SpeedDial.HOLD_STEP) end, round = true, repeats = true })
    end
    local vy = y + math.floor((h - block_h) / 2)
    self:put(value, self.pad + math.floor((self.inner_w - vs.w) / 2), vy)
    if sub then
        local sw = sub:getSize().w
        self:put(sub, self.pad + math.floor((self.inner_w - sw) / 2), vy + vs.h + u(6))
    end
    y = y + h + u(6)
    self:section("readout", y0, y, table.concat({ fmt(self.speed), left or "", tostring(at_low),
        tostring(at_high) }, "|"))
    return y
end

-- The scale: 0.5× to 3× in 0.05 steps, majors every 0.5, the current speed
-- with a knob. Drawn in the preview's 1000 × 128 box. (The design's quick
-- speed triangles above the track are left out: the chips list them.)
local VB_W, VB_H, X0, X1 = 1000, 128, 24, 976

function SpeedDial:scaleX(v)
    return self.pad + math.floor((X0 + (v - LOW) / (HIGH - LOW) * (X1 - X0)) * self.inner_w / VB_W + 0.5)
end

function SpeedDial:scaleValue(x)
    local vb = (x - self.pad) * VB_W / self.inner_w
    return SpeedPrefs.snap(LOW + (vb - X0) / (X1 - X0) * (HIGH - LOW))
end

function SpeedDial:scale(y)
    local p = self.p
    local y0 = y
    y = y + u(12)
    local k = self.inner_w / VB_W
    local function vy(n) return y + math.floor(n * k + 0.5) end
    local height = math.floor(VB_H * k + 0.5)
    -- Track, and its filled part up to the current speed.
    local tx0, tx1 = self:scaleX(LOW), self:scaleX(HIGH)
    local cx = self:scaleX(self.speed)
    local track_h = math.max(3, math.floor(10 * k + 0.5))
    self:shape{ kind = "round", x = tx0, y = vy(56), w = tx1 - tx0, h = track_h, r = math.floor(track_h / 2),
        fill = p.step, line = p.step_line, bw = math.max(1, math.floor(1.5 * k + 0.5)) }
    if cx > tx0 then
        self:shape{ kind = "round", x = tx0, y = vy(56), w = cx - tx0, h = track_h, r = math.floor(track_h / 2),
            fill = p.tint, line = p.accent, bw = math.max(1, math.floor(1.5 * k + 0.5)) }
    end
    for i = 0, 50 do
        local x = self:scaleX(LOW + i * STEP)
        local major, half = i % 10 == 0, i % 10 == 5
        local w = major and math.max(2, math.floor(2.4 * k + 0.5)) or math.max(1, math.floor(1.4 * k + 0.5))
        local top = (major or half) and 74 or 76
        local bottom = major and 96 or half and 90 or 84
        self:shape{ kind = "rect", x = x - math.floor(w / 2), y = vy(top), w = w, h = vy(bottom) - vy(top),
            color = major and p.ink or p.tick }
        if major or half then
            local label = TextWidget:new{ text = fmt(LOW + i * STEP), face = face((half and 18 or 22) * k),
                fgcolor = p.muted }
            local s = label:getSize()
            local lx = math.max(self.pad, math.min(self.pad + self.inner_w - s.w, x - math.floor(s.w / 2)))
            self:put(label, lx, vy(122) - s.h + math.floor(s.h * 0.2))
        end
    end
    -- The knob on the current speed.
    local stem = math.max(2, math.floor(3 * k + 0.5))
    self:shape{ kind = "rect", x = cx - math.floor(stem / 2), y = vy(22), w = stem, h = vy(100) - vy(22), color = p.accent }
    local knob = math.floor(34 * k + 0.5)
    local ky = vy(61) - math.floor(knob / 2)
    self:shape{ kind = "round", x = cx - math.floor(knob / 2), y = ky, w = knob, h = knob, r = math.floor(knob / 2),
        fill = p.white, line = p.accent, bw = math.max(2, math.floor(3 * k + 0.5)) }
    local dot = math.max(4, math.floor(12 * k + 0.5))
    self:shape{ kind = "round", x = cx - math.floor(dot / 2), y = vy(61) - math.floor(dot / 2), w = dot, h = dot,
        r = math.floor(dot / 2), fill = p.accent }
    -- The whole band is one tap target, grown to the minimum touch height.
    self:target("scale", self.pad, y, self.inner_w, height, function(pos)
        local v = self:scaleValue(pos.x - self.frame.x)
        if v then self:setSpeedFromDial(v) end
    end)
    y = y + height
    self:section("scale", y0, y, fmt(self.speed))
    return y
end

function SpeedDial:chips(y)
    local p = self.p
    local y0 = y
    local quick = self:quick()
    -- "Quick speeds" and the count.
    y = y + u(14)
    local label = TextWidget:new{ text = _("Quick speeds"), face = face(u(12)), bold = true, fgcolor = p.label }
    local count = TextWidget:new{ text = T(_("%1 of %2"), #quick, SpeedPrefs.MAX_COUNT), face = face(u(12)),
        fgcolor = p.muted }
    local lh = math.max(label:getSize().h, count:getSize().h)
    self:put(label, self.pad, y + lh - label:getSize().h)
    self:put(count, self.pad + self.inner_w - count:getSize().w, y + lh - count:getSize().h)
    y = y + lh
    self:section("count", y0, y, tostring(#quick))
    local y1 = y
    y = y + u(6)
    -- The chips share the row with Edit / Done.
    local h = u(42)
    local gap = u(8)
    local edit = TextWidget:new{ text = self.editing and _("Done") or _("Edit"), face = face(u(14)), bold = true,
        fgcolor = p.accent }
    local edit_w = edit:getSize().w + 2 * u(8.5)
    local n = #quick
    local chip_w = math.floor((self.inner_w - edit_w - gap * n) / n)
    local removable = self.editing and n > SpeedPrefs.MIN_COUNT
    for i, q in ipairs(quick) do
        local x = self.pad + (i - 1) * (chip_w + gap)
        local on = SpeedPrefs.same(q, self.speed)
        local added = self.added and SpeedPrefs.same(q, self.added)
        if added then
            local o = u(2) + line_w(2)
            self:shape{ kind = "outline", x = x - o, y = y - o, w = chip_w + 2 * o, h = h + 2 * o,
                r = math.floor(h / 2) + o, line = p.accent, bw = line_w(2), dashed = true }
        end
        self:shape{ kind = "round", x = x, y = y, w = chip_w, h = h, r = math.floor(h / 2),
            fill = on and p.tint or p.step, line = on and p.accent or p.step_line, bw = on and line_w(2) or line_w(1) }
        local text
        for _, px in ipairs({ 15.5, 14, 12.5, 11 }) do
            if text then text:free() end
            text = TextWidget:new{ text = fmt(q), face = face(u(px)), bold = true,
                fgcolor = on and p.rail_glyph or p.ink }
            -- Clear of the pill's rounded ends: at eight chips "1.25×" steps
            -- down a size rather than touch them.
            if text:getSize().w <= chip_w - 2 * u(5) then break end
        end
        local s = text:getSize()
        self:put(text, x + math.floor((chip_w - s.w) / 2), y + math.floor((h - s.h) / 2))
        if removable then
            local d = u(20)
            self:shape{ kind = "del", x = x + chip_w - d + u(4.5), y = y - u(6), w = d, h = d }
        end
        local value = q
        if self.editing then
            self:target("chip:" .. fmt(q), x, y, chip_w, h, function() self:removeQuick(value) end, { round = true })
        else
            self:target("chip:" .. fmt(q), x, y, chip_w, h, function() self:setSpeedFromDial(value) end,
                { round = true })
        end
    end
    local ex = self.pad + self.inner_w - edit_w
    local es = edit:getSize()
    self:put(edit, ex + math.floor((edit_w - es.w) / 2), y + math.floor((h - es.h) / 2))
    self:target("edit", ex, y, edit_w, h, function() self:toggleEdit() end)
    y = y + h
    self:section("chips", y1, y, table.concat({ table.concat(quick, ","), fmt(self.speed), tostring(self.editing),
        tostring(self.added) }, "|"))
    return y
end

-- One or two buttons: Save (normal); Reset to defaults and Add (editing).
function SpeedDial:actions(y)
    local p = self.p
    local y0 = y
    y = y + u(15)
    local h = u(45)
    local gap = u(9)
    local quick = self:quick()
    local dup = SpeedPrefs.contains(self.store, self.speed)
    local full = #quick >= SpeedPrefs.MAX_COUNT
    local specs = {}
    if self.editing then
        specs[1] = { id = "reset", text = _("Reset to defaults"), glyph = "refresh", run = function() self:reset() end,
            enabled = true }
        specs[2] = { id = "save", primary = true, plus = true, enabled = not (dup or full),
            text = dup and _("Already a quick speed") or full
                and T(_("List is full (%1)"), SpeedPrefs.MAX_COUNT) or T(_("Add %1"), fmt(self.speed)),
            run = function() self:save() end }
    else
        specs[1] = { id = "save", plus = true, enabled = not (dup or full),
            text = dup and _("Already a quick speed") or full and _("Quick speeds are full")
                or T(_("Save %1 as a quick speed"), fmt(self.speed)),
            run = function() self:save() end }
    end
    local n = #specs
    local w = math.floor((self.inner_w - gap * (n - 1)) / n)
    local signature = {}
    for i, spec in ipairs(specs) do
        local x = self.pad + (i - 1) * (w + gap)
        local bw = i == n and (self.inner_w - (i - 1) * (w + gap)) or w
        local on = spec.enabled
        local fill_c, line_c, ink
        if spec.primary then
            fill_c = on and p.accent or p.off_accent
            line_c = fill_c
            ink = p.white
        else
            fill_c = p.white
            line_c = on and p.button_line or p.off_line
            ink = on and p.ink or p.off_ink
        end
        self:shape{ kind = "round", x = x, y = y, w = bw, h = h, r = u(6), fill = fill_c, line = line_c,
            bw = line_w(1) }
        local glyph_size = u(16)
        local glyph = spec.glyph and icon(spec.glyph, glyph_size, "ink")
        local has_glyph = glyph or spec.plus
        local label
        for _, px in ipairs({ 15, 14, 13 }) do
            if label then label:free() end
            label = TextWidget:new{ text = spec.text, face = face(u(px)), fgcolor = ink,
                max_width = bw - u(12) - (has_glyph and glyph_size + u(6) or 0) }
            if not label.max_width or label:getSize().w < label.max_width then break end
        end
        local ls = label:getSize()
        local total = ls.w + (has_glyph and glyph_size + u(6) or 0)
        local gx = x + math.floor((bw - total) / 2)
        if glyph then
            self:put(glyph, gx, y + math.floor((h - glyph_size) / 2))
        elseif spec.plus then
            local thick = math.max(2, u(1.8))
            local bar = math.floor(glyph_size * 0.62)
            local cx, cy = gx + math.floor(glyph_size / 2), y + math.floor(h / 2)
            self:shape{ kind = "rect", x = cx - math.floor(bar / 2), y = cy - math.floor(thick / 2), w = bar, h = thick,
                color = ink }
            self:shape{ kind = "rect", x = cx - math.floor(thick / 2), y = cy - math.floor(bar / 2), w = thick, h = bar,
                color = ink }
        end
        self:put(label, gx + total - ls.w, y + math.floor((h - ls.h) / 2))
        self:target(spec.id, x, y, bw, h, spec.run, { round = true })
        signature[#signature + 1] = spec.id .. ":" .. spec.text .. ":" .. tostring(on)
    end
    y = y + h
    self:section("actions", y0, y, table.concat(signature, "|"))
    return y
end

function SpeedDial:hint(y)
    local p = self.p
    local y0 = y
    y = y + u(12)
    local size = u(15)
    local glyph = icon("tap", size, "green")
    local text_x = self.pad + (glyph and size + u(6) or 0)
    local text = self.editing
        and _("Tap a speed to remove it (at least two stay). Set a speed with the scale or − +, then Add. The list stays sorted.")
        or _("On the player, tap the speed button to step through quick speeds; hold it to open this dial.")
    local box = TextBoxWidget:new{ text = text, face = face(u(13)), width = self.inner_w - (text_x - self.pad),
        fgcolor = p.muted, bgcolor = p.paper, line_height = 0.3 }
    self:put(glyph, self.pad, y + u(1))
    y = y + self:put(box, text_x, y).h
    self:section("hint", y0, y, tostring(self.editing))
    return y
end

-- Not named "toast": UIManager treats any window with a truthy `toast` as a
-- toast, hands it events without stopping them and keeps it above all others.
-- A method of that name made every tap on the dial reach the player bar and
-- the page underneath too.
function SpeedDial:messageBox(y)
    local p = self.p
    local y0 = y
    y = y + u(11)
    local px, py = u(11), u(8)
    local box = TextBoxWidget:new{ text = self.message, face = face(u(13.5)), width = self.inner_w - 2 * px,
        fgcolor = p.ink, bgcolor = p.card, line_height = 0.3 }
    local h = box:getSize().h + 2 * py
    self:shape{ kind = "round", x = self.pad, y = y, w = self.inner_w, h = h, r = u(6), fill = p.card,
        line = p.card_line, bw = line_w(1) }
    self:put(box, self.pad + px, y + py)
    y = y + h
    self:section("toast", y0, y, self.message)
    return y
end

function SpeedDial:build(with_hint)
    self:freeParts()
    self.p = palette()
    local sw = Screen:getWidth()
    self.width = math.min(sw - 2 * u(8), math.floor(sw * 0.94 + 0.5), u(534))
    self.pad = u(23)
    self.inner_w = self.width - 2 * self.pad
    self.border = line_w(1.5)
    local y = self:header(0)
    self:section("header", 0, y, "")
    y = self:readout(y)
    y = self:scale(y)
    y = self:chips(y)
    y = self:actions(y)
    if with_hint then y = self:hint(y) end
    if self.message then y = self:messageBox(y) end
    return y + u(18)
end

-- Lay out and place the frame above `bottom`, centered across. When the
-- sheet does not fit (landscape), the hint goes first.
function SpeedDial:layout()
    local top, bottom = self:limits()
    local h = self:build(true)
    if h > bottom - top then h = self:build(false) end
    self.height = h
    local x = math.floor((Screen:getWidth() - self.width) / 2)
    local y = math.max(top, bottom - h)
    self.frame = rect(x, y, self.width, h)
    self.dimen = self.frame
    for _, t in ipairs(self.targets) do
        t.screen = rect(x + t.x, y + t.y, t.w, t.h)
    end
end

--- The painted area: the frame and its shadow.
function SpeedDial:bounds()
    local f = self.frame
    return rect(f.x, f.y, f.w, f.h + u(2))
end

-- ── Refresh ──────────────────────────────────────────────────────────────
function SpeedDial:update()
    if self.closed then return end
    local old_frame = self.frame and self.frame:copy()
    local old_bounds = self.frame and self:bounds()
    local old_sections = {}
    for _, s in ipairs(self.sections) do old_sections[s.name] = s end
    self:layout()
    if not self.shown then return end
    local f = self.frame
    if old_frame and old_frame.x == f.x and old_frame.y == f.y and old_frame.w == f.w and old_frame.h == f.h then
        local region
        for _, s in ipairs(self.sections) do
            local before = old_sections[s.name]
            if not before or before.sig ~= s.sig or before.y ~= s.y or before.h ~= s.h then
                local r = rect(f.x, f.y + s.y, f.w, s.h)
                region = region and region:combine(r) or r
            end
        end
        for name, s in pairs(old_sections) do
            local still = false
            for _, now in ipairs(self.sections) do if now.name == name then still = true; break end end
            if not still then
                local r = rect(f.x, f.y + s.y, f.w, s.h)
                region = region and region:combine(r) or r
            end
        end
        if region then
            self.last_refresh = region
            UIManager:setDirty(self, function() return "ui", region end)
        end
        return
    end
    local new_bounds = self:bounds()
    local region = old_bounds and old_bounds:combine(new_bounds) or new_bounds
    self.last_refresh = region
    if old_bounds and (old_bounds.y < new_bounds.y or old_bounds.x < new_bounds.x
            or old_bounds.x + old_bounds.w > new_bounds.x + new_bounds.w) then
        -- The sheet shrank: repaint the uncovered page under it too.
        UIManager:setDirty("all", function() return "ui", region end)
    else
        UIManager:setDirty(self, function() return "ui", region end)
    end
end

-- ── Actions ──────────────────────────────────────────────────────────────
function SpeedDial:notify(message)
    self.message = message
end

function SpeedDial:changeSpeed(v)
    v = SpeedPrefs.snap(v)
    if not v or SpeedPrefs.same(v, self.speed) then return false end
    self.speed = v
    if self.on_change then self.on_change(v) end
    return true
end

-- A speed set on the dial (− +, scale, chip): a message from an earlier
-- action is cleared with it.
function SpeedDial:setSpeedFromDial(v)
    local changed = self:changeSpeed(v)
    if changed then self.message = nil end
    self:update()
    return changed
end

function SpeedDial:step(delta)
    local target = SpeedPrefs.snap(self.speed + delta)
    if delta < 0 and self.speed <= LOW + 0.001 then
        self:notify(T(_("%1 is the slowest speed."), fmt(LOW)))
        return self:update()
    elseif delta > 0 and self.speed >= HIGH - 0.001 then
        self:notify(T(_("%1 is the fastest speed."), fmt(HIGH)))
        return self:update()
    end
    self:setSpeedFromDial(target)
end

--- The speed changed elsewhere (the player's button): redraw, no on_change.
function SpeedDial:setSpeed(v)
    v = SpeedPrefs.snap(v)
    if not v or SpeedPrefs.same(v, self.speed) then return end
    self.speed = v
    self:update()
end

function SpeedDial:toggleEdit()
    self.editing = not self.editing
    self.added = nil
    self.message = nil
    self:update()
end

-- Tap order around a speed, with the wrap from the fastest to the slowest.
local function neighbours(list, v)
    for i, q in ipairs(list) do
        if SpeedPrefs.same(q, v) then
            return list[i - 1] or list[#list], list[i + 1] or list[1]
        end
    end
end

function SpeedDial:save()
    local ok, reason = SpeedPrefs.add(self.store, self.speed)
    if ok then
        self.added = self.speed
        local before, after = neighbours(self:quick(), self.speed)
        self:notify(T(_("Added %1 · the tap order is now %2 → %3 → %4"), fmt(self.speed), fmt(before),
            fmt(self.speed), fmt(after)))
    elseif reason == "duplicate" then
        self:notify(T(_("%1 is already a quick speed."), fmt(self.speed)))
    elseif reason == "full" then
        self:notify(T(_("Quick speeds are full (%1). Tap Edit and remove one first."), SpeedPrefs.MAX_COUNT))
    end
    self:update()
end

function SpeedDial:removeQuick(v)
    local ok, reason = SpeedPrefs.remove(self.store, v)
    self.added = nil
    if ok then
        self:notify(T(_("Removed %1."), fmt(v)))
    elseif reason == "minimum" then
        self:notify(_("At least two quick speeds stay."))
    end
    self:update()
end

function SpeedDial:reset()
    SpeedPrefs.reset(self.store)
    self.added = nil
    self:notify(_("Quick speeds reset to the defaults."))
    self:update()
end

-- ── Lifecycle ────────────────────────────────────────────────────────────
function SpeedDial:onShow()
    self.shown = true
    local region = self:bounds()
    UIManager:setDirty(self, function() return "ui", region end)
    return true
end

function SpeedDial:close()
    if self.closed or self.closing then return end
    self.closing = true
    UIManager:close(self)
end

function SpeedDial:onClose()
    self:close()
    return true
end

function SpeedDial:onCloseWidget()
    if self.closed then return end
    self.closed = true
    if self.rotation_tick then
        UIManager:unschedule(self.rotation_tick)
        self.rotation_tick = nil
    end
    local region = self.frame and self:bounds()
    self.shown = false
    if region then UIManager:setDirty(nil, self.close_refresh, region) end
    self:freeParts()
    local on_close = self.on_close
    self.on_close = nil
    if on_close then on_close() end
end

-- ── Rotation ─────────────────────────────────────────────────────────────
-- The sheet stays open and is laid out again for the new screen, above the
-- rebuilt player. A rotation arrives in one of two ways:
--   * the tilt sensor: UIManager sends it to the top window only, which is
--     this sheet. Nothing underneath has rotated, so the sheet passes it to
--     the window below (the player bar, which rotates the reader, the screen
--     and itself; or the reader).
--   * a broadcast (a menu, an action): every window gets it, the player bar
--     and reader included.
-- Either way the new layout waits a tick, until the player has rebuilt.
function SpeedDial:windowBelow()
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return nil end
    local below = false
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if below and not w.toast then return w end
        if w == self then below = true end
    end
end

function SpeedDial:onSetRotationMode(mode)
    if self.closed or self.closing then return false end
    if self.rotation_tick then UIManager:unschedule(self.rotation_tick) end
    self.rotation_tick = function()
        self.rotation_tick = nil
        if self.closed or self.closing then return end
        if mode ~= nil and Screen.getRotationMode and Screen:getRotationMode() ~= mode then
            local below = self:windowBelow()
            if below then
                local Event = require("ui/event")
                below:handleEvent(Event:new("SetRotationMode", mode))
            end
        end
        self:relayout()
    end
    UIManager:nextTick(self.rotation_tick)
    -- Not consumed: a broadcast goes on to the other windows either way.
    return false
end

function SpeedDial:onSetDimensions()
    if self.closed or self.closing then return end
    if self.rotation_tick then return end -- the rotation's tick lays out
    self:relayout()
end

--- Lay out for the current screen and player, and repaint what the old and
--- new frames cover: after a rotation, the old frame may have been painted
--- at its stale place.
function SpeedDial:relayout()
    if self.closed or self.closing then return end
    local old = self.frame and self:bounds()
    self:layout()
    if not self.shown then return end
    local region = self:bounds()
    if old then
        local sw, sh = Screen:getWidth(), Screen:getHeight()
        local x0, y0 = math.max(0, old.x), math.max(0, old.y)
        local x1, y1 = math.min(sw, old.x + old.w), math.min(sh, old.y + old.h)
        if x1 > x0 and y1 > y0 then region = region:combine(rect(x0, y0, x1 - x0, y1 - y0)) end
    end
    self.last_refresh = region
    UIManager:setDirty("all", function() return "ui", region end)
end

-- ── Input ────────────────────────────────────────────────────────────────
function SpeedDial:targetAt(pos)
    local min = u(44)
    for _, t in ipairs(self.targets) do
        local r = t.screen
        -- Short targets grow to the minimum touch height around what is drawn.
        local y, h = r.y, r.h
        if h < min then y = y - math.floor((min - h) / 2); h = min end
        if t.enabled and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= y and pos.y < y + h then
            return t
        end
    end
end

function SpeedDial:inside(pos)
    local b = self:bounds()
    return pos.x >= b.x and pos.x < b.x + b.w and pos.y >= b.y and pos.y < b.y + b.h
end

-- Every gesture stops at the sheet, wherever it lands: a swipe, a pan or a
-- double tap on a button must not turn the page or move the narration
-- underneath, whichever window delivered it.
function SpeedDial:onGesture(ev)
    if InputContainer.onGesture then InputContainer.onGesture(self, ev) end
    return true
end

-- Any tap is taken: outside the frame it closes the sheet.
function SpeedDial:onTapDial(_, ges)
    if self.closed or self.closing then return true end
    local pos = ges and ges.pos
    if not pos then return true end
    if not self:inside(pos) then
        self:close()
        return true
    end
    local t = self:targetAt(pos)
    if t and t.run then t.run(pos) end
    return true
end

-- Double tap stays off while the sheet is on top, but a window shown later
-- (the player bar after a rotation) can turn it back on: two quick taps on
-- − or + then step twice, on anything else they count once.
function SpeedDial:onDoubleTapDial(_, ges)
    if self.closed or self.closing then return true end
    local pos = ges and ges.pos
    if not pos then return true end
    if not self:inside(pos) then
        self:close()
        return true
    end
    local t = self:targetAt(pos)
    if t and t.run then
        t.run(pos)
        if t.repeats and not self.closed then t.run(pos) end
    end
    return true
end

-- A hold on − or + steps by 0.1; any other hold is taken and does nothing
-- (outside the frame too: the player and page underneath wait until the
-- sheet closes, as for taps).
function SpeedDial:onHoldDial(_, ges)
    if self.closed or self.closing then return true end
    local pos = ges and ges.pos
    if not pos or not self:inside(pos) then return true end
    local t = self:targetAt(pos)
    if t and t.hold then t.hold() end
    return true
end

-- ── Painting ─────────────────────────────────────────────────────────────
local function del(bb, x, y, size, p)
    fillRound(bb, x, y, size, size, p.ink, math.floor(size / 2))
    -- A white × from short diagonal strokes.
    local arm = math.floor(size * 0.28)
    local thick = math.max(1, math.floor(size / 9))
    local cx, cy = x + math.floor(size / 2), y + math.floor(size / 2)
    for i = -arm, arm do
        fill(bb, cx + i - math.floor(thick / 2), cy + i - math.floor(thick / 2), thick + 1, thick + 1, p.white)
        fill(bb, cx + i - math.floor(thick / 2), cy - i - math.floor(thick / 2), thick + 1, thick + 1, p.white)
    end
end

-- The design's dashed ring around a just-added chip: walk the middle of a
-- pill outline (straight runs and half circles) and paint every other dash
-- back to paper. The ring sits on paper, outside the chip.
local function dashGaps(bb, x, y, w, h, r, bw, paper)
    r = math.min(r, math.floor(h / 2))
    local m = bw / 2
    local rr = r - m
    local run = w - 2 * r
    local arc = math.pi * rr
    local total = 2 * run + 2 * arc
    local dash = math.max(4, bw * 3)
    local size = bw + 2
    local function point(s)
        if s < run then return x + r + s, y + m end
        s = s - run
        if s < arc then
            local a = -math.pi / 2 + s / rr
            return x + w - r + rr * math.cos(a), y + r + rr * math.sin(a)
        end
        s = s - arc
        if s < run then return x + w - r - s, y + h - m end
        s = s - run
        local a = math.pi / 2 + s / rr
        return x + r + rr * math.cos(a), y + r + rr * math.sin(a)
    end
    for s = 0, total - 1 do
        if math.floor(s / dash) % 2 == 1 then
            local px, py = point(s)
            fill(bb, math.floor(px - size / 2 + 0.5), math.floor(py - size / 2 + 0.5), size, size, paper)
        end
    end
end

function SpeedDial:paintTo(bb, x, y)
    local p = self.p
    local f = self.frame
    local fx, fy = f.x + x, f.y + y
    local radius = u(11)
    fillRound(bb, fx, fy + u(2), f.w, f.h, p.shadow, radius)
    fillRound(bb, fx, fy, f.w, f.h, p.paper, radius)
    outline(bb, fx, fy, f.w, f.h, self.border, p.edge, radius)
    for _, part in ipairs(self.parts) do
        local px, py = fx + part.x, fy + part.y
        if part.widget then
            part.widget:paintTo(bb, px, py)
        elseif part.kind == "rect" then
            fill(bb, px, py, part.w, part.h, part.color)
        elseif part.kind == "round" then
            fillRound(bb, px, py, part.w, part.h, part.fill, part.r)
            if part.line then outline(bb, px, py, part.w, part.h, part.bw, part.line, part.r) end
        elseif part.kind == "outline" then
            outline(bb, px, py, part.w, part.h, part.bw, part.line, part.r)
            if part.dashed then dashGaps(bb, px, py, part.w, part.h, part.r, part.bw, p.paper) end
        elseif part.kind == "del" then
            del(bb, px, py, part.w, p)
        end
    end
    self.painted = self:bounds()
end


return SpeedDial
