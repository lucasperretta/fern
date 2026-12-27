-- run-host:
-- covers: forks/audiobook.koplugin/_meta.lua forks/audiobook.koplugin/focusdim.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua forks/audiobook.koplugin/audiobookplayer.lua
-- tier: read-along
-- The page's room for the player: "Keep player space" and "Player opens as: No
-- player" (R79), and a book's close, with the plugin's real main.lua and
-- mediasync.lua on KOReader's real UIManager and ReaderRolling (partial
-- rerendering on, KOReader's default). The reader stands in for ReaderUI: same
-- module order (core modules, then plugins) and ReaderUI:onClose's order
-- (CloseDocument, drop the document, close the widget). Its typeset module
-- does what ReaderTypeset:onSetPageMargins does (set the margins, send UpdatePos).
-- Every Play is the plugin's own start (startMediaPlayback); only the timing,
-- the audio engine, the audio output's answer and the player's drawing are
-- stand-ins:
--   * off (default): the first Play changes the margins live and starts
--     ReaderRolling's background rerendering (the reload of
--     outputs/book-reopen, section 1b); Stop changes them back;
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
--   * closing a book while narration plays stops it;
--   * closing a book does not re-typeset it: on close the plugin once released
--     the mini player's bottom margin with a live SetPageMargins. That started
--     ReaderRolling's rerendering automation again after its own CloseDocument
--     had torn it down, and with another book on top for 3 s the timer stepped into
--       readerrolling.lua:1758: attempt to index field 'document' (a nil value)
--     and KOReader crashed; standby stayed blocked until then.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader{ width = 600, height = 800, scale = function(px) return px end, ui = "stock" }
function k.screen.unscaleBySize(_, px) return px end
package.loaded.logger.warn = function() end
T.use("widgets")
T.module("audiobook_gettext", function(s) return s end)
local UI, Event = k.ui.manager, require("ui/event")
local tick = k.ui.advance
local function noop() end
for _, name in ipairs{"setAutoStandby", "setIgnoreInput", "enableCPUCores"} do k.device[name] = noop end
k.device.input.inhibitInput, k.device.input.inhibitInputUntil = noop, noop
T.module("ui/widget/infomessage", { new = function(_, o)
    o.handleEvent, o.paintTo = noop, noop
    return o
end })
-- The background layout runs in a subprocess that is done by the next look.
require("ffi/util").isSubProcessDone = function() return true end
require("ffi/util").terminateSubProcess = noop
local ReaderRolling = require("apps/reader/modules/readerrolling")
local root = T.plugin()
local Audiobook = dofile(root .. "/main.lua")
local MediaSync = dofile(root .. "/mediasync.lua")

-- The book's timing, as the parser reads it from the saved copy, and the
-- player: a window over the page with nothing drawn in it.
local TIMING = {
    {audio_path = "/books/part-1.mp4", start_time = 0, end_time = 4, fragment_id = "s1", text_doc = "c1.xhtml"},
    {audio_path = "/books/part-1.mp4", start_time = 4, end_time = 600, fragment_id = "s2", text_doc = "c1.xhtml"},
}
local Parser = {
    new = function(self) return setmetatable({}, {__index = self}) end,
    hasTimingCache = function() return true end,
    partReady = function() return true end,
    loadFromEpub = function(self)
        self._spine_hrefs, self._chapter_titles = {"c1.xhtml"}, {}
        return TIMING
    end,
}
local windows = {}
local Player = {new = function(_, o)
    o._plugin_chrome, o.paintTo, o.handleEvent = true, noop, noop
    function o:show() self.visible = true; windows[self] = true; UI:show(self) end
    function o:hide() self.visible = false; windows[self] = nil; UI:close(self) end
    function o:isVisible() return self.visible end
    -- Its other calls (setPlaying, updateSleepTimer, isMinimized...) do
    -- nothing; any other field is not there, as `invisible` for UIManager.
    return setmetatable(o, {__index = function(_, key)
        for _, verb in ipairs{"set", "update", "refresh", "apply", "is", "get"} do
            if tostring(key):match("^" .. verb .. "%u") then return noop end
        end
    end})
end}
local replaced = {
    [root .. "/epubmediaoverlay.lua"] = Parser,
    [root .. "/audiobookplayer.lua"] = Player,
}
local real_dofile = dofile
dofile = function(path) -- luacheck: ignore
    return replaced[path:gsub("//+", "/")] or real_dofile(path)
end

-- The plugin's module locals are assigned in init(); hand it the same ones.
local plugin_locals = {UIManager = UI, Device = k.device, T = require("ffi/util").template, Time = require("ui/time"),
    InfoMessage = require("ui/widget/infomessage"), Utils = real_dofile(root .. "/utils.lua"), MenuBuilder = {},
    PLUGIN_PATH = root .. "/", BtUI = {closeHeadphonePicker = noop, stopWatcher = noop, startWatcher = noop}}
