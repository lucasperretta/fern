--[[--
Choose headphones: one opaque rounded dialog over the reading page.

Renders the state of a headphonepicker.lua controller in the approved Kobo
redesign language (docs/menu-redesign/headphones.html): serif heading with a
headphone glyph and ×, a short lead, device rows under their names, a
secondary Scan action, and one- or two-button footers.

Colors follow the shared theme (Settings › Theme & colors) when Fern loaded
it, as the Playback speed sheet does; else the default look. Taps show Fern's shared
press (KoboPressFeedback) when the patches are installed.

Refresh rules: every repaint is a regional "ui" update of the dialog bounds
(the union of old and new bounds when the height changes). Closing over the
reading page is a regional "flashui", as the reader sheets close. There are
no timers, animations or polling in the view.

@module headphonedialog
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

local icon_dir = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "icons/kobo-menu/"
-- The name shown for a device (a Fern nickname or its own name): btnames.lua.
local BtNames = dofile((debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "btnames.lua")

-- ── Palette ──────────────────────────────────────────────────────────────
-- The shared theme's tokens (patches/KoboTheme.lua) when Fern loaded it, else
-- the default look; the neutrals are the menu panel's constants.
local rgb = false
local function color(r, g, b)
    if rgb then return BB.ColorRGB32(r, g, b, 0xFF) end
    return BB.Color8(math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5))
end

local function theme()
    return package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
end

local function triple(hex)
    return { math.floor(hex / 0x10000) % 0x100, math.floor(hex / 0x100) % 0x100, hex % 0x100 }
end

-- The default look of a fresh install (KoboThemeLoad.lua's fallback).
local DEFAULT_TOKENS = {
    paper = 0xfffdf6, accent = 0x3c6252, icon = 0x3c6252, rail_glyph = 0x243f32, step = 0xf3f4eb,
    step_line = 0x9ca793, edge = 0x31382f, head_line = 0x8e9486, row_line = 0xc7cabd,
}

local INK, WHITE = { 0x25, 0x2A, 0x24 }, { 0xFF, 0xFF, 0xFF }

local function luma(c)
    return 0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3]
end

local function mix(a, b, f)
    return { math.floor(a[1] + (b[1] - a[1]) * f + 0.5), math.floor(a[2] + (b[2] - a[2]) * f + 0.5),
        math.floor(a[3] + (b[3] - a[3]) * f + 0.5) }
end

-- WCAG contrast ratio of two sRGB triples.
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

local palette
local function colors()
    rgb = Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    local Theme = theme()
    local ok, t = false, nil
    if Theme and Theme.resolved then ok, t = pcall(Theme.resolved) end
    if not ok or type(t) ~= "table" then t = {} end
    local function show(c)
        if rgb and Theme and Theme.display then
            local shown_ok, shown = pcall(Theme.display, c)
            if shown_ok and type(shown) == "table" then c = shown end
        end
        return color(c[1], c[2], c[3])
    end
    local function raw(name)
        return type(t[name]) == "table" and t[name] or triple(DEFAULT_TOKENS[name])
    end
    local function token(name) return show(raw(name)) end
    -- A line token no lighter than the picker's own line before the theme
    -- (luma `max`): mixed toward ink in 5 % steps until it is that dark.
    local function atMost(name, max)
        local c, step = raw(name), 0
        while step < 20 and luma(c) > max do
            step = step + 1
            c = mix(raw(name), INK, step * 0.05)
        end
        return show(c)
    end
    -- The primary fill: the theme's one rule (KoboTheme.lua Theme.primaryFill,
    -- shared with the Playback speed sheet and the Speed page; it also holds 5:1 as
    -- painted at night with "Keep palette hues"). Without Fern's theme, the
    -- same day rule here: the accent mixed toward ink until white text on it
    -- has 5:1 (the default pine already does, about 6.9:1).
    local function primaryFill()
        if Theme and type(Theme.primaryFill) == "function" then
            local fill_ok, got = pcall(Theme.primaryFill, raw("accent"))
            if fill_ok and type(got) == "table" and #got == 3 then return show(got) end
        end
        local c, step = raw("accent"), 0
        while step < 20 and contrast(WHITE, c) < 5 do
            step = step + 1
            c = mix(raw("accent"), INK, step * 0.05)
        end
        return show(c)
    end
    palette = {
        paper = token("paper"),
        green = token("accent"),
        primary = primaryFill(),
        ink = color(0x25, 0x2A, 0x24),
        muted = color(0x52, 0x58, 0x49),
        edge = token("edge"),
        head_line = token("head_line"),
        -- Never lighter than before the theme: #C6C6BB (luma 197).
        rows_top = atMost("row_line", 197),
        row_line = token("row_line"),
        -- Scan: the panel's stepper fill and line, with the dark accent.
        scan_fill = token("step"),
        -- Never lighter than the old scan outline #91A18B (luma 154).
        scan_line = atMost("step_line", 154),
        scan_ink = token("rail_glyph"),
        button_fill = color(0xFF, 0xFF, 0xFF),
        button_line = color(0x77, 0x76, 0x6C),
        white = color(0xFF, 0xFF, 0xFF),
        disabled = color(0x99, 0x99, 0x99),
    }
    return palette
end

-- ── Press feedback ───────────────────────────────────────────────────────
-- The shared press (patches/KoboPressFeedback.lua, the sheets' zone) when
-- Fern's patches are installed, beside the theme; else no press, as before.
local Press
local function pressModule()
    if Press ~= nil then return Press or nil end
    Press = false
    local Theme = theme()
    if Theme and type(Theme.resolved) == "function" then
        local dir = (debug.getinfo(Theme.resolved, "S").source or ""):match("^@(.*/)")
        local file = dir and dir .. "KoboPressFeedback.lua"
        local f = file and io.open(file, "rb")
        if f then
            f:close()
            local ok, mod = pcall(dofile, file)
            if ok and type(mod) == "table" and mod.attach and mod.paint then
                -- Its own zone: the theme tints only the panel, sheet and
                -- popup zones under "menus", so the picker presses in the
                -- neutral gray unless the colors apply everywhere (the sage
                -- press tint stays a trial, Decision 10).
                mod.zone = "picker"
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

local function fill(bb, x, y, w, h, c)
    if rgb then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
end

local function fillRound(bb, x, y, w, h, c, r)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, c, r) else bb:paintRoundedRect(x, y, w, h, c, r) end
end

local function outline(bb, x, y, w, h, bw, c, r)
    if rgb then bb:paintBorderRGB32(x, y, w, h, bw, c, r) else bb:paintBorder(x, y, w, h, bw, c, r) end
end

-- Design units are CSS pixels of the approved 560 px wide preview screen.
local function scale()
    return math.min(Screen:getWidth(), Screen:getHeight()) / 560
end

local function u(n)
    return math.floor(n * scale() + 0.5)
end

-- A line at the reader and Home sheets' weight: n units of their 500-unit
-- base (KoboActionSheet.lua u), as the Playback speed sheet's sheet_line, so the
-- picker's outline and header rule are as heavy as every sheet's (4 px and
-- 3 px at 1264 px).
local function sheet_line(n)
    return math.max(1, math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5))
