-- run-host: {patches}/2-fern-reading-footnote.lua {stock}
-- Host test for patches/2-fern-reading-footnote.lua (no KOReader frontend):
-- 1. footnotes in a popup by default, once, keeping the reader's choice (QR10);
-- 2. the popup as a Fern sheet (D2): stock's note inside the sheet's frame,
--    "Note 12" with ×, "Go to note ›", at the bottom or, when the reference
--    is under it, at the top; stock's taps, swipes and close otherwise;
-- 3. kobo_reader_sheets_off keeps stock's popup.
-- The FootnoteWidget stand-in builds the tree stock's init builds
-- (footnotewidget.lua:141-410): a ScrollHtmlWidget beside a span, in a
-- VerticalGroup, in a white FrameContainer, in a BottomContainer.
local patch = assert(arg[1], "pass the footnote patch path")
local stock = assert(arg[2], "pass the stock KOReader directory")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Stubs ───────────────────────────────────────────────────────────────
local values = {}
local function newSettings(init)
    local t = init or {}
    return {
        has = function(_, k) return t[k] ~= nil end,
        saveSetting = function(_, k, v) t[k] = v end,
        isTrue = function(_, k) return t[k] == true end,
        readSetting = function(_, k) return t[k] end,
        values = t,
    }
end
G_reader_settings = newSettings(values)

local SW, SH = 1264, 1680
package.loaded.device = {
    input = { group = { Back = { "Back" }, PgFwd = { "LPgFwd", "RPgFwd" }, PgBack = { "LPgBack", "RPgBack" } } },
    screen = { getWidth = function() return SW end, getHeight = function() return SH end },
}
package.loaded.logger = { warn = function(...) print("WARN", ...) end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }

local Geom = {}
Geom.__index = Geom
function Geom:new(o) return setmetatable(o or {}, Geom) end
function Geom:contains(g)
    return self.x <= g.x and self.y <= g.y and self.x + self.w >= g.x + (g.w or 0) and self.y + self.h >= g.y + (g.h or 0)
end
function Geom:notIntersectWith(g)
    return self.x + (self.w or 0) < g.x or g.x + g.w < self.x or self.y + (self.h or 0) < g.y or g.y + g.h < self.y
end
package.loaded["ui/geometry"] = Geom

-- Widgets: a size and a paint that places children.
local Widget = {}
Widget.__index = Widget
function Widget:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
function Widget:new(o)
    o = setmetatable(o or {}, self)
    if o.init then o:init() end
    return o
end
function Widget:getSize() return Geom:new{ w = self.w or 0, h = self.h or 0 } end
function Widget:free()
    for _, child in ipairs(self) do child:free() end
end
function Widget:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self:getSize().w, h = self:getSize().h }
    if self[1] then self[1]:paintTo(bb, x, y) end
