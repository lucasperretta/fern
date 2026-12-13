-- LuaJIT kobo-player-space.lua <stock KOReader directory> <audiobook directory>
-- run-host: {stock} {fork}
--
-- R79 "Keep player space" and "Player opens as: No player", with the plugin's
-- real main.lua and mediasync.lua on KOReader's real UIManager and
-- ReaderRolling (partial rerendering on, KOReader's default), as
-- kobo-close-reflow.lua does:
--   * off (default): the first Play changes the margins live and starts
--     ReaderRolling's background rerendering (the reload of
--     outputs/book-reopen); Stop changes them back;
--   * on: a read-along book gets the minified player's strip before its
--     first layout, and Play and Stop (twice) change no margin and start no
--     rerendering; the book's close neither;
--   * No player: nothing reserved, on or off; a book still carrying the
--     strip gets its own margin back before its first layout;
--   * switched in the menu in an open book: one layout, then none;
--   * the menu: both settings next to each other with help texts, and Open
--     the player while narration runs;
--   * the review's fixes: the older margin lock gives way to No player; a
--     book that inherited its margin gets it back; No player chosen during
--     narration gives the page back at once, narration still playing;
--   * closing a book while narration plays stops it.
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
    unscaleBySize = function(_, px) return px end,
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

local failures = 0
local function check(ok, what)
    if not ok then
        failures = failures + 1
        io.stderr:write("FAIL: " .. what .. "\n" .. debug.traceback() .. "\n")
    end
end

local function settings()
    local data = {}
    return {
        data = data,
        readSetting = function(_, key) return data[key] end,
        saveSetting = function(_, key, value) data[key] = value end,
        delSetting = function(_, key) data[key] = nil end,
        makeTrue = function(_, key) data[key] = true end,
        flush = noop,
    }
end

local opts = {}
local function newDocument()
    -- configurable: KOReader's defaults are loaded before DocSettingsLoad,
    -- the book's own settings after it (Configurable:loadDefaults).
    local doc = {hash = 1, margins_set = 0, file = "/books/read-along.epub",
        configurable = {b_page_margin = 15}}
    function doc:getDocumentRenderingHash() return self.hash end
    function doc:setPageMargins(_, _, _, bottom)
        self.hash = self.hash + 1; self.margins_set = self.margins_set + 1; self.bottom = bottom
    end
    function doc:isRerenderingDelayed() return true end
    function doc:getCurrentPos() return 0 end
    function doc:getXPointer() return "/body/DocFragment[1]/body/p[1].0" end
    function doc:getCacheFilePath() return nil end
    function doc:hasCacheFile() return false end
    function doc:getProps() return {title = "Book"} end
    return doc
end

