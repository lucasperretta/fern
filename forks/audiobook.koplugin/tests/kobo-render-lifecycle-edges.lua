-- LuaJIT kobo-render-lifecycle-edges.lua <stock KOReader directory> <audiobook directory> [fixed]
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
local Highlight = dofile(plugin .. "/highlightmanager.lua")


local menu_calls = 0
local player = Player:extend{
    _minimized = false, paintTo = noop,
    onMinimize = function(self) self._minimized = true end,
    handleEvent = function(self, event)
        if event.handler == "onCloseWidget" then self:onCloseWidget() end
    end,
}
local ms = Sync:new{
    getCurrentChapter = function(self) return self.chapters[1], 1 end,
}
ms.chapters = {{title = "Sample chapter", start_time = 0}}
player.on_chapter_list = function()
    menu_calls = menu_calls + 1
    ms:showChapterList()
end
ui:show(player)
player:onChapterList()
assert(player._minimized)
player:onChapterList()
tick(0.26)
assert(menu_calls == 1 and paints == 0, "coalesce requests before the modal is shown")
ms:_closeModalMenu()
ui:close(player)
tick(0.1)
assert(paints == 0, "close between chapter callback and modal show")
print("Repeated Chapters, expanded-player minimize, close before modal paint passed")

local pos_fault, dur_fault, polls, highlights = false, false, 0, 0
ms = Sync:new{
    _refreshPlaybackTimeUi = noop,
    _publishPlayState = noop,
    _checkAutoAdvance = noop,
    _updateHighlightAtTime = function() highlights = highlights + 1 end,
    media_engine = {
        BACKENDS = {},
        backend = "synthetic",
        getPosition = function() if pos_fault then error("position") end return 1 end,
        getDuration = function() if dur_fault then error("duration") end polls = polls + 1 return 4 end,
        pause = noop, resume = function() return true end, stop = noop,
    },
}
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
for _ = 1, 5 do ms:pause(); ms:resume() end
assert(#ui._task_queue == 2)
highlights = 0
tick(1.1)
assert(polls == 1 and highlights == 1)
ms:pause()
tick(1.1)
assert(polls == 2 and highlights == 1 and #ui._task_queue == 1)
ms:resume()
pos_fault = true
tick(1.1)
assert(#ui._task_queue == 2 and polls == 2)
pos_fault, dur_fault = false, true
tick(1.1)
assert(#ui._task_queue == 2 and polls == 2)
dur_fault = false
tick(1.1)
assert(polls == 3 and #ui._task_queue == 2)
ms:stop()
assert(#ui._task_queue == 0)
print("Real pause/resume entry points, paused polling, read failures and stop passed")

ms.state = ms.STATE.PLAYING
ms._checkAutoAdvance = function(self) self:stop() end
ms:_startSyncLoop(ms._chain_generation)
ms:_startPositionPoller(ms._chain_generation)
tick(0.06)
assert(ms.state == ms.STATE.STOPPED and #ui._task_queue == 1)
local before = highlights
tick(0.06)
assert(#ui._task_queue == 0 and highlights == before)
print("Stopping from inside tick leaves one inert queued callback")
