-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/icons/kobo-menu/ink/x.svg
-- covers: forks/audiobook.koplugin/miniicon.lua forks/audiobook.koplugin/speeddial.lua
-- covers: forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- Popups over a read-along page: no gesture on a popup reaches the book, and
-- Playback speed follows a rotation (maintainer report, Dec 9: "on some popups, like the
-- Playback Speed, when touching buttons, it still changes the pages behind";
-- "when rotating the screen, the position of the popup gets all messed up").
--
-- Real: speeddial.lua and speedprefs.lua; the player bar's _dispatchGestureBelow;
-- stock's UI manager (window order, sendEvent, broadcastEvent, double tap at show
-- and close, rotation), events and containers.
-- Stand-ins: the reader (counts what reaches the book; rotates the screen as
-- ReaderView does) and the minified player (takes gestures on itself, hands the
-- rest down, and on SetRotationMode closes, rotates the reader and screen,
-- rebuilds and shows itself again, as audiobookplayer.lua does).
-- Host only: proves the event routing and the layout, not the pixels.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local k = T.koreader{ ui = "stock" }
T.use("widgets").TextWidget.use_xtext = false
T.module("audiobook_gettext", function(s) return s end)
local Screen, Input, UI, dirty = k.screen, k.device.input, k.ui.manager, k.ui.refreshes
local Event = require("ui/event")
-- Count the tasks stock runs, including those added by a callback during this tick.
-- _checkTasks pops the last task without an index. Unscheduling uses an explicit index.
local function runTicks()
    local remove, count = table.remove, 0
    table.remove = function(queue, ...)
        if queue == UI._task_queue and select("#", ...) == 0 then
            count = count + 1
            assert(count < 50, "tick loop")
        end
        return remove(queue, ...)
    end
    local ok, err = pcall(k.ui.tick)
    table.remove = remove
    assert(ok, err)
