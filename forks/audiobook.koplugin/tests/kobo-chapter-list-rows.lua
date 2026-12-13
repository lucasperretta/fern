-- The audio chapter list's rows and messages (Fern round 3, R5):
-- - every row is the chapter title, with its length in the Menu's detail
--   column (`mandatory`), for embedded chapters and Storyteller chapters
--   alike; the current row is the list's `current` (the one check);
-- - the Android picker shows the same length and the one check;
-- - "Could not open chapter list." carries no Lua error;
-- - loop and shuffle show no message when the bar's button shows the state;
-- - rows at least 9 mm tall; a pick from the Audio tab closes the panel too.
-- Usage: luajit tests/kobo-chapter-list-rows.lua <audiobook.koplugin>
local plugin = assert(arg[1], "pass the plugin dir")
local modules = package.loaded
local function noop() end

local shown, scheduled = {}, {}
local stacked = {}
local function class()
    local c = {}
    c.__index = c
    function c:new(o) return setmetatable(o or {}, c) end
    return c
end
local screen = {
    getWidth = function() return 600 end, getHeight = function() return 800 end,
    getSize = function() return { w = 600, h = 800 } end,
    scaleBySize = function(_, n) return n end,
}
local android = false
modules.device = { screen = screen, isAndroid = function() return android end }
modules["ui/event"] = class()
modules["ui/uimanager"] = {
    show = function(_, w) shown[#shown + 1] = w end,
    close = noop, setDirty = noop, unschedule = noop,
    topdown_widgets_iter = function()
        local i = 0
        return function() i = i + 1; return stacked[i] end
    end,
    scheduleIn = function(_, _d, fn) scheduled[#scheduled + 1] = fn end,
    nextTick = function(_, fn) scheduled[#scheduled + 1] = fn end,
}
modules.logger = setmetatable({}, { __index = function() return noop end })
modules["ui/time"] = { now = function() return 0 end, s = function(s) return s end }
modules.audiobook_gettext = function(s) return s end
modules.gettext = modules.audiobook_gettext
modules["ui/geometry"] = { new = function(_, o)
    o.notIntersectWith = function() return false end
    return o
end }
modules["ui/widget/infomessage"] = class()
local menus = {}
modules["ui/widget/menu"] = { new = function(_, o) menus[#menus + 1] = o; return o end }
modules["ui/widget/container/centercontainer"] = class()
modules["ui/widget/container/inputcontainer"] = class()
local dialogs = {}
modules["ui/widget/buttondialog"] = { new = function(_, o) dialogs[#dialogs + 1] = o; return o end }
package.path = plugin .. "/?.lua;" .. package.path

local Sync = dofile(plugin .. "/mediasync.lua")
local function run()
    local list = scheduled
    scheduled = {}
    for _, fn in ipairs(list) do fn() end
end

-- Embedded chapters: title and length; the last one ends with the audio.
local ms = Sync:new{
    media_engine = { getPosition = function() return 700 end, getDuration = function() return 3725 end },
}
ms.chapters = {
    { title = "Opening", start_time = 0 },
    { title = "The shore", start_time = 610 },
    { start_time = 1300 },
}
ms:showChapterList()
run()
local m = assert(menus[#menus], "a Menu list")
local items = m.item_table
assert(items[1].text == "Opening" and items[1].mandatory == "10:10", "title, then the length on the right")
assert(items[2].text == "The shore" and items[2].mandatory == "11:30")
assert(items[3].text == "Chapter 3" and items[3].mandatory == "40:25", "the last chapter runs to the end")
for _, item in ipairs(items) do assert(not item.text:find("(", 1, true), "no time in brackets in the title") end
assert(items.current == 2, "the chapter playing is the list's current row (the one check)")
ms:_closeModalMenu()

-- Rows at least 9 mm: at 300 dpi (Libra Colour), 107 px rows in a 560 px
-- list leave room for 3 rows plus title and pager, but never fewer than 4.
screen.getDPI = function() return 300 end
ms:showChapterList()
run()
assert(menus[#menus].items_per_page == 4, "9 mm rows: " .. tostring(menus[#menus].items_per_page))
ms:_closeModalMenu()
screen.getDPI = nil

-- From the Audio tab (R18 U9): a pick closes the list, then the panel
-- (on_pick), then seeks; closing without a pick calls nothing.
local order = {}
local seek = ms.seekToChapter
ms.seekToChapter = function(_, i) order[#order + 1] = "seek " .. i end
local close = ms._closeModalMenu
ms._closeModalMenu = function(self) order[#order + 1] = "list"; return close(self) end
ms:showChapterList{ on_pick = function() order[#order + 1] = "panel" end }
run()
order = {}
menus[#menus].item_table[2].callback()
assert(table.concat(order, ",") == "list,panel,seek 2", "pick: " .. table.concat(order, ","))
ms.seekToChapter, ms._closeModalMenu = seek, close

-- Without a known end, the last row has no length (never a wrong one).
ms.media_engine.getDuration = function() error("no duration") end
assert(ms:_chapterLengthText(3) == nil and ms:_chapterLengthText(1) == "10:10")

-- Android picker: the same length and the one check, no "> " marker.
android = true
ms.media_engine.getDuration = function() return 3725 end
ms:showChapterList()
run(); run()
local d = assert(dialogs[#dialogs], "the Android picker")
assert(d.buttons[2][1].text == "The shore  11:30  \u{2713}", "length and check on the current row")
assert(d.buttons[1][1].text == "Opening  10:10" and not d.buttons[1][1].text:find("> ", 1, true))
android = false

-- Storyteller chapters: the same row (title, length on the right).
ms = Sync:new{ media_engine = { getPosition = function() return 0 end, getDuration = function() return 0 end } }
ms.plugin = { _smil_overlay_chapters = { { title = "One" }, { title = "Two" } } }
ms.overlay_mode = true
function ms:_uniqueOverlayChapters()
    return { { ch = { title = "One" }, index = 1, duration = 95 }, { ch = { title = "Two" }, index = 2, duration = 0 } }
end
function ms:_resolveOverlayChapter() return { title = "Two" } end
ms:showChapterList()
run()
items = menus[#menus].item_table
assert(items[1].text == "One" and items[1].mandatory == "1:35")
assert(items[2].text == "Two" and items[2].mandatory == nil, "an unknown length shows nothing")
local restart_order = {}
ms._closeModalMenu = function() restart_order[#restart_order + 1] = "list" end
ms.seekToOverlayChapter = function(_, index) restart_order[#restart_order + 1] = "seek " .. index end
ms:showOverlayChapterList{ on_pick = function() restart_order[#restart_order + 1] = "panel" end }
run()
restart_order = {}
local restart = menus[#menus].item_table[3]
assert(restart.text == "From start")
restart.callback()
assert(table.concat(restart_order, ",") == "list,panel,seek 1")

-- An error opening the list: the message, never the Lua error.
shown = {}
function ms:_showModalMenu() error("boom at mediasync.lua:1") end
ms:showOverlayChapterList()
local msg = shown[#shown]
assert(msg and msg.text == "Could not open chapter list.", "no Lua error in the message")

-- Loop and shuffle: the bar's button is the answer, no message over it.
shown = {}
local active = {}
ms.playback_bar = {
    loop_button = {}, shuffle_button = {}, show_loop = true, show_shuffle = true, visible = true,
    setLoopActive = function(_, on) active.loop = on end,
    setShuffleActive = function(_, on) active.shuffle = on end,
}
stacked = { ms.playback_bar }
ms.playlist_files = { { name = "a", path = "a" }, { name = "b", path = "b" } }
ms.current_playlist_idx = 1
ms:toggleLoop()
ms:shufflePlaylist()
assert(active.loop == ms.loop_enabled and active.shuffle == true and #shown == 0, "the buttons show it; no message")
-- Built but not shown (left out of the row, or the bar minimized): the
-- message stays, since nothing on screen shows the state.
ms.playback_bar.show_loop = false
ms:toggleLoop()
assert(#shown == 1 and shown[1].text:find("^Loop "), "a button left out of the row: the message stays")
ms.playback_bar.show_shuffle, ms.playback_bar._minimized = true, true
ms:shufflePlaylist()
assert(#shown == 2 and (shown[2].text:find("^Shuffle ") or shown[2].text:find("^Playlist ")),
    "a minimized bar: the message stays")
ms.playback_bar._minimized, ms.playback_bar.show_loop = false, true
stacked = { {}, ms.playback_bar }
ms:toggleLoop()
assert(#shown == 3 and shown[3].text:find("^Loop "), "a covered button cannot show the state")
ms.playback_bar = nil
ms:toggleLoop()
assert(#shown == 4 and shown[4].text:find("^Loop "), "without a bar the message stays")

print("Audio chapter list rows: title and length in both book kinds, one check, Android picker, " ..
    "no Lua error, no loop/shuffle message over their buttons: passed.")
