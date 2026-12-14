-- run-host: {patches} {stock}
-- Host test for the Fern scroll bars (R84, patches/FernScrollBar.lua):
-- 1. the look: thumb in the theme's accent, track in its tint, from the real
--    KoboTheme in Sage and Terracotta; grays without color and at night
--    without "Keep palette hues"; the display turn with it; no black outline;
-- 2. stock's real ScrollableContainer with M.edge: the bar on the box's
--    outer side (mirrored: its left side), the blit at the content's width,
--    the touch area inside the box;
-- 3. M.push on stock's real HorizontalGroup row (text, span, bar): the bar
--    moves out by `extra`, the text keeps its width and place;
-- 4. a long status popup (KoboPopup.lua) and a long Home sheet
--    (2-kobo-home-sheets.lua) built with stock's real groups, frame and
--    scroll container: the bar ends on the frame's inner edge, the body keeps
--    the width it has when it fits, and every row target ends left of the
--    bar's touch area.
-- Stock widgets that need fonts or a screen are stand-ins; the blitbuffer
-- records what is painted. Nothing touches a device.
local patches = assert(arg[1], "pass the patches directory")
local stock = assert(arg[2], "pass the stock KOReader directory")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
package.path = stock .. "/frontend/?.lua;" .. package.path
local mods = package.loaded

local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Stand-ins ───────────────────────────────────────────────────────────
local store = {}
G_reader_settings = {
    readSetting = function(_, key, default) if store[key] == nil then return default end return store[key] end,
    saveSetting = function(_, key, value) store[key] = value end,
    delSetting = function(_, key) store[key] = nil end,
    isTrue = function(_, key) return store[key] == true end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
    hasNot = function(_, key) return store[key] == nil end,
}

-- A buffer that records paints. RGB32 unless made otherwise.
local painted = {}
local Buffer = {}
Buffer.__index = function(_, name)
    if Buffer[name] then return Buffer[name] end
    return function() end
