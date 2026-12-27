--[[
Home contextual sheets for the approved Kobo redesign.

A presentation layer over native handlers. The floating sheet follows the
approved warm-paper visual language: serif heading, evergreen glyphs, a header
Back arrow on subpages, a check on the chosen row (no fill) and muted disabled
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
local has_hardcover, hardcoverCover = pcall(dofile, directory .. "FernHardcoverCover.lua")
local Popup = dofile(directory .. "KoboPopup.lua")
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
-- The theme shifts colors before Night mode inverts the screen. The sheet
-- keeps its hues, with neutral grays as the fallback without a working theme.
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
    -- The outline and rules are the theme's shared sheet tokens: in color
    -- they paint as the reader sheets do (*_rgb, through the RGB painters
    -- below); the 8-bit grays serve the stock painters without color.
    local function line(c) return gray(c[1], c[2], c[3]), rgb and Theme.color(c, true) or nil end
    local edge, edge_rgb = line(t.edge)
    local rule, rule_rgb = line(t.row_line)
    local head_rule, head_rule_rgb = line(t.head_line)
    return {
        rgb = rgb,
        night = night,
        paper = fill(t.paper),
        sage = fill(t.rail_active),
        paper8 = gray(t.paper[1], t.paper[2], t.paper[3]),
        -- Text tones are the theme's tokens (the same values as before by day).
        ink = gray(t.ink[1], t.ink[2], t.ink[3]),
        muted = gray(t.muted[1], t.muted[2], t.muted[3]),
        disabled = gray(t.disabled[1], t.disabled[2], t.disabled[3]),
        rule = rule, rule_rgb = rule_rgb,
        head_rule = head_rule, head_rule_rgb = head_rule_rgb,
        edge = edge, edge_rgb = edge_rgb,
        -- The reader sheets' offset shadow (the theme's shadow token, #C9CBC2,
        -- 2 units down); gray without color or at night.
        shadow = gray(t.shadow[1], t.shadow[2], t.shadow[3]),
        shadow_rgb = rgb and BB.ColorRGB32(t.shadow[1], t.shadow[2], t.shadow[3], 0xFF) or nil,
    }
end

-- ── Sheet ───────────────────────────────────────────────────────────────
local Sheet = Popup:extend{ kobo_sheet = true }
M.Sheet = Sheet

-- KoboPopup glyph names → approved row glyphs.
local aliases = {
    ["book-action-book"] = "book", ["book-action-plus"] = "plus", ["book-action-info"] = "info",
    ["book-action-check"] = "check", ["book-action-more"] = "ellipsis", ["book-action-folder"] = "folder",
    ["book-action-download"] = "download", ["book-action-x"] = "x", ["book-action-back"] = "back",
    ["book-action-sync"] = "refresh", ["book-action-trash"] = "trash", ["arrow-right"] = "arrow",
    -- The panel's "···" (round dots, the row glyph tone), shared with the reader sheets.
    ellipsis = "ellipsis",
}
-- header-back is the panel's Back arrow (←) in ink.
local tones = { x = "ink", ["arrow-right"] = "muted", ["header-back"] = "ink" }
local present = {}

local function exists(file)
    if present[file] == nil then present[file] = lfs.attributes(file, "mode") == "file" end
    return present[file] and file
end

-- tone "off" is a disabled row: muted/<glyph>-off.svg (#999), else the muted glyph.
-- At night evergreen glyphs take the ink tone (see the palette).
local function glyphFile(name, tone, night)
    local glyph = name == "header-back" and "back" or aliases[name] or name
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

-- "arrow-up" (Download next) is the Home footer's Up arrow: Lucide Fine, in
-- KOReader's user icons folder beside the patches. It is one ink drawing, so it
-- is painted in the color the other row glyphs have: the palette accent, its
-- gray without color, ink at night, the disabled gray on a greyed row.
local up_arrow = directory .. "../icons/lucide-fine/arrow_upward.svg"
local function upArrow(sheet, size, tone)
    local file = exists(up_arrow)
    if not file then return end
    local resolved, colors = Theme.resolved(), sheet.colors or {}
    local color = tone == "off" and resolved.disabled or colors.night and resolved.ink or resolved.icon
    if not colors.rgb then
        local luma = Theme.luma(color)
        color = { luma, luma, luma }
    end
    return Theme.tintedIcon(file, sheet:u(size), color)
end

function Sheet:icon(name, size, tone)
    local night = self.colors and self.colors.night
    if name == "arrow-up" then
        local arrow = upArrow(self, size, tone)
        if arrow then return arrow end
        name = "download" -- the Lucide Fine icons are not installed
    end
    -- List checks use the theme's check tone, as the panel's do: the accent
    -- (or ink with that accent off) in color, the ink set without color or at
    -- night.
    if tone == "check" then
        tone = "ink"
        if not night and self.colors and self.colors.rgb then
            local set, tint = Theme.iconTone("check")
            local ink = tint and glyphFile(name, "ink")
            if ink then return Theme.tintedIcon(ink, self:u(size), tint) end
            tone = set
        end
        local file = glyphFile(name, tone, false)
        if file then return Icon:new{ file = file, width = self:u(size), height = self:u(size), alpha = true } end
    end
    -- Evergreen glyphs take the palette accent: painted from the ink glyph
    -- unless the generated green set is that exact color.
    if not night and self.colors and self.colors.rgb and name ~= "header-back"
            and (tone or tones[name] or "green") == "green" then
        local set, tint = Theme.iconTone("green")
        local ink = tint and glyphFile(name, "ink")
        if ink then return Theme.tintedIcon(ink, self:u(size), tint) end
        tone = set
    end
    local file = glyphFile(name, tone, night)
    if not file then return Popup.icon(self, name, size) end
    return Icon:new{ file = file, width = self:u(size), height = self:u(size), alpha = true }
end

-- A sheet row glyph at `px` device pixels, for Fern rows drawn outside a sheet
-- (the file browser and folder chooser): the same file, tone and palette
-- accent as the rows here. tone "check" is the list check's tone.
function M.rowGlyph(name, px, tone)
    local proxy = setmetatable({ colors = M.palette() }, { __index = Sheet })
    function proxy.u(_, n) return n end
    return Sheet.icon(proxy, name, px, tone)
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

-- Rules are one design unit, as on the reader sheets (KoboActionSheet's
-- max(1, u(1))): three device pixels on the Libra Colour. Never thinner than
-- the preview's one CSS pixel (floor of the scale).
function Sheet:hairline()
    return math.max(1, self:u(1))
end

-- Stock LineWidget paints through the 8-bit painter, which turns a color
-- into its gray: in color a rule paints its RGB token instead.
local ColorLine = Line:extend{}
function ColorLine:paintTo(bb, x, y)
    if self.rgb and bb.paintRectRGB32 and bb:getType() == BB.TYPE_BBRGB32 then
        return bb:paintRectRGB32(x, y, self.dimen.w, self.dimen.h, self.rgb)
    end
    return Line.paintTo(self, bb, x, y)
end

function Sheet:rule(width, color, rgb)
    if not color then color, rgb = self.colors.rule, self.colors.rule_rgb end
    return ColorLine:new{ background = color, rgb = rgb, dimen = rect(0, 0, width, self:hairline()) }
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
-- stock Button does), checked (a trailing check only, as on the panel), native (a
-- native or plugin callback: see surfaceBeneath).
-- A row with only a hold callback is enabled with a no-op tap, like a stock
-- Button without a callback. A false callback counts as none.
function Sheet:action(label, icon, callback, show_arrow, options)
    options = options or {}
    callback = callback or nil
    local hold = options.hold or nil
    local enabled = (callback ~= nil or hold ~= nil) and options.enabled ~= false
    local width = self.body_width
    local fill = self.colors.paper
    local trailing = enabled and callback and show_arrow ~= false and self:icon("arrow-right", 17)
        -- The chosen row's check is its only mark (no fill), in the panel's
        -- check tone at the panel's size (18 units here, 20 there: 45 px).
        or options.checked and self:icon("check", 18, "check")
    local line = Horizontal:new{ align = "center" }
    local used = self:u(4)
    if icon then
        line[#line + 1] = self:icon(icon, 18, not enabled and "off" or nil)
        line[#line + 1] = HSpace:new{ width = self:u(10) }
        used = used + self:u(28)
        if self.unindented then self.indent_late = true end
        self.icon_column = true
    elseif options.checked == nil then
        -- A choice list (checked rows) has no glyphs and keeps its edge.
        if self.icon_column then
            line[#line + 1] = HSpace:new{ width = self:u(28) }
            used = used + self:u(28)
        else
            self.unindented = true
        end
    end
    if trailing then used = used + self:u(25) end
    local text_width = width - used
    -- Long labels wrap to two lines and end in an ellipsis; the row grows to fit them.
    local text = self:box(label, 15, text_width, false, not enabled and self.colors.disabled or nil, 2, fill)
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
    -- The one close target (KoboPopup.closeMetrics: at least 9 mm, the
    -- status popups' ×); 47 units at this base without it.
    local shared = package.loaded.kobo_popup
    local close_w = shared and shared.closeMetrics and shared.closeMetrics().hit_w or self:u(47)
    local close = self:control({ id = "close", icon = "x", run = function() self:close() end }, close_w, "plain")
    -- Action rows without a glyph share the text edge of the iconed rows on
    -- their page (as panel rows do). A page whose first glyph comes after an
    -- unindented row is built once more, knowing it has glyphs.
    local page_key = tostring(self.page)
    local function build(body_width)
        local function fill()
            self.back = nil
            self.body_width = body_width
            self.layout = { { close } }
            self.body = Vertical:new{ align = "left" }
            self.icon_column = self.icon_pages and self.icon_pages[page_key] or false
            self.unindented, self.indent_late = false, false
            self.build(self)
        end
        fill()
        if self.indent_late then
            self.icon_pages = self.icon_pages or {}
            self.icon_pages[page_key] = true
            self.body:free()
            fill()
        end
        return self.body
    end
    -- With the shared scroll bar (R84) the bar sits on the frame's side edge:
    -- the scroll box runs to the frame's inner edge and the body keeps its
    -- full width (the right padding holds stock's three track widths).
    -- Without it, the stock scroll container reserves three track widths on
    -- the right, and a page that scrolled last time is built at that width
    -- directly, so refreshes build its body once.
    local track = self:u(3)
    local bars = Popup.scrollBars and Popup.scrollBars()
    local full_width, scroll_width = width - 2 * padding, width - 2 * padding - 3 * track
    local narrow = was_scrolling and not bars
    local body_widget = build(narrow and scroll_width or full_width)

    local back
    if self.back then
        back = self:control({ id = "back", icon = "header-back", run = self.back }, self:u(44), "plain")
    end
    -- Back keeps its approved place (lead 2, 44 wide, gap 4). The × keeps its
    -- glyph where the 40-unit control drew it; the larger hit area grows
    -- outward on both sides, into the 6 units of slack at the right.
    local lead = back and self:u(2) or self:u(14)
    local header = Horizontal:new{ align = "center", HSpace:new{ width = lead } }
    local grow = self:u(47) - self:u(40)
    local title_width = width - lead - self:u(46) - math.floor(grow / 2)
    local header_h = self:u(52)
    if back then
        header[#header + 1] = back
        header[#header + 1] = HSpace:new{ width = self:u(4) }
        title_width = title_width - self:u(48)
    elseif self.header_cover or self.header_icon then
        local slot_width = self:u(self.header_book and 31 or 21)
        local slot_height = self:u(self.header_book and 47 or 21)
        local leading
        if self.header_cover then
            leading = has_hardcover and hardcoverCover(self.header_cover, slot_width, slot_height)
                or Image:new{ image = self.header_cover, image_disposable = false }
        else
            leading = self:icon(self.header_icon, 21)
        end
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
    self.scroll = nil
    if body_widget:getSize().h > max_body then
        local scroll
        if bars then
            scroll = bars.edge(Scroll:new{
                dimen = rect(0, 0, width - padding, math.max(self:u(42), max_body)),
                scroll_bar_width = track, show_parent = self, body_widget,
            })
        else
            if not narrow then
                body_widget:free()
                body_widget = build(scroll_width)
            end
            scroll = Scroll:new{
                dimen = rect(0, 0, width - 2 * padding, math.max(self:u(42), max_body)),
                scroll_bar_width = track, show_parent = self, body_widget,
            }
        end
        self.scroll = scroll
        if old_offset then
            old_offset.y = math.min(old_offset.y, math.max(0, body_widget:getSize().h - scroll.dimen.h))
            scroll:setScrolledOffset(old_offset)
        end
        body_widget = scroll
    elseif narrow then
        -- The page no longer needs to scroll: lay it out at full width.
        body_widget:free()
        body_widget = build(full_width)
    end
    self.built_page = self.page
    if back then table.insert(self.layout[1], 1, back) end
    local inner = Vertical:new{ align = "left", header, self:rule(width, self.colors.head_rule, self.colors.head_rule_rgb),
        Horizontal:new{ HSpace:new{ width = padding }, body_widget },
    }
    local edge_rgb = self.colors.edge_rgb
    self.frame = Frame:new{ bordersize = border, radius = self:u(11), padding = 0,
        background = self.colors.paper, color = edge_rgb and self.colors.paper8 or self.colors.edge, inner }
    if edge_rgb then
        -- In color the outline is the shared RGB token, painted over the
        -- stock border (drawn in paper) where the reader sheets paint theirs.
        local frame, paint = self.frame, self.frame.paintTo
        function frame:paintTo(bb, x, y)
            paint(self, bb, x, y)
            if bb:getType() ~= BB.TYPE_BBRGB32 then return end
            local size = self:getSize()
            bb:paintBorderRGB32(x, y, size.w, size.h, self.bordersize, edge_rgb, self.radius,
                G_reader_settings:nilOrTrue("anti_alias_ui"))
        end
    end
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

-- The frame as the band's Center places it.
local function frameRect(self)
    local size = self.frame:getSize()
    local band = self.band or self.dimen
    return rect(math.floor((self.dimen.w - size.w) / 2), (band.y or 0) + math.floor((band.h - size.h) / 2),
        size.w, size.h)
end

-- The offset shadow is part of the painted area, as on the reader sheets, so
-- a refresh or the close covers it. It stays inside the band: a full-height
-- sheet leaves 8 units of the band free (max_body), the shadow takes 2.
function Sheet:bounds()
    local r = frameRect(self)
    r.h = r.h + self:u(2)
    return r
end

function Sheet:paintTo(bb, x, y)
    local colors, r = self.colors, frameRect(self)
    local fx, fy, radius = x + r.x, y + r.y + self:u(2), self:u(11)
    if colors.shadow_rgb and bb:getType() == BB.TYPE_BBRGB32 then
        bb:paintRoundedRectRGB32(fx, fy, r.w, r.h, colors.shadow_rgb, radius)
    else
        bb:paintRoundedRect(fx, fy, r.w, r.h, colors.shadow, radius)
    end
    Popup.paintTo(self, bb, x, y)
    if self.painted_bounds then self.painted_bounds.h = self.painted_bounds.h + self:u(2) end
end

-- A tap outside the sheet closes it, as on the reader sheets (U3: every popup
-- closes by a tap outside). A tap on the sheet's own paper does nothing.
function Sheet:onOutside(_, ges)
    local pos = ges and ges.pos
    if pos and self.frame and self.visible and not self:bounds():contains(pos) then self:close() end
    return true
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
-- U9 (stay where the reader was): runs a row's native callback with the
-- sheet kept open. The callback's own close of this sheet is skipped, then
-- the sheet rebuilds on the same page, so the row shows the new state (a
-- status filled, Add turned into Remove). `hold` (optional) names list
-- refreshes, { object, method } pairs, held until the sheet closes, so the
-- list under the sheet (Home's dithered grid among them) does not repaint
-- under it: the one refresh it took on close stays on close. Use drop
-- when the sheet already combines those updates in its close callback.
local function pack(...) return { n = select("#", ...), ... } end

function M.stay(sheet, fn, hold)
    local close = UIManager.close
    local active = true
    local function skip(um, widget, ...)
        if active and widget == sheet then return end
        return close(um, widget, ...)
    end
    UIManager.close = skip
    local saved = {}
    sheet._fern_held = sheet._fern_held or {}
    for __, pair in ipairs(hold or {}) do
        local object, method = pair[1], pair[2]
        local real = type(object) == "table" and object[method]
        if type(real) == "function" then
            saved[#saved + 1] = { object, method, rawget(object, method) }
            object[method] = function(_self, ...)
                if pair.drop then return end
                local held = sheet._fern_held
                for __, entry in ipairs(held) do
                    if entry.object == object and entry.method == method then entry.args = pack(...); return end
                end
                held[#held + 1] = { object = object, method = method, real = real, args = pack(...) }
            end
        end
    end
    local ok, err = pcall(fn)
    for __, entry in ipairs(saved) do entry[1][entry[2]] = entry[3] end
    -- Another wrapper put on close meanwhile stays; ours only passes through.
    if UIManager.close == skip then UIManager.close = close else active = false end
    if not sheet._fern_stay_closed then
        sheet._fern_stay_closed = true
        local closed = sheet.closed
        sheet.closed = function(...)
            local held = sheet._fern_held or {}
            sheet._fern_held = nil
            if closed then closed(...) end
            for __, entry in ipairs(held) do
                pcall(entry.real, entry.object, unpack(entry.args, 1, entry.args.n))
            end
        end
    end
    if sheet.visible then sheet:refresh() end
    if not ok then error(err, 0) end
end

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
-- Actions sheet in `plus_dialog`, the footer More sheet and the floating Home
-- folder) when Home or the FileManager goes away, as when a book opens. A stock
-- plus dialog is left to FileManager.
function M.closeAll(manager)
    if not manager then return end
    local folder = manager._fern_folder
    if folder then
        manager._fern_folder = nil
        folder:close()
    end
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

local selection_statuses = { "reading", "abandoned", "complete" }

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
    for rank, status in ipairs(selection_statuses) do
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

local function selectionTitle(manager)
    local count = countSelected(manager)
    local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
    return count > 0 and T(N_("%1 book selected", "%1 books selected", count), count)
        or _("No books selected")
end

-- Bulk status uses KOReader's summary writer and status cache. The selection
-- remains active and one refresh on close updates the grid and footer.
local function bulkStatus(p, manager, status, BookList, refreshOnClose)
    local util = require("apps/filemanager/filemanagerutil")
    local saved = {}
    for file in pairs(manager.selected_files) do
        if BookList.getBookStatus(file) ~= status then
            local doc = BookList.getDocSettings(file)
            local previous = doc:readSetting("summary")
            local summary = {}
            for key, value in pairs(previous or {}) do summary[key] = value end
            summary.status = status
            util.saveSummary(doc, summary)
            BookList.setBookInfoCacheProperty(file, "status", status)
            saved[file] = { summary = previous, had_sidecar = doc.source_candidate ~= nil }
        end
    end
    if not next(saved) then return end
    refreshOnClose()
    p:refresh()
    local Undo = package.loaded.kobo_undo
    if not Undo then return end
    Undo.show{
        text = _("Reading status changed"),
        undo = function()
            for file, prior in pairs(saved) do
                local doc = BookList.getDocSettings(file)
                if prior.summary then doc:saveSetting("summary", prior.summary)
                else doc:delSetting("summary") end
                -- A status on an unopened book creates a sidecar. Remove
                -- only that metadata file when it has no other settings.
                local key = next(doc.data)
                if not prior.had_sidecar and key == "doc_path" and next(doc.data, key) == nil then
                    doc:purge(nil, { doc_settings = true })
                else
                    doc:flush()
                end
                BookList.resetBookInfoCache(file)
            end
            if p.visible then p:refresh()
            elseif manager.file_chooser then manager.file_chooser:refreshPath() end
        end,
    }
end

local function selectionPages(manager, getSpecs, live)
    local slots = selectionSlots(manager)
    local function groups() return place(getSpecs(), slots, "options") end
    return {
        -- The selection's header glyph is the Select books glyph; "View
        -- selected books" keeps the list glyph, so one screen never shows it twice.
        root = { icon = "list-checks", build = function(p, open)
            p.title = selectionTitle(manager)
            local grouped = groups()
            local root = grouped.root or {}
            for _, item in ipairs(root) do
                if item.rank < 2 then p:native(item.spec, item.label, item.icon, item.arrow) end
            end
            p:action(_("Reading status"), "book-check", function() open("status") end, true,
                { enabled = anyEnabled(grouped.status) })
            for _, item in ipairs(root) do
                if item.rank >= 2 then p:native(item.spec, item.label, item.icon, item.arrow) end
            end
            p:action(_("Selection & file options"), "ellipsis", function() open("options") end, true)
        end },
        status = { title = _("Reading status"), build = function(p)
            local group = groups().status
            if not live then return addAll(p, group) end
            local BookList = live.BookList
            local current
            for file in pairs(manager.selected_files) do
                local status = BookList.getBookStatus(file)
                if current and current ~= status then current = nil; break end
                current = status
            end
            for _, item in ipairs(group or {}) do
                local status = selection_statuses[item.rank]
                local checked = status == current
                p:action(M.label(item.spec), nil, function()
                    bulkStatus(p, manager, status, BookList, live.refreshOnClose)
                end, false, { checked = checked, enabled = not checked and M.enabled(item.spec) })
            end
        end },
        options = { title = _("Selection & file options"), build = function(p, open)
            if live then p.title = selectionTitle(manager) end
            local grouped = groups()
            local placed = false
            local function navigation()
                if placed then return end
                placed = true
                p:action(_("Highlights & bookmarks"), "pen", function() open("annotations") end, true,
                    { enabled = anyEnabled(grouped.annotations) })
                p:action(_("Files & folders"), "folder", function() open("files") end, true,
                    { enabled = grouped.files ~= nil })
            end
            for _, item in ipairs(grouped.options or {}) do
                if item.rank > 2 then navigation() end
                if not live or item.rank > 2 then
                    p:native(item.spec, item.label, item.icon, item.arrow)
                elseif (item.rank == 1 and not live.all_selected)
                        or (item.rank == 2 and countSelected(manager) > 0) then
                    local label = M.label(item.spec)
                    p:action(label, M.semantic(label), function()
                        local count = countSelected(manager)
                        M.stay(p, function()
                            item.spec.callback()
                            local selected = countSelected(manager)
                            live.all_selected = item.rank == 1 and selected > 0
                            if count ~= selected then live.refreshOnClose() end
                        end, { { manager.file_chooser, "updateItems", drop = true } })
                    end, false, { enabled = M.enabled(item.spec) })
                end
            end
            navigation()
        end },
        annotations = { title = _("Highlights & bookmarks"), build = function(p) addAll(p, groups().annotations) end },
        files = { title = _("Files & folders"), build = function(p) addAll(p, groups().files) end },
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

-- The folder chooser for a target folder, starting at `start`. `choose` gets the
-- chosen folder. Without the chooser widget nothing opens.
function M.pickFolder(title, start, choose)
    local found, PathChooser = pcall(require, "ui/widget/pathchooser")
    if not found or type(PathChooser) ~= "table" or not PathChooser.new then return false end
    UIManager:show(PathChooser:new{
        title = title, select_directory = true, select_file = false, show_files = false,
        path = start, onConfirm = choose,
    })
    return true
end

-- Move to… and Copy to… ask for the target folder first: the native buttons
-- paste into the folder on screen, which at Home is where the books already
-- are, so they moved nothing. The native confirmation (and its overwrite
-- choice) then runs for the chosen folder.
local function targetSpec(manager, spec, move)
    return setmetatable({
        callback = function()
            -- Without the folder-aware confirmation, the native button runs as before.
            if not manager.showCopyMoveSelectedFilesDialog then return spec.callback() end
            local chooser = manager.file_chooser
            M.pickFolder(move and _("Move to") or _("Copy to"), chooser and chooser.path, function(folder)
                manager.cutfile = move
                manager:showCopyMoveSelectedFilesDialog(function()
                    if manager.plus_dialog then UIManager:close(manager.plus_dialog) end
                end, folder)
            end)
        end,
    }, { __index = spec })
end

-- options.back reopens the sheet this one was reached from (Home More).
function M.showPlus(manager, options)
    options = options or {}
    local function getSpecs()
        local _title, rows = manager:getPlusDialogButtons()
        local specs = flatten(rows)
        if manager.selected_files then
            for index, spec in ipairs(specs) do
                local label = M.label(spec)
                if label == _("Move") or label == _("Copy") then
                    specs[index] = targetSpec(manager, spec, label == _("Move"))
                end
            end
        end
        return specs
    end
    local pages, refresh_grid
    local chooser = manager.file_chooser
    if manager.selected_files then
        local live
        local util = require("apps/filemanager/filemanagerutil")
        local chrome = package.loaded.kobo_reader_chrome
        local home = chrome and chrome.homePath and chrome.homePath()
            or util.getHomeFolder and util.getHomeFolder()
        local ok, BookList = pcall(require, "ui/widget/booklist")
        if home and chooser and chooser.path and chooser.path:gsub("/+$", "") == home:gsub("/+$", "")
                and ok and BookList.getBookStatus and chooser.refreshPath then
            live = { BookList = BookList,
                refreshOnClose = function() refresh_grid = true end }
        end
        pages = selectionPages(manager, getSpecs, live)
    else
        local groups = place(getSpecs(), folderSlots(manager), "folder")
        -- The approved sheet titles this page "Folder actions"; the native title is the path.
        -- Remove from folder shortcuts stays (U9) and its row turns into Add;
        -- Add closes the sheet for stock's name dialog, as the browser's
        -- folder sheet does.
        local folder = manager.file_chooser and manager.file_chooser.path
        local browser = package.loaded.fern_library_browser
        pages = { root = { title = _("Folder actions"), icon = "folder",
            back = options.back, build = function(p)
                for __, item in ipairs(groups.folder or {}) do
                    local label = M.label(item.spec)
                    local shortcut = label == _("Add to folder shortcuts") or label == _("Remove from folder shortcuts")
                    if not (shortcut and browser and browser.shortcutRow and browser.shortcutRow(p, folder, function()
                            if manager.updateTitleBarPath then manager:updateTitleBarPath(folder) end
                        end, "folder")) then
                        p:native(item.spec, item.label, "folder", item.arrow)
                    end
                end
            end } }
    end
    local sheet
    sheet = Sheet:new{
        context = { ui = manager },
        build = M.pages(pages, "root"),
        closed = function()
            if manager.plus_dialog == sheet then manager.plus_dialog = nil end
            if refresh_grid and manager.file_chooser == chooser then chooser:refreshPath() end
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
-- Home and every folder above it show the same sheets: Folder actions from +,
-- and the selection Actions sheet while selecting. The stock handler remains
-- for a file manager without a file chooser.
local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
if ok and type(FileManager) == "table" and FileManager.onShowPlusMenu and not FileManager._kobo_home_sheets then
    FileManager._kobo_home_sheets = FileManager.onShowPlusMenu
    function FileManager:onShowPlusMenu(...)
        if self.file_chooser and self.getPlusDialogButtons then return M.showPlus(self) end
        return FileManager._kobo_home_sheets(self, ...)
    end
end

package.loaded.kobo_home_sheets = M
return M