end
local function top() return UI._window_stack[#UI._window_stack].widget end
local function waiting() return #UI._task_queue end

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local SpeedDial = dofile(T.plugin() .. "/speeddial.lua")
local Player = dofile(T.plugin() .. "/audiobookplayer.lua")
local function u(n) return math.floor(n * 1264 / 568 + 0.5) end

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

-- ── The minified player ────────────────────────────────────────────────────
local Bar = { disable_double_tap = false, _dispatchGestureBelow = Player._dispatchGestureBelow }
Bar.__index = Bar
function Bar:paintTo() end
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
    k.ui.reset()
    Screen:setRotationMode(0)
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
    T.check(top() == dial, "the dial is the top window")
    T.check(not dial.toast, "not taken for a toast by UIManager (a method named toast did that)")
    T.check(Input.disable_double_tap == true, "double tap off while the dial is open")
    for _, id in ipairs{ "plus", "minus", "chip:1.5×", "scale", "save", "edit", "edit" } do
        local x, y = at(dial, id)
        gesture("tap", x, y)
        T.check(#reader.got == 0, "a tap on " .. id .. " reached the book")
        T.check(not dial.closed, id .. " keeps the dial open")
    end
    T.check(#changes >= 3, "the taps changed the speed")

    local x, y = at(dial, "plus")
    for _, g in ipairs{ "swipe", "pan", "pan_release", "hold", "hold_release", "double_tap",
            "two_finger_swipe", "touch" } do
        gesture(g, x, y, { direction = "west", distance = 200 })
        T.check(#reader.got == 0, g .. " on the dial reached the book")
    end
    gesture("swipe", 40, 300, { direction = "west", distance = 200 })
    T.check(#reader.got == 0 and not dial.closed, "a swipe beside the dial reached the book")

    gesture("tap", 30, 300)
    T.check(dial.closed and #reader.got == 0, "an outside tap closes the dial, no page turn")
    gesture("tap", 30, 300)
    T.check(#reader.got == 1 and reader.got[1] == "tap", "with the dial closed the book gets taps again")
end

do -- the bar showing itself again (its rotation path) stays under the dial
    world()
    local dial, changes = openDial(1)
    UI:close(bar); UI:show(bar)
    T.check(top() == dial, "the modal dial stays above the re-shown bar")
    T.check(Input.disable_double_tap == false, "stock show: the bar turned double tap back on")
    local x, y = at(dial, "plus")
    gesture("double_tap", x, y)
    T.check(#reader.got == 0 and dial.speed == 1.1 and #changes == 2, "a double tap on + steps twice")
    gesture("swipe", x, y, { direction = "west", distance = 200 })
    T.check(#reader.got == 0, "a swipe on the dial reached the book")
    dial:close()
end

do -- rotation by the tilt sensor: only the top window hears it
    world()
    local dial = openDial(1.15)
    local x, y = at(dial, "plus")
    UI:sendEvent(Event:new("SetRotationMode", 1))
    runTicks()
    T.check(reader.rotations == 1 and bar.rotations == 1 and Screen:getWidth() == 1680, "the book and bar rotate")
    T.check(top() == dial and not dial.closed, "the dial stays open on top")
    local f = dial.frame
    T.check(inside(dial), "the dial lies within the landscape screen")
    T.check(f.x == math.floor((1680 - f.w) / 2), "centered across")
    T.check(f.y + f.h <= bar.dimen.y - u(8), "above the rebuilt corner player")
    T.check(f.y + f.h == bar.dimen.y - u(8) or f.y == SpeedDial.limits(dial), "anchored to the corner or the top")
    for _, t in ipairs(dial.targets) do
        local r = t.screen
        T.check(r.x >= f.x and r.x + r.w <= f.x + f.w and r.y >= f.y and r.y + r.h <= f.y + f.h,
            "target inside the frame: " .. t.id)
    end
    local last = dirty[#dirty]
    local region = last.region or select(2, last.mode())
    T.check(last.widget == "all" and region.w >= f.w, "page and dial repainted where they changed")
    local nx, ny = at(dial, "plus")
    T.check(nx ~= x or ny ~= y, "the button moved with the layout")
    gesture("tap", nx, ny)
    T.check(dial.speed == 1.2 and #reader.got == 0, "+ at its new place")
    gesture("tap", 1600, 60)
    T.check(dial.closed and #reader.got == 0, "a tap beyond the portrait width closes it, no page turn")
end

do -- rotation by a broadcast (a menu or an action): every window hears it
    world()
    UI:sendEvent(Event:new("SetRotationMode", 1))
    reader.rotations, bar.rotations = 0, 0
    local dial = openDial(1)
    UI:broadcastEvent(Event:new("SetRotationMode", 0))
    runTicks()
    T.check(reader.rotations == 1 and bar.rotations == 1, "rotated once, not twice")
    T.check(top() == dial and inside(dial), "dial open, inside the portrait screen")
    local f = dial.frame
    T.check(f.y + f.h == bar.dimen.y - u(8), "right above the corner player")
    dial:close()
    T.check(waiting() == 0, "nothing left scheduled")
end

do -- a closed dial leaves no rotation work
    world()
    local dial = openDial(1)
    UI:sendEvent(Event:new("SetRotationMode", 1))
    dial:close()
    T.check(waiting() == 0, "the close drops the pending layout")
    T.check(reader.rotations == 0, "a rotation the closing dial took is not replayed")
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
    T.check(sheet.taps == 1 and #reader.got == 0, "a tap goes to the sheet")
    gesture("swipe", 300, 300, { direction = "west", distance = 200 })
    gesture("double_tap", 300, 300)
    gesture("hold", 300, 300)
    T.check(#reader.got == 0, "what the sheet does not use stops there")
    local toast = { toast = true, handleEvent = function(t, e) t.seen = (t.seen or 0) + 1 end }
    UI:close(sheet)
    table.insert(UI._window_stack, 2, { widget = toast })
    gesture("swipe", 300, 300, { direction = "west", distance = 200 })
    T.check(toast.seen == 1 and #reader.got == 1 and reader.got[1] == "swipe", "a toast in between lets it through")
    UI:close(toast)
    gesture("tap", 300, 300)
    T.check(#reader.got == 2 and reader.got[2] == "tap", "nothing in between: the book gets it")
    local before = bar.got or 0
    gesture("tap", bar.dimen.x + 5, bar.dimen.y + 5)
    T.check(bar.got == before + 1 and #reader.got == 2, "taps on the corner stay there")
end

T.finish()
