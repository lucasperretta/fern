-- run-host: {patches} {stock} {fork}
-- LuaJIT <test> <patches directory> <KOReader directory> <audiobook plugin>
-- Fern's shared Undo (KoboUndo.lua) on the stock UIManager window stack, with
-- the real reader close refresh (2-reader-close-refresh.lua), the real
-- physical page-hold hook (2-physical-page-hold.lua), the narration page
-- buttons' player lookup (pagebuttons.lua) and the narration highlight's
-- refresh (highlightmanager.lua). The render scene stubs UIManager.close and
-- scheduleIn, so these checks live here:
--   * the bar sits in the toast layer, above a modal (the speed dial, a sheet);
--   * its window box is its own box, not the screen;
--   * leaving (timer, tap elsewhere, key) never starts the reader's full flash;
--   * a tap on its button runs undo once and reaches no window; a tap on its
--     label or elsewhere closes it and still reaches the window beneath;
--   * the release of the hold that showed it does not close it;
--   * a page press closes it and still reaches the page-hold hook and the reader;
--   * the narration player is still found by the page buttons while it shows;
--   * the narration highlight still refreshes the page around it;
--   * it stays above the minimized narration player.
local patches, stock, fork = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local noop = function() end

-- ── Environment ─────────────────────────────────────────────────────────
G_reader_settings = { isTrue = noop, readSetting = noop, nilOrTrue = function() return true end }
local W, H = 1264, 1680
local screen = {
    getWidth = function() return W end, getHeight = function() return H end,
    scaleBySize = function(_, n) return math.ceil(n * W / 600) end,
    isColorEnabled = function() return false end,
    getRotationMode = function() return 0 end,
}
local device = { input = {}, screen = screen, _UIManagerReady = noop, model = "Kobo_monza",
    isKobo = function() return true end, hasKeys = function() return true end,
    hasKeyboard = function() return false end }
function device.input:handleKeyBoardEv(raw)
    return { handler = raw.handler, args = { { key = raw.key, modifiers = {},
        match = function(self, seq) return seq == self.key end } } }
end
package.loaded.device = device
package.loaded["ui/time"] = { now = function() return 0 end, s = function(n) return n end, ms = function(n) return n / 1000 end, monotonic = function() return 0 end, since = function() return 0 end }
package.loaded.dbg = { guard = noop }
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
package.loaded.util = {}
package.loaded.gettext = function(s) return s end
package.loaded.audiobook_gettext = function(s) return s end
package.loaded.logger = { dbg = noop, info = noop, warn = noop }
package.loaded["ui/event"] = { new = function(_, name, ...) return { handler = "on" .. name, args = { ... } } end }
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books/" end }