end
package.loaded["ui/widget/container/widgetcontainer"] = Widget
local mirrored = false
package.loaded["ui/bidi"] = { mirroredUILayout = function() return mirrored end }
package.loaded.util = { arrayReverse = function(t)
    for i = 1, math.floor(#t / 2) do
        local j = #t + 1 - i
        t[i], t[j] = t[j], t[i]
    end
end }
local HG = dofile(stock .. "/frontend/ui/widget/horizontalgroup.lua")
local VG = Widget:extend{}
function VG:getSize()
    local w, h = 0, 0
    for _, c in ipairs(self) do local s = c:getSize(); w = math.max(w, s.w); h = h + s.h end
    return { w = w, h = h }
end
function VG:paintTo(bb, x, y)
    for _, c in ipairs(self) do c:paintTo(bb, x, y); y = y + c:getSize().h end
end
local Span = Widget:extend{}
function Span:getSize() return { w = self.width or 0, h = self.width or 0 } end
local HSpan = Widget:extend{}
function HSpan:getSize() return { w = self.width or 0, h = 0 } end
local VSpan = Widget:extend{}
function VSpan:getSize() return { w = 0, h = self.width or 0 } end
local Center = Widget:extend{}
function Center:getSize() return self.dimen end
function Center:paintTo(bb, x, y) self[1]:paintTo(bb, x, y + math.floor((self.dimen.h - self[1]:getSize().h) / 2)) end
local Line = Widget:extend{}
function Line:getSize() return self.dimen end
local Text = Widget:extend{}
function Text:getSize() return { w = 12 * #self.text, h = 40 } end
package.loaded["ui/widget/horizontalgroup"] = HG
package.loaded["ui/widget/verticalgroup"] = VG
package.loaded["ui/widget/horizontalspan"] = HSpan
package.loaded["ui/widget/verticalspan"] = VSpan
package.loaded["ui/widget/container/centercontainer"] = Center
package.loaded["ui/widget/linewidget"] = Line
package.loaded["ui/widget/textwidget"] = Text

-- ScrollHtmlWidget: the width and height it is given; a single page of
-- `single` px when set.
local single = nil
local SHW = Widget:extend{}
function SHW:init()
    self.htmlbox_widget = { dimen = { w = self.width, h = self.height } }
    self.v_scroll_bar = { height = self.height }
    self[1] = HG:new{ Widget:new{ w = self.width, h = self.height } }
end
function SHW:getSize() return { w = self.width, h = self.height } end
function SHW:getSinglePageHeight() return single end
package.loaded["ui/widget/scrollhtmlwidget"] = SHW

-- The Sheet's exports the patch uses.
local frames = {}
local Sheet = {
    u = function(n) return math.floor(n * SW / 500 + 0.5) end,
    palette = function() return { ink = 1, head_line = 2, muted = 3 } end,
    glyphWidget = function(name, size) return Widget:new{ w = size, h = size, icon = name } end,
    fontFace = function(px, file) return { size = px, file = file } end,
    paintFrame = function(_, x, y, w, h) frames[#frames + 1] = { x = x, y = y, w = w, h = h } end,
}
package.loaded.kobo_action_sheet = Sheet
local u = Sheet.u

-- FootnoteWidget: stock's tree and handlers.
local UIManager = { shown = {}, closed = {} }
function UIManager:show(w) self.shown[#self.shown + 1] = w end
function UIManager:close(w) self.closed[#self.closed + 1] = w end
package.loaded["ui/uimanager"] = UIManager
local FW = Widget:extend{ font_face = "Noto Sans" }
function FW:init()
    self.key_events = { Close = { { package.loaded.device.input.group.Back } }, Follow = { { "Press" } } }
    self.width = SW
    self.height = math.floor(SH / 3)
    local padding_right = 10
    self.htmlwidget = SHW:new{ width = self.width - padding_right, height = self.height - 30, css = self.css }
    local vgroup = VG:new{
        Line:new{ dimen = Geom:new{ w = self.width, h = 3 } },
        VSpan:new{ width = 15 },
        HG:new{ self.htmlwidget, HSpan:new{ width = padding_right } },
        VSpan:new{ width = 15 },
    }
    self.container = Widget:new{ vgroup }
    self[1] = Widget:new{ self.container }
    self.stock_margins = self.doc_margins
end
function FW:onClose()
    UIManager:close(self)
    if self.close_callback then self.close_callback(self.height) end
    return true
end
function FW:onFollow()
    if self.follow_callback then
        if self.close_callback then self.close_callback(self.height) end
        return self.follow_callback()
    end
end
function FW:onTapClose(arg, ges)
    if ges.pos:notIntersectWith(self.container.dimen) then
        UIManager:close(self)
        if self.on_tap_close_callback then self.on_tap_close_callback(arg, ges, self.height) end
        return true
    end
    return false
end
package.loaded["ui/widget/footnotewidget"] = FW

local log, scheduled = {}, {}
local marked
function UIManager:scheduleIn(_, fn) scheduled[#scheduled + 1] = fn end
G_defaults = { readSetting = function() return 0.5 end }
local function runScheduled()
    for _, fn in ipairs(scheduled) do fn() end
    scheduled = {}
end
local RL = {}
function RL:showAsFootnotePopup(link)
    local popup
    marked = link
    local function clear()
        assert(self.ui.document == self.document, "closed document access")
        marked = nil
    end
    popup = FW:new{
        html = "<p>The harbour lights were moved inland.</p>",
        doc_font_size = 40,
        doc_margins = { left = 60, right = 60, top = 10, bottom = 10 },
        close_callback = function(h)
            log[#log + 1] = "close:" .. tostring(h)
            -- Stock uses a height measured up from the bottom of the screen.
            if h and link.link_y > SH - h then
                UIManager:scheduleIn(0.5, clear)
            else
                clear()
            end
        end,
        follow_callback = function() log[#log + 1] = "follow"; UIManager:close(popup) end,
        on_tap_close_callback = function() log[#log + 1] = "tap-outside" end,
    }
    UIManager:show(popup)
    return true
end
package.loaded["apps/reader/modules/readerlink"] = RL

-- ── 1. Popup by default ─────────────────────────────────────────────────
local M = dofile(patch)
check(package.loaded.fern_reading_footnote == M, "module published")
eq(values.footnote_link_in_popup, true, "popup on at the first start")
eq(values.fern_footnote_popup_default, true, "applied once")
local s2 = newSettings({ footnote_link_in_popup = false })
M.popupDefault(s2)
eq(s2.values.footnote_link_in_popup, false, "the reader's own choice is kept")
local s3 = newSettings({ fern_footnote_popup_default = true })
M.popupDefault(s3)
eq(s3.values.footnote_link_in_popup, nil, "never applied twice")

-- ── 2. The Fern sheet ───────────────────────────────────────────────────
local doc_text = "12"
local document = { getTextFromXPointer = function() return doc_text end,
    getCurrentPage = function() return 1 end }
local reader = { document = document, ui = { document = document } }
local function open(link_y)
    UIManager.shown, UIManager.closed, log, frames = {}, {}, {}, {}
    RL.showAsFootnotePopup(reader, { a_xpointer = "/a", from_xpointer = "/a", link_y = link_y or 300 })
    local w = UIManager.shown[1]
    w[1]:paintTo(nil, 0, 0)
    return w
end
local m = M.metrics(Sheet, SW)
local w = open()
eq(rawget(SHW, "new"), nil, "ScrollHtmlWidget.new restored after the build")
eq(w.htmlwidget.width + 10, m.inner, "the note fills the frame's inner width")
eq(w.doc_margins.left, m.pad, "the note takes the sheet's body margin")
eq(w.doc_margins.top, 10, "top margin kept")
eq(w.htmlwidget.html_resource_directory, "fonts/noto", "the Fern body loads the bundled fonts")
check(w.htmlwidget.css and w.htmlwidget.css:find("NotoSerif-Regular.ttf", 1, true), "the Fern body uses serif")
values.footnote_popup_use_book_font = true
check(not open().htmlwidget.html_resource_directory, "a chosen book font keeps its stock styling")
values.footnote_popup_use_book_font = nil
w = open()
eq(frames[1] and frames[1].w, m.width, "the sheet's frame width")
eq(frames[1] and frames[1].x, math.floor((SW - m.width) / 2), "centered")
eq(frames[1] and frames[1].y + frames[1].h, SH - m.margin - m.shadow, "at the bottom edge")
local title
for _, c in ipairs(w.container[1][1][1]) do if c.text then title = c.text end end
eq(title, "Note 12", "header: Note and the reference's number")
eq(w.container.dimen and w.container.dimen.w, m.width, "stock's taps test against the frame")

-- Taps: ×, Go to note, outside, the note itself.
local function tapAt(widget, x, y) return widget:onTapClose(nil, { pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }) end
local function tapCloseGlyph(widget)
    local header = widget.container[1][1][1]
    local glyph = header[#header].dimen
    tapAt(widget, glyph.x + glyph.w / 2, glyph.y + glyph.h / 2)
end
local close_t, follow_t
for _, t in ipairs(w._fern_targets) do
    if t.id == "close" then close_t = t.rect elseif t.id == "follow" then follow_t = t.rect end
end
check(close_t and follow_t, "× and Go to note have hit areas")
tapAt(w, close_t.x + 5, close_t.y + 5)
eq(UIManager.closed[1], w, "× closes")
eq(log[1], "close:nil", "× runs stock's immediate close")
mirrored = true
w = open()
tapCloseGlyph(w)
eq(UIManager.closed[1], w, "the painted RTL × dismisses the footnote")
mirrored = false
w = open()
for _, t in ipairs(w._fern_targets) do if t.id == "follow" then follow_t = t.rect end end
tapAt(w, follow_t.x + 50, follow_t.y + 5)
eq(table.concat(log, ","), "close:nil,follow", "Go to note jumps to the note (stock's follow)")
w = open()
check(tapAt(w, 600, 200) == true and log[1] == "tap-outside", "a tap outside is stock's (another reference in one tap)")
w = open()
local f = w._fern_frame
check(tapAt(w, f.x + 100, f.y + m.head_h + 40) == false, "a tap on the note is the note's (scrolling)")

-- Dispatch the key through stock's event binding shape.
local function dispatchKey(widget, key)
    for event, sequences in pairs(widget.key_events) do
        for _, sequence in ipairs(sequences) do
            local keys = type(sequence[1]) == "table" and sequence[1] or sequence
            for _, bound in ipairs(keys) do
                if bound == key then return widget["on" .. event](widget) end
            end
        end
    end
end
for _, key in ipairs({ "LPgFwd", "LPgBack" }) do
    w = open()
    check(dispatchKey(w, key), key .. " is consumed by the footnote")
    eq(UIManager.closed[1], w, key .. " dismisses the footnote")
    eq(log[1], "close:nil", key .. " runs the native close callback")
end

-- The reference under the sheet: the sheet goes to the top.
w = open(1050)
eq(frames[1] and frames[1].y, m.margin, "reference low: the sheet at the top")
tapCloseGlyph(w)
eq(marked, nil, "closing the top sheet clears the visible reference immediately")
open(300)
local new_mark = marked
runScheduled()
eq(marked, new_mark, "closing a top sheet cannot clear the next footnote's reference")
w = open(1050)
w:onClose()
reader.ui.document = nil
check(pcall(runScheduled), "closing the reader cannot leave a late clear on its document")
reader.ui.document = document
scheduled = {}

-- On a very short screen the header itself can cover the reference.
local portrait_height = SH
SH = 230
w = open(170)
w:onClose()
check(marked ~= nil and #scheduled == 1, "a covered reference stays marked until the delayed clear")
runScheduled()
eq(marked, nil, "the delayed clear runs while the same book and reference are open")
w = open(170)
w:onClose()
open(10)
new_mark = marked
runScheduled()
eq(marked, new_mark, "a covered reference's delayed clear cannot clear the next reference")
w = open(170)
w:onClose()
reader.ui.document = nil
check(pcall(runScheduled), "a covered reference's delayed clear skips a closed document")
reader.ui.document = document
SH = portrait_height

-- Titles: a reference that is not a short label gives "Note".
doc_text = "[3]"
w = open()
for _, c in ipairs(w.container[1][1][1]) do if c.text then title = c.text end end
eq(title, "Note 3", "brackets dropped")
doc_text = "see the harbour notes"
w = open()
for _, c in ipairs(w.container[1][1][1]) do if c.text then title = c.text end end
eq(title, "Note", "a long reference text: Note")
eq(M.number(nil, {}), nil, "no document: no number")

-- A single-page note: the frame fits the note.
single = 120
w = open()
eq(w.htmlwidget.height, 120 + u(4), "single page: the note's own height")
eq(w.htmlwidget.htmlbox_widget.dimen.h, 120 + u(4), "nothing blank painted under it")
local short_h = frames[1].h
single = nil
w = open()
check(frames[1].h > short_h, "a long note keeps stock's height")

-- A long note has to scroll within the space on one side of the reference.
SW, SH = 1680, 1264
w = open(630)
check(frames[1].y > 630 or frames[1].y + frames[1].h + M.metrics(Sheet, SW).shadow < 630,
    "landscape: a long note leaves the middle reference visible")
check(w.htmlwidget.height < math.floor(SH / 3) - 30, "landscape: the scroll viewport is capped before layout")
w = open(660)
local above = frames[1]
check(above.y > 660 or above.y + above.h + M.metrics(Sheet, SW).shadow < 660 - w.doc_font_size,
    "landscape: a sheet above the reference clears the whole text line")
SW, SH = 1264, 1680

-- A frame failure rebuilds the native note at the native width.
local frame = M.frame
M.frame = function() return false end
w = open()
M.frame = frame
eq(w.htmlwidget.width, SW - 10, "frame failure: restores stock width")
eq(w.doc_margins.left, 60, "frame failure: restores stock margins")
eq(w.htmlwidget.html_resource_directory, nil, "frame failure: restores the stock font")
eq(rawget(SHW, "new"), nil, "frame failure: keeps the stock constructor")
eq(w._fern_frame, nil, "frame failure: only the stock frame remains")

-- ── 3. Off ──────────────────────────────────────────────────────────────
values.kobo_reader_sheets_off = true
UIManager.shown = {}
RL.showAsFootnotePopup(reader, { a_xpointer = "/a", link_y = 300 })
w = UIManager.shown[1]
eq(w.htmlwidget.width, SW - 10, "off: stock width")
eq(w.doc_margins.left, 60, "off: the page's margins")
eq(w._fern_targets, nil, "off: no Fern frame")
values.kobo_reader_sheets_off = nil

print(("fern reading footnote: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
