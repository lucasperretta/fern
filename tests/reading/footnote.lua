-- run-host:
-- covers: patches/2-fern-reading-footnote.lua patches/FernScrollBar.lua patches/KoboActionSheet.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- Footnotes (2-fern-reading-footnote.lua), on stock's own ReaderLink, FootnoteWidget and scrolling note:
-- 1. they open in a popup by default, once, keeping the reader's choice;
-- 2. the popup is a sheet: stock's note inside the sheet's frame, "Note 12" with ×, "Go to note ›", at the
--    bottom or, when the reference is under it, at the top; stock's taps, swipes and close otherwise;
-- 3. kobo_reader_sheets_off keeps stock's popup.
-- Stand-ins: MuPDF, which lays the note out, and the document that finds and marks it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ settings = { kobo_theme_intensity = "medium" } }
local UIManager, settings = k.ui.manager, k.settings
local BB, Geom, Size = require("ffi/blitbuffer"), require("ui/geometry"), require("ui/size")
local widgets = T.use("widgets")
local paint_icon = widgets.IconWidget.paintTo
function widgets.IconWidget:paintTo(bb, x, y) -- where the glyph is, to tap it
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    paint_icon(self, bb, x, y)
end
local mirrored = false
require("ui/bidi").mirroredUILayout = function() return mirrored end

-- MuPDF: a note of `single` px on one page, or of three pages without it.
local single, laid_out
T.module("ffi/mupdf", { openDocumentFromText = function(html, _magic, resources)
    laid_out = { html = html, resources = resources }
    return {
        layoutDocument = function() end,
        close = function() end,
        setColorRendering = function() end,
        getPages = function() return single and 1 or 3 end,
        openPage = function()
            return { close = function() end, getUsedBBox = function() return 0, 0, 100, single end,
                draw_new = function(_, _dc, w, h) return BB.new(w, h, BB.TYPE_BB8) end }
        end,
    }
end })
-- The book font's file, which only the renderer knows.
T.module("document/credocument", { engineInit = function()
    return { getFontFaceFilenameAndFaceIndex = function() end }
end })

local SW, SH = k.screen:getWidth(), k.screen:getHeight()
function k.screen.getWidth() return SW end
function k.screen.getHeight() return SH end