end
function Buffer:getType() return self.type end
function Buffer:getWidth() return self.w end
function Buffer:getHeight() return self.h end
function Buffer:blitFrom(_, x, y, _, _, w, h) painted[#painted + 1] = { op = "blit", x = x, y = y, w = w, h = h } end
function Buffer:paintRoundedRect(x, y, w, h, c, r)
    painted[#painted + 1] = { op = "gray", x = x, y = y, w = w, h = h, c = c, r = r }
end
function Buffer:paintRoundedRectRGB32(x, y, w, h, c, r)
    painted[#painted + 1] = { op = "rgb", x = x, y = y, w = w, h = h, c = c, r = r }
end
function Buffer:paintBorder(x, y, w, h) painted[#painted + 1] = { op = "border", x = x, y = y, w = w, h = h } end
function Buffer:paintRect(x, y, w, h, c) painted[#painted + 1] = { op = "rect", x = x, y = y, w = w, h = h, c = c } end
local BB = {
    TYPE_BB8 = 1, TYPE_BBRGB32 = 5,
    COLOR_WHITE = { a = 0xFF }, COLOR_BLACK = { a = 0 }, COLOR_GRAY = { a = 0xAA }, COLOR_DARK_GRAY = { a = 0x88 },
    COLOR_LIGHT_GRAY = { a = 0xCC }, COLOR_GRAY_9 = { a = 0x99 },
    Color8 = function(v) return { a = v } end,
    ColorRGB32 = function(r, g, b) return { r = r, g = g, b = b } end,
    new = function(w, h, t) return setmetatable({ w = w, h = h, type = t or 5 }, Buffer) end,
    isColor8 = function(c) return c.r == nil end,
}
mods["ffi/blitbuffer"] = BB
local color = true
local screen = { night_mode = false,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    getSize = function() return { w = 1264, h = 1680 } end,
    scaleBySize = function(_, n) return math.floor(n * 300 / 160 + 0.5) end, getDPI = function() return 300 end,
    isColorEnabled = function() return color end }
mods.device = setmetatable({ screen = screen, input = { group = {} } },
    { __index = function() return function() return false end end })
local mirrored = false
mods["ui/bidi"] = { mirroredUILayout = function() return mirrored end }
mods["ui/gesturerange"] = { new = function(_, o) return o end }
mods["ui/size"] = { padding = { default = 5, large = 10, button = 2, buttontable = 4 }, margin = { default = 5, small = 2 },
    border = { thin = 1, window = 2, button = 2 }, line = { thick = 2, medium = 1, thin = 1 },
    item = { height_large = 50 }, radius = { window = 7, default = 2, button = 2 }, span = { horizontal_default = 10 } }
mods.logger = setmetatable({}, { __index = function() return function() end end })
mods.dbg = { guard = function() end, dassert = function() end }
mods.gettext = setmetatable({}, { __call = function(_, t) return t end })
mods.util = { arrayReverse = function(t)
    local n = #t
    for i = 1, math.floor(n / 2) do t[i], t[n - i + 1] = t[n - i + 1], t[i] end
end }
mods["ffi/util"] = { template = function(s) return s end }
mods["libs/libkoreader-lfs"] = { attributes = function() return nil end }
local dirty = {}
mods["ui/uimanager"] = { setDirty = function(_, w, mode, region) dirty[#dirty + 1] = { w = w, mode = mode } end,
    scheduleIn = function() end, nextTick = function() end, unschedule = function() end,
    show = function() end, close = function() end, _window_stack = {} }
mods["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size or 20, orig_size = size } end }

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Widget = require("ui/widget/widget")
local InputContainer = WidgetContainer:extend{}
function InputContainer:_init()
    self.ges_events = self.ges_events or {}
    self.key_events = self.key_events or {}
end
function InputContainer:paintTo(bb, x, y)
    if self[1] == nil then return end
    if not self.dimen then
        local size = self[1]:getSize()
        self.dimen = require("ui/geometry"):new{ x = x, y = y, w = size.w, h = size.h }
    else
        self.dimen.x, self.dimen.y = x, y
    end
    self[1]:paintTo(bb, x, y)
end
mods["ui/widget/container/inputcontainer"] = InputContainer
mods["ui/widget/focusmanager"] = InputContainer:extend{}
-- Leaves that need fonts or images: their stated size, nothing painted.
local function leaf()
    local L = Widget:extend{}
    function L:getSize()
        if self.dimen and self.dimen.w then return { w = self.dimen.w, h = self.dimen.h } end
        local face = self.face or {}
        local w = self.width or self.max_width or 40
        local h = self.height or math.floor((face.size or 20) * 1.3)
        return { w = w, h = h }
    end
    function L:paintTo(_, x, y)
        local s = self:getSize()
        self.dimen = require("ui/geometry"):new{ x = x, y = y, w = s.w, h = s.h }
    end
    function L:free() end
    return L
end
for _, name in ipairs({ "ui/widget/iconwidget", "ui/widget/imagewidget", "ui/widget/textwidget",
        "ui/widget/textboxwidget", "ui/widget/linewidget", "ui/widget/iconbutton" }) do
    mods[name] = leaf()
end

local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local VerticalScrollBar = require("ui/widget/verticalscrollbar")

local Theme = dofile(patches .. "KoboTheme.lua")
local Bars = dofile(patches .. "FernScrollBar.lua")
eq(mods.fern_scroll_bar, Bars, "the module registers itself")
eq(VerticalScrollBar.paintTo, Bars.paintTo, "loading it restyles every vertical scroll bar")
-- The stock windows build real scroll boxes. Book map may initialize its
-- bar early, and the dictionary replaces its row when the format changes.
local lists = { "keyboardlayoutdialog", "fontchooser", "bookmapwidget" }
for _, name in ipairs(lists) do
    mods["ui/widget/" .. name] = Widget:extend{ init = function(self)
        self.cropping_widget = ScrollableContainer:new{ dimen = Geom:new{ w = 300, h = 400 },
            scroll_bar_width = 9, show_parent = self, self.body }
        if self.early then self.cropping_widget:initState() end
    end }
end
local Lookup = Widget:extend{}
function Lookup:init()
    self.definition_widget = require("ui/widget/container/framecontainer"):new{
        padding_left = 18, padding_right = 18, bordersize = 0, self.text_widget }
end
function Lookup:update(widget)
    self.text_widget, self.definition_widget[1] = widget, widget
end
mods["ui/widget/dictquicklookup"] = Lookup
eq(dofile(patches .. "2-fern-scroll-bars.lua"), Bars, "the start-up patch returns the loaded module")

local function setTheme(palette, opts)
    opts = opts or {}
    store.kobo_theme_palette = palette
    store.kobo_theme_night_hues = opts.hues or false
    screen.night_mode = opts.night or false
    color = opts.gray ~= true
    Theme.invalidate()
end
local function same(c, t) return c and c.r == t[1] and c.g == t[2] and c.b == t[3] end
local function luma(t) return math.floor(0.299 * t[1] + 0.587 * t[2] + 0.114 * t[3] + 0.5) end

-- ── 1. The look ─────────────────────────────────────────────────────────
local function paintBar(bar, bb)
    painted = {}
    Bars.paintTo(bar, bb or BB.new(1264, 1680), 100, 200)
    return painted
end
local bar = VerticalScrollBar:new{ width = 9, height = 300, low = 0.25, high = 0.5 }
for _, palette in ipairs({ "sage", "terracotta" }) do
    setTheme(palette)
    local t = Theme.resolved()
    local p = paintBar(bar)
    eq(#p, 2, palette .. ": a track and a thumb, nothing else (no outline)")
    check(p[1] and p[1].op == "rgb" and same(p[1].c, t.tint), palette .. ": the track is the theme's tint in RGB")
    check(p[2] and p[2].op == "rgb" and same(p[2].c, t.accent), palette .. ": the thumb is the theme's accent in RGB")
    check(p[1] and p[1].x == 100 and p[1].y == 200 and p[1].w == 9 and p[1].h == 300, palette .. ": the track fills the bar")
    check(p[2] and p[2].y == 200 + 75 and p[2].h == 75, palette .. ": the thumb spans low to high")
    check(p[1] and p[1].r == 4, palette .. ": rounded ends")
end
do
    setTheme("sage")
    local sage = Theme.resolved().accent
    setTheme("terracotta")
    local terracotta = Theme.resolved().accent
    check(not (sage[1] == terracotta[1] and sage[2] == terracotta[2] and sage[3] == terracotta[3]),
        "a palette change changes the thumb")
end
setTheme("sage", { gray = true })
do
    local t = Theme.resolved()
    local p = paintBar(bar)
    check(p[1] and p[1].op == "gray" and p[1].c.a == luma(t.tint), "grayscale: the tint's gray")
    check(p[2] and p[2].op == "gray" and p[2].c.a == luma(t.accent), "grayscale: the accent's gray")
end
setTheme("sage", { night = true })
do
    local t = Theme.resolved()
    local p = paintBar(bar)
    check(p[2] and p[2].op == "gray" and p[2].c.a == luma(t.accent),
        "night without Keep palette hues: grays (as the theme's bars)")
end
setTheme("sage", { night = true, hues = true })
do
    local t = Theme.resolved()
    local p = paintBar(bar)
    check(p[2] and p[2].op == "rgb" and same(p[2].c, Theme.display(t.accent)),
        "night with Keep palette hues: the accent turned for the inversion")
end
setTheme("sage")
do
    local p = paintBar(bar, BB.new(10, 10, BB.TYPE_BB8))
    check(p[1] and p[1].op == "gray", "a grayscale buffer gets grays")
    bar.low, bar.high = 0.99, 1
    p = paintBar(bar)
    check(p[2] and p[2].h >= 18 and p[2].y + p[2].h == 500, "a short thumb is two widths long and stays in the track")
    local previous, size = Bars.thumb(1000, 13, 0.98, 0.99)
    local final = Bars.thumb(1000, 13, 0.99, 1)
    eq(previous, 964, "page 99 uses the track remaining after the minimum thumb")
    eq(final + size, 1000, "only page 100 reaches the bottom")
    local almost = Bars.thumb(1000, 13, 0.9998, 0.9999)
    check(almost < final, "rounding cannot hide the last page")
    eq(Bars.thumb(1000, 13, 0, 1), 0, "a full-height thumb starts at the top")
    bar.low, bar.high = 0.25, 0.5
    bar.enable = false
    eq(#paintBar(bar), 0, "a disabled bar paints nothing")
    bar.enable = true
    paintBar(bar)
    check(bar.touch_dimen.x == 91 and bar.touch_dimen.w == 27, "in place: stock's touch area, one width each side")
end

-- ── 2. Stock's ScrollableContainer with M.edge ──────────────────────────
local function content(w, h)
    local c = Widget:extend{}
    function c:getSize() return { w = w, h = h } end
    function c:paintTo() end
    return c:new{}
end
local function lastBar()
    for i = #painted, 1, -1 do if painted[i].op == "rgb" or painted[i].op == "gray" then return painted[i - 1] end end
end
for _, mirror in ipairs({ false, true }) do
    mirrored = mirror
    local box = Bars.edge(ScrollableContainer:new{ dimen = Geom:new{ x = 0, y = 0, w = 300, h = 400 },
        scroll_bar_width = 9, content(270, 1000) })
    painted = {}
    box:paintTo(BB.new(1264, 1680), 15, 100)
    local track = lastBar()
    local name = mirror and "mirrored edge" or "edge"
    if mirror then
        check(track and track.x == 15, name .. ": the bar on the box's left side")
    else
        check(track and track.x + track.w == 315, name .. ": the bar ends on the box's right side (got "
            .. tostring(track and track.x + track.w) .. ")")
        local blit
        for _, op in ipairs(painted) do if op.op == "blit" then blit = op end end
        check(blit and blit.w == 270, name .. ": the blit is the content's width (got " .. tostring(blit and blit.w) .. ")")
        local touch = box._v_scroll_bar.touch_dimen
        check(touch.x + touch.w <= 315 and touch.x >= 15 + 270, name .. ": the touch area stays inside the box, clear of the content")
    end
end
mirrored = false
do
    local box = ScrollableContainer:new{ dimen = Geom:new{ x = 0, y = 0, w = 300, h = 400 }, scroll_bar_width = 9,
        content(270, 1000) }
    painted = {}
    box:paintTo(BB.new(1264, 1680), 15, 100)
    local track = lastBar()
    check(track and track.x + track.w == 306, "without M.edge: stock's place, one track in")
end

for _, name in ipairs(lists) do
    local list = mods["ui/widget/" .. name]:new{ body = content(273, 1000), early = name == "bookmapwidget" }
    local box = list.cropping_widget
    for pass = 1, 2 do
        box:paintTo(BB.new(1264, 1680), 15, 100)
        local track = box._v_scroll_bar._fern_painted
        eq(track.x + track.w, 315, name .. " edge, paint " .. pass)
        box:reset()
    end
end

-- ── 3. M.push on stock's row ────────────────────────────────────────────
local function scrollRow()
    local text = content(200, 300)
    local sbar = VerticalScrollBar:new{ width = 12, height = 300 }
    local widget = WidgetContainer:new{ width = 224, text_scroll_span = 12, v_scroll_bar = sbar,
        HorizontalGroup:new{ text, HorizontalSpan:new{ width = 12 }, sbar } }
    widget.dimen = Geom:new(widget[1]:getSize())
    return widget
end
for _, mirror in ipairs({ false, true }) do
    mirrored = mirror
    local widget = scrollRow()
    local text, sbar = widget[1][1], widget.v_scroll_bar
    check(Bars.push(widget, 18), "push moves a stock row")
    eq(widget.dimen.w, 242, "push: the widget is wider by extra")
    eq(widget.text_scroll_span, 30, "push: the gap before the bar takes extra")
    eq(text:getSize().w, 200, "push: the text keeps its width")
    check(not Bars.push(widget, 18), "push: only once")
    painted = {}
    widget[1]:paintTo(BB.new(1264, 1680), 0, 0)
    local track = lastBar()
    eq(track.x, mirror and 0 or 230, "push: the bar ends at the widget's new side")
    local outside = Geom:new{ x = mirror and -5 or 247, y = 20, w = 1, h = 1 }
    local inside = Geom:new{ x = track.x + 1, y = 20, w = 1, h = 1 }
    check(outside:notIntersectWith(sbar.touch_dimen), "outside tap past a four-pixel border reaches dismissal")
    check(inside:intersectWith(sbar.touch_dimen), "tap on the moved bar still scrolls")
    local dialog = Lookup:new{ text_widget = scrollRow() }
    for _, kind in ipairs({ "text", "HTML", "text again" }) do
        if kind ~= "text" then dialog:update(scrollRow()) end
        local frame = dialog.definition_widget
        frame:paintTo(BB.new(1264, 1680), 10, 10)
        local at = dialog.text_widget.v_scroll_bar._fern_painted
        eq(at.x, mirror and 10 or 258, "dictionary " .. kind .. " bar meets the frame")
        eq(frame:getSize().w, 260, "dictionary " .. kind .. " keeps the full definition width")
    end
end

mirrored = false

-- ── 4. The popup and the Home sheet ─────────────────────────────────────
setTheme("sage")
local Popup = dofile(patches .. "KoboPopup.lua")
mods.kobo_popup = Popup
local function frameInnerRight(frame)
    return frame.dimen.x + frame.dimen.w - frame.bordersize
end
local function targetsRight(owner)
    local right = 0
    for y, row in ipairs(owner.layout) do
        if y > 1 then
            for _, item in ipairs(row) do
                if item.dimen and item.dimen.x then right = math.max(right, item.dimen.x + item.dimen.w) end
            end
        end
    end
    return right
end
local function measure(name, owner, padding)
    painted = {}
    owner:paintTo(BB.new(1264, 1680), 0, 0)
    local scroll = owner.scroll
    check(scroll ~= nil, name .. ": scrolls")
    if not scroll then return end
    local viewport_bottom = scroll.dimen.y + scroll.dimen.h
    local frame_bottom = owner.frame.dimen.y + owner.frame.dimen.h - owner.frame.bordersize
    eq(viewport_bottom, frame_bottom, name .. ": the viewport fills the frame through its bottom edge")
    local track
    for i, op in ipairs(painted) do
        if (op.op == "rgb" or op.op == "gray") and op.w == scroll.scroll_bar_width and op.h == scroll.dimen.h then track = op end
    end
    check(track ~= nil, name .. ": the bar was painted")
    if not track then return end
    local inner = frameInnerRight(owner.frame)
    eq(track.x + track.w, inner, name .. ": the bar ends on the frame's inner edge")
    local body = scroll[1]:getSize().w
    local frame_inner_w = owner.frame.dimen.w - 2 * owner.frame.bordersize
    eq(body, frame_inner_w - 2 * padding, name .. ": the body keeps its full width (the padding it has when it fits)")
    check(scroll.dimen.x + body <= track.x - padding + scroll.scroll_bar_width,
        name .. ": the text ends a padding from the edge, the bar inside that padding")
    local touch = scroll._v_scroll_bar.touch_dimen
    check(touch.x + touch.w <= inner, name .. ": the bar's touch area stays inside the frame")
    local right = targetsRight(owner)
    check(right > 0 and right <= touch.x, name .. ": every row target ends left of the bar's touch area ("
        .. right .. " <= " .. touch.x .. ")")
    eq(scroll._crop_w, body, name .. ": the blit is the body's width")
end

local popup = Popup:new{ title = "Bluetooth", build = function(self)
    for i = 1, 30 do
        self:row("Headphones " .. i, "Paired", { { text = "Connect", width = 96, run = function() end } })
    end
end }
measure("popup", popup, popup:u(15))

-- Both radios borrow the scan's theme box.
local saved_dialogs, badges = mods.fern_dialogs_shared, 0
mods.fern_dialogs_shared = { radioIcon = function(name)
    badges = badges + 1
    return popup:icon(name, 39)
end }
local function radioPopup(kind)
    return Popup:new{ kind = kind, header_icon = kind, title = kind,
        build = function(self) self:action("Settings", "settings", function() end) end }
end
local wifi = radioPopup("wifi")
radioPopup("bluetooth")
radioPopup("sun")
eq(badges, 2, "Wi-Fi and Bluetooth use the scan style")
wifi:rebuild()
eq(badges, 3, "rebuilding reads the active theme again")
mods.fern_dialogs_shared = saved_dialogs

local Sheets = dofile(patches .. "2-kobo-home-sheets.lua")
local sheet = Sheets.Sheet:new{ context = {}, build = function(self)
    for i = 1, 30 do self:action("Action " .. i, nil, function() end) end
end }
measure("Home sheet", sheet, sheet:u(12))

-- Rebuilt while scrolled: the body stays at the full width, the offset kept.
sheet.scroll:_scrollBy(0, 200)
local before = sheet.scroll:getScrolledOffset().y
sheet:rebuild()
eq(sheet.scroll:getScrolledOffset().y, before, "Home sheet: a rebuild keeps the scroll position")
measure("Home sheet rebuilt", sheet, sheet:u(12))

-- A scrolling input belongs to the field, and height-limited messages
-- keep their close target between the text and the edge bar.
local InputText = Widget:extend{}
function InputText:initTextBox()
    self.text_widget = scrollRow()
    self._frame_textwidget = require("ui/widget/container/framecontainer"):new{
        padding = 18, bordersize = 1, margin = 5, self.text_widget }
end
mods["ui/widget/inputtext"] = InputText
mods["ui/widget/inputdialog"] = Widget:extend{}
local Dialogs = dofile(patches .. "2-fern-dialogs-shared.lua")
local field = InputText:new{}
for pass = 1, 2 do
    field:initTextBox()
    local frame = field._frame_textwidget
    frame:paintTo(BB.new(1264, 1680), 10, 10)
    local at = field.text_widget.v_scroll_bar._fern_painted
    eq(at.x + at.w, frameInnerRight(frame) - frame.margin, "input field edge after rebuild " .. pass)
    eq(frame:getSize().w, 272, "field width unchanged")
end
local message = scrollRow()
message.text_widget = message[1][1]
local close = leaf():new{ width = 80, height = 80 }
local row = HorizontalGroup:new{ _fern_closed_mark = true, message, HorizontalSpan:new{ width = 3 }, close }
local frame = require("ui/widget/container/framecontainer"):new{ padding = 36, bordersize = 1, row }
local original = frame:getSize().w
Dialogs.messageBar({}, frame)
frame:paintTo(BB.new(1264, 1680), 10, 10)
local at = message.v_scroll_bar._fern_painted
eq(at.x + at.w, frameInnerRight(frame), "height-limited message bar reaches the frame")
eq(frame:getSize().w, original, "message width unchanged")
eq(close.dimen.x, 10 + 1 + 36 + 224 + 3, "close button stays in place")
check(close.dimen.x + close.dimen.w <= message.v_scroll_bar.touch_dimen.x, "close target clear of the bar")

print(("fern-scroll-bars: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
