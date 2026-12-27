-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- The Sleep timer picker as its row in the Audio category opens it: it opens over the panel, and the
-- panel's row shows the result when it closes.
--   * no timer running: the picker has Set and Cancel only;
--   * a timer running: the picker also has "Stop timer", which closes it,
--     stops the timer at once, redraws the row ("Off") and offers the shared
--     Undo with the time left; the Undo puts the same end time back and the
--     row redraws again;
--   * Set starts the timer and redraws the row;
--   * a panel closed meanwhile is not redrawn;
--   * without Fern's Undo, Stop timer still stops (no question).
-- Then General settings › Sleep timer: every row starts the time it names, and
-- the marked row is the timer that runs, whoever started or stopped it; an Undo
-- marks the row that was marked before the stop.
-- Last, the book closes: a timer started in it ends with it, so nothing stops, shows or puts the
-- Kobo to sleep later. KOReader's own reload of the book (after a font change) keeps
-- the timer, with its end time and its row. Stock's own code closes and opens the books.
-- A timer started on Home goes on in the book that opens, with its end time and its row, and it is the
-- only one. A book that does not open leaves it to the next Home, and so does one that closes: there and
-- in another book the remaining time goes on. A timer started in the book ends with that book.
-- Stock's own code closes Home, opens the book and comes back when that fails.
-- An end that passes while the Kobo sleeps is gone at the wake, for each of these timers: no sign, no
-- second sleep, and narration goes on as after any sleep. Stock's own code sends Suspend and Resume.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local clock = 1000000
local shown, closed, undos = {}, {}, {}
local on_screen = {}
local k = T.koreader()
local UI = k.ui.manager
function UI:show(w) shown[#shown + 1] = w; on_screen[w] = true end
function UI:close(w) closed[#closed + 1] = w; on_screen[w] = nil end
function UI:isWidgetShown(w) return on_screen[w] == true end
local widget = { new = function(_, o) return o end }
for _, name in ipairs{ "infomessage", "menu", "datetimewidget" } do T.module("ui/widget/" .. name, widget) end
T.module("audiobook_gettext", function(s) return s end)
os.time = function() return clock + math.floor(k.clock / 1000000) end

local App = dofile(T.plugin() .. "/main.lua")
-- Module locals set by Audiobook:init(); every function shares them.
T.upvalue(App._showSleepTimerDialog, "UIManager", UI)
T.upvalue(App._stopSleepTimerWithUndo, "T", require("ffi/util").template)
T.upvalue(App.onSuspend, "Device", k.device)
-- Stock's own steps as the Kobo falls asleep and wakes. They tell the windows that are open.
local windows = function() end
do
    local file = assert(io.open(T.stock() .. "/frontend/device/generic/device.lua", "rb"))
    local source = file:read("*a"); file:close()
    local none = function() end
    k.device.input.inhibitInput, k.device.disableKeyRepeat, k.device.restoreKeyRepeat = none, none, none
    for _, name in ipairs({ "_beforeSuspend", "_afterResume" }) do
        local code = assert(source:match("\n(function Device:" .. name .. "%(.-\nend)\n"), "stock has Device:" .. name)
        setfenv(assert(loadstring(code, "=stock's " .. name)), { Device = k.device, G_reader_settings = G_reader_settings,
            UIManager = { flushSettings = none, broadcastEvent = function(_, event) windows(event) end },
            Event = { new = function(_, event) return "on" .. event end } })()
    end
end
local stock_steps = { before_suspend = k.device._beforeSuspend, after_resume = k.device._afterResume }

local store = {}
local plugin = setmetatable({
    getSetting = function(_, k, d) if store[k] == nil then return d end return store[k] end,
    setSetting = function(_, k, v) store[k] = v end,
}, { __index = App })

-- The panel: shown, and counting its in-place redraws.
local menu = { redraws = 0 }
function menu:updateItems() self.redraws = self.redraws + 1 end
on_screen[menu] = true

local Undo = { show = function(spec) undos[#undos + 1] = spec end }
package.loaded.kobo_undo = Undo

-- 1. No timer: Set and Cancel only.
plugin:_showSleepTimerDialog(menu)
local picker = shown[#shown]
check(picker.title_text == "Sleep timer" and picker.extra_text == nil, "no Stop timer without a timer")
check(picker.hour == 0 and picker.min == 15, "opens at the default 15 min")

-- 2. Set starts the timer and redraws the row.
-- (DateTimeWidget calls callback(self, self) with its own hour and min.)
picker.hour, picker.min = 0, 30
picker:callback(picker)
check(plugin:getSleepTimerRemaining() == 30 * 60, "Set starts the timer")
check(menu.redraws == 1, "the row redraws in place after Set")

-- 3. A running timer: Stop timer stops it at once, with the Undo.
clock = clock + 5 * 60
plugin:_showSleepTimerDialog(menu)
picker = shown[#shown]
check(picker.extra_text == "Stop timer" and picker.hour == 0 and picker.min == 30,
    "a running timer: Stop timer, at the last value")
picker.extra_callback(picker)
check(closed[#closed] == picker, "Stop timer closes the picker")
check(plugin:getSleepTimerRemaining() == 0, "the timer stops at once")
check(menu.redraws == 2, "the row redraws (Off)")
check(#undos == 1 and undos[1].text == "Timer stopped · 25 min left", "the Undo says the time left: "
    .. tostring(undos[1] and undos[1].text))
undos[1].undo()
check(plugin:getSleepTimerRemaining() == 25 * 60, "the Undo puts the same end time back")
check(menu.redraws == 3, "the row redraws again after the Undo")

-- 4. The panel closed meanwhile: nothing redraws it.
on_screen[menu] = nil
plugin:_showSleepTimerDialog(menu)
shown[#shown].extra_callback(shown[#shown])
check(menu.redraws == 3, "a closed panel is not redrawn")

-- 5. Without Fern's Undo: Stop timer still stops, with no question.
package.loaded.kobo_undo = nil
plugin:_startSleepTimer(20)
local count = #shown
plugin:_showSleepTimerDialog(nil)
shown[#shown].extra_callback(shown[#shown])
check(#shown == count + 1 and plugin:getSleepTimerRemaining() == 0, "stopped, no confirmation shown")

-- ── General settings › Sleep timer ──────────────────────────────────────
-- The rows as the menu builds them. What is wrong is listed together at the
-- end, so one run shows every fault.
local wrong = {}
local function noop() end
local function expect(got, want, what)
    if got ~= want then
        wrong[#wrong + 1] = ("%s: %s, not %s"):format(what, tostring(got), tostring(want))
    end
end
T.upvalue(App.addToMainMenu, "MenuBuilder", {})
on_screen, store = {}, {}
package.loaded.kobo_status_sign = { show = noop }
local stops = 0
local reader = setmetatable({
    _init_ok = true, ui = { document = {} },
    getSetting = plugin.getSetting, setSetting = plugin.setSetting,
    sync_controller = { isPlaying = function() return false end, isPaused = function() return false end },
    _narrationPlayer = noop, stopReadAlong = function() stops = stops + 1 end,
}, { __index = App })
local function timerRows(app, page)
    local menu_items = {}
    ;(app or reader):addToMainMenu(menu_items)
    local function find(items)
        for _, item in ipairs(items) do
            if item.text == "Sleep timer" and item.sub_item_table then return page and item or item.sub_item_table end
            local found = item.sub_item_table and find(item.sub_item_table)
            if found then return found end
        end
    end
    return assert(find(menu_items.audiobook.sub_item_table), "General settings has Sleep timer")
end
local function row(label, app)
    for _, item in ipairs(timerRows(app)) do if item.text == label then return item end end
end
-- The labels marked now, in the menu's order.
local function marked(app)
    local labels = {}
    for _, item in ipairs(timerRows(app)) do
        if item.checked_func and item.checked_func() then labels[#labels + 1] = item.text end
    end
    return #labels > 0 and table.concat(labels, ", ") or "nothing"
end

-- 6. Every row that names a time starts that time.
local timed = 0
for _, item in ipairs(timerRows()) do
    local n, what = item.text:match("^(%d+) (%a+)")
    if n then
        timed = timed + 1
        item.callback()
        expect(reader:getSleepTimerRemaining() / 60, tonumber(n) * (what:match("^h") and 60 or 1),
            "“" .. item.text .. "” starts, in minutes")
        expect(marked():find(item.text, 1, true) ~= nil, true, "“" .. item.text .. "” is marked after its tap")
    end
end
assert(timed >= 4, "the rows with a time: " .. timed)
row("Off").callback()
expect(reader:getSleepTimerRemaining(), 0, "Off stops the timer, seconds left")
expect(marked(), "Off", "marked after a tap on Off")

-- 7. The mark is the timer that runs, whoever started or stopped it.
reader:_startSleepTimer(30) -- as the bottom player does
expect(marked(), "30 min", "marked with 30 min started from the bottom player")
reader:_startSleepTimer(20)
expect(marked(), "nothing", "marked with 20 min, which has no row")
reader:_cancelSleepTimer() -- as the bottom player does
expect(marked(), "Off", "marked with no timer")
row("15 min").callback()
reader:_cancelSleepTimer()
expect(marked(), "Off", "marked after 15 min was stopped from the bottom player")
row("45 min").callback()
local check = reader._sleep_timer_check
clock = clock + 45 * 60
check()
assert(stops == 1 and reader:getSleepTimerRemaining() == 0, "the timer ran out")
expect(marked(), "Off", "marked after 45 min ran out")
-- 8. Undo puts the same timer back: its earlier end, and the row that was marked before the stop.
-- The picker offers it here. Fern's window calls the same stop: tests/phase9/a.lua in the Fern repo.
package.loaded.kobo_undo = Undo
do
    local where = "the picker"
    local function stop()
        reader:_showSleepTimerDialog()
        shown[#shown].extra_callback(shown[#shown])
    end
    for _, case in ipairs({ { "45 min", 15, 30 }, { "30 min", 5, 25 }, { "2 hours", 60, 60 } }) do
        local label, passed, left = case[1], case[2], case[3]
        local what = label .. ", undone after " .. passed .. " minutes in " .. where
        row(label).callback()
        clock = clock + passed * 60
        stop()
        expect(marked(), "Off", what .. ": marked while stopped")
        undos[#undos].undo()
        expect(reader:getSleepTimerRemaining(), left * 60, what .. ": seconds left")
        expect(marked(), label, what .. ": marked")
    end
    -- A time without a row has none after the Undo either, also with 15 minutes left.
    reader:_startSleepTimer(20)
    clock = clock + 5 * 60
    stop()
    undos[#undos].undo()
    expect(marked(), "nothing", "20 min, undone after 5 minutes in " .. where .. ": marked")
    -- Undone after its end: no timer runs.
    row("15 min").callback()
    stop()
    clock = clock + 16 * 60
    undos[#undos].undo()
    expect(marked(), "Off", "15 min, undone after its end in " .. where .. ": marked")
end

T.eq(table.concat(wrong, "; "), "", "Sleep timer rows")

-- ── The book closes ─────────────────────────────────────────────────────
-- Stock's own ReaderUI functions, above books and a plugin that are stand-ins.
local file = assert(io.open(T.stock() .. "/frontend/apps/reader/readerui.lua", "rb"))
local source = file:read("*a"); file:close()
local ReaderUI, signs, sleeps, cannot_open, load_time = {}, 0, 0, false, 0
ReaderUI.__index = ReaderUI
local world = setmetatable({ ReaderUI = ReaderUI, UIManager = UI, coroutine = { running = noop } }, { __index = _G })
world.logger = { dbg = noop, info = noop, warn = noop }
world._ = function(text) return text end
world.Event = { new = function(_, name) return "on" .. name end }
world.InfoMessage = widget
world.Device = { notifyBookState = noop }
world.Screen = { getSize = noop, setWindowTitle = noop }
world.PluginLoader = { finalize = noop }
world.DocCache = { serialize = noop }
world.BookList = { setBookInfoCacheProperty = noop }
world.DocumentRegistry = { openDocument = function(_, path)
    k.clock = k.clock + load_time * 1000000
    if cannot_open then return nil end
    local document = { file = path, isEdited = noop, close = noop }
    return setmetatable(document, { __index = {} })
end }
world.require = function(name)
    if name == "apps/filemanager/filemanager" then return {} end
    return { updateLastBookTime = noop }
end
for _, name in ipairs({ "onClose", "closeDocument", "reloadDocument", "switchDocument", "doShowReader" }) do
    local code = assert(source:match("\n(function ReaderUI:" .. name .. "%(.-\nend)\n"), "stock has ReaderUI:" .. name)
    setfenv(assert(loadstring(code, "=stock's " .. name)), world)()
end
local init_end = assert(source:match('Event:new%("ReaderReady".-self%.reloading = nil'), "a reload is over once the reader is ready")
assert(#init_end < 600, "ReaderReady and the end of a reload belong together")
function ReaderUI:showReader(path, provider, seamless) self:doShowReader(path, provider, seamless) end
function ReaderUI:showFileManager() self.home = true end
function ReaderUI:handleEvent(event)
    local handler = event.handler or event -- the window manager's own events are stock's
    if self.audiobook[handler] then self.audiobook[handler](self.audiobook) end
end
local current
function ReaderUI.new(_, o)
    current = setmetatable(o, ReaderUI)
    current.dialog, current.doc_props, current.highlight = current, {}, { onClose = noop }
    current.doc_settings = { readSetting = noop }
    current.audiobook = setmetatable({
        _init_ok = true, ui = current, stops = 0, getSetting = plugin.getSetting, setSetting = plugin.setSetting,
        sync_controller = reader.sync_controller, _narrationPlayer = noop,
        stopReadAlong = function(self) self.stops = self.stops + 1 end,
    }, { __index = App })
    current:handleEvent("onReaderReady")
    current.reloading = nil
    return current
end
UI.avoidFlashOnNextRepaint = noop
function UI:suspend() sleeps = sleeps + 1 end
package.loaded.kobo_status_sign = { show = function(sign) if sign.kind == "timer" then signs = signs + 1 end end }
store.sleep_timer_suspend_device = true

local BOOK, OTHER = "/books/one.epub", "/books/two.epub"
local function fromHome(path) -- as Home opens a book: no reader before it
    ReaderUI.doShowReader(setmetatable({}, ReaderUI), path)
    return current.audiobook
end
local function minutes(count) k.ui.advance(count * 60) end
local function quiet(what, app)
    T.eq(("signs %d, sleeps %d"):format(signs, sleeps), "signs 0, sleeps 0", what .. ": nothing at its end")
    if app then T.eq(app.stops, 0, what .. ": the open book's narration goes on") end
end
local function rang(what, app)
    T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, app.stops), "signs 1, sleeps 1, stops 1",
        what .. ": at its end narration stops and the Kobo sleeps, once")
    T.eq(marked(app), "Off", what .. ": Off after its end")
    signs, sleeps = 0, 0
end
local function start(label)
    signs, sleeps = 0, 0
    local app = fromHome(BOOK)
    row(label, app).callback()
    minutes(10)
    T.eq(app:getSleepTimerRemaining(), (tonumber(label:match("^%d+")) - 10) * 60, label .. " runs in the open book")
    return app
end

-- 9. Closed: to Home, then nothing, another book or the same one.
start("30 min")
current:onClose()
minutes(60)
quiet("closed to Home")
for _, path in ipairs({ OTHER, BOOK }) do
    local what = path == OTHER and "closed, then another book from Home" or "closed, then the same book from Home"
    start("30 min")
    current:onClose()
    local app = fromHome(path)
    T.eq(marked(app), "Off", what .. ": marked")
    minutes(60)
    quiet(what, app)
end
start("30 min")
current:switchDocument(OTHER)
local app = current.audiobook
T.eq(marked(app), "Off", "another book from the open one: marked")
row("45 min", app).callback()
minutes(40)
quiet("another book from the open one", app)
minutes(6)
rang("the other book's own timer", app)

-- 10. A reload keeps the timer, and a close after it ends it.
start("30 min")
for _ = 1, 2 do
    current:reloadDocument(nil, true)
    app = current.audiobook
    T.eq(app:getSleepTimerRemaining(), 20 * 60, "reloaded: the same end time")
    T.eq(marked(app), "30 min", "reloaded: the same row")
end
-- Players come after the reader is ready, and each reads the time left as it is created.
T.use("widgets")
local Player = dofile(T.plugin() .. "/audiobookplayer.lua")
local Sync, PlayerBar = dofile(T.plugin() .. "/mediasync.lua"), Player.speedModule("playerbar")
local function chip() -- what the bottom player's Sleep timer control says
    app.media_sync = Sync:new{ plugin = app }
    app.media_sync:showPlaybackBar()
    local _, text = PlayerBar._sleep({ player = app.media_sync.playback_bar, _p = PlayerBar._p })
    app.media_sync:hidePlaybackBar()
    app.media_sync = nil
    return text
end
T.eq(chip(), "20 min", "reloaded: a player created after it")
minutes(19)
quiet("reloaded, a minute before its end", app)
minutes(2)
rang("reloaded", app)
start("30 min")
current:reloadDocument(nil, true)
current:onClose()
app = fromHome(BOOK)
T.eq(marked(app), "Off", "reloaded, then closed: marked")
T.eq(chip(), "Sleep", "reloaded, then closed: a player in the next book")
minutes(60)
quiet("reloaded, then closed", app)
-- Its time comes while the book loads: it ends right after.
start("15 min")
minutes(4.9)
load_time = 20
current:reloadDocument(nil, true)
load_time, app = 0, current.audiobook
minutes(0.2)
rang("its time came during the reload", app)
-- Stopped before the reload: it does not come back.
app = start("30 min")
row("Off", app).callback()
current:reloadDocument(nil, true)
T.eq(marked(current.audiobook), "Off", "stopped, then reloaded: marked")
minutes(60)
quiet("stopped, then reloaded", current.audiobook)
-- Only the same book takes it up.
start("30 min")
current:onClose()
ReaderUI.doShowReader(setmetatable({ reloading = true }, ReaderUI), OTHER)
T.eq(marked(current.audiobook), "Off", "a reload that opens another book: marked")
-- The book no longer opens: closed, also for the next time it does.
start("30 min")
cannot_open = true
local before = current
current:reloadDocument(nil, true)
T.check(before.home and current == before, "a reload that fails goes to Home")
cannot_open = false
app = fromHome(BOOK)
T.eq(marked(app), "Off", "a reload that failed, then the same book: marked")
minutes(60)
quiet("a reload that failed", app)

-- ── Started on Home ─────────────────────────────────────────────────────
-- Home as stock's own FileManager functions, above a stand-in with the plugin as init() leaves it.
do
    file = assert(io.open(T.stock() .. "/frontend/apps/filemanager/filemanager.lua", "rb"))
    local home_source = file:read("*a"); file:close()
    local FileManager, homes = {}, 0
    FileManager.__index = FileManager
    local home_world = setmetatable({ FileManager = FileManager, ffiUtil = { realpath = function(p) return p end },
        coroutine = coroutine, T = function(text) return text end, BD = { filepath = function(p) return p end },
        filemanagerutil = { abbreviate = function(p) return p end }, util = require("util"), io = { stderr = { write = noop } },
        Input = { inhibitInputUntil = noop } }, { __index = world })
    world.Device.setIgnoreInput = noop
    world.require = function(name)
        if name == "apps/filemanager/filemanager" then return FileManager end
        return { updateLastBookTime = noop }
    end
    UI.forceRePaint = noop
    local empty = T.folder() -- init() finds none of the plugin's other files there: this needs none, and it writes no log
    for class, functions in pairs({ FileManager = { "showFiles", "onShowingReader", "onClose", "onCloseWidget" },
            ReaderUI = { "showFileManager", "showReaderCoroutine" } }) do
        for _, name in ipairs(functions) do
            local code = assert((class == "ReaderUI" and source or home_source):match(
                "\n(function " .. class .. ":" .. name .. "%(.-\nend)\n"), "stock has " .. class .. ":" .. name)
            setfenv(assert(loadstring(code, "=stock's " .. name)), home_world)()
        end
    end
    FileManager.setRotationMode = noop
    function FileManager:handleEvent(event)
        local handler = event.handler or event
        if self.audiobook[handler] then self.audiobook[handler](self.audiobook) end
        if self[handler] then self[handler](self) end
    end
    function FileManager.new(_, o)
        homes = homes + 1
        local home = setmetatable(o, FileManager)
        home.menu = { registerToMainMenu = noop }
        home.audiobook = App:new{
            ui = home, path = empty, stops = 0, getSetting = plugin.getSetting, setSetting = plugin.setSetting,
            onDispatcherRegisterActions = noop, _initSubmodules = noop, _installSleepCoverOverride = noop,
            sync_controller = reader.sync_controller, _narrationPlayer = noop,
            stopReadAlong = function(self) self.stops = self.stops + 1 end,
        }
        T.upvalue(App.addToMainMenu, "MenuBuilder", {})
        T.check(home.audiobook._init_ok, "the plugin starts on Home: " .. tostring(home.audiobook._init_error))
        T.eq(FileManager.instance, nil, "one Home at a time")
        FileManager.instance = home
        return home
    end
    local close = UI.close
    function UI:close(w, ...) -- as stock's, which tells the window
        if getmetatable(w) == FileManager then w:handleEvent("onCloseWidget") end
        return close(self, w, ...)
    end
    local show = UI.show
    function UI:show(w, ...) if type(w) == "table" then return show(self, w, ...) end end

    local at_home
    local function goHome()
        signs, sleeps = 0, 0
        if FileManager.instance then FileManager.instance:onClose() end
        FileManager:showFiles("/books")
        at_home = FileManager.instance.audiobook
        return at_home
    end
    -- As a tap on a cover: Home closes first, then the book loads.
    local function open(path)
        FileManager.instance:handleEvent("onShowingReader")
        T.eq(FileManager.instance, nil, "Home closes before the book loads")
        ReaderUI.showReaderCoroutine(setmetatable({}, ReaderUI), path)
        k.ui.advance(0)
        return current.audiobook
    end
    local function handedOver(what, opened, left)
        T.eq(opened:getSleepTimerRemaining(), left * 60, what .. ": the book has the time left")
        T.eq(at_home:getSleepTimerRemaining(), 0, what .. ": Home's own has ended")
        T.eq(at_home._sleep_timer_check, nil, what .. ": and has nothing scheduled")
    end
    local function ringsOnceIn(what, opened)
        local home_stops = at_home.stops
        minutes(60)
        rang(what, opened)
        T.eq(at_home.stops, home_stops, what .. ": the closed Home does nothing")
        minutes(60)
        quiet(what .. ", an hour later")
    end
    local function startAtHome(label, passed)
        goHome()
        row(label, at_home).callback()
        minutes(passed)
        T.eq(marked(at_home), label, label .. " runs on Home")
    end

    -- 11. The book takes the timer over: the same end time, row and player, and one end.
    startAtHome("30 min", 10)
    app = open(BOOK)
    handedOver("from Home", app, 20)
    T.eq(marked(app), "30 min", "from Home: the row marked in the book")
    T.eq(chip(), "20 min", "from Home: a player in the book")
    minutes(19)
    quiet("from Home, a minute before its end", app)
    ringsOnceIn("from Home", app)
    -- Without the switch that puts the Kobo to sleep, narration still stops.
    store.sleep_timer_suspend_device = false
    startAtHome("30 min", 10)
    app = open(BOOK)
    minutes(21)
    T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, app.stops), "signs 1, sleeps 0, stops 1",
        "from Home, the Kobo stays awake: at its end narration stops")
    store.sleep_timer_suspend_device = true

    -- 12. Stopping, undoing and changing it work in the book, and its first end is gone.
    startAtHome("30 min", 10)
    app = open(BOOK)
    app:_showSleepTimerDialog()
    T.eq(shown[#shown].extra_text, "Stop timer", "from Home: the picker in the book can stop it")
    shown[#shown].extra_callback(shown[#shown])
    T.eq(marked(app), "Off", "from Home, stopped in the book: marked")
    undos[#undos].undo()
    T.eq(app:getSleepTimerRemaining(), 20 * 60, "from Home, stopped and undone in the book")
    T.eq(marked(app), "30 min", "from Home, stopped and undone in the book: marked")
    row("Off", app).callback()
    minutes(60)
    quiet("from Home, stopped in the book", app)
    startAtHome("30 min", 10)
    app = open(BOOK)
    row("45 min", app).callback()
    minutes(40)
    quiet("from Home, set anew in the book", app)
    ringsOnceIn("from Home, set anew in the book", app)

    -- 13. It stays the timer started on Home: a reload keeps it, and when the book closes it goes back to Home.
    local home_load = 0
    local function closeBook() -- as Fern and stock do: the book closes, then Home starts
        current:onClose()
        T.eq(T.upvalue(App._cancelSleepTimer, "sleep_timer_holder"), nil, "a closed book holds no timer")
        for key, value in pairs(T.upvalue(App._takeUpSleepTimer, "closed_sleep_timer") or {}) do
            T.check(type(value) ~= "table" and type(value) ~= "function", "what waits for Home is plain values: " .. key)
        end
        k.clock = k.clock + home_load * 1000000
        FileManager:showFiles("/books")
        at_home = FileManager.instance.audiobook
        return at_home
    end
    local function runsAtHome(what, label, left)
        T.eq(at_home:getSleepTimerRemaining(), left * 60, what .. ": the time left on Home")
        T.eq(marked(at_home), label, what .. ": marked on Home")
        T.eq(timerRows(at_home, true).mandatory_func(), left .. " min", what .. ": General settings shows the time left")
    end
    local function ringsAtHome(what)
        local stops = at_home.stops
        minutes(120)
        T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, at_home.stops - stops), "signs 1, sleeps 1, stops 1",
            what .. ": at its end on Home, once")
        T.eq(marked(at_home), "Off", what .. ": Off on Home after its end")
        T.eq(timerRows(at_home, true).mandatory_func(), nil, what .. ": General settings shows no time after its end")
        signs, sleeps = 0, 0
    end
    startAtHome("30 min", 10)
    open(BOOK)
    current:reloadDocument(nil, true)
    app = current.audiobook
    handedOver("from Home, then reloaded", app, 20)
    minutes(5)
    local stops = app.stops
    closeBook()
    runsAtHome("from Home, then closed", "30 min", 15)
    T.eq(app:getSleepTimerRemaining(), 0, "from Home, then closed: the book's own has ended")
    minutes(14)
    quiet("from Home, then closed, a minute before its end")
    ringsAtHome("from Home, then closed")
    T.eq(app.stops, stops + 1, "from Home, then closed: the closed book stopped once, as it closed")
    -- Home can stop it and set it anew.
    for _, label in ipairs({ "Off", "15 min" }) do
        startAtHome("30 min", 10)
        open(BOOK)
        closeBook()
        row(label, at_home).callback()
        if label == "Off" then
            minutes(60)
            quiet("from Home, then closed and stopped there")
        else
            minutes(14)
            quiet("from Home, then closed and set anew there")
            ringsAtHome("from Home, then closed and set anew there")
        end
    end
    -- In and out of books as often as the reader likes.
    startAtHome("60 min", 10)
    for left = 45, 30, -5 do
        app = open(left % 2 == 0 and BOOK or OTHER)
        minutes(5)
        T.eq(app:getSleepTimerRemaining(), left * 60, "from Home, in and out of books: the time left in the book")
        closeBook()
        runsAtHome("from Home, in and out of books", "60 min", left)
    end
    ringsAtHome("from Home, in and out of books")
    -- Its time comes while Home loads: once, right after.
    startAtHome("30 min", 10)
    open(BOOK)
    minutes(19.9)
    home_load = 20
    closeBook()
    home_load = 0
    quiet("its time came while Home loaded: not before Home is there")
    local before_end = at_home.stops
    minutes(0.2)
    T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, at_home.stops - before_end), "signs 1, sleeps 1, stops 1",
        "its time came while Home loaded: right after")
    signs, sleeps = 0, 0
    minutes(60)
    quiet("its time came while Home loaded, an hour later")

    -- Exit and a restart close the book too, and no Home follows: nothing is scheduled, so nothing comes in between.
    startAtHome("30 min", 10)
    app = open(BOOK)
    current:onClose()
    T.eq(app._sleep_timer_check, nil, "closed at Exit: nothing is scheduled")
    minutes(60)
    quiet("closed at Exit")
    goHome() -- the next check starts anew; this one has the end that passed
    minutes(0.2)
    signs, sleeps = 0, 0

    -- Another book from the open one, through each of stock's ways: it goes on there and is still Home's.
    function ReaderUI:onShowingReader() self:onClose() end -- all that stock's does for this
    for what, another in pairs({
        ["next book"] = function(path) current:switchDocument(path) end,
        ["a book from a list"] = function(path)
            current:handleEvent("onShowingReader")
            current:onShowingReader()
            ReaderUI.showReaderCoroutine(setmetatable({}, ReaderUI), path)
            k.ui.advance(0)
        end,
    }) do
        what = "from Home, then " .. what
        startAtHome("30 min", 10)
        local first = open(BOOK)
        another(OTHER)
        app = current.audiobook
        T.check(app ~= first, what .. ": another book is open")
        T.eq(app:getSleepTimerRemaining(), 20 * 60, what .. ": the time left")
        T.eq(marked(app), "30 min", what .. ": marked")
        T.eq(first._sleep_timer_check, nil, what .. ": the closed book has nothing scheduled")
        minutes(5)
        closeBook()
        runsAtHome(what .. ", then closed", "30 min", 15)
        ringsAtHome(what .. ", then closed")
        startAtHome("30 min", 10)
        open(BOOK)
        another(OTHER)
        app = current.audiobook
        ringsOnceIn(what, app)
        -- It does not open: Home has the timer.
        startAtHome("30 min", 10)
        open(BOOK)
        cannot_open = true
        another(OTHER)
        cannot_open = false
        at_home = FileManager.instance.audiobook
        runsAtHome(what .. " that does not open", "30 min", 20)
        ringsAtHome(what .. " that does not open")
    end

    -- A timer started in the book ends with it: also one set anew there after Home's, and one undone there.
    for what, act in pairs({
        ["started in the book"] = function(opened) row("45 min", opened).callback() end,
        ["set anew in the book"] = function(opened) opened:_startSleepTimer(20) end,
        ["the same length again"] = function(opened) row("30 min", opened).callback() end,
        ["set anew, stopped and undone in the book"] = function(opened)
            row("45 min", opened).callback()
            opened:_stopSleepTimerWithUndo()
            undos[#undos].undo()
        end,
        ["stopped in the book"] = function(opened) row("Off", opened).callback() end,
        ["stopped in the book, the Undo unused"] = function(opened) opened:_stopSleepTimerWithUndo() end,
    }) do
        if what == "started in the book" then goHome() else startAtHome("30 min", 10) end
        act(open(BOOK))
        closeBook()
        T.eq(marked(at_home), "Off", what .. ", then closed: marked on Home")
        minutes(60)
        quiet(what .. ", then closed")
    end
    -- Undo brings Home's timer back as what it was.
    startAtHome("30 min", 10)
    app = open(BOOK)
    app:_stopSleepTimerWithUndo()
    T.eq(marked(app), "Off", "from Home, stopped in the book")
    undos[#undos].undo()
    closeBook()
    runsAtHome("from Home, stopped and undone, then closed", "30 min", 20)
    ringsAtHome("from Home, stopped and undone, then closed")
    -- The timer keeps nothing of the closed book in memory while it runs on at Home.
    startAtHome("30 min", 10)
    app = open(BOOK)
    local closed_book = setmetatable({ reader = current, plugin = app, document = current.document }, { __mode = "v" })
    closeBook()
    app, current = nil, nil
    -- This test's own records of windows and the stand-ins' logs are no part of the timer.
    for _, list in ipairs({ shown, closed, undos, on_screen, k.ui.refreshes, k.ui.events }) do
        for key in pairs(list) do list[key] = nil end
    end
    collectgarbage(); collectgarbage()
    T.eq(next(closed_book), nil, "the closed book is gone from memory")
    runsAtHome("the closed book is gone from memory", "30 min", 20)
    ringsAtHome("the closed book is gone from memory")

    -- 14. Its time comes while the book loads: it ends once, right after.
    startAtHome("15 min", 14.9)
    load_time = 20
    app = open(BOOK)
    load_time = 0
    T.eq(signs, 0, "its time came while the book loaded: not before the book is there")
    minutes(0.2)
    rang("its time came while the book loaded", app)
    minutes(60)
    quiet("its time came while the book loaded, an hour later")
    -- The loading waits for the reader, as for a password: the timer still ends on time.
    startAtHome("15 min", 10)
    FileManager.instance:handleEvent("onShowingReader")
    minutes(6)
    T.eq(("signs %d, sleeps %d"):format(signs, sleeps), "signs 1, sleeps 1", "its time came while the loading waited")
    signs, sleeps = 0, 0
    app = fromHome(BOOK)
    T.eq(marked(app), "Off", "its time came while the loading waited: the book")
    minutes(60)
    quiet("its time came while the loading waited, an hour later", app)

    -- 15. The book does not open: the timer goes on at Home, in sight, and in the next book that opens.
    local new = ReaderUI.new
    for what, breaks in pairs({
        ["no such book"] = function(on) cannot_open = on end,
        ["a book that breaks while it loads"] = function(on)
            ReaderUI.new = on and function() error("unsupported or invalid document") end or new
        end,
        ["a book that breaks once it is ready"] = function(on) -- it has the timer then, and stock leaves it unclosed
            ReaderUI.new = on and function(...) new(...); error("another plugin's fault") end or new
        end,
    }) do
        startAtHome("30 min", 10)
        local first, before = at_home, homes
        breaks(true)
        open(BOOK)
        breaks(false)
        T.eq(homes, before + 1, what .. ": stock comes back to a new Home")
        at_home = FileManager.instance.audiobook
        T.eq(at_home:getSleepTimerRemaining(), 20 * 60, what .. ": the time left on Home")
        T.eq(marked(at_home), "30 min", what .. ": marked on Home")
        T.eq(first._sleep_timer_check, nil, what .. ": the closed Home has nothing scheduled")
        minutes(5)
        app = open(OTHER)
        handedOver(what .. ", then another book", app, 15)
        ringsOnceIn(what .. ", then another book", app)
        startAtHome("30 min", 10)
        breaks(true)
        open(BOOK)
        breaks(false)
        at_home = FileManager.instance.audiobook
        local stopped = at_home.stops
        minutes(60)
        T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, at_home.stops - stopped), "signs 1, sleeps 1, stops 1",
            what .. ": at its end on Home, once")
        T.eq(marked(at_home), "Off", what .. ": Off on Home after its end")
    end

    -- 16. A caller that opens the book without showReader: stock closes Home after the book is ready.
    startAtHome("30 min", 10)
    app = fromHome(BOOK)
    T.eq(FileManager.instance, nil, "stock closes Home after the book")
    handedOver("Home closes last", app, 20)
    ringsOnceIn("Home closes last", app)

    -- 17. No timer on Home: none in the book.
    for _, stop in ipairs({ false, true }) do
        local what = stop and "stopped on Home" or "never started"
        goHome()
        if stop then row("30 min", at_home).callback(); row("Off", at_home).callback() end
        app = open(BOOK)
        T.eq(marked(app), "Off", what .. ": marked in the book")
        T.eq(chip(), "Sleep", what .. ": a player in the book")
        minutes(60)
        quiet(what, app)
    end

    -- 18. The Kobo sleeps: an end that passes until it wakes is gone. Its clock goes on in deep sleep, the
    -- time that tasks wait for does not, and tasks run before the wake is known.
    local waiting -- the opening waits for the reader, as for a password: no window of Home or of a book is open
    function windows(event)
        if waiting then return end
        if FileManager.instance then FileManager.instance:handleEvent(event) end
        if current and current.document then current:handleEvent(event) end
    end
    local function fallAsleep() k.device:_beforeSuspend() end
    local function deepSleep(seconds)
        clock = clock + seconds
        k.ui.advance(6)
    end
    local function wake() k.device:_afterResume() end
    local function fresh() app, current, waiting = nil, nil, false end
    local places = {
        ["on Home"] = function() startAtHome("30 min", 10); return at_home end,
        ["from Home, in a book"] = function() startAtHome("30 min", 10); return open(BOOK) end,
        ["from Home, back at Home"] = function() startAtHome("30 min", 10); open(BOOK); return closeBook() end,
        ["started in a book"] = function() goHome(); open(BOOK); app = current.audiobook; row("30 min", app).callback(); minutes(10); return app end,
        ["from Home, while a book waits to open"] = function()
            startAtHome("30 min", 10)
            FileManager.instance:handleEvent("onShowingReader")
            waiting = true
            return at_home, function() waiting = false; return fromHome(BOOK) end
        end,
        ["from Home, between two books"] = function()
            startAtHome("30 min", 10)
            open(BOOK)
            current:onClose()
            waiting = true
            return nil, function() waiting = false; return fromHome(OTHER) end
        end,
    }
    local function gone(what, holder)
        T.eq(("signs %d, sleeps %d"):format(signs, sleeps), "signs 0, sleeps 0", what .. ": no sign and no second sleep")
        if not holder then return end
        T.eq(holder:getSleepTimerRemaining(), 0, what .. ": no time left")
        T.eq(marked(holder), "Off", what .. ": marked")
        T.eq(timerRows(holder, true).mandatory_func(), nil, what .. ": General settings shows no time")
    end
    -- What passes from 20 minutes before the end on. All of these leave no timer.
    local sleeps_through = {
        ["an hour asleep"] = function() fallAsleep(); minutes(0.25); deepSleep(3600); wake() end,
        ["its end before the Kobo is in deep sleep"] = function() minutes(19.9); fallAsleep(); minutes(0.25); deepSleep(600); wake() end,
        ["its end in the second of the wake"] = function() fallAsleep(); minutes(0.25); clock = clock + 1185; wake() end,
        ["asleep again right after the wake"] = function()
            fallAsleep(); minutes(0.25); deepSleep(3600); wake()
            fallAsleep(); minutes(0.25); deepSleep(60); wake()
        end,
        ["the sleep cover closed on the sleeping Kobo"] = function() -- stock sends Suspend again, without a wake
            fallAsleep(); minutes(0.25); deepSleep(1300); fallAsleep(); minutes(0.25); deepSleep(60); wake()
        end,
    }
    for place, begin in pairs(places) do
        for how, sleep_through in pairs(sleeps_through) do
            local what = place .. ", " .. how
            fresh()
            local holder, opened = begin()
            local before = holder and holder.stops
            sleep_through()
            gone(what, holder)
            if opened then holder = opened(); before = holder.stops; gone(what .. ", then the book", holder) end
            minutes(60)
            gone(what .. ", an hour later", holder)
            T.eq(holder.stops, before, what .. ": narration is left alone")
        end
        -- An end after the wake comes as ever, once: the Kobo slept for ten of its twenty minutes.
        for how, left in pairs({ ["awake for its end"] = 600, ["its end a second after the wake"] = 1 }) do
            local what = place .. ", " .. how
            fresh()
            local holder, opened = begin()
            fallAsleep()
            minutes(0.25)
            clock = clock + 1185 - left
            wake()
            if holder then
                T.eq(holder:getSleepTimerRemaining(), left, what .. ": the time left at the wake")
                T.eq(marked(holder), "30 min", what .. ": marked at the wake")
            end
            if opened then holder = opened() end
            if left > 60 then minutes(left / 60 - 0.5); quiet(what .. ", before its end") end
            local before = holder.stops
            minutes(60)
            T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, holder.stops - before), "signs 1, sleeps 1, stops 1",
                what .. ": once at its end")
            signs, sleeps = 0, 0
        end
        -- It ended while the Kobo was awake, and the Kobo fell asleep before the check that sees it, every 5 s.
        -- Not between two books: nothing is scheduled there, that timer ended while the Kobo was awake, and such
        -- an end stays as it is.
        if place ~= "from Home, between two books" then
            local what = place .. ", ended awake, asleep right after"
            fresh()
            local holder = begin()
            local before = holder.stops
            minutes(19.95)
            k.clock = k.clock + 3 * 1000000
            fallAsleep()
            minutes(0.25)
            T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, holder.stops - before), "signs 1, sleeps 1, stops 1",
                what .. ": as if awake")
            signs, sleeps = 0, 0
            deepSleep(3600)
            wake()
            minutes(60)
            gone(what .. ", then the wake", holder)
            what = place .. ", ended awake, asleep and woken before the check"
            fresh()
            holder = begin()
            before = holder.stops
            minutes(19.95)
            k.clock = k.clock + 3 * 1000000
            fallAsleep()
            wake()
            minutes(0.25)
            T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, holder.stops - before), "signs 1, sleeps 1, stops 1",
                what .. ": as if awake")
            signs, sleeps = 0, 0
        end
    end
    -- What the wake does with narration is the same as without a timer, and it finds none.
    for _, timed in ipairs({ false, true }) do
        fresh()
        goHome()
        app = open(BOOK)
        if timed then row("15 min", app).callback() end
        local playing, resumed, timer_at_resume = true, 0, nil
        app.media_sync = { isPlaying = function() return playing end, isPaused = function() return not playing end,
            pause = function() playing = false end, media_engine = { releasePausedPulse = noop },
            resume = function() playing, resumed, timer_at_resume = true, resumed + 1, app._sleep_timer_end end }
        fallAsleep(); minutes(0.25); deepSleep(3600); wake()
        minutes(60)
        local what = timed and "narration, its timer gone in sleep" or "narration, no timer"
        T.eq(("resumed %d, stops %d, playing %s"):format(resumed, app.stops, tostring(playing)), "resumed 1, stops 0, playing true", what)
        T.eq(timer_at_resume, nil, what .. ": the timer is gone before narration goes on")
        gone(what, app)
    end
    -- All the timers of this session left one layer around stock's two steps.
    T.eq(T.upvalue(k.device._beforeSuspend, "before_suspend"), stock_steps.before_suspend, "one layer around falling asleep")
    T.eq(T.upvalue(k.device._afterResume, "after_resume"), stock_steps.after_resume, "one layer around the wake")

    -- 19. Android: leaving the app calls the first step, coming back only sends Resume. The app is not asleep:
    -- narration goes on there, so its timers end on time, away and back.
    local android = setmetatable({ isAndroid = function() return true end, _beforeSuspend = stock_steps.before_suspend,
        _afterResume = stock_steps.after_resume }, { __index = k.device })
    local AndroidApp = dofile(T.plugin() .. "/main.lua")
    T.upvalue(AndroidApp._scheduleSleepTimerCheck, "UIManager", UI)
    T.upvalue(AndroidApp.onSuspend, "Device", android)
    app = setmetatable({ _init_ok = true, ui = { document = {} }, stops = 0, getSetting = plugin.getSetting,
        setSetting = plugin.setSetting, stopReadAlong = function(self) self.stops = self.stops + 1 end }, { __index = AndroidApp })
    windows = function(event) app[event](app) end
    for _, what in ipairs({ "Android, its end while the app is away", "Android, a later timer" }) do
        app.stops, signs, sleeps = 0, 0, 0
        app:_startSleepTimer(15)
        if what:find("away") then android:_beforeSuspend(false) end
        minutes(16)
        T.eq(("signs %d, sleeps %d, stops %d"):format(signs, sleeps, app.stops), "signs 1, sleeps 1, stops 1", what)
        T.eq(app:getSleepTimerRemaining(), 0, what .. ": no time left")
        windows("onResume")
        app:_cancelSleepTimer()
    end
end

T.finish()
