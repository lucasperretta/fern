-- LuaJIT kobo-close-reflow.lua <stock KOReader directory> <audiobook directory>
-- run-host: {stock} {fork}
--
-- Closing a book must not re-typeset it. On close the plugin released the mini
-- player's bottom margin with a live SetPageMargins. ReaderTypeset applied it and
-- sent UpdatePos; with partial rerendering on (KOReader's default) the stock
-- ReaderRolling started its rerendering automation again, after its own
-- CloseDocument had already torn it down. ReaderUI then dropped the document and
-- left that timer running on the closed reader. Once another book was on top for
-- 3 s (here after a prompt was dismissed), it stepped into
--   readerrolling.lua:1758: attempt to index field 'document' (a nil value)
-- and KOReader crashed. The timer also kept standby blocked until then.
--
-- Uses KOReader's real UIManager and ReaderRolling, and the plugin's real
-- close path (onCloseDocument -> stopReadAlong -> MediaSync:stop ->
-- _releaseAudiobookChromeMargins). The reader stands in for ReaderUI: same
-- module order (core modules, then plugins) and ReaderUI:onClose's order
-- (CloseDocument, drop the document, close the widget). Its typeset module
-- does what ReaderTypeset:onSetPageMargins does (set the margins, send UpdatePos).
local stock, root = assert(arg[1]), assert(arg[2])
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local ffi = require("ffi")
pcall(ffi.cdef, [[
void *mmap(void *addr, size_t length, int prot, int flags, int fd, long offset);
int getpid(void);
]])
local map_anonymous = ffi.os == "OSX" and 0x1000 or 0x20
pcall(ffi.cdef, string.format([[
static const int PROT_READ = 1;
static const int PROT_WRITE = 2;
static const int MAP_SHARED = 1;
static const int MAP_ANONYMOUS = %d;
]], map_anonymous))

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
local no = function() return false end
local device = {
    screen = screen,
    input = {inhibitInput = noop, inhibitInputUntil = noop},
    _UIManagerReady = noop, setIgnoreInput = noop, enableCPUCores = noop,
    isAndroid = no, isKindle = no, isTouchDevice = no, setAutoStandby = noop,
    total_standby_time = 0, total_suspend_time = 0,
}
modules.device = device
modules.dbg = setmetatable({}, { __index = function() return noop end })
modules.logger = modules.dbg
modules["ffi/util"] = {template = translate, isSubProcessDone = function() return true end,
    terminateSubProcess = noop}
modules.util = {}
modules.gettext = translate
modules.audiobook_gettext = translate
modules["ui/time"] = {now = function() return t end, s = function(s) return s end,
    ms = function(ms) return ms / 1000 end}
local Event = dofile(stock .. "/frontend/ui/event.lua")
modules["ui/event"] = Event
modules["ui/geometry"] = dofile(stock .. "/frontend/ui/geometry.lua")
modules["ui/hook_container"] = dofile(stock .. "/frontend/ui/hook_container.lua")
table.pack = table.pack or function(...) return {n = select("#", ...), ...} end
G_reader_settings = {isTrue = no, nilOrTrue = function() return true end, readSetting = noop}
local UI = dofile(stock .. "/frontend/ui/uimanager.lua")
modules["ui/uimanager"] = UI

local Class = {}
function Class:extend(o) return setmetatable(o or {}, {__index = self}) end
Class.new = Class.extend
for _, name in ipairs{"ui/bidi", "ffi/blitbuffer", "ui/widget/confirmbox", "ui/widget/progresswidget",
        "ui/size", "libs/libkoreader-lfs", "ui/widget/infomessage"} do
    modules[name] = {}
end
modules["ui/widget/infomessage"] = {new = function(_, o) return o end}
modules["ui/widget/container/inputcontainer"] = Class
modules["ui/widget/container/widgetcontainer"] = Class
modules["apps/reader/modules/readerpanning"] = Class:extend{panning_steps = {}}
local ReaderRolling = dofile(stock .. "/frontend/apps/reader/modules/readerrolling.lua")
local Audiobook = dofile(root .. "/main.lua")
local MediaSync = dofile(root .. "/mediasync.lua")

-- The plugin's module locals are assigned in init(); hand it the same ones.
local plugin_locals = {UIManager = UI, Device = device}
for _, fn in pairs(Audiobook) do
    if type(fn) == "function" then
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if plugin_locals[name] and value == nil then debug.setupvalue(fn, i, plugin_locals[name]) end
        end
    end
end

local function tick(seconds)
    t = t + seconds
    UI:_checkTasks()
end

local function settings()
    local data = {}
    return {
        readSetting = function(_, key) return data[key] end,
        saveSetting = function(_, key, value) data[key] = value end,
        delSetting = function(_, key) data[key] = nil end,
        makeTrue = function(_, key) data[key] = true end,
        flush = noop,
    }
end

-- An open EPUB with partial rerendering on: a margin change delays the full
-- rerendering, as CreDocument does.
local function newDocument()
    local doc = {hash = 1, margins_set = 0}
    function doc:getDocumentRenderingHash() return self.hash end
    function doc:setPageMargins() self.hash = self.hash + 1; self.margins_set = self.margins_set + 1 end
    function doc:isRerenderingDelayed() return true end
    function doc:getCurrentPos() return 0 end
    function doc:getXPointer() return "/body/DocFragment[1]/body/p[1].0" end
    function doc:getCacheFilePath() return nil end
    function doc:hasCacheFile() return false end
    return doc
end

local function newReader(with_plugin)
    local reader = {name = "ReaderUI", doc_settings = settings(), document = newDocument(), paintTo = noop}
    reader.view = {dialog = reader, view_mode = "page", flipping = {getRefreshRegion = noop}}
    reader.typeset = {unscaled_margins = {15, 15, 15, 15}}
    function reader.typeset.onSetPageMargins(_, margins)
        reader.document:setPageMargins(margins[1], margins[2], margins[3], margins[4])
        reader:handleEvent(Event:new("UpdatePos"))
    end
    reader.rolling = ReaderRolling:new{ui = reader, view = reader.view, dialog = reader,
        batched_update_count = 0}
    reader.rolling.rendering_hash = reader.document:getDocumentRenderingHash(true)
    -- Opened from a valid cache file, as a book read before is (ReaderRolling:init).
    reader.rolling.valid_cache_rendering_hash = reader.rolling.rendering_hash
    reader.modules = {reader.rolling, reader.typeset}
    function reader:handleEvent(event)
        for _, module in ipairs(self.modules) do
            local handler = module[event.handler]
            if handler and handler(module, unpack(event.args, 1, event.args.n)) then return true end
        end
    end
    if with_plugin then
        -- Narration paused in this book, mini player margins applied live at
        -- Play; keep-bar and the margin lock off (the defaults).
        local plugin = setmetatable({ui = reader, _init_ok = true, _audiobook_chrome_margins_applied = true,
            getSetting = function(_, _, default) return default end}, {__index = Audiobook})
        local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo",
            getPosition = function() return 5 end, stop = noop}
        plugin.media_sync = MediaSync:new{plugin = plugin, media_engine = engine}
        plugin.media_sync.overlay_mode = true
        plugin.media_sync.state = plugin.media_sync.STATE.PAUSED
        reader.plugin = plugin
        reader.modules[#reader.modules + 1] = plugin
    end
    UI:show(reader)
    return reader
end

-- ReaderUI:onClose's order.
local function closeReader(reader)
    reader:handleEvent(Event:new("CloseDocument"))
    reader.document = nil
    UI:close(reader)
end

local function rerenderTasks(reader, step)
    step = step or reader.rolling._stepRerenderingAutomation
    local count = 0
    for _, task in ipairs(UI._task_queue) do
        if step and task.action == step then count = count + 1 end
    end
    return count
end

-- 1. Book A: read-along paused, then the book is closed.
local a = newReader(true)
local a_doc = a.document
tick(1)
closeReader(a)
assert(a.plugin._audiobook_chrome_margins_applied == false, "the close went through the margin release")
assert(a_doc.margins_set == 0, "closing the book re-typeset it (" .. a_doc.margins_set .. " margin change)")
assert(a.rolling._stepRerenderingAutomation == nil and rerenderTasks(a) == 0,
    "the closed book's rerendering timer is still scheduled")
assert(UI._prevent_standby_count == 0, "the closed book still blocks standby")

-- 2. Book B opens under a prompt (Storyteller's reading position); the reader
-- taps a button that closes it, then keeps reading.
local b = newReader(false)
local prompt = {name = "prompt", handleEvent = noop, paintTo = noop}
UI:show(prompt)
tick(1)
UI:close(prompt)
local ok, err = pcall(function() for _ = 1, 8 do tick(1) end end)
assert(ok, "the closed book's rerendering step crashed the next book: " .. tostring(err))
print("Close one book, open another, tap a prompt: no rerendering of the closed book passed")

-- 3. Stopping narration while the book stays open still gives the page its
-- own margins back at once (the live reflow is kept for that case), and the
-- book's own close then tears down the rerendering that reflow started.
closeReader(b)
local c = newReader(true)
local c_doc = c.document
c.plugin:stopReadAlong()
assert(c_doc.margins_set == 1, "Stop while reading restores the margins live")
local c_step = c.rolling._stepRerenderingAutomation
assert(c_step and rerenderTasks(c) == 1 and UI._prevent_standby_count == 1, "the reflow rerenders the open book")
closeReader(c)
assert(c_doc.margins_set == 1 and c.rolling._stepRerenderingAutomation == nil and rerenderTasks(c, c_step) == 0
    and UI._prevent_standby_count == 0, "the open book's close tears its rerendering down")
for _ = 1, 8 do tick(1) end
print("Stop while reading still restores the margins passed")