for _, fn in pairs(Audiobook) do
    if type(fn) == "function" then
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if plugin_locals[name] and value == nil then debug.setupvalue(fn, i, plugin_locals[name]) end
        end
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
    -- One page: both sentences are on it.
    function doc:getCurrentPage() return 1 end
    function doc:getVisiblePageCount() return 1 end
    function doc:getPageFromXPointer() return 1 end
    function doc:getNormalizedXPointer(xp) return xp end
    function doc:isXPointerInDocument() return true end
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
    reader.rolling = ReaderRolling:extend{ui = reader, view = reader.view, dialog = reader,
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
    local engine = {BACKENDS = {ANDROID = "android"}, backend = "kobo", current_duration = 600,
        getPosition = function() return 5 end, getDuration = function() return 600 end,
        load = function(self, path) self.current_path = path; return true end,
        getSpeed = function() return 1 end, setVolume = noop,
        stop = function(self) self.is_playing = false end}
    function engine:play() self.is_playing = true; plugin.starts = plugin.starts + 1; return true end
    plugin.starts = 0
    plugin.bt_manager = {supportsAutoReadAlongBluetooth = function() return true end,
        readAlongPulseSink = function() return "invented_sink" end, isPowered = function() return true end,
        cancelReadAlongBluetooth = noop}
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
    -- A player window left where a check put its own player in its place.
    for window in pairs(windows) do window:hide() end
    reader.document = nil
    UI:close(reader)
    for _ = 1, 8 do tick(1) end
end

local function rerenderTasks(reader, step)
    step = step or reader.rolling._stepRerenderingAutomation
    local count = 0
    for _, task in ipairs(UI._task_queue) do
        if step and task.action == step then count = count + 1 end
    end
    return count
end

-- Play, through the plugin's own start: the notice, the output check on the
-- next tick, the timing, MediaSync's start. And Stop.
local function play(plugin)
    local starts = plugin.starts
    plugin:startMediaPlayback()
    for _ = 1, 4 do tick(0) end
    check(plugin.starts == starts + 1 and plugin.media_sync.state == plugin.media_sync.STATE.PLAYING,
        "Play starts the narration once")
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

-- 1b. KNOWN FAULT, held as it is today: with the setting off, the first Play's
-- margin change leaves KOReader's background rerendering pending, and that
-- ends by reloading the whole book. The reload needs the book to be the top
-- window: it waits while the player's window is over the page and comes
-- seconds after narration stops, or after anything else puts the book on
-- top. When the fault is fixed, no reload is the right result here.
do
    -- Seconds until the book reloads (nil: not within the limit).
    local function reloadsAfter(limit, from)
        local before = reader.reloads
        for s = 1, limit do
            tick(1)
            if reader.reloads > before then return s + (from or 0) end
        end
    end
    local function openOff(settings_now)
        opts = settings_now or {}
        reader, plugin = openBook(settings())
        reader.reloads, reader.highlight = 0, {}
        function reader:reloadDocument(_, seamless)
            check(seamless, "the reload shows no message")
            self.reloads = self.reloads + 1
            self.rolling:tearDownRerenderingAutomation()
        end
        reader.rolling._rerenderInBackground = function() return 1 end
    end
    openOff()
    check(not reloadsAfter(60), "off: no reload before Play")
    play(plugin)
    check(UI:getTopmostVisibleWidget() == plugin.media_sync.playback_bar, "off: the player is over the page")
    check(reader.document.margins_set == 1 and rerenderTasks(reader) == 1,
        "off: the first Play leaves the background rerendering pending")
    check(not reloadsAfter(120) and rerenderTasks(reader) == 1, "off: the reload waits under the player")
    stop(plugin)
    local after = reloadsAfter(60)
    check(after and after >= 5 and after <= 20,
        "KNOWN FAULT, off: the first Play reloads the book after Stop (" .. tostring(after) .. " s)")
    closeReader(reader)

    -- The book on top while narration plays: seconds after that.
    openOff()
    play(plugin)
    UI:close(plugin.media_sync.playback_bar)
    after = reloadsAfter(60)
    check(after and after >= 5 and after <= 20 and plugin.media_sync.state == plugin.media_sync.STATE.PLAYING,
        "KNOWN FAULT, off: the first Play reloads the book while it plays (" .. tostring(after) .. " s)")
    closeReader(reader)

    openOff{keep_player_space = true}
    play(plugin)
    check(not reloadsAfter(60), "on: Play reloads nothing")
    stop(plugin)
    check(not reloadsAfter(60), "on: neither does Stop")
    closeReader(reader)
    opts = {}
end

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
-- whatever the player showed: kobo-player-forms.lua covers the screen side.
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

-- 6. The menu, built: Open the player, and the two settings side by side.
opts = {player_opens_as = "bottom"}
reader, plugin = openBook(settings())
local menu = {}
plugin:addToMainMenu(menu)
local function label(item) return item.text or item.text_func() end
local entry = menu.audiobook.sub_item_table[1]
local starts = 0
plugin.startMediaPlayback = function() starts = starts + 1 end
check(label(entry) == "Play aligned/enriched audiobook", "no narration: the entry plays")
entry.callback()
check(starts == 1, "no narration: the entry starts it")
local opened = 0
plugin.media_sync.playback_bar = {visible = true, expand = function() opened = opened + 1; return true end}
plugin.media_sync.state = "playing"
check(label(entry) == "Open the player", "the plugin menu's Play entry becomes Open the player while narration runs")
entry.callback()
check(opened == 1 and starts == 1, "and opens the player instead of starting narration again")
plugin.media_sync.state, plugin.media_sync.playback_bar = "stopped", nil
local general
for _, item in ipairs(menu.audiobook.sub_item_table) do
    if item.text == "General settings" then general = item.sub_item_table end
end
local at
for i, item in ipairs(general) do if label(item):match("^Player opens as: ") then at = i end end
local opens_as, space = general[at], general[at + 1]
check(label(opens_as) == "Player opens as: Bottom player" and label(space) == "Keep player space"
    and label(general[at + 2]):match("^Corner player opacity: "),
    "Player opens as, then Keep player space, next to each other in General settings")
local choices = opens_as.sub_item_table_func()
for i, want in ipairs{"Bottom player", "Minified player", "No player", "Last used"} do
    check(choices[i].text == want and choices[i].checked_func() == (i == 1), "choice " .. want)
end
check(opens_as.help_text and space.help_text, "each has a short help text")
check(space.enabled_func() and not space.checked_func(), "Keep player space: off, and can be switched")
space.callback()
check(opts.keep_player_space == true and space.checked_func(), "a tap switches it on")
choices[3].callback()
check(opts.player_opens_as == "none" and not space.enabled_func(), "No player chosen: Keep player space has no effect, so it is grayed")
closeReader(reader)

-- 9. Closing a book with narration paused, then another: nothing of the closed
-- one is typeset or left running.
opts = {}
local closed, paused = openBook(settings())
local closed_doc = closed.document
paused._audiobook_chrome_margins_applied = true -- applied live at Play
paused.media_sync.state = paused.media_sync.STATE.PAUSED
tick(1)
closed:handleEvent(Event:new("CloseDocument"))
closed.document = nil
UI:close(closed)
check(paused._audiobook_chrome_margins_applied == false, "the close went through the margin release")
check(closed_doc.margins_set == 0, "closing the book re-typeset it (" .. closed_doc.margins_set .. " margin change)")
check(closed.rolling._stepRerenderingAutomation == nil and rerenderTasks(closed) == 0,
    "the closed book's rerendering timer is still scheduled")
check(UI._prevent_standby_count == 0, "the closed book still blocks standby")
-- Book B opens under a prompt (Storyteller's reading position); the reader
-- taps a button that closes it, then keeps reading.
local next_book = openBook(settings())
table.remove(next_book.modules) -- without the plugin
local prompt = {name = "prompt", handleEvent = noop, paintTo = noop}
UI:show(prompt)
tick(1)
UI:close(prompt)
local ok, err = pcall(function() for _ = 1, 8 do tick(1) end end)
check(ok, "the closed book's rerendering step crashed the next book: " .. tostring(err))
closeReader(next_book)
-- Stopping narration while the book stays open still gives the page its own
-- margins back at once (the live reflow is kept for that case), and the book's
-- own close then tears down the rerendering that reflow started.
reader, plugin = openBook(settings())
plugin._audiobook_chrome_margins_applied = true
plugin.media_sync.state = plugin.media_sync.STATE.PAUSED
local open_doc = reader.document
plugin:stopReadAlong()
check(open_doc.margins_set == 1, "Stop while reading restores the margins live")
local step = reader.rolling._stepRerenderingAutomation
check(step and rerenderTasks(reader) == 1 and UI._prevent_standby_count == 1, "the reflow rerenders the open book")
reader:handleEvent(Event:new("CloseDocument"))
reader.document = nil
UI:close(reader)
check(open_doc.margins_set == 1 and reader.rolling._stepRerenderingAutomation == nil and rerenderTasks(reader, step) == 0
    and UI._prevent_standby_count == 0, "the open book's close tears its rerendering down")
for _ = 1, 8 do tick(1) end

T.finish()
