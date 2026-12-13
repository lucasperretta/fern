--[[
Fern's one Undo (R18 rule U1): a reversible action acts at once, then this
small bar offers the way back for about 7 seconds. It never blocks: the next
tap, swipe, hold or button press anywhere but its button closes it and goes
on to do what it would have done without it. It closes on its own after the
timeout.

API (also published as package.loaded.kobo_undo, loaded at startup by
2-fern-consistency-undo.lua; callers outside Fern's patches, such as the
audiobook plugin, use that and keep their old behavior when it is absent):

    local Undo = package.loaded.kobo_undo
    Undo.show{
        text = _("Highlight deleted"),  -- what just happened: the row's own verb, past participle, no period
        undo = function() ... end,      -- restores the exact earlier state; runs at most once
        expire = function() end,        -- optional: the Undo went away unused (commit point)
        above = y,                      -- optional: keep the bar above this screen y
        timeout = 7,                    -- optional seconds (default Undo.TIMEOUT)
        button = _("Back to p. 12"),    -- optional button label (default "Undo"); text may then be nil
    }
    Undo.dismiss()  -- close it now, as the next tap would (runs expire)
    Undo.current()  -- the bar shown now, or nil
    Undo.place(w, h) -- x, y of a w × h box in the Undo's place (kept toasts)

A key press anywhere (a page press while narrating, a long page hold
included) closes the bar first, and a full-screen window opening
(covers_fullscreen) closes it too; in both cases its action stays done.

Only one Undo is shown at a time: a new one closes the previous one first
(its expire runs, so its action stays done).

Where: bottom center, as wide as a status popup. Over a book 12 units above
the screen edge, at Home above the footer, and always above the minimized
narration player (corner or mini bar) when one shows. `above` overrides.

Look: the status-popup family (KoboPopup.frameStyle: today's popup outline,
the sheets' soft shadow, the popup's radius and white fill). Text in ink at
the popup's row size; the button is the secondary button (gray fill, small
corners).

Layer and input (why it is a toast): the bar sits in the toast layer, above
every window and modal (the Playback speed sheet, a sheet, a popup), so it is always
seen and reachable. Toasts never stop an event, so every window keeps
working under it: page presses reach the narration player and the reader
(their page-button hooks skip toasts), a tap on the label area passes
through to what is beneath, and the window beneath sees its own presses.
Only the button's own box is claimed, at the input entry point
(UIManager.handleInputEvent), before any window sees the gesture.

Refresh: shows with "ui" on its own box; leaves with "ui" on the same box,
never a flash: a toast (and fern_no_close_flash, timeout) is passive to the
reader and Home close refreshes. Its `dimen` is that box, so the narration
highlight still refreshes the page around it. When the next tap closes it,
that tap's own refresh (a page turn, a sheet) lands in the same tick.
]]
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen

local loaded = package.loaded.kobo_undo
if loaded then return loaded end

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = package.loaded.kobo_popup or dofile(directory .. "KoboPopup.lua")
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "popup"

local TIMEOUT = 7

local Undo = {}
-- toast: the top layer, and passive to the close refreshes. modal too: stock
-- UIManager:show puts a toast on top only when a toast is already there, and
-- otherwise slips a non-modal window under the topmost modal (the Playback speed sheet).
local Bar = InputContainer:extend{ name = "kobo_undo", covers_header = false, toast = true, modal = true,
    fern_no_close_flash = true }

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function round(n)
    return math.floor(n + 0.5)
end

-- Base-420 units, as the status popups use.
function Bar:u(n)
    return round(n * self.scale)
end

-- KoboPopup's text helpers read these.
Bar.text, Bar.box, Bar.icon, Bar.control = Popup.text, Popup.box, Popup.icon, Popup.control

local function overReader()
    return Popup.overReader and Popup.overReader() or false
end

-- The top of the minimized narration player (the corner pill or the mini
-- bar) when it shows across [x, x + w), else nil.
local function playerTop(x, w)
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return end
    local top
    for _, window in ipairs(stack) do
        local p = window.widget
        local d = type(p) == "table" and p._plugin_chrome and p._minimized and p.visible ~= false
            and not p.suppressed and not p.invisible and p.dimen
        if d and type(d.y) == "number" and d.y > 0 and type(d.x) == "number" and type(d.w) == "number"
                and d.x < x + w and x < d.x + d.w then
            top = math.min(top or d.y, d.y)
        end
    end
    return top
end

-- At Home the footer (kobo-bottom-panel) is the status bar's height: keep
-- clear of it. Over a book the bar sits a margin above the screen edge.
-- Either way it stays above the minimized narration player.
local function defaultAbove(scale, x, w)
    local h = Screen:getHeight()
    local bottom
    if overReader() then
        bottom = h - round(12 * scale)
    else
        bottom = h - round(39 * math.min(Screen:getWidth(), h) / 420) - round(8 * scale)
    end
    local player = playerTop(x, w)
    if player then bottom = math.min(bottom, player - round(8 * scale)) end
    return bottom
