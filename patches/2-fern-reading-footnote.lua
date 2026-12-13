--[[
Fern footnotes (gallery "Footnote popup", approved).

1. Footnotes open in a popup by default (QR10): a tap on a note reference
   shows the note over the page instead of jumping to it. Stock's own
   setting does it (Settings › Links › Footnotes › Show footnotes in popup,
   off in stock). Fern turns it on once, at the first start with this patch;
   a reader who turns it off keeps that choice.

2. The popup is a Fern sheet (D2): the reader sheet's frame, inset from the
   screen edges, with the sheet's header (the note glyph, "Note 12" from the
   reference's own text, or "Note", and ×), the note, and "Go to note ›"
   (stock's swipe west or Press: jump to the note in the book). It sits at
   the bottom edge, or at the top when the reference is under it, so the
   reference stays in view.
   The note stays stock's: its HTML (lists, emphasis, links' text), the
   reader's footnote font settings, scrolling a long note, hold to look a
   word up, swipe down to close, and a tap on another reference showing that
   note in one tap. The text takes the sheet's body margins instead of the
   page's. Same refreshes as stock: one when it opens, one when it closes.

Set the reader setting kobo_reader_sheets_off to true for stock behavior.
]]
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

function M.popupDefault(settings)
    if not (settings and settings.has and settings.saveSetting) then return end
    if settings:has("fern_footnote_popup_default") then return end
    if not settings:has("footnote_link_in_popup") then
        settings:saveSetting("footnote_link_in_popup", true)
    end
    settings:saveSetting("fern_footnote_popup_default", true)
end
if not disabled() then pcall(M.popupDefault, G_reader_settings) end

-- ── 2. The Fern sheet ───────────────────────────────────────────────────
function M.sheet()
    local Sheet = package.loaded.kobo_action_sheet
    if type(Sheet) == "table" then return Sheet end
    local ok, loaded = pcall(dofile, directory .. "KoboActionSheet.lua")
    if ok and type(loaded) == "table" then return loaded end
    logger.warn("Fern footnote: KoboActionSheet.lua did not load:", loaded)
end

-- The note's number from its reference's own text ("12", "[3]", "*"); nil
-- when that text is not a short label.
function M.number(document, link)
    local xp = link and (link.a_xpointer or link.from_xpointer)
    if not (document and document.getTextFromXPointer and xp) then return end
    local ok, text = pcall(document.getTextFromXPointer, document, xp)
    if not ok or type(text) ~= "string" then return end
    text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[%[%(]", ""):gsub("[%]%)]$", "")
    if text ~= "" and #text <= 6 and not text:find("%s") then return text end
end

function M.title(number)
    return number and T(_("Note %1"), number) or _("Note")
end

-- The link and document of the note being shown (ReaderLink, below).
M.pending = nil

-- The sheet's metrics, from its own units.
function M.metrics(Sheet, screen_w)
    local u = Sheet.u
    local width = math.min(math.floor(screen_w * 0.85 + 0.5), u(425), screen_w - 2 * u(8))
    local border = math.max(1, u(1.5))
    return { u = u, width = width, border = border, inner = width - 2 * border, pad = u(12),
        margin = u(8), shadow = u(2), head_h = u(52), row_h = u(42), rule = math.max(1, u(1)),
        body_top = u(10), body_bottom = u(6), footer = u(7) }
end

