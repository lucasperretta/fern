-- run-host: {patches} {stock}
-- LuaJIT <test> <patches directory> <KOReader directory>
-- The page-key hook in 2-fern-dialogs-shared.lua ("a page press that closes
-- a dialog does only that") on the stock UIManager window stack, with the
-- real stock Notification, Fern's Undo bar (KoboUndo.lua) and the physical
-- page-hold hook installed in device order. Round 3 blocking F5: a toast
-- closes on any key and passes the press on, so the hook must not drop that
-- press's repeats or its release. Checks:
--   * a stock toast over a list: the press, every repeat and the release
--     reach the list (a held page key keeps paging it);
--   * a stock toast over the book: the page turns, the release reaches the
--     reader, and the next press turns again;
--   * the Undo bar over a list: same as a toast;
--   * a dismissable dialog that closes on the press still keeps that press:
--     no repeat or release reaches the list beneath, the next press does;
--   * a stock Notification that is not a toast consumes the key it closes on.
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local noop = function() end

-- ── Environment ─────────────────────────────────────────────────────────
G_reader_settings = { isTrue = noop, readSetting = noop, nilOrTrue = function() return true end,
    hasNot = function() return true end }
local W, H = 1264, 1680
local screen = {
    getWidth = function() return W end, getHeight = function() return H end,
    scaleBySize = function(_, n) return math.ceil(n * W / 600) end,
    isColorEnabled = function() return false end,
    getRotationMode = function() return 0 end, getDPI = function() return 300 end,
}
local device = { input = { group = { Any = { "Any" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Back = { "Back" } } },
    screen = screen, _UIManagerReady = noop, model = "Kobo_monza",
    isKobo = function() return true end, hasKeys = function() return true end,
    hasKeyboard = function() return false end, isTouchDevice = function() return true end }
function device.input:handleKeyBoardEv(raw)
    return { handler = raw.handler, args = { { key = raw.key, modifiers = {},
        match = function(self, seq) return seq == self.key end } } }
end
package.loaded.device = device
package.loaded["ui/time"] = { now = function() return 0 end, s = function(n) return n end,
    ms = function(n) return n / 1000 end, monotonic = function() return 0 end, since = function() return 0 end }
package.loaded.dbg = { guard = noop }
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
package.loaded.util = {}
package.loaded.gettext = function(s) return s end
package.loaded.logger = { dbg = noop, info = noop, warn = noop }
package.loaded["ui/event"] = { new = function(_, name, ...) return { handler = "on" .. name, args = { ... } } end }
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books/" end }

local ui = require("ui/uimanager")
local Geom = require("ui/geometry")
function ui:_refresh() end
local timers = {}
function ui:scheduleIn(_, fn) timers[fn] = true end
function ui:unschedule(fn) timers[fn] = nil end
function ui:nextTick(fn) timers[fn] = true end

-- Minimal widgets for the real Notification and the restyle's lookups.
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
-- Stock InputContainer:onKeyPress matches key_events and calls the handler.
function Input:onKeyPress(key)
    for name, seqs in pairs(self.key_events) do
        for _, seq in ipairs(seqs) do
            local first = type(seq[1]) == "table" and seq[1][1] or seq[1]
            if first == "Any" or first == key.key then
                local f = self["on" .. name]
                if f then return f(self) end
            end
        end
    end
end
function Input:onKeyRepeat() end
function Input:onKeyRelease() end
package.loaded["ui/widget/container/inputcontainer"] = Input
local function sized() return { getSize = function() return { w = 400, h = 60 } end, paintTo = noop, free = noop } end
local Leaf = { new = function(_, o) local s = sized(); for k, v in pairs(o or {}) do s[k] = v end; return s end }
for _, path in ipairs({ "ui/widget/container/framecontainer", "ui/widget/container/centercontainer",
    "ui/widget/verticalgroup", "ui/widget/rectspan", "ui/widget/textwidget", "ui/gesturerange" }) do
    package.loaded[path] = Leaf
end
package.loaded["ui/font"] = { getFace = function() return {} end }
package.loaded["ui/size"] = { margin = { default = 5 }, padding = { default = 5 }, radius = { window = 7 } }
package.loaded["ui/widget/container/widgetcontainer"] = Input
-- The restyle wraps these classes; they are not under test here.
for _, path in ipairs({ "ui/widget/button", "ui/widget/buttondialog", "ui/widget/buttontable",
    "ui/widget/confirmbox", "ui/widget/datetimewidget", "ui/widget/doublespinwidget",
    "ui/widget/frontlightwidget", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
    "ui/widget/iconwidget", "ui/widget/imageviewer", "ui/widget/infomessage", "ui/widget/inputdialog",
    "ui/widget/multiconfirmbox", "ui/widget/numberpickerwidget", "ui/widget/qrmessage",
    "ui/widget/skimtowidget", "ui/widget/spinwidget", "ui/widget/textviewer", "ui/widget/titlebar",
    "apps/filemanager/filemanagerbookinfo" }) do
    package.loaded[path] = {}
end
package.loaded.kobo_popup = {
    frameStyle = function() return { border = 6, radius = 24, offset = 5, edge = 0, color = 0, fill = 255 } end,
    text = function() return sized() end, box = function() return sized() end,
    control = function(_, spec, width) local c = sized(); c.spec = spec; c.w = width; return c end,
    tokenGray = function(_, fallback) return fallback end,
    overReader = function() return true end,
}
package.loaded.kobo_theme = { press = function() return false, nil, 0.1 end }

local failures = 0
local function check(ok, message)
    if not ok then failures = failures + 1; print("FAIL " .. message) end
end

-- ── Hooks in device order: the restyle (2-fern-…), the page hold (2-p…),
-- then the Undo, which rewraps itself outermost when it shows.
local Shared = dofile(patches .. "/2-fern-dialogs-shared.lua")
dofile(patches .. "/2-physical-page-hold.lua")
local Undo = dofile(patches .. "/KoboUndo.lua")
local Notification = require("ui/widget/notification")
check(type(Notification) == "table" and Notification.onKeyPress, "the stock Notification did not load")
check(type(Shared) == "table" and Shared.PAGE_KEYS, "the restyle does not publish its page keys")

local got
local function reset(view)
    ui._window_stack, ui._refresh_func_stack, ui._dirty = {}, {}, {}
    got = {}
    view.covers_fullscreen = true
    view.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    function view:handleEvent(event)
        local a = event.args and event.args[1]
        got[#got + 1] = event.handler .. ":" .. tostring(type(a) == "table" and a.key or "")
        return true
    end
    ui:show(view)
    got = {}
end
local function count(what)
    local n = 0
    for _, g in ipairs(got) do if g == what then n = n + 1 end end
    return n
end
local function key(handler, name, time)
    local event = device.input:handleKeyBoardEv{ handler = handler, key = name }
    event._kobo_page_button = 194
    event._kobo_page_time = time
    ui:handleInputEvent(event)
end
local function hold(name)
    key("onKeyPress", name, 100000)
    key("onKeyRepeat", name, 200000)
    key("onKeyRepeat", name, 300000)
    key("onKeyRelease", name, 400000)
end
local function toast(text)
    local n = Notification:new{ text = text }
    ui:show(n)
    check(n.toast == true, "the stock Notification is not a toast")
    return n
end

-- 📋 A stock toast over a list: the whole held press reaches the list.
reset({ name = "TOC" })
local n = toast("Font size set to: 22")
hold("RPgFwd")
check(not ui:isWidgetShown(n), "the page press did not close the toast")
check(count("onKeyPress:RPgFwd") == 1, "the press that closed a toast did not reach the list")
check(count("onKeyRepeat:RPgFwd") == 2, "a toast closing swallowed the held key's repeats (got "
    .. count("onKeyRepeat:RPgFwd") .. ")")
check(count("onKeyRelease:RPgFwd") == 1, "a toast closing swallowed the key's release")
check(next(Shared._swallowed) == nil, "the hook still holds a key after the release")

-- 📖 A stock toast over the book: the page turns and the release arrives;
-- the next press turns again.
reset({ name = "ReaderUI", document = {} })
n = toast("Selection copied to clipboard.")
key("onKeyPress", "RPgFwd", 100000)
key("onKeyRelease", "RPgFwd", 150000)
check(not ui:isWidgetShown(n), "the page press did not close the toast over the book")
check(count("onKeyPress:RPgFwd") == 1 and count("onKeyRelease:RPgFwd") == 1,
    "the reader missed the press or release that closed a toast")
key("onKeyPress", "RPgFwd", 300000)
key("onKeyRelease", "RPgFwd", 350000)
check(count("onKeyPress:RPgFwd") == 2, "the next press after a toast did not turn the page")

-- ↩️ The Undo bar over a list: same as a toast.
reset({ name = "Bookmarks" })
local bar = Undo.show{ text = "Bookmark removed", undo = noop }
hold("RPgBack")
check(not ui:isWidgetShown(bar), "the page press did not close the Undo")
check(count("onKeyPress:RPgBack") == 1 and count("onKeyRepeat:RPgBack") == 2
    and count("onKeyRelease:RPgBack") == 1, "the Undo closing swallowed part of a held page key")

-- 🗨️ A dismissable dialog that closes on the press keeps that press.
reset({ name = "TOC" })
local dialog = { name = "ConfirmBox", modal = true, dimen = Geom:new{ x = 100, y = 500, w = 1000, h = 400 } }
function dialog:handleEvent(event)
    if event.handler == "onKeyPress" then ui:close(self); return true end
end
ui:show(dialog)
got = {}
hold("RPgFwd")
check(not ui:isWidgetShown(dialog), "the page press did not close the dialog")
check(#got == 0, "a held key that closed a dialog went on to the list: " .. table.concat(got, ", "))
hold("RPgFwd")
check(count("onKeyPress:RPgFwd") == 1 and count("onKeyRepeat:RPgFwd") == 2,
    "the next held press after a dialog did not page the list")

-- 🔔 A Notification that is not a toast consumes the key it closes on.
reset({ name = "TOC" })
n = Notification:new{ text = "Stays until tapped", toast = false }
ui:show(n)
got = {}
hold("RPgFwd")
check(not ui:isWidgetShown(n), "a page press did not close a non-toast Notification")
check(#got == 0, "a non-toast Notification passed its key on: " .. table.concat(got, ", "))

if failures > 0 then
    print(failures .. " failure(s)")
    os.exit(1)
end
print("fern-consistency-pagekeys: ok")
