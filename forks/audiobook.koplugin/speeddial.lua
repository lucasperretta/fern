--[[--
Playback speed: a short floating sheet above the narration player.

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
                                        -- minified player's top edge)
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
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template
local Screen = Device.screen

-- Stock TextWidget blits glyphs with colorblitFrom, which turns a color into
-- its gray equivalent: the accent "Quick speeds" and "Edit" came out gray.
-- On a color screen, colored text is blitted as RGB32, as the panel does
-- (patches/KoboMenuPanel.lua). At night without "Keep palette hues" the text
-- keeps the stock gray path, as at baseline and as the Home sheets paint it
-- (2-kobo-home-sheets.lua M.palette): the inversion would turn colored text
-- pink. Set by palette() at each build.
local text_gray = false
if type(TextWidget.extend) == "function" then
    local RenderText -- loaded on the first colored paint
    local StockText = TextWidget
    TextWidget = StockText:extend{}
    function TextWidget:paintTo(bb, x, y)
        if text_gray or not BB.isColor8 or BB.isColor8(self.fgcolor) or not self.use_xtext
                or not (Screen.isColorEnabled and Screen:isColorEnabled()) or not bb.colorblitFromRGB32 then
            return StockText.paintTo(self, bb, x, y)
        end
        RenderText = RenderText or require("ui/rendertext")
        self:updateSize()
        if self._is_empty then return end
        if not self._xshaping then
            self._xshaping = self._xtext:shapeLine(self._shape_start, self._shape_end,
                self._shape_idx_to_substitute_with_ellipsis)
        end
        local text_width = bb:getWidth() - x
        if self.max_width and self.max_width < text_width then text_width = self.max_width end
        local pen_x, baseline = 0, self.forced_baseline or self._baseline_h
        for _, xglyph in ipairs(self._xshaping) do
            if pen_x >= text_width then break end
            local glyph_face = self.face.getFallbackFont(xglyph.font_num)
            local glyph = RenderText:getGlyphByIndex(glyph_face, xglyph.glyph, self.bold)
            bb:colorblitFromRGB32(glyph.bb, x + pen_x + glyph.l + xglyph.x_offset,
                y + baseline - glyph.t - xglyph.y_offset, 0, 0,
                glyph.bb:getWidth(), glyph.bb:getHeight(), self.fgcolor)
            pen_x = pen_x + xglyph.x_advance
        end
    end
end

-- The panel's medium weight (Noto ships Regular and Bold only).
local MEDIUM = Font.FORCE_SYNTHETIZED_BOLD or true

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

-- A line at the reader and Home sheets' weight: n units of their 500-unit
-- base (KoboActionSheet.lua u), so the dial's outline and header rule are as
-- heavy as every other sheet's (4 px and 3 px at 1264 px).
local function sheet_line(n)
    return math.max(1, math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5))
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

-- WCAG contrast ratio of two sRGB triples (as in headphonedialog.lua).
local function contrast(a, b)
    local function lum(c)
        local v = {}
        for i = 1, 3 do
            local x = c[i] / 255
            v[i] = x <= 0.03928 and x / 12.92 or ((x + 0.055) / 1.055) ^ 2.4
        end
        return 0.2126 * v[1] + 0.7152 * v[2] + 0.0722 * v[3]
    end
    local la, lb = lum(a), lum(b)
    if la < lb then la, lb = lb, la end
    return (la + 0.05) / (lb + 0.05)
end

-- The default look of a fresh install (KoboThemeLoad.lua's fallback).
local DEFAULT_TOKENS = {
    accent = 0x3c6252, icon = 0x3c6252, label = 0x3c6252, rail_glyph = 0x243f32, tint = 0xe1eadc,
    card = 0xf2f3e9, card_line = 0xa8b19f, step = 0xf3f4eb, step_line = 0x9ca793, paper = 0xfffdf6,
    edge = 0x31382f, head_line = 0x8e9486,
}

local function palette()
    rgb = Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    local Theme = theme()
    local ok, t = false, nil
    if Theme and Theme.resolved then ok, t = pcall(Theme.resolved) end
    if not ok or type(t) ~= "table" then t = {} end
    text_gray = Screen.night_mode == true and not t.hues
    local function show(c)
        if rgb and Theme and Theme.display then
            local shown_ok, shown = pcall(Theme.display, c)
            if shown_ok and type(shown) == "table" then return shown end
        end
        return c
    end
    local raw = {}
    for name, hex in pairs(DEFAULT_TOKENS) do
        local c = t[name]
        if type(c) ~= "table" then c = triple(hex) end
        raw[name] = show(c)
    end
    -- The primary fill: the theme's one rule (KoboTheme.lua Theme.primaryFill,
    -- shared with the Speed page and the picker, which also holds 5:1 as
    -- painted at night with "Keep palette hues"). Without Fern's theme, the
    -- same day rule here: the accent mixed toward ink in 5 % steps until white
    -- text on it reaches 5:1. Fills darken only for that contrast.
    do
        local accent = type(t.accent) == "table" and t.accent or triple(DEFAULT_TOKENS.accent)
        local c
        if Theme and type(Theme.primaryFill) == "function" then
            local fill_ok, got = pcall(Theme.primaryFill, accent)
            if fill_ok and type(got) == "table" and #got == 3 then c = got end
        end
        if not c then
            local step = 0
            c = accent
            while step < 20 and contrast(triple(0xffffff), c) < 5 do
                step = step + 1
                c = mix(accent, triple(0x252a24), 1 - step * 0.05)
            end
        end
        raw.primary = show(c)
    end
    raw.ink = triple(0x252a24)
    raw.muted = triple(0x525849)
    -- Outline and header rule: the shared sheet tokens (above). The shadow
    -- stays the sheets' fixed one.
    raw.shadow = triple(0xc9cbc2)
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

-- A white glyph through the theme's tinting, as the Speed page draws its
-- badge ×; nil without Fern's theme (the drawn fallback is used).
local function whiteIcon(name, size)
    local Theme = theme()
    if not (Theme and Theme.tintedIcon and Theme.WHITE) then return nil end
    for _, dir in ipairs(iconDirs()) do
        local file = dir .. "ink/" .. name .. ".svg"
        if exists(file) then
            local ok, widget = pcall(Theme.tintedIcon, file, size, Theme.WHITE)
            if ok and widget then return widget end
        end
    end
end

-- ── Press feedback ───────────────────────────────────────────────────────
-- The shared press (patches/KoboPressFeedback.lua) when Fern's patches are
-- installed, beside the theme; else no press, as before. Its own zone,
-- "dial", is tinted only when the press tint is set to "everywhere"
-- (KoboTheme.lua Theme.pressScope), so by default the dial presses in the
-- neutral gray: the sage press trial is not extended to it.
local Press
local function pressModule()
    if Press ~= nil then return Press or nil end
    Press = false
    local Theme = theme()
    if Theme and type(Theme.resolved) == "function" then
        local dir = (debug.getinfo(Theme.resolved, "S").source or ""):match("^@(.*/)")
        if dir and exists(dir .. "KoboPressFeedback.lua") then
            local ok, mod = pcall(dofile, dir .. "KoboPressFeedback.lua")
            if ok and type(mod) == "table" and mod.attach and mod.paint then
                mod.zone = "dial"
                Press = mod
            end
        end
    end
    return Press or nil
end

-- The shared rounded press (KoboPressFeedback.paintRounded), else a box.
local function tintRounded(bb, x, y, w, h, r)
    if r and r > 0 and Press.paintRounded then return Press.paintRounded(bb, x, y, w, h, r) end
    Press.paint(bb, x, y, w, h)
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
    -- A page press closes the dial; pagebuttons.lua then swallows that
    -- press's repeats and release, so a hold doesn't also turn the page or
    -- step the volume.
    claims_page_release = true,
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
    self.parts, self.targets, self.sections = {}, {}, {}
    -- The whole screen, read at match time so it follows a rotation.
    local function full() return rect(0, 0, Screen:getWidth(), Screen:getHeight()) end
    self.ges_events = {
        TapDial = { GestureRange:new{ ges = "tap", range = full } },
        DoubleTapDial = { GestureRange:new{ ges = "double_tap", range = full } },
        HoldDial = { GestureRange:new{ ges = "hold", range = full } },
    }
    if Device:hasKeys() then
        -- The page buttons close the sheet too (R18: never a dead key); the
        -- next press reaches the player again.
        local group = Device.input.group
        self.key_events = { Close = { { group.Back }, { group.PgFwd }, { group.PgBack } } }
    end
    self:layout()
    -- The shared press on − +, chips, Edit, the buttons and ×: drawn and
    -- cleared with "ui" on the control's own area. The scale has none.
    if pressModule() then
        Press.attach(self, self, function(dial, pos)
            if dial.closed or dial.closing or not dial.shown or not dial.painted or not pos then return end
            local t = dial:targetAt(pos)
            if t and t.tint_screen then return t, t.tint_screen:copy() end
        end)
    end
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
-- must stay above at the bottom (the bottom player or the minified player).
local function statusBarHeight()
    local chrome = package.loaded.kobo_reader_chrome
    local bar = chrome and chrome.StatusBar
    if bar and bar.height then
        local ok, h = pcall(bar.height)
        if ok and type(h) == "number" then return h end
    end
    return math.floor(39 * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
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
    -- About 10 mm, as the picker's and the status popups' ×: 52 units.
    local close = u(52)
    local x = self.pad
    local lead = icon("speed", glyph, "green")
    local title_x = x + (lead and glyph + u(10) or 0)
    local title = TextWidget:new{ text = _("Playback speed"), face = face(u(25), "NotoSerif-Bold.ttf"),
        fgcolor = p.ink, max_width = self.inner_w - (title_x - x) - u(44) }
    local th = title:getSize().h
    local line_h = math.max(th, u(32))
    y = y + u(15)
    self:put(lead, x, y + math.floor((line_h - glyph) / 2))
    self:put(title, title_x, y + math.floor((line_h - th) / 2))
    local close_x = self.width - self.pad - close + u(14)
    local close_y = y + math.floor((line_h - close) / 2)
    local x_glyph = u(21)
    local gx, gy = close_x + math.floor((close - x_glyph) / 2), close_y + math.floor((close - x_glyph) / 2)
    self:put(icon("x", x_glyph, "ink"), gx, gy)
    -- The press shows as the panel's chip (the gallery's 28×32 rounded button
    -- chip, radius 4, KoboMenuPanel.lua IconButtonArea), centered on the
    -- glyph. The dial shares the panel's 568-unit base, so the two chips are
    -- the same physical size. The hit area stays the whole 52 units.
    local chip_w, chip_h = u(28), u(32)
    self:target("close", close_x, close_y, close, close, function() self:close() end,
        { tint = { x = gx + math.floor((x_glyph - chip_w) / 2), y = gy - math.floor((chip_h - x_glyph) / 2),
            w = chip_w, h = chip_h, r = u(4) } })
    y = y + line_h + u(11)
    -- Full width inside the outline, at the sheets' weight. The extra pixels
    -- come out of the gap above, so nothing below moves.
    local rule, base = math.max(sheet_line(1), line_w(1)), line_w(1)
    self:shape{ kind = "rect", x = self.border, y = y + base - rule, w = self.width - 2 * self.border, h = rule,
        color = p.head_line }
    return y + base
end

--- "25 min left · 29 min at 1×": the speed is the large
--- value right above, so the line doesn't repeat it (SM1). `func(speed)`
--- returns seconds and what they cover ("chapter" or "book"); nil (no line)
--- when it knows neither. Shared with the panel's Playback speed page.
function SpeedDial.timeLeftLine(speed, func)
    if not func then return nil end
    local ok, seconds, scope = pcall(func, speed)
    if not ok or type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 then return nil end
    if scope ~= "chapter" and scope ~= "book" then return nil end
    local text = T(_("%1 left"), duration(seconds))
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
    -- Under each button, only at an end stop: the disabled button says why
    -- ("min" / "max"). The line's height is kept at every speed, so the
    -- buttons never move.
    for i, stop in ipairs({ at_low and _("min"), at_high and _("max") }) do
        local label = TextWidget:new{ text = stop or _("min"), face = face(u(11)), fgcolor = p.muted }
        label_h = label:getSize().h
        if stop then labels[i] = label else label:free() end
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
        if labels[i] then
            local lw = labels[i]:getSize().w
            self:put(labels[i], bx + math.floor((size - lw) / 2), cy + size + u(1))
        end
        local direction = spec[2]
        self:target(spec[1], bx - u(6), cy - u(6), size + u(12), size + u(12) + label_h,
            function() self:step(direction * STEP) end,
            { hold = function() self:step(direction * SpeedDial.HOLD_STEP) end, round = true, repeats = true,
                tint = { x = bx, y = cy, w = size, h = size, r = math.floor(size / 2) } })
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
        if major then
            local label = TextWidget:new{ text = fmt(LOW + i * STEP), face = face(22 * k),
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
    local quick = self:quick()
    y = self:quickHead(y)
    local y1 = y
    y = y + u(2)
    -- The chips share the row with Edit / Done.
    local h = u(42)
    local gap = u(8)
    local edit = TextWidget:new{ text = self.editing and _("Done") or _("Edit"), face = face(u(14)), bold = MEDIUM,
        fgcolor = p.label }
    local edit_w = edit:getSize().w + 2 * u(8.5)
    local n = #quick
    local chip_w = math.floor((self.inner_w - edit_w - gap * n) / n)
    local removable = self.editing and n > SpeedPrefs.MIN_COUNT
    -- One type size for every chip, as on the panel's Speed page: the widest
    -- label decides, clear of the pill's rounded ends.
    local chip_px
    for _, px in ipairs({ 15.5, 14, 12.5, 11 }) do
        chip_px = px
        local widest = 0
        for _, q in ipairs(quick) do
            local probe = TextWidget:new{ text = fmt(q), face = face(u(px)), bold = MEDIUM }
            widest = math.max(widest, probe:getSize().w)
            probe:free()
        end
        if widest <= chip_w - 2 * u(5) then break end
    end
    for i, q in ipairs(quick) do
        local x = self.pad + (i - 1) * (chip_w + gap)
        local on = SpeedPrefs.same(q, self.speed)
        self:shape{ kind = "round", x = x, y = y, w = chip_w, h = h, r = math.floor(h / 2),
            fill = on and p.tint or p.step, line = on and p.accent or p.step_line, bw = on and line_w(2) or line_w(1) }
        local text = TextWidget:new{ text = fmt(q), face = face(u(chip_px)), bold = MEDIUM,
            fgcolor = on and p.rail_glyph or p.ink }
        local s = text:getSize()
        self:put(text, x + math.floor((chip_w - s.w) / 2), y + math.floor((h - s.h) / 2))
        if removable then
            -- The Speed page's badge: an 18-unit ink disc 4 units past the
            -- chip's end and 6 above it, holding the white 11-unit × glyph.
            local d = u(18)
            local bx, by = x + chip_w - d + u(4), y - u(6)
            local cross = whiteIcon("x", u(11))
            if cross then
                self:shape{ kind = "round", x = bx, y = by, w = d, h = d, r = math.floor(d / 2), fill = p.ink }
                local cs = cross:getSize()
                self:put(cross, bx + math.floor((d - cs.w) / 2), by + math.floor((d - cs.h) / 2))
            else
                self:shape{ kind = "del", x = bx, y = by, w = d, h = d }
            end
        end
        local value = q
        if self.editing then
            -- At the least the list keeps, a chip has no mark and no press:
            -- nothing to remove, as on the panel's Speed page.
            if removable then
                self:target("chip:" .. fmt(q), x, y, chip_w, h, function() self:removeQuick(value) end,
                    { round = true, tint = { x = x, y = y, w = chip_w, h = h, r = math.floor(h / 2) } })
            end
        else
            self:target("chip:" .. fmt(q), x, y, chip_w, h, function() self:setSpeedFromDial(value) end,
                { round = true, tint = { x = x, y = y, w = chip_w, h = h, r = math.floor(h / 2) } })
        end
    end
    local ex = self.pad + self.inner_w - edit_w
    local es = edit:getSize()
    self:put(edit, ex + math.floor((edit_w - es.w) / 2), y + math.floor((h - es.h) / 2))
    self:target("edit", ex, y, edit_w, h, function() self:toggleEdit() end,
        { tint = { x = ex, y = y, w = edit_w, h = h, r = u(4) } })
    y = y + h
    self:section("chips", y1, y, table.concat({ table.concat(quick, ","), fmt(self.speed), tostring(self.editing) },
        "|"))
    return y
end

-- "Quick speeds", and on the same line, at its right, the list's actions as
-- text buttons in the Edit's accent: "+ Add 1.15×" (normal), "↻ Reset to
-- defaults" and "+ Add 1.15×" (editing). At a speed already in the list,
-- Add is not drawn: its chip is selected and says it (R17). A full list
-- says why Add is off. No band of its own below the chips, so nothing is
-- left empty and the sheet keeps one height in every state (U5).
function SpeedDial:quickHead(y)
    local p = self.p
    local y0 = y
    local h = u(44)
    y = y + u(4)
    local label = TextWidget:new{ text = _("Quick speeds"), face = face(u(12)), bold = true,
        fgcolor = p.label, max_width = math.floor(self.inner_w * 0.30) }
    local ls = label:getSize()
    local quick = self:quick()
    local dup = SpeedPrefs.contains(self.store, self.speed)
    local full = #quick >= SpeedPrefs.MAX_COUNT
    -- One wording in both modes: "Add 1.15×", or why it is off.
    local add_text = full and _("Quick speeds are full") or T(_("Add %1"), fmt(self.speed))
    local specs = {}
    if self.editing then
        specs[#specs + 1] = { id = "reset", text = _("Reset to defaults"), glyph = "refresh",
            run = function() self:reset() end, enabled = not SpeedPrefs.isDefault(self.store) }
    end
    specs[#specs + 1] = { id = "save", plus = true, primary = self.editing, enabled = not (dup or full),
        text = add_text, run = function() self:save() end, hidden = dup }
    local glyph_size, gap, pad = u(14), u(6), u(8)
    local shown = 0
    for _, spec in ipairs(specs) do if not spec.hidden then shown = shown + 1 end end
    local room = self.inner_w - ls.w - shown * gap
    local x = self.pad + self.inner_w
    local signature = {}
    for i = #specs, 1, -1 do
        local spec = specs[i]
        if spec.hidden then
            signature[#signature + 1] = spec.id .. ":hidden"
        else
            local on = spec.enabled
            local ink = on and p.label or p.off_ink
            local text = TextWidget:new{ text = spec.text, face = face(u(14)), bold = MEDIUM, fgcolor = ink,
                max_width = math.max(1, math.floor(room / shown) - glyph_size - u(4) - 2 * pad) }
            local ts = text:getSize()
            local w = ts.w + glyph_size + u(4) + 2 * pad
            x = x - w
            self:shape{ kind = "round", x = x, y = y0 + u(4), w = w, h = h - u(8), r = u(4),
                fill = p.white, line = p.button_line, bw = math.max(1, u(1)) }
            local gx = x + pad
            local cy = y0 + math.floor(h / 2)
            local glyph = spec.glyph and icon(spec.glyph, glyph_size, on and "green" or "muted")
            if glyph then
                self:put(glyph, gx, cy - math.floor(glyph_size / 2))
            elseif spec.plus then
                local thick = math.max(2, u(1.8))
                local bar = math.floor(glyph_size * 0.7)
                local cx = gx + math.floor(glyph_size / 2)
                self:shape{ kind = "rect", x = cx - math.floor(bar / 2), y = cy - math.floor(thick / 2), w = bar,
                    h = thick, color = ink }
                self:shape{ kind = "rect", x = cx - math.floor(thick / 2), y = cy - math.floor(bar / 2), w = thick,
                    h = bar, color = ink }
            end
            self:put(text, gx + glyph_size + u(4), cy - math.floor(ts.h / 2))
            -- An off button keeps its target (its run does nothing then) but
            -- shows no press.
            self:target(spec.id, x, y0, w, h, spec.run,
                { tint = on and { x = x, y = y0 + u(4), w = w, h = h - u(8), r = u(4) } or nil })
            signature[#signature + 1] = spec.id .. ":" .. spec.text .. ":" .. tostring(on)
            x = x - gap
        end
    end
    self:put(label, self.pad, y0 + math.floor((h - ls.h) / 2))
    y = y0 + h
    self:section("count", y0, y, table.concat(signature, "|"))
    return y
end

-- No hint and no messages (R17, R18): the value, the chips and the Add on
-- the "Quick speeds" line show every result; an Add that can't act says why.
function SpeedDial:build()
    self:freeParts()
    self.p = palette()
    local sw = Screen:getWidth()
    self.width = math.min(sw - 2 * u(8), math.floor(sw * 0.94 + 0.5), u(534))
    self.pad = u(23)
    self.inner_w = self.width - 2 * self.pad
    -- The sheets' outline weight (KoboActionSheet.lua: 1.5 of its units);
    -- never thinner than the dial's own 1.5 units.
    self.border = math.max(sheet_line(1.5), line_w(1.5))
    local y = self:header(0)
    self:section("header", 0, y, "")
    y = self:readout(y)
    y = self:scale(y)
    y = self:chips(y)
    return y + u(22)
end

-- Lay out and place the frame above `bottom`, centered across. Its height
-- never changes while it is open (only edit mode's buttons change).
function SpeedDial:layout()
    local top, bottom = self:limits()
    local h = self:build()
    self.height = h
    local x = math.floor((Screen:getWidth() - self.width) / 2)
    local y = math.max(top, bottom - h)
    self.frame = rect(x, y, self.width, h)
    self.dimen = self.frame
    for _, t in ipairs(self.targets) do
        t.screen = rect(x + t.x, y + t.y, t.w, t.h)
        local tint = t.tint
        if tint then t.tint_screen = rect(x + tint.x, y + tint.y, tint.w, tint.h) end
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
function SpeedDial:changeSpeed(v)
    v = SpeedPrefs.snap(v)
    if not v or SpeedPrefs.same(v, self.speed) then return false end
    self.speed = v
    if self.on_change then self.on_change(v) end
    return true
end

-- A speed set on the dial (− +, scale, chip).
function SpeedDial:setSpeedFromDial(v)
    local changed = self:changeSpeed(v)
    self:update()
    return changed
end

function SpeedDial:step(delta)
    -- At an end stop the button is drawn off with "min" / "max" under it.
    if (delta < 0 and self.speed <= LOW + 0.001) or (delta > 0 and self.speed >= HIGH - 0.001) then return end
    self:setSpeedFromDial(SpeedPrefs.snap(self.speed + delta))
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
    self:update()
end

-- No message after a change: the chip appearing or leaving, and the Add
-- button turning off, are the answer (Decision: no message after adding a
-- speed). Remove and Reset act at once, then offer Fern's shared Undo
-- (patches/KoboUndo.lua) when it is installed; without it they just act.
function SpeedDial:save()
    SpeedPrefs.add(self.store, self.speed)
    self:update()
end

--- The shared Undo for a change to the quick speeds: puts `before` back and
--- redraws the dial if it is still open. Above the dial, so it covers no
--- chip. No-op without Fern's Undo.
function SpeedDial:offerUndo(text, before)
    local Undo = package.loaded.kobo_undo
    if not (Undo and Undo.show) then return end
    local store = self.store
    Undo.show{
        text = text,
        above = self.frame and self.frame.y or nil,
        undo = function()
            SpeedPrefs.restore(store, before)
            if not self.closed then self:update() end
        end,
    }
end

function SpeedDial:removeQuick(v)
    local before = SpeedPrefs.list(self.store)
    if not SpeedPrefs.remove(self.store, v) then return end
    self:update()
    self:offerUndo(_("Speed removed"), before)
end

function SpeedDial:reset()
    if SpeedPrefs.isDefault(self.store) then return end
    local before = SpeedPrefs.list(self.store)
    SpeedPrefs.reset(self.store)
    self:update()
    self:offerUndo(_("Speeds reset"), before)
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
    -- A white × from short diagonal strokes, about the 1.7-stroke 11-unit
    -- glyph the Speed page uses (only without Fern's theme).
    local arm = math.floor(size * 0.15 + 0.5)
    local thick = math.max(1, math.floor(size / 24 + 0.5))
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
    -- The pressed control's rounded tint, as on the reader sheets.
    if Press then
        for _, t in ipairs(self.targets) do
            local s = t.tint_screen
            if s and Press.isDown(self, t) then tintRounded(bb, s.x + x, s.y + y, s.w, s.h, t.tint.r) end
        end
    end
    self.painted = self:bounds()
end


return SpeedDial
