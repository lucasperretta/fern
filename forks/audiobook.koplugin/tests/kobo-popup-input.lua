-- run-host: {fork} {stock}
-- Popups over a read-along page: no gesture on a popup reaches the book, and
-- the speed dial follows a rotation (maintainer report, Dec 9: "on some popups, like the
-- Playback Speed, when touching buttons, it still changes the pages behind";
-- "when rotating the screen, the position of the popup gets all messed up").
--
-- Real: speeddial.lua and speedprefs.lua; the player bar's
-- _dispatchGestureBelow, read from audiobookplayer.lua; the stock v2026.07.1
-- Event, Geom, GestureRange, WidgetContainer and InputContainer.
-- Copied from stock uimanager.lua: window stack order (toasts, then modals,
-- then the rest), sendEvent (the top window, its active widgets, then always
-- active windows), broadcastEvent, and how show/close set double tap.
-- Stand-ins: the reader (counts what reaches the book; rotates the screen as
-- ReaderView does) and the corner player (takes gestures on itself, hands the
-- rest down, and on SetRotationMode closes, rotates the reader and screen,
-- rebuilds and shows itself again, as audiobookplayer.lua does).
-- Host only: proves the event routing and the layout, not the pixels.
-- Usage: luajit tests/kobo-popup-input.lua <plugin dir> <stock koreader>
local root = assert(arg[1], "plugin dir") .. "/"
local stock = assert(arg[2], "stock koreader")
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
table.unpack = table.unpack or unpack

local passed = 0
local function pass(name) passed = passed + 1; print("PASS " .. name) end

-- ── Screen with rotation ─────────────────────────────────────────────────
local rotation = 0
local Screen = {
    getWidth = function() return rotation % 2 == 0 and 1264 or 1680 end,
    getHeight = function() return rotation % 2 == 0 and 1680 or 1264 end,
    getRotationMode = function() return rotation end,
    setRotationMode = function(_, mode) rotation = mode end,
    scaleBySize = function(_, n) return math.floor(n * 2.107 + 0.5) end,
    isColorEnabled = function() return false end,
    getDPI = function() return 300 end,
}
local Input = { disable_double_tap = true }
package.loaded.device = setmetatable({ screen = Screen, input = Input },
    { __index = function(_, k)
        if k == "hasKeys" or k == "isTouchDevice" then return function() return true end end
        return function() return false end
    end })
Input.group = { Back = { "Back" } }
package.loaded.logger = setmetatable({}, { __index = function() return function() end end })
package.loaded.dbg = setmetatable({ is_on = false }, { __index = function() return function() end end })
package.loaded.gettext = setmetatable({}, { __call = function(_, s) return s end })
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
package.loaded["ffi/blitbuffer"] = { Color8 = function(v) return { v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end }
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }

-- ── UIManager, after stock uimanager.lua ─────────────────────────────────
local Event = require("ui/event")
local UI = { _window_stack = {}, ticks = {}, dirty = {} }
function UI:show(widget)
    local window = { x = 0, y = 0, widget = widget }
    for i = #self._window_stack, 0, -1 do
        local top = self._window_stack[i]
        if top and top.widget.toast then
            if widget.toast then table.insert(self._window_stack, i + 1, window); break end
        elseif widget.modal or not top or not top.widget.modal then
            table.insert(self._window_stack, i + 1, window)
            break
        end
    end
    widget:handleEvent(Event:new("Show"))
    Input.disable_double_tap = widget.disable_double_tap ~= false
end
function UI:close(widget)
    local found = false
    for i = #self._window_stack, 1, -1 do
        if self._window_stack[i].widget == widget then table.remove(self._window_stack, i); found = true end
    end
    if not found then return end
    widget:handleEvent(Event:new("CloseWidget"))
    Input.disable_double_tap = true
    for i = #self._window_stack, 1, -1 do
        local w = self._window_stack[i].widget
        if w.disable_double_tap ~= nil then Input.disable_double_tap = w.disable_double_tap; break end
    end
end
function UI:sendEvent(event)
    local top
    local checked = {}
    for i = #self._window_stack, 1, -1 do
        local w = self._window_stack[i].widget
        checked[w] = true
        if w.toast then w:handleEvent(event) else top = w; break end
    end
    if not top then return end
    if top:handleEvent(event) then return end
    for _, a in ipairs(top.active_widgets or {}) do if a:handleEvent(event) then return end end
    local i = #self._window_stack
    while i > 0 do
        local w = self._window_stack[i].widget
        if not checked[w] then
            checked[w] = true
            for _, a in ipairs(w.active_widgets or {}) do if a:handleEvent(event) then return end end
            if w.is_always_active and w:handleEvent(event) then return end
            i = #self._window_stack
        else
            i = i - 1
        end
    end