end

function Bar:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.scale = math.min(w, h) / 420
    self.font_scale = Screen:scaleBySize(100) / 100
    self.timeout = self.timeout or TIMEOUT
    local style = Popup.frameStyle(self)
    self.style = style
    local pad = self:u(15)
    local full_w = math.min(self:u(372), w - self:u(32))
    local label_text = self.button_text or _("Undo")
    -- The button fits its label: 84 units for "Undo", wider for a longer
    -- label such as "Back to p. 123", never over half the bar.
    local probe = self:text(label_text, 16, full_w)
    local button_w = math.min(math.max(self:u(84), probe:getSize().w + self:u(24)),
        math.floor((full_w - 2 * style.border - 2 * pad) / (self.message and 2 or 1)))
    if probe.free then probe:free() end
    local button_h = self:u(36)
    self.button = self:control({ id = "undo", text = label_text, height = button_h,
        run = function() self:runUndo() end }, button_w)
    -- Without a message the bar is the button and its margins.
    local width = self.message and full_w or (button_w + 2 * pad + 2 * style.border)
    local inner_w = width - 2 * style.border - 2 * pad
    local label_h = 0
    if self.message then
        local label_w = inner_w - button_w - self:u(10)
        self.label = self:box(self.message, 16, label_w, nil, Popup.tokenGray("ink", BB.COLOR_BLACK), 2)
        label_h = self.label:getSize().h
    end
    local height = math.max(self:u(52), label_h + self:u(16)) + 2 * style.border
    local x = math.floor((w - width) / 2)
    local bottom = math.min(self.above or defaultAbove(self.scale, x, width), h - self:u(4))
    self.frame_rect = rect(x, bottom - height - style.offset, width, height)
    if self.label then
        self.label_pos = { x = style.border + pad, y = math.floor((height - label_h) / 2) }
    end
    self.button_pos = { x = width - style.border - pad - button_w, y = math.floor((height - button_h) / 2) }
    self.button.dimen = rect(self.frame_rect.x + self.button_pos.x, self.frame_rect.y + self.button_pos.y,
        button_w, button_h)
    -- The window's box is the bar's own box (frame and shadow), never the
    -- screen: the narration highlight refreshes the page around it.
    self.dimen = self:bounds()
    Press.attach(self, self, function(bar, pos)
        if bar.visible and pos and bar.button.dimen:contains(pos) then
            return bar.button, bar.button.dimen:copy()
        end
    end)
end

-- The painted area: the frame and its offset shadow.
function Bar:bounds()
    local r = self.frame_rect
    return rect(r.x, r.y, r.w, r.h + self.style.offset)
end

function Bar:paintTo(bb, x, y)
    -- UIManager hands a window its origin (0, 0); the box is in screen space.
    local r, s = self.frame_rect, self.style
    local fx, fy = x + r.x, y + r.y
    bb:paintRoundedRect(fx, fy + s.offset, r.w, r.h, s.color, s.radius)
    bb:paintRoundedRect(fx, fy, r.w, r.h, s.fill, s.radius)
    bb:paintBorder(fx, fy, r.w, r.h, s.border, s.edge, s.radius)
    if self.label then self.label:paintTo(bb, fx + self.label_pos.x, fy + self.label_pos.y) end
    -- Control:paintTo places the button and paints its press.
    self.button:paintTo(bb, fx + self.button_pos.x, fy + self.button_pos.y)
end

-- ── Input: never blocks ─────────────────────────────────────────────────
-- Gestures that end or continue the one that showed the bar (the release of
-- the hold that deleted something) never close it; a touch only starts one.
local KEEP = { touch = true, hold_release = true, hold_pan = true, pan_release = true,
    two_finger_hold_release = true, two_finger_pan_release = true }

-- As a toast, the bar sees every event first and never stops one: the
-- window beneath still handles it. Only gestures on the button reach it
-- marked as its own (from the input hook below), and stop there.
function Bar:handleEvent(event)
    local handler = event.handler
    if handler == "onGesture" then
        local ges = event.args and event.args[1]
        if event._kobo_undo == self then
            if ges and ges.ges == "tap" then self:runUndo() end
            return true
        end
        if ges and not KEEP[ges.ges] then self:leave() end
        return false
    elseif handler == "onKeyPress" then
        -- Reached only when the input hook is absent (an event sent directly).
        self:leave()
        return false
    elseif handler == "onKeyRepeat" or handler == "onKeyRelease" then
        return false
    end
    return InputContainer.handleEvent(self, event)
