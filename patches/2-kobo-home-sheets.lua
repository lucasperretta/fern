--[[
Home contextual sheets for the approved Kobo redesign.

A presentation layer over native handlers. The floating sheet follows the
approved warm-paper visual language: serif heading, evergreen glyphs, a header
Back chevron on subpages, sage fill on the checked choice and muted disabled
rows. Every row calls the native callback, enabled state, hold callback and
confirmation that the stock dialog would have used.

- `M.Sheet` extends KoboPopup.lua. StorytellerBookActions and kobo-bottom-panel
  pick it up from `package.loaded.kobo_home_sheets` and fall back to KoboPopup.
- At Home, FileManager:onShowPlusMenu shows the native plus buttons
  (getPlusDialogButtons, including buttons added by plugins) as a sheet:
  selection actions in selection mode and Folder actions otherwise. Elsewhere
  the stock ButtonDialog is unchanged.
- `M.showSort(controller)` shows the six Home sort choices with the current one
  checked.

Delete this file to restore the previous dialogs. Refreshes are regional "ui"
updates inherited from KoboPopup; nothing here schedules an idle timer.
]]
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Range = require("ui/gesturerange")
local Frame = require("ui/widget/container/framecontainer")
local Center = require("ui/widget/container/centercontainer")
local Scroll = require("ui/widget/container/scrollablecontainer")
local Horizontal = require("ui/widget/horizontalgroup")
local Vertical = require("ui/widget/verticalgroup")
local HSpace = require("ui/widget/horizontalspan")
local VSpace = require("ui/widget/verticalspan")
local Icon = require("ui/widget/iconwidget")
local Image = require("ui/widget/imagewidget")
local Line = require("ui/widget/linewidget")
local Box = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = dofile(directory .. "KoboPopup.lua")
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "sheet"
-- Color tokens come from the shared theme (Settings › Theme & colors).
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local icon_dir = directory .. "kobo-menu-icons/"

local M = {}

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function round(n)
    return math.floor(n + 0.5)
end

-- ── Palette ─────────────────────────────────────────────────────────────
-- Fills follow the color-rendering setting like KoboMenuPanel. Text, borders
-- and rules stay 8-bit because the stock text and border painters expect it.
-- Night mode inverts every painted pixel, as it does for the panel and the
-- press tint, so the sheet keeps the day palette's lightness. Inverted warm
-- paper, sage and evergreen would turn navy, purple and pink, so at night the
-- fills use their neutral gray and the glyphs the ink tone: an even dark sheet
-- with light text and glyphs. With the theme's "Keep palette hues" the colors
-- are pre-shifted to survive the inversion, so the sheet stays in color.
-- Paper, the checked fill and the glyph accent are theme tokens; their defaults
-- are the constants this sheet always used.
local function gray(r, g, b)
    return BB.Color8(round(0.299 * r + 0.587 * g + 0.114 * b))
end

local function nightMode()
    return Screen.night_mode == true
end

function M.palette()
    local t = Theme.resolved()
    local night = nightMode() and not t.hues
    local rgb = not night and Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    local function fill(c)
        if rgb then return Theme.color(c, true) end
        return gray(c[1], c[2], c[3])
    end
    return {
        rgb = rgb,
        night = night,
        paper = fill(t.paper),
        sage = fill(t.rail_active),
        paper8 = gray(t.paper[1], t.paper[2], t.paper[3]),
        ink = gray(0x25, 0x2A, 0x24),
        muted = gray(0x52, 0x58, 0x49),
        disabled = gray(0x99, 0x99, 0x99),
        rule = gray(0xC7, 0xCA, 0xBD),
        head_rule = gray(0x8E, 0x94, 0x86),
        edge = gray(0x31, 0x38, 0x2F),
    }
end

-- ── Sheet ───────────────────────────────────────────────────────────────
local Sheet = Popup:extend{ kobo_sheet = true }
M.Sheet = Sheet

-- KoboPopup glyph names → approved row glyphs.
local aliases = {
    ["book-action-book"] = "book", ["book-action-plus"] = "plus", ["book-action-info"] = "info",
    ["book-action-check"] = "check", ["book-action-more"] = "sheet-more", ["book-action-folder"] = "folder",
    ["book-action-download"] = "download", ["book-action-x"] = "x", ["book-action-back"] = "back",
    ["book-action-sync"] = "refresh", ["book-action-trash"] = "trash", ["arrow-right"] = "arrow",
    -- The approved light ellipsis with thin dots, shared with the reader sheets.
    ellipsis = "sheet-more",
}
local tones = { x = "ink", ["arrow-right"] = "muted", ["chevron-left"] = "ink" }
local present = {}