local ui = require("ui/uimanager")
local Geom = require("ui/geometry")
local requested = {}
function ui:_refresh(mode) if mode then requested[#requested + 1] = mode end end
-- Timers are kept, not run: each check fires the one it needs.
local timers = {}
function ui:scheduleIn(_, fn) timers[fn] = true end
function ui:unschedule(fn) timers[fn] = nil end
function ui:nextTick(fn) timers[fn] = true end

-- A minimal InputContainer: handlers by name, as stock dispatches them.
local Input = {}
function Input:extend(o) o = o or {}; self.__index = self; return setmetatable(o, self) end
function Input:new(o)
    o = self:extend(o)
    o.ges_events, o.key_events = o.ges_events or {}, o.key_events or {}
    if o.init then o:init() end
    return o
end
function Input:handleEvent(event)
    local f = self[event.handler]
    if f then return f(self, unpack(event.args or {})) end
end
package.loaded["ui/widget/container/inputcontainer"] = Input

-- The popup family's frame and helpers (KoboPopup.lua is tested elsewhere).
local over_reader = true
local function sized(w, h)
    return { getSize = function() return { w = w, h = h } end, paintTo = noop, free = noop }
end
package.loaded.kobo_popup = {
    frameStyle = function() return { border = 6, radius = 24, offset = 5, edge = 0, color = 0, fill = 255 } end,
    text = function(_, text) return sized(#text * 18, 40) end,
    box = function() return sized(600, 80) end,
    control = function(_, spec, width) local c = sized(width, spec.height); c.spec = spec; return c end,
    tokenGray = function(_, fallback) return fallback end,
    overReader = function() return over_reader end,
}
package.loaded.kobo_theme = { press = function() return false, nil, 0.1 end }

local failures = 0
local function check(ok, message)
    if not ok then failures = failures + 1; print("FAIL " .. message) end
end

-- ── Hooks installed before the Undo, as on the device ───────────────────
dofile(patches .. "/2-reader-close-refresh.lua")
dofile(patches .. "/2-physical-page-hold.lua")
local PageButtons = dofile(fork .. "/pagebuttons.lua")
local HighlightManager = dofile(fork .. "/highlightmanager.lua")
local Undo = dofile(patches .. "/KoboUndo.lua")
check(package.loaded.kobo_undo == Undo, "KoboUndo publishes package.loaded.kobo_undo")

-- One repaint: run the refresh callbacks queued since the last frame.
local function frame()
    local modes = {}
    local funcs = ui._refresh_func_stack
    ui._refresh_func_stack = {}
    for _, func in ipairs(funcs) do
        local mode = func()
        if mode then modes[#modes + 1] = mode end
    end
    for _, mode in ipairs(requested) do modes[#modes + 1] = mode end
    ui._dirty, requested = {}, {}
    return modes
end
local function fulls()
    local n = 0
    for _, mode in ipairs(frame()) do if mode == "full" or mode == "flashui" then n = n + 1 end end
    return n
end

local reader, player
local got = {}
local function openBook()
    ui._window_stack, ui._refresh_func_stack, ui._dirty = {}, {}, {}
    got = {}
    reader = { name = "ReaderUI", document = {}, covers_fullscreen = true, dimen = Geom:new{ x = 0, y = 0, w = W, h = H } }
    function reader:handleEvent(event)
        local a = event.args and event.args[1]
        got[#got + 1] = event.handler .. ":" .. tostring(type(a) == "table" and (a.ges or a.key) or "")
    end
    ui:show(reader)
    frame()
end
local function gesture(kind, x, y)
    ui:handleInputEvent({ handler = "onGesture", args = { { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } } } })
end
local function key(handler, name, time)
    local event = device.input:handleKeyBoardEv{ handler = handler, key = name }
    event._kobo_page_button = 194
    event._kobo_page_time = time
    ui:handleInputEvent(event)
end
local function received(what)
    for _, g in ipairs(got) do if g == what then return true end end
    return false
end

-- 🗂️ Toast layer: above a modal window, and its box is its own.
openBook()
local dial = { modal = true, name = "SpeedDial", handleEvent = noop, dimen = Geom:new{ x = 300, y = 900, w = 600, h = 500 } }
ui:show(dial); frame()
local undone = 0
local bar = Undo.show{ text = "Speed removed", undo = function() undone = undone + 1 end }
check(ui._window_stack[#ui._window_stack].widget == bar, "the Undo is not on top of the modal dial")
check(bar.toast == true and bar.fern_no_close_flash == true, "the Undo is not a passive toast")
check(bar.timeout == Undo.TIMEOUT, "the Undo does not carry its timeout")
check(bar.dimen.w < W and bar.dimen.h < H and bar.dimen.y > 0, "the Undo's window box is the screen")
local b = bar:bounds()
check(bar.dimen.x == b.x and bar.dimen.y == b.y and bar.dimen.w == b.w and bar.dimen.h == b.h,
    "the Undo's window box is not its painted box")
check(b.y + b.h <= H - math.floor(12 * W / 420 + 0.5), "the Undo sits on the screen edge over a book")

-- 👆 A tap on the button: undo once, no window sees the touch or the tap.
local bx, by = bar.button.dimen.x + 5, bar.button.dimen.y + 5
local dial_events = 0
dial.handleEvent = function() dial_events = dial_events + 1 end
gesture("touch", bx, by); gesture("tap", bx, by)
check(undone == 1, "a tap on Undo ran undo " .. undone .. " times")
check(dial_events == 0, "a tap on the Undo button reached the window beneath")
check(Undo.current() == nil and not ui:isWidgetShown(bar), "the Undo stayed after Undo")
gesture("tap", bx, by)
check(undone == 1, "undo ran twice")
ui:close(dial)
check(fulls() == 1, "closing the dial over the book should flash once (not the Undo's doing)")

-- ⏱️ Leaving on its timer over a book: no full flash.
openBook()
bar = Undo.show{ text = "Highlight deleted", undo = noop }
frame()
bar.timer()
check(not ui:isWidgetShown(bar), "the timer did not close the Undo")
check(fulls() == 0, "the Undo's timed close flashed the book")

-- 👉 A tap elsewhere: closes, the reader still gets the touch and the tap, no flash.
openBook()
local expired = 0
bar = Undo.show{ text = "Note deleted", undo = noop, expire = function() expired = expired + 1 end }
frame()
gesture("hold_release", 600, 300)
check(ui:isWidgetShown(bar), "the release of the hold that showed the Undo closed it")
gesture("touch", 600, 300)
check(ui:isWidgetShown(bar), "a touch alone closed the Undo")
gesture("tap", 600, 300)
check(not ui:isWidgetShown(bar) and expired == 1, "a tap elsewhere did not close the Undo once")
check(received("onGesture:touch") and received("onGesture:tap"), "the reader missed the touch or tap under the Undo")
check(fulls() == 0, "a tap that closed the Undo flashed the book")

-- 🏷️ A tap on the label area passes through to the page.
openBook()
bar = Undo.show{ text = "Bookmark removed", undo = function() error("label tap ran undo") end }
frame()
local lx, ly = bar.frame_rect.x + 20, bar.frame_rect.y + 20
gesture("tap", lx, ly)
check(not ui:isWidgetShown(bar), "a tap on the label did not close the Undo")
check(received("onGesture:tap"), "a tap on the label did not reach the page")

-- 📖 A page press: closes the Undo and still turns the page through the page-hold hook.
openBook()
bar = Undo.show{ text = "Highlight deleted", undo = noop }
frame()
key("onKeyPress", "RPgFwd", 100000)
check(not ui:isWidgetShown(bar), "a page press did not close the Undo")
key("onKeyRelease", "RPgFwd", 200000)
check(received("onKeyPress:RPgFwd"), "the page press did not reach the reader through the page-hold hook")
check(fulls() == 0, "a page press that closed the Undo flashed the book")

-- 🎧 Narration: the page buttons still find the player while the Undo shows,
-- and the bar stays above the minimized player.
openBook()
local store = { getSetting = function(_, _, default) return default end }
player = { _plugin_chrome = true, plugin = store, visible = true, _minimized = true, ui_widget = reader,
    _applyVolume = noop, onPlayPause = noop, handleEvent = noop,
    dimen = Geom:new{ x = 400, y = H - 200, w = 460, h = 120 } }
store.media_sync = { playback_bar = player, state = "playing" }
ui:show(player)
bar = Undo.show{ text = "Speed removed", undo = noop }
check(PageButtons.player() == player, "the page buttons lost the narration player under the Undo")
local fb = bar:bounds()
check(fb.y + fb.h <= player.dimen.y, "the Undo covers the minimized narration player")

-- ✨ The narration highlight refreshes the page around the Undo.
local pieces = {}
local setDirty = ui.setDirty
function ui:setDirty(widget, mode, region, ...)
    if widget == reader and region then pieces[#pieces + 1] = region end
    return setDirty(self, widget, mode, region, ...)
end
local hm = setmetatable({ ui = { dialog = reader }, plugin = { media_sync = store.media_sync } },
    { __index = HighlightManager })
hm:_refreshReader("ui", { x = 0, y = 0, w = W, h = H })
ui.setDirty = setDirty
check(#pieces > 0, "the narration highlight refresh was skipped with the Undo up")
for _, r in ipairs(pieces) do
    local inside = r.x >= fb.x and r.y >= fb.y and r.x + r.w <= fb.x + fb.w and r.y + r.h <= fb.y + fb.h
    check(not inside, "a highlight refresh piece lies under the Undo")
end
Undo.dismiss()
check(Undo.current() == nil, "dismiss did not close the Undo")

-- 🏠 At Home: above the footer; an optional button label, with no message.
openBook()
over_reader = false
bar = Undo.show{ button = "Back to p. 123", undo = noop }
check(bar.label == nil and bar.button.spec.text == "Back to p. 123", "the button label option did not apply")
check(bar:bounds().w < math.min(W - 64, math.floor(372 * W / 420)), "a button-only Undo is as wide as a message bar")
local footer = math.floor(39 * W / 420 + 0.5)
check(bar:bounds().y + bar:bounds().h <= H - footer, "the Undo covers Home's footer")
-- A new Undo replaces the last one, whose action stays done.
local first_expired = false
Undo.show{ text = "Removed from history", undo = noop, expire = function() first_expired = true end }
Undo.show{ text = "Removed from collection", undo = noop }
check(first_expired, "a new Undo did not close the previous one")
Undo.dismiss()

-- 🎧 On the device the narration page buttons wrap the input entry point
-- after the Undo loads and keep a press while narrating to themselves; the
-- page-hold hook keeps a long hold. Both must still close the bar.
over_reader = true
PageButtons.install()
openBook()
player.ui_widget = reader
ui:show(player)
bar = Undo.show{ text = "Highlight deleted", undo = noop }
check(PageButtons.player() == player, "the narration player is not found before the press")
key("onKeyPress", "RPgFwd", 100000)
check(not ui:isWidgetShown(bar), "a page press while narrating did not close the Undo")
key("onKeyRelease", "RPgFwd", 200000)
ui:close(player)
openBook()
bar = Undo.show{ text = "Note deleted", undo = noop }
key("onKeyPress", "RPgBack", 100000)
check(not ui:isWidgetShown(bar), "a long page hold did not close the Undo at its press")
key("onKeyRelease", "RPgBack", 900000)
check(received("onGoToBeginning:"), "the long page hold no longer reaches the reader")

-- 🪟 A full-screen window opening closes the bar (its action stays done);
-- a modal popup or sheet over the page does not.
openBook()
local kept = 0
bar = Undo.show{ text = "Speed removed", undo = noop, expire = function() kept = kept + 1 end }
local popup = { modal = true, handleEvent = noop, dimen = Geom:new{ x = 0, y = 0, w = W, h = H } }
ui:show(popup)
check(ui:isWidgetShown(bar), "a popup opening closed the Undo")
ui:close(popup)
local full = { covers_fullscreen = true, handleEvent = noop, dimen = Geom:new{ x = 0, y = 0, w = W, h = H } }
ui:show(full)
check(not ui:isWidgetShown(bar) and kept == 1, "a full-screen window opening did not close the Undo once")
check(fulls() <= 1, "closing the Undo for a full-screen window added a flash")
ui:close(full)

-- 📍 Kept toasts take the Undo's place.
openBook()
local px, py = Undo.place(600, 100)
check(px == math.floor((W - 600) / 2), "Undo.place is not centered")
check(py + 100 <= H - math.floor(12 * W / 420 + 0.5), "Undo.place lies on the screen edge")

assert(failures == 0, failures .. " Undo checks failed")
print("OK fern-consistency-undo")
