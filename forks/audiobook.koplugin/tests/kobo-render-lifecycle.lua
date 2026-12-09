-- LuaJIT kobo-render-lifecycle.lua <stock KOReader directory> <audiobook directory> [fixed]
local stock, plugin, expected = assert(arg[1]), assert(arg[2]), arg[3]
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local fixed = expected == "fixed"
assert(fixed or expected == "baseline")
local modules = package.loaded
local t = 0
local function noop() end
local function translate(s) return s end
local screen = {
    getWidth = function() return 600 end,
    getHeight = function() return 800 end,
    scaleBySize = function(_, px) return px end,
    beforePaint = noop, afterPaint = noop, bb = {},
    getSize = function() return {w = 600, h = 800} end,
}
for _, mode in ipairs{"A2", "Fast", "UI", "Partial", "NoMergeUI",
        "NoMergePartial", "FlashUI", "FlashPartial", "Full"} do
    screen["refresh" .. mode] = noop
end
modules.device = { screen = screen, input = {}, _UIManagerReady = noop, isAndroid = function() return false end }
modules.dbg = setmetatable({}, { __index = function() return noop end })
modules.logger = modules.dbg
modules["ffi/util"] = {template = translate}
modules.util = {}
modules.gettext = translate
modules.audiobook_gettext = translate
modules["ui/time"] = {now = function() return t end, s = function(s) return s end}
modules["ui/event"] = dofile(stock .. "/frontend/ui/event.lua")
modules["ui/geometry"] = dofile(stock .. "/frontend/ui/geometry.lua")
modules["ui/hook_container"] = dofile(stock .. "/frontend/ui/hook_container.lua")
table.pack = table.pack or function(...) return {n = select("#", ...), ...} end
G_reader_settings = {isTrue = function() return false end, readSetting = noop}
local ui = dofile(stock .. "/frontend/ui/uimanager.lua")
modules["ui/uimanager"] = ui
local function tick(seconds)
    t = t + seconds
    ui:_checkTasks()
    ui:_repaint()
end
local class = {}
function class:extend(o) return setmetatable(o, {__index = self}) end
for _, name in ipairs{
    "ffi/blitbuffer", "ui/font", "ui/rendertext", "ui/size", "ui/widget/button",
    "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
    "ui/widget/container/inputcontainer", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
    "ui/widget/imagewidget", "ui/widget/linewidget", "ui/widget/progresswidget", "ui/widget/textboxwidget",
    "ui/widget/textwidget", "ui/widget/verticalgroup", "ui/widget/verticalspan",
} do
    modules[name] = class
end
local paints = 0
local dialog_class = { new = function(_, o)
    o.handleEvent = noop
    o.paintTo = function() paints = paints + 1 end
    return o
end }
modules["ui/widget/infomessage"] = dialog_class
modules["ui/widget/menu"] = dialog_class
modules["ui/widget/container/centercontainer"] = dialog_class
function class:new(o) return dialog_class:new(o) end
modules["ui/widget/container/widgetcontainer"] = class
local Player = dofile(plugin .. "/audiobookplayer.lua")
local Sync = dofile(plugin .. "/mediasync.lua")

local ms = Sync:new{
    getCurrentChapter = function(self) return self.chapters[1], 1 end,
}
ms.chapters = {{title = "Sample chapter", start_time = 0}}
local player = Player:extend{
    _minimized = true, visible = true, paintTo = noop,
    handleEvent = function(self, event)
        if event.handler == "onCloseWidget" then self:onCloseWidget() end
    end,
    on_chapter_list = function() ms:showChapterList() end,
}
ms.playback_bar = player
local audiobook = dofile(plugin .. "/main.lua"):extend{media_sync = ms, _init_ok = true}
local book_window = {covers_fullscreen = true, paintTo = noop, handleEvent = noop, document = {}}
audiobook.ui = book_window
ui:show(book_window)
ui:show(player)
player:onChapterList()
-- Same ordering as ReaderUI:onClose: CloseDocument dispatch, native document
-- close and clearing, then UIManager:close on the reader widget.
audiobook:onCloseDocument()
book_window.document = nil
ui:close(book_window)
tick(0.3)
tick(0.1)
assert(not ui:isWidgetShown(player))
assert(paints == (fixed and 0 or 1), "chapter callback after player teardown")
print("After book and player teardown, chapter UI paints", paints)

paints = 0
ui:show(player)
player.visible = true
player._minimized = true
player:onChapterList()
tick(0.3)
tick(0.1)
assert(paints == 1, "a visible player's chapter callback must still run")
ms:_closeModalMenu()
ui:close(player)
while #ui._window_stack > 0 do ui:close(ui._window_stack[#ui._window_stack].widget) end
tick(0.01)


local polls, highlights = 0, 0
ms = Sync:new{
    media_engine = {getPosition = function() return 1 end, getDuration = function() polls = polls + 1; return 4 end},
    _updateHighlightAtTime = function() highlights = highlights + 1 end,
    _checkAutoAdvance = noop,
}
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
tick(0.1)
ms.state = ms.STATE.PAUSED
tick(0.1)
-- Resume before the old one-second poll runs. The pinned scheduler returns nil.
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
polls = 0
tick(1.1)
assert(polls == (fixed and 1 or 2), "duplicate position polls after resume")
assert(highlights == 2, "sync loop should resume after the paused tick")
print("Position polls due after pause and resume", polls)
-- A second pause/resume before the old highlight tick reached its deadline
-- gives both old and new work the same generation and a playable state.
ms.state = ms.STATE.PAUSED
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
highlights = 0
tick(0.1)
assert(highlights == (fixed and 1 or 2), "duplicate highlight ticks after quick resume")
print("Highlight ticks due after quick pause and resume", highlights)
ms:stop()
t = t + 2
ui:_checkTasks()
assert(#ui._task_queue == 0, "stopped session must not create recurring tasks")