-- Open a read-along book with sidecar `ds`: the plugin's DocSettingsLoad
-- runs before the first layout, which then uses the sidecar's bottom margin.
local function openBook(ds)
    local reader = {name = "ReaderUI", doc_settings = ds, document = newDocument(), paintTo = noop}
    reader.view = {dialog = reader, view_mode = "page", flipping = {getRefreshRegion = noop}}
    local plugin = setmetatable({ui = reader, _init_ok = true,
        getSetting = function(_, key, default) if opts[key] == nil then return default end return opts[key] end,
        setSetting = function(_, key, value) opts[key] = value end,
        _hasMediaOverlays = function() return true end,
        _documentHasMediaOverlays = function() return true end,
        _getSavedAlignedPosition = function() return nil end,
    }, {__index = Audiobook})
    plugin.toggleSetting = function(self, key, default) self:setSetting(key, not self:getSetting(key, default)) end
    plugin:onDocSettingsLoad(ds, reader.document)
    reader.typeset = {unscaled_margins = {15, 15, 15, tonumber(ds:readSetting("copt_b_page_margin")) or 15}}
    function reader.typeset.onSetPageMargins(_, margins)
        reader.typeset.unscaled_margins = margins
        reader.document:setPageMargins(margins[1], margins[2], margins[3], margins[4])
        reader:handleEvent(Event:new("UpdatePos"))
    end
    reader.rolling = ReaderRolling:new{ui = reader, view = reader.view, dialog = reader,
        batched_update_count = 0}
    reader.rolling.rendering_hash = reader.document:getDocumentRenderingHash(true)
    reader.rolling.valid_cache_rendering_hash = reader.rolling.rendering_hash
    reader.modules = {reader.rolling, reader.typeset}
    function reader:handleEvent(event)
        for _, module in ipairs(self.modules) do
            local handler = module[event.handler]
            if handler and handler(module, unpack(event.args, 1, event.args.n)) then return true end
        end
    end
    local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo",
        getPosition = function() return 5 end, stop = noop}
    plugin.media_sync = MediaSync:new{plugin = plugin, media_engine = engine}
    plugin.media_sync.overlay_mode = true
    plugin.media_sync.state = plugin.media_sync.STATE.STOPPED
    reader.plugin = plugin
    reader.modules[#reader.modules + 1] = plugin
    UI:show(reader)
    return reader, plugin
end

local function closeReader(reader)
    reader:handleEvent(Event:new("CloseDocument"))
    reader.document = nil
    UI:close(reader)
    for _ = 1, 8 do tick(1) end
end

local function rerenderTasks(reader)
    local step = reader.rolling._stepRerenderingAutomation
    local count = 0
    for _, task in ipairs(UI._task_queue) do
        if step and task.action == step then count = count + 1 end
    end
    return count
end

-- What a Play does to the layout (MediaSync's start and showPlaybackBar),
-- and a Stop.
local function play(plugin)
    plugin.media_sync.state = plugin.media_sync.STATE.PLAYING
    plugin.media_sync:_reserveMiniBarSpace()
    plugin.media_sync:_reserveMiniBarSpace()
end
local function stop(plugin)
    plugin:stopReadAlong()
end

-- The inset the strip needs: the minified player's 44 px plus 2.
local NEEDED = 46

-- 1. Off (the default): Play and Stop change the margins live.
opts = {}
local ds = settings()
local reader, plugin = openBook(ds)
check(ds:readSetting("copt_b_page_margin") == nil, "off: the book opens with its own margins")
play(plugin)
check(reader.document.margins_set == 1 and rerenderTasks(reader) == 1,
    "off: the first Play changes the margins and starts the background rerendering")
stop(plugin)
check(reader.document.margins_set == 2, "off: Stop changes them back")
closeReader(reader)
print("Keep player space off: Play and Stop re-lay out the page, as before")

-- 2. On, Minified player (the maintainer's Kobo): the strip from the first
-- layout; Play and Stop never change a margin.
opts = {keep_player_space = true, player_opens_as = "minified"}
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
check(ds:readSetting("copt_b_page_margin") == NEEDED and reader.typeset.unscaled_margins[4] == NEEDED,
    "on: the first layout already has the strip (" .. tostring(ds:readSetting("copt_b_page_margin")) .. ")")
check(ds:readSetting("audiobook_overlay_orig_bottom") == 15 and ds:readSetting("audiobook_overlay_margin_locked"),
    "on: the book's own margin is kept for later")
for round = 1, 2 do
    play(plugin)
    check(reader.document.margins_set == 0 and rerenderTasks(reader) == 0,
        "on: Play " .. round .. " changes no margin and starts no rerendering")
    stop(plugin)
    check(reader.document.margins_set == 0 and rerenderTasks(reader) == 0,
        "on: Stop " .. round .. " changes no margin and starts no rerendering")
end
closeReader(reader)
check(reader.document == nil and ds:readSetting("copt_b_page_margin") == NEEDED, "on: the close keeps the strip")
-- Reopened: still the strip, still no change.
reader, plugin = openBook(ds)
play(plugin); stop(plugin)
check(reader.document.margins_set == 0 and reader.typeset.unscaled_margins[4] == NEEDED, "on: the next open too")
closeReader(reader)
-- Bottom player and Last used keep it too.
for _, mode in ipairs{"bottom", "last"} do
    opts.player_opens_as = mode
    reader, plugin = openBook(settings())
    play(plugin); stop(plugin)
    check(reader.document.margins_set == 0, "on with " .. mode .. ": no margin change")
    closeReader(reader)
end
print("Keep player space on: no live margin change on Play or Stop")

-- 3. No player: nothing reserved, Keep player space or not.
for _, keep in ipairs{false, true} do
    opts = {keep_player_space = keep, player_opens_as = "none"}
    local nds = settings()
    reader, plugin = openBook(nds)
    check(nds:readSetting("copt_b_page_margin") == nil, "No player: the book opens full")
    check(not plugin:_keepsPlayerSpace(), "No player: Keep player space has no effect")
    play(plugin)
    check(reader.document.margins_set == 0 and rerenderTasks(reader) == 0, "No player: Play reserves nothing")
    stop(plugin)
    check(reader.document.margins_set == 0, "No player: Stop changes nothing")
    closeReader(reader)
end
-- A book left with the strip (2.) opened with No player: its own margin
-- before the first layout, nothing live.
opts = {keep_player_space = true, player_opens_as = "none"}
reader, plugin = openBook(ds)
check(ds:readSetting("copt_b_page_margin") == 15 and reader.typeset.unscaled_margins[4] == 15,
    "the strip is given back before the first layout")
check(ds:readSetting("audiobook_overlay_margin_locked") == nil and ds:readSetting("audiobook_overlay_orig_bottom") == nil
    and ds:readSetting("audiobook_overlay_bottom") == nil, "and its marks are gone")
play(plugin); stop(plugin)
check(reader.document.margins_set == 0, "No player: Play and Stop change nothing there")
closeReader(reader)
print("No player: the page stays full")

-- 4. Switched in the menu in an open book: one layout, then none.
opts = {}
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
local was = plugin:_keepsPlayerSpace()
opts.keep_player_space = true
plugin:_applyPlayerSpaceChange(was)
check(reader.document.margins_set == 1 and reader.typeset.unscaled_margins[4] == NEEDED
    and ds:readSetting("copt_b_page_margin") == NEEDED, "on in an open book: one layout to the strip")
play(plugin); stop(plugin)
check(reader.document.margins_set == 1, "then Play and Stop change nothing")
-- Off while narration runs: no layout under the player; Stop writes the
-- book's margin back for its next open.
play(plugin)
plugin.media_sync.playback_bar = {visible = true, expand = function() return true end}
was = plugin:_keepsPlayerSpace()
opts.keep_player_space = false
plugin:_applyPlayerSpaceChange(was)
check(reader.document.margins_set == 1, "off while narration runs: nothing yet")
plugin.media_sync.playback_bar = nil
stop(plugin)
check(reader.document.margins_set == 1 and ds:readSetting("copt_b_page_margin") == 15
    and ds:readSetting("audiobook_overlay_margin_locked") == nil, "then Stop writes the book's margin back, no layout")
closeReader(reader)
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == 15, "the next open has the book's own margin")
closeReader(reader)
-- Off with no narration: at once.
opts = {keep_player_space = true}
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
was = plugin:_keepsPlayerSpace()
opts.keep_player_space = false
plugin:_applyPlayerSpaceChange(was)
check(reader.document.margins_set == 1 and ds:readSetting("copt_b_page_margin") == 15
    and ds:readSetting("audiobook_overlay_margin_locked") == nil, "off with nothing playing: the margin back at once")
closeReader(reader)
-- Player opens as: No player with the strip on gives the page back too.
opts = {keep_player_space = true}
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
was = plugin:_keepsPlayerSpace()
opts.player_opens_as = "none"
plugin:_applyPlayerOpensAs(was)
check(reader.document.margins_set == 1 and ds:readSetting("copt_b_page_margin") == 15, "No player chosen: the page full again")
closeReader(reader)
print("Switching the settings in an open book: one layout")

-- 5. Open the player: only while narration runs in this book; it opens the bar.
opts = {player_opens_as = "none"}
reader, plugin = openBook(settings())
local expanded = 0
local bar = {visible = true, expand = function() expanded = expanded + 1; return true end}
check(not plugin:openNarrationPlayer(), "no session: nothing to open")
plugin.media_sync.playback_bar = bar
plugin.media_sync.state = "playing"
check(plugin:openNarrationPlayer() and expanded == 1, "playing: the bottom player opens")
plugin.media_sync.state = "paused"
check(plugin:openNarrationPlayer() and expanded == 2, "paused: too")
bar.tts_mode = true
check(not plugin:openNarrationPlayer(), "not the text-to-speech bar")
bar.tts_mode = nil
plugin.media_sync.state = "stopped"
plugin.media_sync.playback_bar = nil
closeReader(reader)

-- 7. Closing a book while narration runs (main.lua's CloseDocument, MediaSync's
-- stop) writes none of the player settings, whatever view is open.
-- It stops narration too (the safety rule's "book closed while playing"),
-- whatever the player showed: kobo-player-safety.lua covers the screen side.
for _, mode in ipairs{"bottom", "minified", "none", "last"} do
  for _, shown in ipairs{"bar", "corner", "nothing", "lock screen", "locked controls"} do
    opts = {player_opens_as = mode, keep_player_space = true, corner_audio_player = true}
    reader, plugin = openBook(settings())
    local written = {}
    plugin.setSetting = function(_, key, value) written[#written + 1] = key; opts[key] = value end
    play(plugin)
    plugin.media_sync.state = plugin.media_sync.STATE.PLAYING
    local engine_stops = 0
    plugin.media_sync.media_engine.stop = function() engine_stops = engine_stops + 1 end
    local hidden = 0
    plugin.media_sync.playback_bar = setmetatable({visible = true, tts_mode = false,
        _tall = shown == "bar", _tiny = shown == "corner", _none = shown == "nothing",
        _lock_screen = shown == "lock screen", _controls_locked = shown == "locked controls",
        hide = function() hidden = hidden + 1 end},
        {__index = function() return function() end end})
    closeReader(reader)
    check(plugin.media_sync.state == plugin.media_sync.STATE.STOPPED and engine_stops >= 1,
        mode .. ", " .. shown .. ": the close stops narration")
    local bad = {}
    for _, key in ipairs(written) do
        if key == "player_opens_as" or key == "corner_audio_player" or key == "keep_player_space" then
            bad[#bad + 1] = key
        end
    end
    check(hidden == 1, mode .. ": the close hid the player")
    check(#bad == 0, mode .. ": the close wrote " .. table.concat(bad, ","))
    check(opts.player_opens_as == mode and opts.corner_audio_player == true and opts.keep_player_space == true,
        mode .. ": the settings are as they were")
  end
end
print("Closing a book keeps the player settings")

-- 8. Review fixes (R79 review: three majors).
-- A narration player in this book, as main.lua's _narrationPlayer sees it.
local function narrationBar(plugin)
    local bar = setmetatable({visible = true, tts_mode = false, applied = {}},
        {__index = function() return function() return true end end})
    bar.applyOpenForm = function(self, form) self.applied[#self.applied + 1] = form; return true end
    plugin.media_sync.playback_bar = bar
    return bar
end
local function playNarration(plugin)
    play(plugin)
    local bar = narrationBar(plugin)
    local resynced = 0
    plugin.media_sync.resyncAfterRelayout = function() resynced = resynced + 1 end
    local stopped = 0
    plugin.media_sync.media_engine.stop = function() stopped = stopped + 1 end
    return bar, function() return resynced end, function() return stopped end
end
local function choose(plugin, mode)
    local kept = plugin:_keepsPlayerSpace()
    opts.player_opens_as = mode
    plugin:_applyPlayerOpensAs(kept)
end
local function marksGone(nds)
    return nds:readSetting("audiobook_overlay_margin_locked") == nil
        and nds:readSetting("audiobook_overlay_orig_bottom") == nil
        and nds:readSetting("audiobook_overlay_orig_inherited") == nil
        and nds:readSetting("audiobook_overlay_bottom") == nil
end

-- 8a. The older margin lock ("Lock Fern page margins" with "Keep the
-- player") and No player: the page is full, the lock is ignored.
local LEGACY = {lock_koreader_page_margins = true, keep_media_overlay_bar = true}
local function legacy(mode)
    local o = {player_opens_as = mode}
    for k, v in pairs(LEGACY) do o[k] = v end
    return o
end
opts = legacy("minified")
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == NEEDED, "legacy lock, Minified: the strip (as before)")
closeReader(reader)
opts = legacy("none")
check(not plugin:_shouldLockKoreaderMargins(), "legacy lock with No player: no lock")
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == 15 and ds:readSetting("copt_b_page_margin") == 15,
    "legacy lock, No player: the book's margin before the first layout (" .. tostring(reader.typeset.unscaled_margins[4]) .. ")")
check(marksGone(ds), "legacy lock, No player: the lock's marks are gone")
play(plugin); stop(plugin)
check(reader.document.margins_set == 0, "legacy lock, No player: Play and Stop change nothing")
closeReader(reader)
check(ds:readSetting("copt_b_page_margin") == 15, "legacy lock, No player: the close does not put the strip back")
-- A fresh book, and one with only a saved inset (no original kept).
reader, plugin = openBook(settings())
check(reader.typeset.unscaled_margins[4] == 15, "legacy lock, No player: a new book opens full")
closeReader(reader)
ds = settings()
ds:saveSetting("copt_b_page_margin", NEEDED)
ds:saveSetting("audiobook_overlay_bottom", NEEDED)
ds:saveSetting("audiobook_overlay_margin_locked", true)
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == 15 and marksGone(ds),
    "legacy lock, No player: a book saved with the strip and no original gets the default back")
closeReader(reader)
print("Older margin lock with No player: the page stays full")

-- 8b. A book without its own saved margin (it inherits KOReader's default).
opts = {keep_player_space = true, player_opens_as = "minified"}
ds = settings()
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == NEEDED, "inherited: the strip on the first open")
check(ds:readSetting("audiobook_overlay_orig_bottom") == 15 and ds:readSetting("audiobook_overlay_orig_inherited"),
    "inherited: the default it inherited is kept, marked as inherited")
closeReader(reader)
-- Off, then reopened: the default back, the marks gone.
opts.keep_player_space = false
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == 15 and ds:readSetting("copt_b_page_margin") == 15 and marksGone(ds),
    "inherited, off, reopened: the default margin (" .. tostring(reader.typeset.unscaled_margins[4]) .. ")")
closeReader(reader)
-- Off in the open book: at once, one layout.
opts.keep_player_space = true
ds = settings()
reader, plugin = openBook(ds)
local was_kept = plugin:_keepsPlayerSpace()
opts.keep_player_space = false
plugin:_applyPlayerSpaceChange(was_kept)
check(reader.document.margins_set == 1 and reader.document.bottom == 15 and marksGone(ds),
    "inherited, off in the open book: the default back in one layout")
closeReader(reader)
-- No player chosen in the open book: the same.
opts = {keep_player_space = true, player_opens_as = "minified"}
ds = settings()
reader, plugin = openBook(ds)
choose(plugin, "none")
check(reader.document.margins_set == 1 and reader.document.bottom == 15 and marksGone(ds),
    "inherited, No player chosen: the default back in one layout")
closeReader(reader)
-- The default as it is now: a user who changed it since gets the new one.
opts = {keep_player_space = true, player_opens_as = "minified"}
ds = settings()
reader, plugin = openBook(ds)
closeReader(reader)
local stock_read = G_reader_settings.readSetting
G_reader_settings.readSetting = function(_, key) if key == "copt_b_page_margin" then return 12 end end
opts.keep_player_space = false
reader, plugin = openBook(ds)
check(reader.typeset.unscaled_margins[4] == 12, "inherited: the current default (12) comes back")
G_reader_settings.readSetting = stock_read
closeReader(reader)
print("A book that inherited its margin gets it back")

-- 8c. No player chosen while narration plays: the page is full at once,
-- narration keeps playing and its cue is followed into the new layout.
for _, case in ipairs{
    {"Keep player space", {keep_player_space = true, player_opens_as = "minified"}, 0},
    {"older lock", legacy("minified"), 0},
    {"no lock (this session's strip)", {player_opens_as = "minified"}, 1},
    {"Keep player space, Bottom player", {keep_player_space = true, player_opens_as = "bottom"}, 0},
} do
    local name = case[1]
    opts = {}
    for k, v in pairs(case[2]) do opts[k] = v end
    ds = settings()
    ds:saveSetting("copt_b_page_margin", 15)
    reader, plugin = openBook(ds)
    local bar, resynced, stopped = playNarration(plugin)
    local before = reader.document.margins_set
    check(before == case[3], name .. ": Play's layouts (" .. before .. ")")
    choose(plugin, "none")
    check(bar.applied[#bar.applied] == "none", name .. ": the player goes")
    check(reader.document.margins_set == before + 1 and reader.document.bottom == 15,
        name .. ": the page is full at once, in one layout (" .. tostring(reader.document.bottom) .. ")")
    check(reader.typeset.unscaled_margins[4] == 15 and ds:readSetting("copt_b_page_margin") == 15 and marksGone(ds),
        name .. ": the book's margin is saved for the next open")
    check(plugin.media_sync.state == "playing" and stopped() == 0, name .. ": narration keeps playing")
    tick(0.6)
    check(resynced() == 1, name .. ": the cue is followed into the new layout")
    -- Stop: no further layout.
    plugin.media_sync.playback_bar = nil
    stop(plugin)
    check(reader.document.margins_set == before + 1, name .. ": Stop changes nothing more")
    closeReader(reader)
    reader, plugin = openBook(ds)
    check(reader.typeset.unscaled_margins[4] == 15, name .. ": the next open is full")
    closeReader(reader)
end
-- Paused counts as narration too.
opts = {keep_player_space = true, player_opens_as = "minified"}
ds = settings()
ds:saveSetting("copt_b_page_margin", 15)
reader, plugin = openBook(ds)
local _, resynced = playNarration(plugin)
plugin.media_sync.state = "paused"
choose(plugin, "none")
tick(0.6)
check(reader.document.bottom == 15 and resynced() == 1 and plugin.media_sync.state == "paused",
    "paused: the page full, the cue followed, still paused")
plugin.media_sync.playback_bar = nil
stop(plugin)
closeReader(reader)
print("No player chosen during narration: the page is full at once")

-- 6. The menu: Open the player, and the two settings side by side.
local src = assert(io.open(root .. "/main.lua")):read("*a")
check(src:find('if self:_narrationPlayer() then return _("Open the player") end', 1, true)
    and src:find("if self:openNarrationPlayer() then return end\n                    self:startMediaPlayback()", 1, true),
    "the plugin menu's Play entry becomes Open the player while narration runs")
local a = src:find('return T(_("Player opens as: %1"), labels[self:_playerOpensAs()])', 1, true)
local b = src:find('text = _("Keep player space"),', 1, true)
local c = src:find('return T(_("Corner player opacity: %1%")', 1, true)
check(a and b and c and a < b and b < c and not src:sub(a, b):find("\n                    {\n                        text", 1, true),
    "Player opens as, then Keep player space, next to each other in General settings")
for _, label in ipairs{'_("Bottom player")', '_("Minified player")', '_("No player")', '_("Last used")'} do
    check(select(2, src:sub(a - 400, b):gsub(label:gsub("%p", "%%%0"), "")) >= 1, "choice " .. label)
end
check(src:sub(a, b):find("help_text = _(", 1, true) and src:sub(b, c):find("help_text = _(", 1, true),
    "each has a short help text")

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("kobo-player-space: all checks passed")