end

-- Minimum touch target: 44 CSS px at the 568 px panel preview scale.
local function touch()
    return math.floor(44 * math.min(Screen:getWidth(), Screen:getHeight()) / 568 + 0.5)
end

local function fontSize(px)
    local font_scale = Screen:scaleBySize(100) / 100
    return math.max(8, math.floor(px / font_scale + 0.5))
end

local function face(px)
    return Font:getFace("cfont", fontSize(px))
end

-- Serif heading in real bold. Returns the face and the TextWidget bold flag.
-- KOReader promotes a regular face to its bold file by bare file name only,
-- so a path to the Regular file would get a lighter, narrower synthesized
-- bold. Load the bundled Bold file itself (fonts/noto/, no font list scan);
-- if the path moves, the bare Regular name is found and promoted as before.
local function headingFace(px)
    local size = fontSize(px)
    local bold = Font:getFace("noto/NotoSerif-Bold.ttf", size)
    if bold then return bold, false end
    return Font:getFace("NotoSerif-Regular.ttf", size) or Font:getFace("cfont", size), true
end

-- Green glyphs take the theme's accent (painted from their own shape) unless
-- the generated green set is that exact color.
local function icon(name, size, tone)
    tone = tone or "green"
    local file = icon_dir .. tone .. "/" .. name .. ".svg"
    local Theme = theme()
    if tone == "green" and Theme and Theme.iconTone and Theme.tintedIcon then
        local ok, _set, tint = pcall(Theme.iconTone, "green")
        if ok and tint then
            if not rgb and Theme.luma then local l = Theme.luma(tint); tint = { l, l, l } end
            local got, widget = pcall(Theme.tintedIcon, file, size, tint)
            if got and widget then return widget end
        elseif ok and _set == "ink" then
            -- An accent switched off (or night without kept hues): ink glyphs.
            local ink_tint = { 0x25, 0x2A, 0x24 }
            local got, widget = pcall(Theme.tintedIcon, file, size, ink_tint)
            if got and widget then return widget end
        end
    end
    return IconWidget:new{ file = file, width = size, height = size, alpha = true }