local function exists(file)
    if present[file] == nil then present[file] = lfs.attributes(file, "mode") == "file" end
    return present[file] and file
end

-- tone "off" is a disabled row: muted/<glyph>-off.svg (#999), else the muted glyph.
-- At night evergreen glyphs take the ink tone (see the palette).
local function glyphFile(name, tone, night)
    local glyph = name == "chevron-left" and "arrow" or aliases[name] or name
    if tone == "off" then
        return exists(icon_dir .. "muted/" .. glyph .. "-off.svg") or exists(icon_dir .. "muted/" .. glyph .. ".svg")
    end
    tone = tone or tones[name] or "green"
    if night and tone == "green" then tone = "ink" end
    return exists(icon_dir .. tone .. "/" .. glyph .. ".svg")
end

-- Row glyphs follow the approved preview: rows without their own glyph take one
-- from these label keywords (first match wins), or none.
local semantic = {
    { "timer", { "timer", "clock", "time", "sleep" } },
    { "language", { "language", "translat", "wikipedia", "dictionary", "voice", "vocabulary" } },
    { "trash", { "remove" } }, -- "Remove from folder shortcuts" (approved preview)
    { "folder", { "folder", "browse", "file" } },
    { "grid", { "grid", "shelf", "layout", "cover", "thumbnail" } },
    { "spacing", { "line spacing", "paragraph", "line height" } },
    { "margin", { "margin" } },
    { "columns", { "crop", "columns", "orientation", "rotate", "page fit", "page overlap" } },
    { "speed", { "speed", "rate", "pace" } },
    { "download", { "download", "export", "transfer" } },
    { "trash", { "delete" } },
    { "account", { "sign in", "login", "account", "profile" } },
    { "copy", { "copy", "clipboard" } },
    { "volume", { "volume", "pitch", "speech", "speak" } },
    { "pen", { "highlight", "note", "annotations", "edit" } },
    { "link", { "link" } },
}

function M.semantic(label)
    local text = type(label) == "string" and label:lower() or ""
    for _, entry in ipairs(semantic) do
        for _, word in ipairs(entry[2]) do
            if text:find(word, 1, true) then return entry[1] end
        end
    end
end

function Sheet:icon(name, size, tone)
    local night = self.colors and self.colors.night
    -- Evergreen glyphs take the palette accent: painted from the ink glyph
    -- unless the generated green set is that exact color.
    if not night and self.colors and self.colors.rgb and name ~= "chevron-left"
            and (tone or tones[name] or "green") == "green" then
        local set, tint = Theme.iconTone("green")
        local ink = tint and glyphFile(name, "ink")
        if ink then return Theme.tintedIcon(ink, self:u(size), tint) end
        tone = set
    end
    local file = glyphFile(name, tone, night)
    if not file then return Popup.icon(self, name, size) end
    return Icon:new{ file = file, width = self:u(size), height = self:u(size), alpha = true,
        rotation_angle = name == "chevron-left" and 180 or nil }
end

-- The bundled serif lives in fonts/noto/ (as stock's fontmap names it); a bare
-- file name makes Font:getFace scan every font folder. Without the bundled copy,
-- fall back to that search by bare name, then to the UI font.
local serif_file
local function serifFile()
    if serif_file then return serif_file end
    serif_file = "NotoSerif-Bold.ttf"
    local ok, FontList = pcall(require, "fontlist")
    local dir = ok and type(FontList) == "table" and rawget(FontList, "fontdir")
    if type(dir) == "string" and lfs.attributes(dir .. "/noto/NotoSerif-Bold.ttf", "mode") == "file" then
        serif_file = "noto/NotoSerif-Bold.ttf"
    end
    return serif_file
end
M.serifFile = serifFile

function Sheet:box(text, size, width, bold, color, lines, background, serif)
    local px = math.max(8, round(self:u(size) / self.font_scale))
    local face = serif and Font:getFace(serifFile(), px)
    if not face then serif, face = false, Font:getFace("cfont", px) end
    return Box:new{ text = text, face = face, width = width, bold = bold and not serif,
        fgcolor = color or self.colors.ink, bgcolor = background or self.colors.paper, line_height = 0.12,
        height = lines and lines * round(1.12 * face.size), height_adjust = lines ~= nil,
        height_overflow_show_ellipsis = lines ~= nil }
end

function Sheet:control(spec, width, style)
    local control = Popup.control(self, spec, width, style)
    if not spec.pressed then
        control[1].background = spec.fill or self.colors.paper
        if style == "plain" then
            -- No visible frame on paper: the 8-bit border color cannot match the RGB
            -- fill, so pad by the border width instead. Keyboard focus still draws it.
            local frame = control[1]
            local size = frame.bordersize
            frame.padding, frame.bordersize, frame.color = size, 0, BB.COLOR_BLACK
            control.onFocus = function(c) c[1].padding, c[1].bordersize = 0, size end
            control.onUnfocus = function(c) c[1].padding, c[1].bordersize = size, 0 end
        end
    end
    return control
end

-- Hairlines are one CSS pixel of the preview: two device pixels on the Libra Colour.
function Sheet:hairline()
    return math.max(1, math.floor(self.scale))
end

function Sheet:rule(width, color)
    return Line:new{ background = color or self.colors.rule, dimen = rect(0, 0, width, self:hairline()) }
end

function Sheet:add(widget, targets, padding)
    if self.no_rule_next then
        -- An intro line sits directly above the first row, without a rule.
        self.no_rule_next = nil
        local body = self.body
        local count = #body
        Popup.add(self, widget, targets, padding)
        if #body == count + 2 then table.remove(body, count + 1) end
        return
    end
    return Popup.add(self, widget, targets, padding)
end

-- A short muted line under the heading (the preview's intro paragraph).
function Sheet:intro(text)
    self:add(self:box(text, 13, self.body_width, false, self.colors.muted), nil, 8)
    self.no_rule_next = true
end

local function noop() end

local function windowSet()
    local set = {}
    for _, window in ipairs(UIManager._window_stack or {}) do set[window.widget] = true end
    return set
end

-- A native or plugin row whose callback shows a non-modal widget without
-- closing the sheet would leave that widget beneath this modal sheet: close the
-- sheet so it surfaces. Rows that close the sheet themselves, navigate within
-- it or show a modal dialog above it are unaffected.
function Sheet:surfaceBeneath(before)
    if not self.visible then return end
    for _, window in ipairs(UIManager._window_stack or {}) do
        if window.widget == self then return end
        if not before[window.widget] then return self:close() end
    end
end

-- options: enabled (false greys the row out and drops its tap), hold (native
-- hold callback), allow_hold_when_disabled (keeps hold on a greyed row, as the
-- stock Button does), checked (sage fill and a trailing check), native (a
-- native or plugin callback: see surfaceBeneath).
-- A row with only a hold callback is enabled with a no-op tap, like a stock
-- Button without a callback. A false callback counts as none.
function Sheet:action(label, icon, callback, show_arrow, options)
    options = options or {}
    callback = callback or nil
    local hold = options.hold or nil
    local enabled = (callback ~= nil or hold ~= nil) and options.enabled ~= false
    local width = self.body_width
    local fill = options.checked and self.colors.sage or self.colors.paper
    local trailing = enabled and callback and show_arrow ~= false and self:icon("arrow-right", 17)
        or options.checked and self:icon("check", 18)
    local line = Horizontal:new{ align = "center" }
    local used = self:u(4)
    if icon then
        line[#line + 1] = self:icon(icon, 18, not enabled and "off" or nil)
        line[#line + 1] = HSpace:new{ width = self:u(10) }
        used = used + self:u(28)
    end
    if trailing then used = used + self:u(25) end
    local text_width = width - used
    -- Long labels wrap to two lines and end in an ellipsis; the row grows to fit them.
    local text = self:box(label, 15, text_width, options.checked, not enabled and self.colors.disabled or nil, 2, fill)
    local height = math.max(self:u(42), text:getSize().h + self:u(6))
    line[#line + 1] = Center:new{ dimen = rect(0, 0, text_width, height), text }
    if trailing then
        line[#line + 1] = HSpace:new{ width = self:u(8) }
        line[#line + 1] = trailing
    end
    local run = callback or noop
    if callback and options.native then
        run = function()
            local before = windowSet()
            callback()
            self:surfaceBeneath(before)
        end
    end
    local button = self:control({ id = label, run = enabled and run or nil, height = height, fill = fill },
        width, "plain")
    button[1][1][1] = line
    button.disabled = not enabled
    if hold and (enabled or options.allow_hold_when_disabled) then
        button.ges_events.HoldActivate = { Range:new{ ges = "hold", range = button.dimen } }
        button.onHoldActivate = function(control)
            control.owner.focus_id = control.id
            local before = options.native and windowSet()
            hold()
            if before then self:surfaceBeneath(before) end
            return true
        end
    end
    if not enabled then
        button.onActivate = function() return true end
        self:add(button, nil, 0)
        return button
    end
    self:add(button, { button }, 0)
    return button
end

-- A native ButtonDialog spec as a row, keeping its label, enabled state,
-- callback and hold callback. A label passed here only renames the row.
-- An icon-only button (a plugin's) is named by its id or icon, as the reader
-- sheets do; a button with no name at all gets a placeholder.
function M.label(spec)
    local text = spec.text_func and spec.text_func() or spec.text
    if text and text ~= "" then return text end
    return spec.id or spec.key or spec.icon or _("Unnamed action")
end

function M.enabled(spec)
    if spec.enabled_func then return spec.enabled_func() ~= false end
    return spec.enabled ~= false and (spec.callback or spec.hold_callback) ~= nil
end

-- Without an explicit glyph the row takes the preview's keyword glyph, if any.
function Sheet:native(spec, label, icon, show_arrow)
    if not spec then return end
    label = label or M.label(spec)
    return self:action(label, icon or M.semantic(label), spec.callback, show_arrow or false,
        { enabled = M.enabled(spec), hold = spec.hold_callback, native = true,
          allow_hold_when_disabled = spec.allow_hold_when_disabled })
end

-- Subpages show a Back chevron in the header instead of the leading glyph.
function Sheet:rebuild()
    Press.cancel(self)
    -- Design units are CSS pixels of the approved 500 px context preview, as in
    -- KoboActionSheet.lua, so Home and reader sheets share one scale.
    self.scale = math.min(self.dimen.w, self.dimen.h) / 500
    self.colors = M.palette()
    if self.before_rebuild then self:before_rebuild() end
    -- `page` names the page being built (set before the rebuild by M.pages and
    -- the book sheet). The scroll position belongs to one page only.
    local same_page = self.built_page == self.page
    local was_scrolling = self.scroll ~= nil and same_page
    local old_offset = was_scrolling and self.scroll:getScrolledOffset() or nil
    local old_content = self[1]
    if self.scroll then self.scroll:onCloseWidget() end
    local border, padding = math.max(1, self:u(1.5)), self:u(12)
    -- Keep the sheet between the Home status bar and footer (landscape included).
    local top, bottom = M.insets(self.context and self.context.ui)
    top, bottom = math.max(self:u(52), top or 0), math.max(self:u(52), bottom or 0)
    self.band = rect(0, top, self.dimen.w, math.max(self:u(120), self.dimen.h - top - bottom))
    local width = math.min(round(self.dimen.w * 0.85), self:u(425), self.dimen.w - 2 * self:u(8)) - 2 * border
    local close = self:control({ id = "close", icon = "x", run = function() self:close() end }, self:u(40), "plain")
    local function build(body_width)
        self.back = nil
        self.body_width = body_width
        self.layout = { { close } }
        self.body = Vertical:new{ align = "left" }
        self.build(self)
        return self.body
    end
    -- The stock scroll container reserves three track widths on the right. A page
    -- that scrolled last time is built at that width directly, so refreshes
    -- build its body once.
    local track = self:u(3)
    local full_width, scroll_width = width - 2 * padding, width - 2 * padding - 3 * track
    local narrow = was_scrolling
    local body_widget = build(narrow and scroll_width or full_width)

    local back
    if self.back then
        back = self:control({ id = "back", icon = "chevron-left", run = self.back }, self:u(44), "plain")
    end
    local lead = back and self:u(2) or self:u(14)
    local header = Horizontal:new{ align = "center", HSpace:new{ width = lead } }
    local title_width = width - lead - self:u(46)
    local header_h = self:u(52)
    if back then
        header[#header + 1] = back
        header[#header + 1] = HSpace:new{ width = self:u(4) }
        title_width = title_width - self:u(48)
    elseif self.header_cover or self.header_icon then
        local slot_width = self:u(self.header_book and 31 or 21)
        local leading = self.header_cover and Image:new{ image = self.header_cover, image_disposable = false }
            or self:icon(self.header_icon, 21)
        local slot_height = self:u(self.header_book and 47 or 21)
        header[#header + 1] = Center:new{ dimen = rect(0, 0, slot_width, slot_height), leading }
        header[#header + 1] = HSpace:new{ width = self:u(10) }
        title_width = title_width - slot_width - self:u(10)
        header_h = math.max(header_h, slot_height + self:u(8))
    end
    local title = Vertical:new{ align = "left", self:box(self.title or "", 21, title_width, true, nil, 2, nil, true) }
    self.title_group, self.detail_index = title, nil
    if self.header_detail then
        title[#title + 1] = VSpace:new{ width = self:u(3) }
        title[#title + 1] = self:box(self.header_detail, 13, title_width, false, self.colors.muted, 2)
        self.detail_index = #title
    end
    header_h = math.max(header_h, title:getSize().h + self:u(20))
    header[#header + 1] = Center:new{ dimen = rect(0, 0, title_width, header_h), title }
    header[#header + 1] = close

    local max_body = self.band.h - self:u(8) - header_h - self:hairline() - 2 * border
    self.scroll, self.scroll_max, self.cue_region = nil, nil, nil
    local cue
    if body_widget:getSize().h > max_body then
        local label = self:text(_("Scroll for more"), 12, width, false, self.colors.muted)
        local cue_height = label:getSize().h + self:u(6)
        local cue_label = Center:new{ dimen = rect(0, 0, width, cue_height), label }
        -- The cue hides once the body is scrolled to its end (the frame's paper shows).
        local sheet = self
        function cue_label:paintTo(bb, x, y)
            sheet.cue_region = rect(x, y, self.dimen.w, self.dimen.h)
            if not sheet:atBottom() then Center.paintTo(self, bb, x, y) end
        end
        cue = Vertical:new{ self:rule(width), cue_label }
        if not narrow then
            body_widget:free()
            body_widget = build(scroll_width)
        end
        local scroll = Scroll:new{
            dimen = rect(0, 0, width - 2 * padding, math.max(self:u(42), max_body - cue_height - self:u(1))),
            scroll_bar_width = track, show_parent = self, body_widget,
        }
        self.scroll = scroll
        self.scroll_max = math.max(0, body_widget:getSize().h - scroll.dimen.h)
        if old_offset then
            old_offset.y = math.min(old_offset.y, self.scroll_max)
            scroll:setScrolledOffset(old_offset)
        end
        local scroll_by = scroll._scrollBy
        function scroll._scrollBy(container, ...)
            local was = sheet:atBottom()
            scroll_by(container, ...)
            if sheet:atBottom() ~= was then sheet:dirtyCue() end
        end
        body_widget = scroll
    elseif narrow then
        -- The page no longer needs to scroll: lay it out at full width.
        body_widget:free()
        body_widget = build(full_width)
    end
    self.built_page = self.page
    if back then table.insert(self.layout[1], 1, back) end
    local inner = Vertical:new{ align = "left", header, self:rule(width, self.colors.head_rule),
        Horizontal:new{ HSpace:new{ width = padding }, body_widget },
    }
    if cue then inner[#inner + 1] = cue end
    self.frame = Frame:new{ bordersize = border, radius = self:u(11), padding = 0,
        background = self.colors.paper, color = self.colors.edge, inner }
    self[1] = Vertical:new{ VSpace:new{ width = self.band.y },
        Center:new{ dimen = rect(0, 0, self.dimen.w, self.band.h), self.frame } }
    self.selected = { x = 1, y = 1 }
    local focused
    for y, row in ipairs(self.layout) do
        for x, item in ipairs(row) do
            if item.id == self.focus_id then self.selected = { x = x, y = y }; focused = item end
        end
    end
    if self.keyboard_focus and focused then focused:onFocus() end
    if old_content then old_content:free() end
    if self.visible then
        local bounds = self:bounds()
        if self.painted_bounds and not bounds:contains(self.painted_bounds) then
            UIManager:setDirty("all", "ui", self.painted_bounds)
        end
        UIManager:setDirty(self, "ui", bounds)
    end
end

function Sheet:bounds()
    local size = self.frame:getSize()
    local band = self.band or self.dimen
    return rect(math.floor((self.dimen.w - size.w) / 2), (band.y or 0) + math.floor((band.h - size.h) / 2),
        size.w, size.h)
end

function Sheet:atBottom()
    if not self.scroll then return true end
    return self.scroll:getScrolledOffset().y >= (self.scroll_max or 0)
end

-- Repaints only the "Scroll for more" line when it appears or hides.
function Sheet:dirtyCue()
    if self.visible and self.cue_region then UIManager:setDirty(self, "ui", self.cue_region) end
end

-- Keyboard focus can scroll the body too (KoboPopup.moveFocusTo).
function Sheet:moveFocusTo(...)
    local was = self:atBottom()
    local result = Popup.moveFocusTo(self, ...)
    if self:atBottom() ~= was then self:dirtyCue() end
    return result
end

-- A synchronous refresh supersedes a queued one: the sheet rebuilds once.
function Sheet:refresh()
    if self.queued_refresh then
        UIManager:unschedule(self.queued_refresh)
        self.queued_refresh = nil
    end
    return Popup.refresh(self)
end

-- Replaces the heading's detail line in place and refreshes only its region.
-- Returns false when the sheet must rebuild instead (not shown, no detail
-- line yet, or a new line height).
function Sheet:updateDetail(text)
    local group, index = self.title_group, self.detail_index
    if not (self.visible and group and index and text) then return false end
    if text == self.header_detail then return true end
    local old = group[index]
    local new = self:box(text, 13, old.width, false, self.colors.muted, 2)
    if new:getSize().h ~= old:getSize().h then
        new:free()
        return false
    end
    local region = old.dimen and old.dimen.x and rect(old.dimen.x, old.dimen.y, old.dimen.w, old.dimen.h)
    group[index] = new
    old:free()
    self.header_detail = text
    UIManager:setDirty(self, "ui", region or self:bounds())
    return true
end

-- Page stack inside one sheet: navigation rebuilds the same window region.
-- Returns a build function; a root page's `back` reopens the sheet it came from.
function M.pages(pages, root)
    local stack, from = { root }, {}
    return function(p)
        -- p.page names the page before the rebuild, so the scroll offset stays with it.
        local function open(name)
            from[#stack] = p.focus_id
            stack[#stack + 1] = name
            p.focus_id, p.page = nil, name
            p:refresh()
        end
        local page = pages[stack[#stack]]
        p.title, p.header_icon, p.header_detail = page.title, page.icon, page.detail
        if #stack > 1 then
            p.back = function()
                stack[#stack] = nil
                p.focus_id, p.page = from[#stack], stack[#stack]
                p:refresh()
            end
        elseif page.back then
            p.back = function()
                p:close()
                page.back()
            end
        end
        p.page = stack[#stack]
        page.build(p, open)
    end
end

-- ── Native plus buttons at Home ─────────────────────────────────────────
-- The Home status bar bottom and the footer height, when known.
function M.insets(manager)
    local chooser = manager and manager.file_chooser
    if not chooser then return end
    local top, bottom
    local bar = chooser.custom_title_bar or chooser.title_bar
    if bar and bar.dimen and bar.dimen.h then top = (bar.dimen.y or 0) + bar.dimen.h end
    local panel = chooser._kobo_bottom_panel
    if panel and panel.height then bottom = panel.height end
    return top, bottom
end

-- Closes the Home sheets that belong to `manager` (Folder actions or the selection
-- Actions sheet in `plus_dialog`, and the footer More sheet) when Home or the
-- FileManager goes away. A stock plus dialog is left to FileManager.
function M.closeAll(manager)
    if not manager then return end
    local plus = manager.plus_dialog
    if plus and plus.kobo_sheet then
        manager.plus_dialog = nil
        plus:close()
    end
    local more = manager._kobo_more_sheet
    if more then
        manager._kobo_more_sheet = nil
        more:close()
    end
end

function M.atHome(manager)
    local chooser = manager and manager.file_chooser
    return chooser ~= nil and chooser._kobo_bottom_panel ~= nil
end

local function flatten(rows)
    local specs = {}
    for _, row in ipairs(rows or {}) do
        -- Every button spec gets a row; M.label names an unnamed one.
        for _, spec in ipairs(row) do
            if type(spec) == "table" then specs[#specs + 1] = spec end
        end
    end
    return specs
end

-- Place each native spec by its label: { page, rank, display label, glyph, arrow }.
-- Anything unrecognized (a plugin button or a newer stock button) keeps its own
-- label and lands at `fallback`, so every native button stays reachable once.
local function place(specs, slots, fallback)
    local groups = {}
    for index, spec in ipairs(specs) do
        local slot = slots[M.label(spec) or ""] or { fallback, 50 + index }
        local list = groups[slot[1]] or {}
        groups[slot[1]] = list
        list[#list + 1] = { spec = spec, rank = slot[2], index = index, label = slot[3], icon = slot[4], arrow = slot[5] }
    end
    for _, list in pairs(groups) do
        table.sort(list, function(a, b)
            if a.rank ~= b.rank then return a.rank < b.rank end
            return a.index < b.index
        end)
    end
    return groups
end

local function addAll(p, list)
    for _, item in ipairs(list or {}) do p:native(item.spec, item.label, item.icon, item.arrow) end
end

local function anyEnabled(list)
    for _, item in ipairs(list or {}) do
        if M.enabled(item.spec) then return true end
    end
    return false
end

local function shortcutsTitle(manager)
    local shortcuts = manager.folder_shortcuts
    return shortcuts and shortcuts.title or _("Folder shortcuts")
end

local function selectionSlots(manager)
    -- Glyphs and chevrons follow the preview: list rows take keyword glyphs only.
    local slots = {
        [_("Collections…")] = { "root", 1, _("Add to collection"), "plus", true },
        [_("Show selected files list")] = { "root", 3, _("View selected books"), "list", true },
        [_("Select all files in folder")] = { "options", 1 },
        [_("Deselect all")] = { "options", 2 },
        [_("Refresh cached book information")] = { "options", 5, _("Refresh book information") },
        [_("Reset")] = { "options", 6, _("Reset document settings…") },
        [_("Exit select mode")] = { "options", 99, _("Exit selection") },
        [_("Bookmarks")] = { "annotations", 1, _("Browse bookmarks") },
        [_("Export highlights")] = { "annotations", 2 },
        [_("Move")] = { "files", 1, _("Move…") },
        [_("Copy")] = { "files", 2, _("Copy…") },
        [shortcutsTitle(manager)] = { "files", 3 },
        [_("New folder")] = { "files", 4 },
        [_("Delete")] = { "files", 5, _("Delete selected files…") },
    }
    local ok, BookList = pcall(require, "ui/widget/booklist")
    for rank, status in ipairs({ "reading", "abandoned", "complete" }) do
        local text = ok and BookList.getBookStatusString and BookList.getBookStatusString(status, false, true)
        if text then slots[text] = { "status", rank } end
    end
    return slots
end

local function countSelected(manager)
    local count = 0
    for _ in pairs(manager.selected_files or {}) do count = count + 1 end
    return count
end

local function selectionPages(manager, specs)
    local groups = place(specs, selectionSlots(manager), "options")
    local count = countSelected(manager)
    local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
    local title = count > 0 and T(N_("%1 book selected", "%1 books selected", count), count)
        or _("No books selected")
    local root = groups.root or {}
    return {
        root = { title = title, icon = "list", build = function(p, open)
            for _, item in ipairs(root) do
                if item.rank < 2 then p:native(item.spec, item.label, item.icon, item.arrow) end
            end
            p:action(_("Reading status"), "book", function() open("status") end, true,
                { enabled = anyEnabled(groups.status) })
            for _, item in ipairs(root) do
                if item.rank >= 2 then p:native(item.spec, item.label, item.icon, item.arrow) end
            end
            p:action(_("Selection & file options"), "ellipsis", function() open("options") end, true)
        end },
        status = { title = _("Reading status"), build = function(p) addAll(p, groups.status) end },
        options = { title = _("Selection & file options"), build = function(p, open)
            local placed = false
            local function navigation()
                if placed then return end
                placed = true
                p:action(_("Highlights & bookmarks"), "pen", function() open("annotations") end, true,
                    { enabled = anyEnabled(groups.annotations) })
                p:action(_("Files & folders"), "folder", function() open("files") end, true,
                    { enabled = groups.files ~= nil })
            end
            for _, item in ipairs(groups.options or {}) do
                if item.rank > 2 then navigation() end
                p:native(item.spec, item.label, item.icon, item.arrow)
            end
            navigation()
        end },
        annotations = { title = _("Highlights & bookmarks"), build = function(p) addAll(p, groups.annotations) end },
        files = { title = _("Files & folders"), build = function(p) addAll(p, groups.files) end },
    }
end

local function folderSlots(manager)
    local slots = {
        [_("New folder")] = { "folder", 1 },
        [shortcutsTitle(manager)] = { "folder", 2 },
        [_("Add to folder shortcuts")] = { "folder", 3 },
        [_("Remove from folder shortcuts")] = { "folder", 3 },
        [_("Set as HOME folder")] = { "folder", 4, _("Set as Home folder") },
        [_("Go to HOME folder")] = { "folder", 5, _("Go to Home folder") },
        [_("Open random document")] = { "folder", 6 },
        [_("Extract and cache book information")] = { "folder", 7, _("Extract book information") },
        [_("Select files")] = { "folder", 8, _("Select books") },
        [_("Paste")] = { "folder", 9 },
        [_("Import files here")] = { "folder", 10 },
        [_("Switch to SDCard")] = { "folder", 11 },
        [_("Switch to internal storage")] = { "folder", 11 },
    }
    return slots
end

-- options.back reopens the sheet this one was reached from (Home More).
function M.showPlus(manager, options)
    options = options or {}
    local _title, rows = manager:getPlusDialogButtons()
    local specs = flatten(rows)
    local pages
    if manager.selected_files then
        pages = selectionPages(manager, specs)
    else
        local groups = place(specs, folderSlots(manager), "folder")
        -- The approved sheet titles this page "Folder actions"; the native title is the path.
        pages = { root = { title = _("Folder actions"), icon = "folder",
            back = options.back, build = function(p) addAll(p, groups.folder) end } }
    end
    local sheet
    sheet = Sheet:new{
        context = { ui = manager },
        build = M.pages(pages, "root"),
        closed = function()
            if manager.plus_dialog == sheet then manager.plus_dialog = nil end
        end,
    }
    -- Native callbacks close `plus_dialog` exactly as they close the stock dialog.
    manager.plus_dialog = sheet
    UIManager:show(sheet)
    return true
end

-- ── Home footer Sort ────────────────────────────────────────────────────
local sort_order = { "last_read", "recently_added", "title_asc", "title_desc", "author", "series" }

function M.showSort(controller)
    local labels, extra = {}, {}
    for _, mode in ipairs(controller.sort_modes or {}) do labels[mode[1]] = mode[2] end
    local ordered = {}
    for _, mode in ipairs(sort_order) do
        if labels[mode] then ordered[#ordered + 1] = mode; extra[mode] = true end
    end
    for _, mode in ipairs(controller.sort_modes or {}) do
        if not extra[mode[1]] then ordered[#ordered + 1] = mode[1] end
    end
    local current = controller:sortMode()
    local sheet
    sheet = Sheet:new{
        title = _("Sort books"), header_icon = "sort", focus_id = labels[current],
        context = { ui = controller.chooser and controller.chooser.ui },
        build = function(p)
            for _, mode in ipairs(ordered) do
                p:action(labels[mode], nil, function()
                    p:close()
                    controller:setSortMode(mode)
                end, false, { checked = mode == current })
            end
        end,
        closed = function()
            if controller.sort_sheet == sheet then controller.sort_sheet = nil end
        end,
    }
    controller.sort_sheet = sheet
    UIManager:show(sheet)
    return sheet
end

-- ── Install ─────────────────────────────────────────────────────────────
local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
if ok and type(FileManager) == "table" and FileManager.onShowPlusMenu and not FileManager._kobo_home_sheets then
    FileManager._kobo_home_sheets = FileManager.onShowPlusMenu
    function FileManager:onShowPlusMenu(...)
        if M.atHome(self) then return M.showPlus(self) end
        return FileManager._kobo_home_sheets(self, ...)
    end
end

package.loaded.kobo_home_sheets = M
return M