end

-- The input entry point: a gesture on the button is the bar's alone (it
-- never reaches a window); any key press closes the bar first, then goes on
-- as usual, so the narration player's and the page-hold hooks still get it.
--
-- The hook must be the outermost one: the page-hold patch and the narration
-- page buttons wrap the same entry point later and keep a press to
-- themselves (a hold, a press while narrating), so an inner hook never saw
-- it and the bar stayed up. It is wrapped again on top whenever a bar shows
-- and something has wrapped the entry point since; an inner copy then finds
-- the bar already closing and passes the event on.
local function installInput()
    if type(UIManager.handleInputEvent) ~= "function" or UIManager.handleInputEvent == Undo._input_hook then return end
    local handleInputEvent = UIManager.handleInputEvent
    local function hook(self, event, ...)
        local bar = Undo.current and Undo.current()
        if bar and bar.visible and not bar.closing and type(event) == "table" then
            if event.handler == "onGesture" then
                local ges = event.args and event.args[1]
                if type(ges) == "table" and ges.pos and bar.button.dimen:contains(ges.pos) then
                    event._kobo_undo = bar
                    bar:handleEvent(event)
                    return
                end
            elseif event.handler == "onKeyPress" then
                bar:leave()
            end
        end
        return handleInputEvent(self, event, ...)
    end
    Undo._input_hook = hook
    UIManager.handleInputEvent = hook
    UIManager._kobo_undo_input = true
end
installInput()

-- A full-screen window opening (the full player, a list, a book) closes the
-- bar first: a toast would otherwise stay painted over it. Its action stays
-- done (expire runs). The bar's leave refresh lies inside the new window's
-- own first paint, in the same tick.
-- Only windows that say they cover the screen count: sheets, popups and
-- dialogs also have a screen-sized box, and the bar stays above them.
local function fullScreen(widget)
    return type(widget) == "table" and not widget.toast and not widget.invisible and widget.covers_fullscreen == true
end
if not UIManager._kobo_undo_show and type(UIManager.show) == "function" then
    UIManager._kobo_undo_show = true
    local show = UIManager.show
    function UIManager:show(widget, ...)
        local bar = Undo.current and Undo.current()
        if bar and widget ~= bar and not bar.closing and fullScreen(widget) then bar:leave() end
        return show(self, widget, ...)
    end
end

-- ── Showing and leaving ─────────────────────────────────────────────────
local current

function Bar:onShow()
    self.visible = true
    UIManager:setDirty(self, "ui", self:bounds())
    self.timer = function() self.timer = nil; self:leave() end
    UIManager:scheduleIn(self.timeout, self.timer)
end

-- Close without undoing: the action stays done.
function Bar:leave()
    if self.closing then return end
    self.closing = true
    UIManager:close(self)
    if self.expire then self.expire() end
end

function Bar:runUndo()
    if self.closing then return end
    self.closing = true
    UIManager:close(self)
    if self.undo then self.undo() end
end

function Bar:onCloseWidget()
    Press.cancel(self)
    if self.timer then UIManager:unschedule(self.timer); self.timer = nil end
    self.visible = false
    if current == self then current = nil end
    UIManager:setDirty(nil, "ui", self:bounds())
    if self.button and self.button.free then self.button:free() end
    if self.label and self.label.free then self.label:free() end
end

-- A rotation lays the screen out again: the bar leaves, its action stays.
function Bar:onSetDimensions()
    self:leave()
end

-- Sleep: the bar leaves before the screensaver, its action stays.
function Bar:onSuspend()
    self:leave()
end

function Undo.show(spec)
    assert(type(spec) == "table" and type(spec.undo) == "function", "Undo.show needs an undo function")
    if current then current:leave() end
    installInput()
    local message = spec.text
    if message == "" then message = nil end
    local bar = Bar:new{ message = message, undo = spec.undo, expire = spec.expire, above = spec.above,
        timeout = spec.timeout, button_text = spec.button }
    current = bar
    UIManager:show(bar)
    return bar
end

-- The Undo's place for a box w × h (status-popup units do not matter: px):
-- its x and y, bottom center, above the footer and the minimized player, as
-- the bar itself sits. Kept toasts (a stock Notification that is still
-- needed) use it, so a short notice and the Undo appear in one place.
function Undo.place(width, height)
    local w = Screen:getWidth()
    local scale = math.min(w, Screen:getHeight()) / 420
    local x = math.floor((w - width) / 2)
    local bottom = defaultAbove(scale, x, width)
    return x, bottom - height
end

function Undo.dismiss()
    if current then current:leave() end
end

function Undo.current()
    return current
end

Undo.Bar = Bar
Undo.TIMEOUT = TIMEOUT
package.loaded.kobo_undo = Undo
return Undo