local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ReaderLink = require("apps/reader/modules/readerlink")
local log, marked, doc_text = {}, nil, "12"
local reader
local document = {
    configurable = { font_size = 18 },
    isLinkToFootnote = function() return true, "a number in superscript" end,
    getHTMLFromXPointer = function() return "<p>The harbour lights were moved inland.</p>" end,
    getTextFromXPointer = function() return doc_text end,
    getPageMargins = function() return { left = 60, right = 60, top = 10, bottom = 10 } end,
    getCurrentPage = function() return 1 end,
}
function document:highlightXPointer(xpointer)
    assert(reader.ui.document == self, "closed document access")
    marked = xpointer
    if not xpointer then log[#log + 1] = "clear" end
end
reader = setmetatable({ document = document, dialog = {},
    ui = { document = document, font = { font_face = "Noto Serif" } },
    onGotoLink = function() log[#log + 1] = "follow" end,
    onTap = function() log[#log + 1] = "tap-outside" end,
}, { __index = ReaderLink })
local references = 0
-- A reference this low is behind stock's own popup, so stock clears its mark late; the sheet never does.
local LOW = 1300
local function open(link_y)
    k.ui.reset()
    references = references + 1
    local link = { from_xpointer = "/a" .. references, a_xpointer = "/a", xpointer = "/note", link_y = link_y or 300 }
    ReaderLink.showAsFootnotePopup(reader, link)
    local windows = k.ui.windows()
    local popup = windows[#windows]
    popup[1]:paintTo(k.screen.bb, 0, 0)
    log = {}
    return popup
end
-- The row that holds the note: its width is the note's and the span beside it.
local function rowWidth(popup)
    local function find(widget)
        for _, child in ipairs(widget) do
            local found = child == popup.htmlwidget and widget or find(child)
            if found then return found end
        end
    end
    return find(popup.container):getSize().w
end
local function pending() return #UIManager._task_queue end
local function closed(popup) return not UIManager:isWidgetShown(popup) end
local stock = open() -- stock's own popup, before the patch
open(LOW):onClose()
check(#log == 0 and pending() == 1, "stock's popup clears a reference this low only after a delay")

-- ── 1. Popup by default ─────────────────────────────────────────────────
local M = T.patch("2-fern-reading-footnote")
check(package.loaded.fern_reading_footnote == M, "module published")
eq(settings.footnote_link_in_popup, true, "popup on at the first start")
eq(settings.fern_footnote_popup_default, true, "applied once")
local LuaSettings = require("luasettings")
local s2 = LuaSettings:wrap({ footnote_link_in_popup = false })
M.popupDefault(s2)
eq(s2.data.footnote_link_in_popup, false, "the reader's own choice is kept")
local s3 = LuaSettings:wrap({ fern_footnote_popup_default = true })
M.popupDefault(s3)
eq(s3.data.footnote_link_in_popup, nil, "never applied twice")

-- ── 2. The sheet ────────────────────────────────────────────────────────
local Sheet = T.patch("KoboActionSheet")
local u = Sheet.u
local frame_at -- the last frame painted
local paintFrame = Sheet.paintFrame
function Sheet.paintFrame(bb, x, y, w, h)
    frame_at = { x = x, y = y, w = w, h = h }
    return paintFrame(bb, x, y, w, h)
end
local m = M.metrics(Sheet, SW)
local w = open()
eq(rawget(ScrollHtmlWidget, "new"), nil, "ScrollHtmlWidget.new restored after the build")
eq(rowWidth(w), m.inner, "the note fills the frame's inner width")
eq(w.doc_margins.left, m.pad, "the note takes the sheet's body margin")
eq(w.doc_margins.top, 10, "top margin kept")
eq(laid_out.resources, "fonts/noto", "the Fern body loads the bundled fonts")
check(laid_out.html:find("NotoSerif-Regular.ttf", 1, true), "the Fern body uses serif")
settings.footnote_popup_use_book_font = true
open()
check(not laid_out.resources, "a chosen book font keeps its stock styling")
settings.footnote_popup_use_book_font = nil
w = open()
eq(frame_at.w, m.width, "the sheet's frame width")
eq(frame_at.x, math.floor((SW - m.width) / 2), "centered")
eq(frame_at.y + frame_at.h, SH - m.margin - m.shadow, "at the bottom edge")
local function header(popup) return popup.container[1][1][1] end
local function title(popup)
    for _, part in ipairs(header(popup)) do if part.text then return part.text end end
end
eq(title(w), "Note 12", "header: Note and the reference's number")
eq(w.container.dimen and w.container.dimen.w, m.width, "stock's taps test against the frame")

-- Taps: ×, Go to note, outside, the note itself.
local function tapAt(popup, x, y) return popup:onTapClose(nil, { pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }) end
local function tapCloseGlyph(popup)
    local parts = header(popup)
    local glyph = parts[#parts].dimen
    tapAt(popup, glyph.x + glyph.w / 2, glyph.y + glyph.h / 2)
end
local function target(popup, id)
    for _, t in ipairs(popup._fern_targets) do if t.id == id then return t.rect end end
end
local close_t, follow_t = target(w, "close"), target(w, "follow")
check(close_t and follow_t, "× and Go to note have hit areas")
w = open(LOW)
close_t = target(w, "close")
tapAt(w, close_t.x + 5, close_t.y + 5)
check(closed(w), "× closes")
eq(log[1], "clear", "× runs stock's immediate close")
mirrored = true
w = open()
tapCloseGlyph(w)
check(closed(w), "the painted RTL × dismisses the footnote")
mirrored = false
w = open(LOW)
follow_t = target(w, "follow")
tapAt(w, follow_t.x + 50, follow_t.y + 5)
eq(table.concat(log, ","), "clear,follow", "Go to note jumps to the note (stock's follow)")
w = open()
check(tapAt(w, 600, 200) == true and log[1] == "tap-outside", "a tap outside is stock's (another reference in one tap)")
w = open()
local f = w._fern_frame
check(tapAt(w, f.x + 100, f.y + m.head_h + 40) == false, "a tap on the note is the note's (scrolling)")

-- A page button closes a note that is all in view.
local Event, Key = require("ui/event"), require("device/key")
local function press(popup, name) return popup:handleEvent(Event:new("KeyPress", Key:new(name, {}))) end
single = 120
for _, key in ipairs({ "LPgFwd", "LPgBack" }) do
    w = open(LOW)
    check(press(w, key), key .. " is consumed by the footnote")
    check(closed(w), key .. " dismisses the footnote")
    eq(log[1], "clear", key .. " runs the native close callback")
end
single = nil

-- A long note is scrolled to its last page first.
w = open()
local note = w.htmlwidget.htmlbox_widget
eq(note.page_number, 1, "a long note opens at its start")
for page = 2, 3 do
    press(w, "RPgFwd")
    check(not closed(w), "a long note stays open while it scrolls")
    eq(note.page_number, page, "a page button scrolls a long note")
end
press(w, "RPgFwd")
check(closed(w), "a page button at the end of a long note closes it")

-- The reference under the sheet: the sheet goes to the top.
for _, link_y in ipairs({ 1050, LOW }) do
    w = open(link_y)
    eq(frame_at.y, m.margin, "reference low: the sheet at the top")
    tapCloseGlyph(w)
    eq(marked, nil, "closing the top sheet clears the visible reference immediately")
    eq(pending(), 0, "closing a top sheet cannot clear the next footnote's reference")
    w = open(link_y)
    w:onClose()
    eq(pending(), 0, "closing the reader cannot leave a late clear on its document")
end

-- On a very short screen the header itself can cover the reference. The sheet's units stay those of a whole
-- screen here: with its own, smaller ones the sheet always finds room.
local clear_delay = G_defaults:readSetting("DELAY_CLEAR_HIGHLIGHT_S")
local full_height, own_u = SH, Sheet.u
SH = 230
function Sheet.u(n) return math.floor(n * SW / 500 + 0.5) end
w = open(170)
w:onClose()
check(marked ~= nil and pending() == 1, "a covered reference stays marked until the delayed clear")
k.ui.advance(clear_delay)
eq(marked, nil, "the delayed clear runs while the same book and reference are open")
-- Each of the next two closes a covered reference and changes something before the clear is due.
local function closeCovered()
    local popup = open(170)
    popup:onClose()
    assert(pending() == 1, "a delayed clear is waiting")
    return UIManager._task_queue[1].action
end
local late_clear = closeCovered()
open(10)
local new_mark = marked
late_clear()
eq(marked, new_mark, "a covered reference's delayed clear cannot clear the next reference")
late_clear = closeCovered()
reader.ui.document = nil
check(pcall(late_clear), "a covered reference's delayed clear skips a closed document")
reader.ui.document = document
SH, Sheet.u = full_height, own_u

-- Titles: a reference that is not a short label gives "Note".
doc_text = "[3]"
eq(title(open()), "Note 3", "brackets dropped")
doc_text = "see the harbour notes"
eq(title(open()), "Note", "a long reference text: Note")
eq(M.number(nil, {}), nil, "no document: no number")

-- A single-page note: the frame fits the note.
single = 120
w = open()
eq(w.htmlwidget.height, 120 + u(4), "single page: the note's own height")
eq(w.htmlwidget.htmlbox_widget.dimen.h, 120 + u(4), "nothing blank painted under it")
local short_h = frame_at.h
single = nil
w = open()
check(frame_at.h > short_h, "a long note keeps stock's height")

-- A long note has to scroll within the space on one side of the reference.
SW, SH = 1680, 1264
local shadow = M.metrics(Sheet, SW).shadow
w = open(630)
check(frame_at.y > 630 or frame_at.y + frame_at.h + shadow < 630,
    "landscape: a long note leaves the middle reference visible")
check(w.htmlwidget.height < math.floor(SH / 3) - 2 * Size.padding.large,
    "landscape: the scroll viewport is capped before layout")
w = open(660)
check(frame_at.y > 660 or frame_at.y + frame_at.h + shadow < 660 - w.doc_font_size,
    "landscape: a sheet above the reference clears the whole text line")
SW, SH = 1264, 1680

-- A frame failure rebuilds the native note at the native width.
local frame = M.frame
M.frame = function() return false end
w = open()
M.frame = frame
eq(w.htmlwidget.width, stock.htmlwidget.width, "frame failure: restores stock width")
eq(w.doc_margins.left, 60, "frame failure: restores stock margins")
eq(laid_out.resources, nil, "frame failure: restores the stock font")
eq(rawget(ScrollHtmlWidget, "new"), nil, "frame failure: keeps the stock constructor")
eq(w._fern_frame, nil, "frame failure: only the stock frame remains")

-- ── 3. Off ──────────────────────────────────────────────────────────────
settings.kobo_reader_sheets_off = true
w = open()
eq(w.htmlwidget.width, stock.htmlwidget.width, "off: stock width")
eq(w.doc_margins.left, 60, "off: the page's margins")
eq(w._fern_targets, nil, "off: no Fern frame")
T.finish()
