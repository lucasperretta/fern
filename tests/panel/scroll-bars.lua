-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/KoboPressFeedback.lua
-- covers: patches/FernFields.lua
-- covers: patches/FernWindow.lua
-- tier: everyday
-- Fern's scroll bars on stock's real scroll containers, rows and frames: the thumb and track in the palette
-- (gray without color), the bar on the outer edge of the box, dictionary or input field,
-- and the text at its full width. A long status popup and a long Home sheet keep every row's target clear of the
-- bar's touch area. A buffer records what is painted.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local color, mirrored = true, false
local k = T.koreader({ ui = "stock" })
local widgets = T.use("widgets")
local check, eq, store, screen, mods = T.check, T.eq, k.settings, k.screen, package.loaded
T.module("ui/network/manager", {})
mods.logger.warn = function() end -- the dialogs patch names the dialogs this scene does not have
screen.isColorEnabled = function() return color end
T.module("ui/bidi", { mirroredUILayout = function() return mirrored end })

-- What is painted, in order, on a screen that takes every drawing call.
local BB, painted = require("ffi/blitbuffer"), {}
local function recorder(kind)
    local bb = {}
    function bb.getType() return kind or BB.TYPE_BBRGB32 end
    local function op(name)
        return function(_, x, y, w, h, c, r) painted[#painted + 1] = { op = name, x = x, y = y, w = w, h = h, c = c, r = r } end
    end
    bb.paintRoundedRect, bb.paintRoundedRectRGB32, bb.paintRect, bb.paintBorder = op("gray"), op("rgb"), op("rect"), op("border")
    function bb.blitFrom(_, _, x, y, _, _, w, h) painted[#painted + 1] = { op = "blit", x = x, y = y, w = w, h = h } end
    return setmetatable(bb, { __index = function() return function() end end })
end

local WidgetContainer, Widget = require("ui/widget/container/widgetcontainer"), require("ui/widget/widget")
local Geom, FrameContainer = require("ui/geometry"), require("ui/widget/container/framecontainer")
local HorizontalGroup, HorizontalSpan = require("ui/widget/horizontalgroup"), require("ui/widget/horizontalspan")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local VerticalScrollBar = require("ui/widget/verticalscrollbar")

local Theme = T.patch("KoboTheme")
local Bars = T.patch("FernScrollBar")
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
    self.definition_widget = FrameContainer:new{
        padding_left = 18, padding_right = 18, bordersize = 0, self.text_widget }
end
function Lookup:update(widget)
    self.text_widget, self.definition_widget[1] = widget, widget
end
T.module("ui/widget/dictquicklookup", Lookup)
eq(T.patch("2-fern-scroll-bars"), Bars, "the start-up patch returns the loaded module")

local function setTheme(palette, opts)
    opts = opts or {}
    store.kobo_theme_palette = palette
    screen.night_mode = opts.night or false
    color = opts.gray ~= true
    Theme.invalidate()
end
local function same(c, t) return c and c.r == t[1] and c.g == t[2] and c.b == t[3] end
local function luma(t) return math.floor(0.299 * t[1] + 0.587 * t[2] + 0.114 * t[3] + 0.5) end

-- ── 1. The look ─────────────────────────────────────────────────────────
local function paintBar(bar, bb)
    painted = {}
    Bars.paintTo(bar, bb or recorder(), 100, 200)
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
    check(p[2] and p[2].op == "rgb" and same(p[2].c, Theme.display(t.accent)),
        "Night mode: the accent turned for the inversion")
end
setTheme("sage")
do
    local p = paintBar(bar, recorder(BB.TYPE_BB8))
    check(p[1] and p[1].op == "gray", "a grayscale buffer gets grays")
    bar.low, bar.high = 0.99, 1
    p = paintBar(bar)
    check(p[2] and p[2].h >= 18 and p[2].y + p[2].h == 500, "a short thumb is two widths long and stays in the track")
    local previous, size = Bars.thumb(1000, 13, 0.98, 0.99)
    local final = Bars.thumb(1000, 13, 0.99, 1)
    for low, y in pairs({ [0.2] = 200, [0.45] = 450, [0.7] = 700 }) do
        local at, long = Bars.thumb(1000, 13, low, low + 0.1)
        check(at == y and long == 100, "a tenth of the text at " .. low .. ": thumb at " .. y .. ", 100 long, got "
            .. at .. ", " .. long)
    end
    -- 2 % of the text in a thumb longer than that: its travel is shared out, halfway is halfway.
    local middle, short = Bars.thumb(1000, 40, 0.49, 0.51)
    check(middle == 460 and short == 80, "a minimum thumb halfway, got " .. middle .. ", " .. short)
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
    box:paintTo(recorder(), 15, 100)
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
    box:paintTo(recorder(), 15, 100)
    local track = lastBar()
    check(track and track.x + track.w == 306, "without M.edge: stock's place, one track in")
end

for _, name in ipairs(lists) do
    local list = mods["ui/widget/" .. name]:new{ body = content(273, 1000), early = name == "bookmapwidget" }
    local box = list.cropping_widget
    for pass = 1, 2 do
        box:paintTo(recorder(), 15, 100)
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
    widget[1]:paintTo(recorder(), 0, 0)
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
        frame:paintTo(recorder(), 10, 10)
        local at = dialog.text_widget.v_scroll_bar._fern_painted
        eq(at.x, mirror and 10 or 258, "dictionary " .. kind .. " bar meets the frame")
        eq(frame:getSize().w, 260, "dictionary " .. kind .. " keeps the full definition width")
    end
end

mirrored = false

-- ── 4. The popup and the Home sheet ─────────────────────────────────────
setTheme("sage")
local Popup = T.patch("KoboPopup")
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
    owner:paintTo(recorder(), 0, 0)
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

local Sheets = T.patch("2-kobo-home-sheets")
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

-- A scrolling input's bar belongs to the field.
local InputText = Widget:extend{}
function InputText:initTextBox()
    self.text_widget = scrollRow()
    self._frame_textwidget = FrameContainer:new{
        padding = 18, bordersize = 1, margin = 5, self.text_widget }
end
T.module("ui/widget/inputtext", InputText)
T.module("ui/widget/inputdialog", widgets.class{})
T.patch("2-fern-dialogs-shared")
local field = InputText:new{}
for pass = 1, 2 do
    field:initTextBox()
    local frame = field._frame_textwidget
    frame:paintTo(recorder(), 10, 10)
    local at = field.text_widget.v_scroll_bar._fern_painted
    eq(at.x + at.w, frameInnerRight(frame) - frame.margin, "input field edge after rebuild " .. pass)
    eq(frame:getSize().w, 272, "field width unchanged")
end

T.finish()
