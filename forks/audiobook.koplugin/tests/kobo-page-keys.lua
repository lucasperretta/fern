-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/miniicon.lua
-- tier: read-along
-- Page buttons reach the page under the player: stock's event dispatcher and key bindings,
-- with the minified player, the classic bar, a suppressed player and a dialog in between.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local k = T.koreader{ ui = "stock" }
T.use("widgets")
T.module("audiobook_gettext", function(s) return s end)
local ui = k.ui.manager
local Input = require("ui/widget/container/inputcontainer")
local Event = require("ui/event")
local Key = require("device/key")
local Player = dofile(T.plugin() .. "/audiobookplayer.lua")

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
    send("KeyPress", "RPgFwd"); T.check(page == 9, "forward key did not reach reader")
    send("KeyRepeat", "RPgFwd"); T.check(page == 10)
    send("KeyRelease", "RPgFwd"); T.check(page == 10)
    send("KeyPress", "RPgBack"); send("KeyPress", "LPgBack"); T.check(page == 8)
end
T.check(releases == 2)
player.suppressed = true
send("KeyPress", "LPgFwd"); T.check(page == 9)
player.suppressed = false
local observed = 0
local dialog = {handleEvent = function() observed = observed + 1; return false end}
stack(reader, dialog, player)
send("KeyPress", "RPgFwd"); T.check(page == 9 and observed == 1)
dialog.is_always_active = true
send("KeyPress", "RPgFwd"); T.check(page == 9 and observed == 2)
stack(reader, player)
send("KeyRelease", "Menu"); T.check(releases == 2)
player._minimized = false
send("KeyPress", "RPgFwd"); T.check(page == 9)
T.finish()