end
function UI:broadcastEvent(event)
    local checked = {}
    local i = #self._window_stack
    while i > 0 do
        local w = self._window_stack[i].widget
        if not checked[w] then
            checked[w] = true
            w:handleEvent(event)
            i = #self._window_stack
        else
            i = i - 1
        end
    end
end
function UI:setDirty(widget, mode, region)
    if type(mode) == "function" then mode, region = mode() end
    self.dirty[#self.dirty + 1] = { widget = widget, mode = mode, region = region }
end
function UI:nextTick(fn) self.ticks[#self.ticks + 1] = fn end
UI.tickAfterNext = UI.nextTick
function UI:scheduleIn(_, fn) self.ticks[#self.ticks + 1] = fn end
function UI:unschedule(fn)
    for i = #self.ticks, 1, -1 do if self.ticks[i] == fn then table.remove(self.ticks, i) end end
end
function UI:runTicks()
    local guard = 0
    while #self.ticks > 0 do
        guard = guard + 1; assert(guard < 50, "tick loop")
        table.remove(self.ticks, 1)()
    end
end
function UI:onRotation() self.rotations = (self.rotations or 0) + 1 end
function UI:top() return self._window_stack[#self._window_stack].widget end
package.loaded["ui/uimanager"] = UI

-- Widgets the dial draws: sizes only.
local function class(base)
    local c = {}
    c.__index = c
    setmetatable(c, { __index = base })
    function c:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return c
end
local Text = class()
function Text:getSize()
    local w = math.floor(#self.text * self.face.size * 0.5)
    if self.max_width then w = math.min(w, self.max_width) end
    return { w = w, h = math.floor(self.face.size * 1.4) }
end
function Text:free() end
function Text:paintTo() end
local Box = class(Text)
function Box:getSize()
    local lines = math.max(1, math.ceil(#self.text * self.face.size * 0.5 / self.width))
    return { w = self.width, h = math.floor(lines * self.face.size * (1 + self.line_height)) }
end
local Icon = class()
function Icon:getSize() return { w = self.width, h = self.height } end
function Icon:paintTo() end
package.loaded["ui/widget/textwidget"] = Text
package.loaded["ui/widget/textboxwidget"] = Box
package.loaded["ui/widget/iconwidget"] = Icon

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local SpeedDial = dofile(root .. "speeddial.lua")
local function u(n) return math.floor(n * 1264 / 568 + 0.5) end

-- The player bar's own hand-down, read from audiobookplayer.lua.
local source = assert(io.open(root .. "audiobookplayer.lua")):read("*a")
local body = assert(source:match("\n(function AudiobookPlayer:_dispatchGestureBelow%(event%).-\nend)\n"),
    "_dispatchGestureBelow in audiobookplayer.lua")
local Player = assert(loadstring("local AudiobookPlayer = {}\n" .. body .. "\nreturn AudiobookPlayer"))()

-- ── The book ─────────────────────────────────────────────────────────────
local function full() return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } end
local Reader = InputContainer:extend{ name = "reader", disable_double_tap = false }
function Reader:init()
    self.got = {}
    self.rotations = 0
    self.ges_events = {}
    for _, g in ipairs{ "tap", "double_tap", "hold", "hold_release", "swipe", "pan", "pan_release",
            "two_finger_swipe", "touch" } do
        self.ges_events["Book_" .. g] = { GestureRange:new{ ges = g, range = full } }
        self["onBook_" .. g] = function(reader) reader.got[#reader.got + 1] = g; return true end
    end
end
function Reader:onSetRotationMode(mode)
    if mode ~= Screen:getRotationMode() then
        Screen:setRotationMode(mode)
        self.rotations = self.rotations + 1
    end
    return true
end

-- ── The corner player ────────────────────────────────────────────────────
local Bar = Player
Bar.__index = Bar
Bar.disable_double_tap = false
function Bar.new(reader)
    local bar = setmetatable({ ui_widget = reader, rotations = 0 }, Bar)
    bar:layout()
    return bar
end
function Bar:layout()
    local w, h = Screen:scaleBySize(30) * 4 + 3 * Screen:scaleBySize(4), Screen:scaleBySize(30)
    local inset = Screen:scaleBySize(6)
    self.dimen = Geom:new{ x = Screen:getWidth() - w - inset, y = Screen:getHeight() - h - inset, w = w, h = h }
end
function Bar:handleEvent(event)
    if event.handler == "onSetRotationMode" then
        self.rotations = self.rotations + 1
        UI:close(self)
        self.ui_widget:handleEvent(event)
        Screen:setRotationMode(event.args[1])
        UI:onRotation()
        self:layout()
        UI:show(self)
        return false
    end
    local ges = event.handler == "onGesture" and event.args[1]
    if not ges then return false end
    local d = self.dimen
    if ges.pos.x >= d.x and ges.pos.x < d.x + d.w and ges.pos.y >= d.y and ges.pos.y < d.y + d.h then
        self.got = (self.got or 0) + 1
        return true
    end
    return self:_dispatchGestureBelow(event)
end

local function store()
    local s = { data = {} }
    function s:getSetting(k, default) if self.data[k] ~= nil then return self.data[k] end return default end
    function s:setSetting(k, v) self.data[k] = v end
    return s
end

local reader, bar
local function world()
    rotation = 0
    UI._window_stack, UI.ticks, UI.dirty = {}, {}, {}
    reader = Reader:new{}
    UI:show(reader)
    bar = Bar.new(reader)
    UI:show(bar)
end
local function openDial(speed)
    local changes = {}
    local dial = SpeedDial:new{ store = store(), speed = speed or 1,
        on_change = function(v) changes[#changes + 1] = v end,
        bottom = function() return bar.dimen.y end }
    return dial, changes
end
local function gesture(kind, x, y, extra)
    local ges = { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = 0 }
    for k, v in pairs(extra or {}) do ges[k] = v end
    UI:sendEvent(Event:new("Gesture", ges))
end
local function target(dial, id)
    for _, t in ipairs(dial.targets) do if t.id == id then return t end end
    error("no target " .. id)
end
local function at(dial, id)
    local r = target(dial, id).screen
    return r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2)
end
local function inside(dial)
    local f = dial.frame
    return f.x >= 0 and f.y >= 0 and f.x + f.w <= Screen:getWidth() and f.y + f.h <= Screen:getHeight()
end

do -- taps on the dial's controls work and never reach the book
    world()
    local dial, changes = openDial(1)
    assert(UI:top() == dial, "the dial is the top window")
    assert(not dial.toast, "not taken for a toast by UIManager (a method named toast did that)")
    assert(Input.disable_double_tap == true, "double tap off while the dial is open")
    for _, id in ipairs{ "plus", "minus", "chip:1.5×", "scale", "save", "edit", "edit" } do
        local x, y = at(dial, id)
        gesture("tap", x, y)
        assert(#reader.got == 0, "a tap on " .. id .. " reached the book")
        assert(not dial.closed, id .. " keeps the dial open")
    end
    assert(#changes >= 3, "the taps changed the speed")
    pass("taps on −, +, a chip, the scale, Save and Edit act and never reach the book")

    local x, y = at(dial, "plus")
    for _, g in ipairs{ "swipe", "pan", "pan_release", "hold", "hold_release", "double_tap",
            "two_finger_swipe", "touch" } do
        gesture(g, x, y, { direction = "west", distance = 200 })
        assert(#reader.got == 0, g .. " on the dial reached the book")
    end
    gesture("swipe", 40, 300, { direction = "west", distance = 200 })
    assert(#reader.got == 0 and not dial.closed, "a swipe beside the dial reached the book")
    pass("swipes, pans, holds and double taps on or beside the dial never reach the book")

    gesture("tap", 30, 300)
    assert(dial.closed and #reader.got == 0, "an outside tap closes the dial, no page turn")
    gesture("tap", 30, 300)
    assert(#reader.got == 1 and reader.got[1] == "tap", "with the dial closed the book gets taps again")
    pass("a tap outside closes the dial without turning the page")
end

do -- the bar showing itself again (its rotation path) stays under the dial
    world()
    local dial, changes = openDial(1)
    UI:close(bar); UI:show(bar)
    assert(UI:top() == dial, "the modal dial stays above the re-shown bar")
    assert(Input.disable_double_tap == false, "stock show: the bar turned double tap back on")
    local x, y = at(dial, "plus")
    gesture("double_tap", x, y)
    assert(#reader.got == 0 and dial.speed == 1.1 and #changes == 2, "a double tap on + steps twice")
    gesture("swipe", x, y, { direction = "west", distance = 200 })
    assert(#reader.got == 0, "a swipe on the dial reached the book")
    dial:close()
    pass("a re-shown bar stays under the dial: double tap on + steps twice, nothing reaches the book")
end

do -- rotation by the tilt sensor: only the top window hears it
    world()
    local dial = openDial(1.15)
    local x, y = at(dial, "plus")
    UI:sendEvent(Event:new("SetRotationMode", 1))
    UI:runTicks()
    assert(reader.rotations == 1 and bar.rotations == 1 and Screen:getWidth() == 1680, "the book and bar rotate")
    assert(UI:top() == dial and not dial.closed, "the dial stays open on top")
    local f = dial.frame
    assert(inside(dial), "the dial lies within the landscape screen")
    assert(f.x == math.floor((1680 - f.w) / 2), "centered across")
    assert(f.y + f.h <= bar.dimen.y - u(8), "above the rebuilt corner player")
    assert(f.y + f.h == bar.dimen.y - u(8) or f.y == SpeedDial.limits(dial), "anchored to the corner or the top")
    for _, t in ipairs(dial.targets) do
        local r = t.screen
        assert(r.x >= f.x and r.x + r.w <= f.x + f.w and r.y >= f.y and r.y + r.h <= f.y + f.h,
            "target inside the frame: " .. t.id)
    end
    local last = UI.dirty[#UI.dirty]
    assert(last.widget == "all" and last.region.w >= f.w, "page and dial repainted where they changed")
    local nx, ny = at(dial, "plus")
    assert(nx ~= x or ny ~= y, "the button moved with the layout")
    gesture("tap", nx, ny)
    assert(dial.speed == 1.2 and #reader.got == 0, "+ at its new place")
    gesture("tap", 1600, 60)
    assert(dial.closed and #reader.got == 0, "a tap beyond the portrait width closes it, no page turn")
    pass("tilt rotation: the book rotates, the dial lays out inside the screen above the corner player")
end

do -- rotation by a broadcast (a menu or an action): every window hears it
    world()
    UI:sendEvent(Event:new("SetRotationMode", 1))
    reader.rotations, bar.rotations = 0, 0
    local dial = openDial(1)
    UI:broadcastEvent(Event:new("SetRotationMode", 0))
    UI:runTicks()
    assert(reader.rotations == 1 and bar.rotations == 1, "rotated once, not twice")
    assert(UI:top() == dial and inside(dial), "dial open, inside the portrait screen")
    local f = dial.frame
    assert(f.y + f.h == bar.dimen.y - u(8), "right above the corner player")
    dial:close()
    assert(#UI.ticks == 0, "nothing left scheduled")
    pass("broadcast rotation: rotated once, the dial follows above the corner player")
end

do -- a closed dial leaves no rotation work
    world()
    local dial = openDial(1)
    UI:sendEvent(Event:new("SetRotationMode", 1))
    dial:close()
    assert(#UI.ticks == 0, "the close drops the pending layout")
    assert(reader.rotations == 0, "a rotation the closing dial took is not replayed")
    pass("closing during a rotation leaves nothing behind")
end

do -- the bar hands gestures down: a window between it and the book keeps them
    world()
    local Sheet = InputContainer:extend{ name = "sheet" }
    function Sheet:init()
        self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = full } } }
        self.taps = 0
    end
    function Sheet:onTap() self.taps = self.taps + 1; return true end
    local sheet = Sheet:new{}
    -- As after a rotation: the bar shown again above a sheet that was open.
    UI:close(bar); UI:show(sheet); UI:show(bar)
    gesture("tap", 300, 300)
    assert(sheet.taps == 1 and #reader.got == 0, "a tap goes to the sheet")
    gesture("swipe", 300, 300, { direction = "west", distance = 200 })
    gesture("double_tap", 300, 300)
    gesture("hold", 300, 300)
    assert(#reader.got == 0, "what the sheet does not use stops there")
    local toast = { toast = true, handleEvent = function(t, e) t.seen = (t.seen or 0) + 1 end }
    UI:close(sheet)
    table.insert(UI._window_stack, 2, { widget = toast })
    gesture("swipe", 300, 300, { direction = "west", distance = 200 })
    assert(toast.seen == 1 and #reader.got == 1 and reader.got[1] == "swipe", "a toast in between lets it through")
    UI:close(toast)
    gesture("tap", 300, 300)
    assert(#reader.got == 2 and reader.got[2] == "tap", "nothing in between: the book gets it")
    local before = bar.got or 0
    gesture("tap", bar.dimen.x + 5, bar.dimen.y + 5)
    assert(bar.got == before + 1 and #reader.got == 2, "taps on the corner stay there")
    pass("the bar's hand-down stops at a window between it and the book; the book still gets the rest")
end

print(("%d checks passed"):format(passed))