-- A single-page note: the note's own height, so nothing blank is painted
-- under it (stock pushed the blank area off the screen's bottom edge).
function M.fitHeight(shw, h)
    if not (shw and shw.htmlbox_widget and h and h > 0 and h < (shw.height or 0)) then return end
    shw.height = h
    shw.htmlbox_widget.dimen.h = h
    if shw.v_scroll_bar then shw.v_scroll_bar.height = h end
    if shw[1] then shw[1]._size = nil end
    local Geom = require("ui/geometry")
    shw.dimen = Geom:new(shw[1] and shw[1]:getSize() or { w = shw.width, h = h })
end

-- The stock row holding the note (htmlwidget and its right span).
local function findRow(widget, html, depth)
    if type(widget) ~= "table" or (depth or 0) > 5 then return end
    for _, child in ipairs(widget) do
        if child == html then return widget end
        local found = findRow(child, html, (depth or 0) + 1)
        if found then return found end
    end
end

-- Builds the Fern frame around the note stock laid out. Returns true.
function M.frame(widget, Sheet, m, link, number)
    local BD = require("ui/bidi")
    local Device = require("device")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local LineWidget = require("ui/widget/linewidget")
    local TextWidget = require("ui/widget/textwidget")
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local Screen = Device.screen
    local u = m.u
    local p = Sheet.palette()
    local row = findRow(widget.container, widget.htmlwidget)
    if not row then return false end
    -- The bar on the sheet's side edge (R84): stock's right padding after
    -- the note moves into the gap before the bar, so the text keeps its
    -- width and place.
    local bars = package.loaded.fern_scroll_bar
    if not bars then
        local ok_b, loaded = pcall(dofile, directory .. "FernScrollBar.lua")
        bars = ok_b and type(loaded) == "table" and loaded or nil
    end
    local after = row[2]
    if bars and type(bars.push) == "function" and #row == 2 and row[1] == widget.htmlwidget and type(after) == "table"
            and type(after.width) == "number" and after.width > 0 and #after == 0
            and bars.push(widget.htmlwidget, after.width) then
        after.width = 0
    end
    local single = widget.htmlwidget.getSinglePageHeight and widget.htmlwidget:getSinglePageHeight()
    if single then M.fitHeight(widget.htmlwidget, single + u(4)) end
    row._size = nil

    -- Header: the note glyph, the serif title, ×.
    local glyph = Sheet.glyphWidget("sheet-note", u(21), "green")
    local close = Sheet.glyphWidget("x", u(19), "ink")
    local title_w = m.inner - 2 * u(14) - u(21) - u(10) - u(36) - u(10)
    local title = TextWidget:new{ text = M.title(number), face = Sheet.fontFace(u(21), "NotoSerif-Bold.ttf"),
        fgcolor = p.ink, max_width = title_w }
    local used = u(14) + u(21) + u(10) + title:getSize().w
    local close_x = m.inner - u(14) - u(36) + u(8) + math.floor((u(36) - u(19)) / 2)
    local header = HorizontalGroup:new{
        HorizontalSpan:new{ width = u(14) }, glyph, HorizontalSpan:new{ width = u(10) }, title,
        HorizontalSpan:new{ width = math.max(0, close_x - used) }, close,
    }
    local function band(h, child)
        local CenterContainer = require("ui/widget/container/centercontainer")
        return CenterContainer:new{ dimen = Geom:new{ w = m.inner, h = h }, ignore = "width", child }
    end
    local parts = {
        band(m.head_h, header),
        LineWidget:new{ dimen = Geom:new{ w = m.inner, h = m.rule }, background = p.head_line },
        VerticalSpan:new{ width = m.body_top },
        row,
        VerticalSpan:new{ width = m.body_bottom },
    }
    local follow = widget.follow_callback ~= nil
    if follow then
        local label = TextWidget:new{ text = _("Go to note"), face = Sheet.fontFace(u(15)), fgcolor = p.ink }
        local arrow = Sheet.glyphWidget("arrow", u(17), "muted")
        local go = HorizontalGroup:new{
            HorizontalSpan:new{ width = m.pad }, label,
            HorizontalSpan:new{ width = math.max(0, m.inner - 2 * m.pad - label:getSize().w - u(17) - u(2)) },
            arrow,
        }
        parts[#parts + 1] = band(m.row_h, go)
    end
    parts[#parts + 1] = VerticalSpan:new{ width = m.footer }
    local body = VerticalGroup:new(parts)
    body.align = "left"
    local body_h = body:getSize().h
    local frame_h = body_h + 2 * m.border
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local x = math.floor((sw - m.width) / 2)
    local y = sh - m.margin - m.shadow - frame_h
    -- At the top when the reference would be under the sheet.
    if link and link.link_y and link.link_y >= y - u(4) then y = m.margin end

    local Frame = WidgetContainer:extend{}
    function Frame:getSize() return Geom:new{ w = m.width, h = frame_h + m.shadow } end
    function Frame:paintTo(bb, px, py)
        self.dimen = Geom:new{ x = px, y = py, w = m.width, h = frame_h + m.shadow }
        local paper = (Sheet.paintFrame(bb, px, py, m.width, frame_h) or {}).paper
        self[1]:paintTo(bb, px + m.border, py + m.border)
        -- In color, the note's white page takes the sheet's paper (white
        -- times paper is paper; the ink stays ink). In gray they are equal.
        local box = widget.htmlwidget and widget.htmlwidget.htmlbox_widget
        local d = box and box.dimen
        if paper and d and d.x and bb and bb.multiplyRectRGB and Screen.isColorEnabled and Screen:isColorEnabled() then
            pcall(bb.multiplyRectRGB, bb, d.x, d.y, d.w, d.h, paper)
        end
        -- Hit areas, on the screen: ×, and Go to note.
        local close_w = u(14) + u(36) + u(6)
        local close_left = BD.mirroredUILayout() and m.border or m.width - m.border - close_w
        widget._fern_targets = {
            { id = "close", rect = Geom:new{ x = px + close_left, y = py, w = close_w, h = m.head_h + m.border } },
        }
        if follow then
            widget._fern_targets[2] = { id = "follow", rect = Geom:new{ x = px, y = py + m.border + body_h - m.footer - m.row_h,
                w = m.width, h = m.row_h } }
        end
    end
    local frame = Frame:new{ body }
    local At = WidgetContainer:extend{}
    function At:getSize() return Geom:new{ w = sw, h = sh } end
    function At:paintTo(bb, px, py) self[1]:paintTo(bb, px + x, py + y) end
    widget.container = frame
    widget[1] = At:new{ dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }, frame }
    -- Stock's height describes a full-width popup at the bottom. Clear
    -- immediately when dismissing the Fern frame or tapping outside it.
    widget.height = nil
    widget._fern_frame = { x = x, y = y, w = m.width, h = frame_h }
    return true
end

-- MuPDF needs explicit font resources for the body. Its built-in fallback
-- for an unknown font name is a different serif family.
local body_css = [[
@font-face { font-family: 'Fern Footnote'; src: url('NotoSerif-Regular.ttf'); }
@font-face { font-family: 'Fern Footnote'; src: url('NotoSerif-Italic.ttf'); font-style: italic; }
@font-face { font-family: 'Fern Footnote'; src: url('NotoSerif-Bold.ttf'); font-weight: bold; }
@font-face { font-family: 'Fern Footnote'; src: url('NotoSerif-BoldItalic.ttf'); font-style: italic; font-weight: bold; }
body { font-family: 'Fern Footnote'; }
]]

local ok_fw, FootnoteWidget = pcall(require, "ui/widget/footnotewidget")
if ok_fw and type(FootnoteWidget) == "table" and type(FootnoteWidget.init) == "function" then
    local stock_init = FootnoteWidget.init
    FootnoteWidget.init = function(self, ...)
        local Sheet = not disabled() and M.sheet()
        if not Sheet then return stock_init(self, ...) end
        local Device = require("device")
        local Screen = Device.screen
        local m = M.metrics(Sheet, Screen:getWidth())
        local pending = M.pending or {}
        -- The note takes the sheet's body margins, inside the frame.
        local original_margins = self.doc_margins
        local margins = original_margins or {}
        self.doc_margins = { left = m.pad, right = m.pad, top = margins.top, bottom = margins.bottom }
        local ok_sh, ScrollHtmlWidget = pcall(require, "ui/widget/scrollhtmlwidget")
        local raw = ok_sh and rawget(ScrollHtmlWidget, "new")
        if ok_sh then
            local base = ScrollHtmlWidget.new
            local shrink = Screen:getWidth() - m.inner
            local use_serif = self.font_face == "Noto Sans" and not self.css
                and not G_reader_settings:isTrue("footnote_popup_use_book_font")
            local link_y = pending.link and pending.link.link_y
            local max_height
            if link_y then
                -- Leave the reference visible even when the note needs scrolling.
                local above = link_y - (self.doc_font_size or 0)
                local below = Screen:getHeight() - link_y
                local side = math.max(above, below)
                local chrome = m.head_h + m.rule + m.body_top + m.body_bottom + m.footer
                    + 2 * m.border + m.shadow + (self.follow_callback and m.row_h or 0)
                max_height = math.max(1, side - m.margin - m.u(4) - 1 - chrome)
            end
            ScrollHtmlWidget.new = function(class, o, ...)
                if type(o) == "table" and o.width then
                    o.width = o.width - shrink
                    if max_height and o.height then o.height = math.min(o.height, max_height) end
                    if use_serif then
                        o.html_resource_directory = "fonts/noto"
                        o.css = (o.css or "") .. "\n" .. body_css
                    end
                end
                return base(class, o, ...)
            end
        end
        local ok, err = pcall(stock_init, self, ...)
        if ok_sh then rawset(ScrollHtmlWidget, "new", raw or nil) end
        if not ok then error(err, 0) end
        local built, why = pcall(M.frame, self, Sheet, m, pending.link, M.number(pending.document, pending.link))
        if not built or not why then
            logger.warn("Fern footnote: stock frame:", why)
            self:free()
            self.doc_margins = original_margins
            return stock_init(self, ...)
        end
        local link_y = pending.link and pending.link.link_y
        local frame = self._fern_frame
        if self.close_callback and link_y and link_y >= frame.y and link_y < frame.y + frame.h then
            -- A frame can still cover the reference on a very short screen.
            -- Keep the mark briefly when the popup itself is dismissed.
            local close_callback = self.close_callback
            local reader, document = pending.reader, pending.document
            self.close_callback = function()
                local page = document:getCurrentPage()
                local selected_link = reader.cur_selected_link
                UIManager:scheduleIn(G_defaults:readSetting("DELAY_CLEAR_HIGHLIGHT_S"), function()
                    if reader.ui.document == document and reader._fern_footnote_token == pending.token
                            and reader.cur_selected_link == selected_link and document:getCurrentPage() == page then
                        close_callback()
                    end
                end)
            end
        end
        local close = self.key_events and self.key_events.Close
        if close then
            local group = Device.input.group
            if group.PgFwd then close[#close + 1] = { group.PgFwd } end
            if group.PgBack then close[#close + 1] = { group.PgBack } end
        end
    end

    -- × and Go to note in the sheet; every other tap is stock's.
    local stock_tap = FootnoteWidget.onTapClose
    FootnoteWidget.onTapClose = function(self, arg, ges)
        local pos = ges and ges.pos
        for _, target in ipairs(self._fern_targets or {}) do
            if pos and target.rect:contains(pos) then
                if target.id == "close" then return self:onClose() end
                if target.id == "follow" then self:onFollow(); return true end
            end
        end
        return stock_tap(self, arg, ges)
    end
end

local ok_rl, ReaderLink = pcall(require, "apps/reader/modules/readerlink")
if ok_rl and type(ReaderLink) == "table" and type(ReaderLink.showAsFootnotePopup) == "function" then
    local stock_popup = ReaderLink.showAsFootnotePopup
    ReaderLink.showAsFootnotePopup = function(self, link, ...)
        local token = {}
        M.pending = { link = link, reader = self, document = self.document, token = token }
        local ok, result = pcall(stock_popup, self, link, ...)
        M.pending = nil
        if not ok then error(result, 0) end
        if result then self._fern_footnote_token = token end
        return result
    end
end

package.loaded.fern_reading_footnote = M
return M
