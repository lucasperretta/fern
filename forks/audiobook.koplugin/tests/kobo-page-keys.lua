-- Pass the plugin checkout and matching KOReader frontend directory to LuaJIT.
-- Use the shipped event dispatcher and key bindings without a screen or input device.
local root, frontend = assert(arg[1]), assert(arg[2])
package.path = frontend .. "/?.lua;" .. package.path
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local noop = function() end
local identity = function(s) return s end
G_reader_settings = { isTrue = noop, readSetting = noop }
package.loaded.device = { input = {}, screen = {}, _UIManagerReady = noop }
package.loaded["ui/time"] = { now = function() return 0 end }
for _, name in ipairs({"ui/geometry", "dbg", "logger", "ffi/util", "util",
                        "depgraph", "ffi/blitbuffer", "ui/font", "ui/size", "ui/rendertext"}) do
    package.loaded[name] = {}
end
package.loaded.dbg.guard = noop
package.loaded.gettext = identity
package.loaded.audiobook_gettext = identity
local Widget = require("ui/widget/widget")
for _, name in ipairs({"button", "container/centercontainer", "container/framecontainer", "horizontalgroup",
                        "horizontalspan", "imagewidget", "linewidget", "progresswidget", "textboxwidget",
                        "textwidget", "verticalgroup", "verticalspan"}) do
    package.loaded["ui/widget/"..name] = Widget
end
local ui = require("ui/uimanager")
local Input = require("ui/widget/container/inputcontainer")
local Event = require("ui/event")
local Key = require("device/key")
local Player = dofile(root .. "/audiobookplayer.lua")

local page, releases = 8, 0
local reader = Input:extend{
    key_events = {
        forward = { { { "RPgFwd", "LPgFwd" } }, event = "GotoViewRel", args = 1 },
        backward = { { { "RPgBack", "LPgBack" } }, event = "GotoViewRel", args = -1 },
    },
    onGotoViewRel = function(_, delta) page = page + delta; return true end,
    onKeyRelease = function() releases = releases + 1; return true end,
}
local player = Player:extend{_minimized = true, ui_widget = reader, key_events = {}}
local function stack(...)
    ui._window_stack = {}
    for _, w in ipairs({...}) do table.insert(ui._window_stack, {widget = w}) end
end
local function send(kind, key)
    ui:sendEvent(Event:new(kind, Key:new(key, {})))
end
for _, tiny in ipairs({false, true}) do
    stack(reader, player)
    player._tiny = tiny
    send("KeyPress", "RPgFwd"); assert(page == 9, "forward key did not reach reader")
    send("KeyRepeat", "RPgFwd"); assert(page == 10)
    send("KeyRelease", "RPgFwd"); assert(page == 10)
    send("KeyPress", "RPgBack"); send("KeyPress", "LPgBack"); assert(page == 8)
end
assert(releases == 2)
player.suppressed = true
send("KeyPress", "LPgFwd"); assert(page == 9)
player.suppressed = false
local observed = 0
local dialog = {handleEvent = function() observed = observed + 1; return false end}
stack(reader, dialog, player)
send("KeyPress", "RPgFwd"); assert(page == 9 and observed == 1)
dialog.is_always_active = true
send("KeyPress", "RPgFwd"); assert(page == 9 and observed == 2)
stack(reader, player)
send("KeyRelease", "Menu"); assert(releases == 2)
player._minimized = false
send("KeyPress", "RPgFwd"); assert(page == 9)
print("Page press, repeat, release, compact, collapsed, suppressed and modal dispatch passed.")