end

-- The reader's top status bar (patches/kobo-status-bar.lua): 39 units of a
-- 420-unit short side. The dialog always stays below it, in both orientations.
local function statusBarHeight()
    local chrome = package.loaded.kobo_reader_chrome
    local bar = chrome and chrome.StatusBar
    if bar and bar.height then return bar.height() end
    return math.floor(39 * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
end

-- A plain dismissal (×, Back, Close) over the reading page flashes its own
-- region, as the reader sheets do. Everything else stays "ui": over Home or
-- the top panel, and when the picker closes itself (a connection made, a
-- newer request), since playback or the next widget repaints right after.
local function closeRefresh(reason)
    if reason ~= nil and reason ~= "cancel" then return "ui" end
    -- With Fern's patches loaded, ask the popups' own rule (KoboPopup.overReader),
    -- so both close the same way; the copy below serves without them.
    local rules = package.loaded.kobo_popup_rules
    if type(rules) == "table" and type(rules.overReader) == "function" then
        return rules.overReader() and "flashui" or "ui"
    end
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = type(ReaderUI) == "table" and ReaderUI.instance
    return ui and not ui._kobo_panel and "flashui" or "ui"
end

-- Vertical band the dialog may occupy: below the status bar, above a bottom margin.
local function band()
    local screen_h = Screen:getHeight()
    local top = statusBarHeight() + u(8)
    local bottom = screen_h - math.max(u(8), math.floor(screen_h * 0.06))
    return top, bottom
end

local function bottomInset(width)
    return math.max(u(14), math.floor(width * 0.03))
end

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function deviceName(dev)
    if not dev then return "" end
    return BtNames.display(dev.address, dev.name)
end

local Dialog = InputContainer:extend{
    modal = true,
    picker = nil,
}

function Dialog:init()
    local full = rect(0, 0, Screen:getWidth(), Screen:getHeight())
    -- Taps anywhere reach the dialog; outside the frame they are absorbed
    -- so the page below never receives a gesture while a sentence waits.
    self.ges_events = { TapDialog = { GestureRange:new{ ges = "tap", range = full } } }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:layout()
    if pressModule() then
        Press.attach(self, self, function(dialog, pos)
            if dialog.closed or not dialog.painted or not pos or not dialog.dimen then return end
            local t = dialog:targetAt(pos)
            if not t then return end
            local s = t.tint
            return t, rect(dialog.dimen.x + s.x, dialog.dimen.y + s.y, s.w, s.h)
        end)
    end
end

function Dialog:targetAt(pos)
    local x, y = pos.x - self.dimen.x, pos.y - self.dimen.y
    for _, t in ipairs(self.targets or {}) do
        if t.enabled and x >= t.x and x < t.x + t.w and y >= t.y and y < t.y + t.h then return t end
    end
end

-- Place a widget at an offset inside the frame.
function Dialog:put(widget, x, y)
    self.parts[#self.parts + 1] = { widget = widget, x = x, y = y }
    return widget:getSize()
end

-- Tap areas grow to the minimum touch height around what is drawn. `tint`
-- ({ x, y, w, h, r } in the frame) is where the press shows: the drawn control.
function Dialog:target(x, y, w, h, run, enabled, tint)
    local shape = tint or { x = x, y = y, w = w, h = h, r = 0 }
    local min = touch()
    if h < min then
        y = y - math.floor((min - h) / 2)
        h = min
    end
    local t = { x = x, y = y, w = w, h = h, run = run, enabled = enabled ~= false, tint = shape }
    self.targets[#self.targets + 1] = t
    return t
end

function Dialog:freeParts()
    for _, part in ipairs(self.parts or {}) do
        if part.widget.free then part.widget:free() end
    end
    self.parts, self.targets, self.shapes = {}, {}, {}
end

function Dialog:header(title)
    local p = palette
    local y = u(15)
    local glyph = u(21)
    -- The × glyph is 21 px; its 44 px target may overlap the title's right edge.
    local room = self.inner_w - glyph - u(10) - u(30)
    local title_widget
    -- Keep the approved 27 px serif heading; step down only for a title that would truncate.
    for _, size in ipairs({ 27, 25, 23, 22 }) do
        if title_widget then title_widget:free() end
        local serif, bold = headingFace(u(size))
        title_widget = TextWidget:new{ text = title, face = serif, bold = bold, fgcolor = p.ink }
        if title_widget:getSize().w <= room or size == 22 then break end
    end
    if title_widget:getSize().w > room then
        title_widget:free()
        local serif, bold = headingFace(u(22))
        title_widget = TextWidget:new{ text = title, face = serif, bold = bold,
            fgcolor = p.ink, max_width = room }
    end
    local th = title_widget:getSize().h
    local line_h = math.max(th, u(34))
    self:put(icon("headphones", glyph), self.pad, y + math.floor((line_h - glyph) / 2))
    self:put(title_widget, self.pad + glyph + u(10), y + math.floor((line_h - th) / 2))
    -- About 10 mm, as the status popups' ×: 52 units at this base.
    local close_size = u(52)
    local close_x = self.width - self.pad - close_size + u(14)
    local close_y = y + math.floor((line_h - close_size) / 2)
    local gx, gy = close_x + math.floor((close_size - u(21)) / 2), close_y + math.floor((close_size - u(21)) / 2)
    self:put(icon("x", u(21), "ink"), gx, gy)
    -- The press shows as the reader sheets' chip around the glyph (glyph +
    -- 10 units wide, 32 tall, radius 5); the hit area stays the whole 52 units.
    self:target(close_x, close_y, close_size, close_size, function() self.picker:cancel() end, true,
        { x = gx - u(5), y = gy - math.floor((u(32) - u(21)) / 2), w = u(21) + u(10), h = u(32), r = u(5) })
    y = y + line_h + u(11)
    -- Full width inside the outline, at the sheets' weight, as on the speed
    -- dial. The extra pixels come out of the gap above, so nothing below moves.
    local border = self.border
    local rule, base = math.max(sheet_line(1), u(1), 1), math.max(1, u(1))
    self.shapes[#self.shapes + 1] = { kind = "rule", x = border, y = y + base - rule, w = self.width - 2 * border,
        h = rule, color = p.head_line }
    return y + base
end

-- Lead copy: 12 px above and below (the gap below keeps descenders off the
-- next rule); body leading 1.45 as in the approved preview.
function Dialog:lead(y, text, top)
    local box = TextBoxWidget:new{ text = text, face = face(u(16)), width = self.inner_w,
        fgcolor = palette.muted, bgcolor = palette.paper, line_height = 0.45 }
    y = y + u(top or 12)
    y = y + self:put(box, self.pad, y).h + u(12)
    self.lead_end = y
    return y
end

-- below: room to keep under the block (footer and inset); a longer sub
-- text is cut with an ellipsis so the footer stays on screen.
function Dialog:detail(y, glyph, name, sub, below)
    local p = palette
    y = y + u(11)
    local size = u(21)
    local text_x = self.pad + size + u(12)
    local w = self.inner_w - size - u(12)
    local name_w = TextWidget:new{ text = name, face = face(u(18)), bold = true, fgcolor = p.ink, max_width = w }
    local sub_w = TextBoxWidget:new{ text = sub, face = face(u(14)), width = w, fgcolor = p.muted, bgcolor = p.paper, line_height = 0.45 }
    if below then
        local top, bottom = band()
        local max_h = math.max(u(21), (bottom - top) - y - name_w:getSize().h - u(2) - u(6) - below)
        if sub_w:getSize().h > max_h then
            sub_w:free()
            sub_w = TextBoxWidget:new{ text = sub, face = face(u(14)), width = w, fgcolor = p.muted,
                bgcolor = p.paper, line_height = 0.45, height = max_h, height_adjust = true,
                height_overflow_show_ellipsis = true }
        end
    end
    local h = name_w:getSize().h + u(2) + sub_w:getSize().h
    self:put(icon(glyph, size), self.pad, y + math.floor((h - size) / 2))
    self:put(name_w, text_x, y)
    self:put(sub_w, text_x, y + name_w:getSize().h + u(2))
    return y + h + u(6)
end

function Dialog:row(y, row_h, dev)
    local p = palette
    local size = u(21)
    local text_x = self.pad + size + u(12)
    local chevron = u(21)
    local w = self.inner_w - size - u(12) - chevron - u(8)
    local name_w = TextWidget:new{ text = deviceName(dev), face = face(u(18)), bold = true,
        fgcolor = p.ink, max_width = w }
    local status = dev.connected and _("Connected") or dev.paired and _("Paired") or _("Available to pair")
    local sub_w = TextWidget:new{ text = status, face = face(u(14)), fgcolor = p.muted, max_width = w }
    local gap = u(2)
    local text_h = name_w:getSize().h + gap + sub_w:getSize().h
    local top = y + math.floor((row_h - text_h) / 2)
    self:put(icon("headphones", size), self.pad, y + math.floor((row_h - size) / 2))
    self:put(name_w, text_x, top)
    self:put(sub_w, text_x, top + name_w:getSize().h + gap)
    self:put(icon("arrow", chevron, "muted"), self.width - self.pad - chevron, y + math.floor((row_h - chevron) / 2))
    self:target(self.pad, y, self.inner_w, row_h, function() self.picker:select(dev) end)
end

function Dialog:setPage(page)
    if page < 1 or page > (self.pages or 1) or page == self.page then return false end
    self.page = page
    self:update()
    return true
end

-- Device rows in the picker's order (connected, paired, then name). When they
-- do not all fit, the list pages inside the same dialog with ← and →.
function Dialog:rows(y, devices)
    local p = palette
    local line = math.max(1, u(1))
    local row_h = u(62)
    local pager_h = touch()
    -- Room left below the status bar after the heading, lead, Scan button and bottom inset.
    local top, bottom = band()
    local room = (bottom - top) - y - u(9) - u(40) - bottomInset(self.width) - line
    local per_page = math.max(1, math.floor(room / row_h))
    if #devices > per_page then
        per_page = math.max(1, math.floor((room - pager_h) / row_h))
    end
    self.pages = math.max(1, math.ceil(#devices / per_page))
    self.page = math.max(1, math.min(self.page or 1, self.pages))
    self.per_page = per_page
    self.shapes[#self.shapes + 1] = { kind = "rule", x = self.pad, y = y, w = self.inner_w,
        h = line, color = p.rows_top }
    y = y + line
    local first = (self.page - 1) * per_page + 1
    local last = math.min(#devices, first + per_page - 1)
    self.visible_rows = {}
    for i = first, last do
        self:row(y, row_h, devices[i])
        self.visible_rows[#self.visible_rows + 1] = devices[i]
        y = y + row_h
        if i < last or self.pages > 1 then
            self.shapes[#self.shapes + 1] = { kind = "rule", x = self.pad, y = y - line,
                w = self.inner_w, h = line, color = p.row_line }
        end
    end
    if self.pages > 1 then
        -- A short last page keeps the full page height, so Next, Scan and the
        -- dialog bounds stay put while paging.
        y = y + (per_page - (last - first + 1)) * row_h
        -- The panel's pager: ← N / M → centered, arrow glyphs in 44-unit
        -- slots 40 units either side of the center, both arrows always shown;
        -- paging wraps at either end, as on the panel (TouchMenu:onGotoPage).
        -- Each arrow's touch target runs from its row end to the count, so the
        -- targets are never smaller than the old thirds-wide Previous/Next.
        -- The count itself is not a target (it shows the page, as on the
        -- panel), so a tap on "N / M" does nothing.
        local count = TextWidget:new{ text = ("%d / %d"):format(self.page, self.pages), face = face(u(14)),
            fgcolor = p.muted }
        local cx = self.pad + math.floor(self.inner_w / 2)
        local glyph, area = u(18), u(44)
        local gy = y + math.floor((pager_h - glyph) / 2)
        local count_x = cx - math.floor(count:getSize().w / 2)
        self:put(count, count_x, y + math.floor((pager_h - count:getSize().h) / 2))
        local pages = self.pages
        local cw, ch = u(28), math.min(pager_h, u(32))
        local count_r = count_x + count:getSize().w
        for _, spec in ipairs({ { "back", cx - area - u(40), -1, self.pad, count_x - self.pad },
                { "skip", cx + u(40), 1, count_r, self.pad + self.inner_w - count_r } }) do
            local ax, step = spec[2], spec[3]
            self:put(icon(spec[1], glyph, "ink"), ax + math.floor((area - glyph) / 2), gy)
            self:target(spec[4], y, spec[5], pager_h,
                function() self:setPage((self.page - 1 + step) % pages + 1) end, true,
                { x = ax + math.floor((area - cw) / 2), y = y + math.floor((pager_h - ch) / 2), w = cw, h = ch,
                    r = u(4) })
        end
        y = y + pager_h
    end
    return y
end

function Dialog:scanButton(y, enabled)
    local p = palette
    y = y + u(9)
    local h = u(40)
    local label = TextWidget:new{ text = _("Scan for headphones"), face = face(u(15)),
        fgcolor = enabled and p.scan_ink or p.muted }
    local glyph = u(16)
    local lw = label:getSize().w
    local total = glyph + u(9) + lw
    local x = self.pad + math.floor((self.inner_w - total) / 2)
    self.shapes[#self.shapes + 1] = { kind = "button", x = self.pad, y = y, w = self.inner_w, h = h,
        fill = p.scan_fill, line = p.scan_line, radius = u(7) }
    self:put(icon("search", glyph, enabled and "green" or "muted"), x, y + math.floor((h - glyph) / 2))
    self:put(label, x + glyph + u(9), y + math.floor((h - label:getSize().h) / 2))
    self:target(self.pad, y, self.inner_w, h, function() self.picker:scan() end, enabled,
        { x = self.pad, y = y, w = self.inner_w, h = h, r = u(7) })
    return y + h
end

-- buttons: { {text, run, primary}, ... } laid out in equal widths.
-- 15 px above, collapsed with the lead's 12 px bottom margin as in CSS.
function Dialog:buttons(y, buttons)
    local p = palette
    y = y + (self.lead_end == y and u(3) or u(15))
    -- About 9.5 mm tall (106 px on the Libra Colour), as the sheets' buttons.
    local h, gap = u(47), u(8)
    local n = #buttons
    local w = math.floor((self.inner_w - gap * (n - 1)) / n)
    for i, spec in ipairs(buttons) do
        local x = self.pad + (i - 1) * (w + gap)
        if i == n then w = self.inner_w - (n - 1) * (w + gap) end
        local primary = spec[3]
        self.shapes[#self.shapes + 1] = { kind = "button", x = x, y = y, w = w, h = h,
            fill = primary and p.primary or p.button_fill, line = primary and p.primary or p.button_line,
            radius = u(6) }
        local label = TextWidget:new{ text = spec[1], face = face(u(16)), max_width = w - u(8),
            fgcolor = primary and p.white or p.ink }
        local size = label:getSize()
        self:put(label, x + math.floor((w - size.w) / 2), y + math.floor((h - size.h) / 2))
        self:target(x, y, w, h, spec[2], true, { x = x, y = y, w = w, h = h, r = u(6) })
    end
    return y + h
end

function Dialog:layout()
    colors()
    self:freeParts()
    local picker = self.picker
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    self.width = math.min(math.floor(screen_w * 0.86), u(460))
    self.pad = u(23)
    -- The sheets' outline weight (KoboActionSheet.lua: 1.5 of its units), as
    -- on the Playback speed sheet; never thinner than the picker's own 1.5 units. It is
    -- painted inside the frame, and no content is placed from it.
    self.border = math.max(sheet_line(1.5), u(1.5), 1)
    self.lead_end = nil
    -- A new device list (scan, Choose another pair) starts on its first page.
    if self.listed ~= picker.devices then
        self.listed = picker.devices
        self.page = 1
    end
    self.inner_w = self.width - 2 * self.pad
    local state = picker.state
    local y
    if state == "pairing" then
        -- bt:pair blocks KOReader's UI thread, so this state offers no button
        -- it could not honour; Cancel returns once pairing hands back control.
        y = self:header(_("Pairing headphones"))
        y = self:detail(y, "bt", deviceName(picker.selected),
            _("Pairing these headphones… The reader can’t respond to taps until pairing finishes."))
    elseif state == "connecting" then
        y = self:header(_("Connecting headphones"))
        y = self:detail(y, "clock-plain", deviceName(picker.selected), _("Checking the stereo audio connection…"))
        y = self:buttons(y, { { _("Cancel"), function() picker:cancel() end } })
    elseif state == "failed" then
        -- A refused pairing never reached the audio check: say so.
        local pairing = picker.failure_kind == "pairing"
        y = self:header(pairing and _("Pairing didn’t finish") or _("Stereo audio unavailable"))
        y = self:lead(y, T(pairing and _("Fern couldn’t pair with %1.")
            or _("Fern couldn’t confirm stereo audio for %1."), deviceName(picker.selected)))
        if picker.failure and picker.failure ~= "" then
            y = self:detail(y, "info", pairing and _("What to try") or _("What happened"), picker.failure,
                u(15) + u(47) + bottomInset(self.width))
        end
        y = self:buttons(y, {
            { _("Choose another pair"), function() picker:chooseAnother() end },
            { _("Retry"), function() picker:retry() end, true },
        })
    elseif state == "scanning" then
        y = self:header(_("Scan for headphones"))
        y = self:lead(y, _("Looking for nearby headphones. Put a new pair in pairing mode to make it visible."))
        y = self:buttons(y, { { _("Back"), function() picker:back() end } })
    elseif state == "power" then
        y = self:header(_("Bluetooth unavailable"))
        y = self:lead(y, _("Fern couldn’t turn on Bluetooth. Check Bluetooth in Kobo Home."))
        y = self:buttons(y, { { _("Close"), function() picker:cancel() end } })
    else
        y = self:header(_("Choose headphones"))
        local lead = picker.scan_failure
            or (picker.queued and _("Select a pair to play this sentence.")
                or _("Connect a pair, then tap Play when you’re ready."))
        y = self:lead(y, lead)
        if #picker.devices == 0 then
            y = self:detail(y, "bt", _("No headphones found"), _("Put the headphones in pairing mode and scan again."))
        else
            y = self:rows(y, picker.devices)
        end
        y = self:scanButton(y, not picker:busy())
    end
    self.height = y + bottomInset(self.width)
    local x0 = math.floor((screen_w - self.width) / 2)
    -- Centred on screen, but never over the status bar.
    local top, bottom = band()
    local y0 = math.floor((screen_h - self.height) / 2)
    if y0 + self.height > bottom then y0 = bottom - self.height end
    y0 = math.max(top, y0)
    self.dimen = rect(x0, y0, self.width, self.height)
end

--- Re-layout after a controller transition; refresh only the affected region.
function Dialog:update()
    if self.closed then return end
    local old = self.dimen and self.dimen:copy()
    self:layout()
    local new = self.dimen
    if old and (old.y < new.y or old.h > new.h or old.x < new.x or old.w > new.w) then
        -- The dialog shrank: repaint the uncovered page underneath, in one region.
        local region = old:combine(new)
        UIManager:setDirty("all", function() return "ui", region end)
    else
        UIManager:setDirty(self, function() return "ui", new end)
    end
end

function Dialog:dismiss()
    if self.closed then return end
    self.closed = true
    UIManager:close(self, closeRefresh(self.picker and self.picker.close_reason), self.dimen)
end

function Dialog:onCloseWidget()
    self.closed = true
    self:freeParts()
    -- A dialog removed from outside (e.g. widget teardown) still drops its sentence.
    if self.picker and self.picker:isOpen() then self.picker:invalidate("closed") end
end

function Dialog:onClose()
    self.picker:cancel()
    return true
end

function Dialog:onTapDialog(_, ges)
    local pos = ges and ges.pos
    if not pos or not self.dimen then return true end
    local t = self:targetAt(pos)
    if t then t.run() end
    return true
end

-- Stock Menu compatibility (host tests and any caller using onMenuSelect).
function Dialog:onMenuSelect(item)
    return self.picker:onMenuSelect(item)
end

function Dialog:paintTo(bb, x, y)
    local p = palette
    local d = self.dimen
    x, y = d.x, d.y
    local border = self.border or math.max(1, u(1.5))
    local radius = u(11)
    fillRound(bb, x, y, d.w, d.h, p.paper, radius)
    outline(bb, x, y, d.w, d.h, border, p.edge, radius)
    for _, s in ipairs(self.shapes) do
        if s.kind == "rule" then
            fill(bb, x + s.x, y + s.y, s.w, s.h, s.color)
        else
            fillRound(bb, x + s.x, y + s.y, s.w, s.h, s.fill, s.radius)
            outline(bb, x + s.x, y + s.y, s.w, s.h, math.max(1, u(1)), s.line, s.radius)
        end
    end
    for _, part in ipairs(self.parts) do
        part.widget:paintTo(bb, x + part.x, y + part.y)
    end
    if Press then
        for _, t in ipairs(self.targets) do
            if Press.isDown(self, t) then
                local s = t.tint
                tintRounded(bb, x + s.x, y + s.y, s.w, s.h, s.r)
            end
        end
    end
    self.painted = true
end

return Dialog
