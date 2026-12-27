-- run-host:
-- covers: patches/2-fern-settings-save.lua patches/KoboTheme.lua nickelmenu/wifi.py
-- covers: forks/audiobook.koplugin/btnames.lua
-- tier: everyday
-- The settings save (2-fern-settings-save.lua) on KOReader's own LuaSettings, dump, file writer and UIManager
-- task queue, with the real theme settings (KoboTheme.lua). The clock and the storage are stand-ins: the storage
-- keeps what a power cut would leave, so a cut can be tried at every step of a save. A simulation of power loss,
-- not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local patches, stock, tmp = T.repo .. "/patches/", T.stock(), T.folder()
local mods = package.loaded
local noop = function() end
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end

local check, eq = T.check, T.eq
local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": section stopped: " .. tostring(err)) end
end

---- Storage: what is written, and what a power cut leaves --------------------------------

local real = { open = io.open, rename = os.rename, remove = os.remove, dofile = dofile }
local FILE = "/fern/settings.reader.lua"
local OLD, NEW = FILE .. ".old", FILE .. ".new"
local COPY = OLD .. ".new"
local CUT = {}
local disk, wall, steps, cut_at, full, saves = {}, 1000000, 0, nil, false, 0
local capacity -- how many bytes the storage holds in all, when a test limits it
local log = {} -- "paint" and "save", in the order they happen

local function onDisk(path) return path:sub(1, 6) == "/fern/" end
local function used()
    local bytes = 0
    for _, entry in pairs(disk) do bytes = bytes + #entry.data end
    return bytes
end
local function step()
    steps = steps + 1
    if steps == cut_at then error(CUT, 0) end
end

io.open = function(path, mode)
    if not onDisk(path) then return real.open(path, mode) end
    if mode ~= "wb" then
        if not disk[path] then return nil, "No such file" end
        return { read = function() return disk[path].data end, close = function() return true end }
    end
    step()
    -- Opening for writing empties the file that was there.
    local entry = { data = "", kept = "", mtime = wall }
    disk[path] = entry
    return {
        write = function(self, text)
            step()
            local room = full and 10 or capacity and capacity - used() or #text
            if room < #text then
                entry.data = entry.data .. text:sub(1, room)
                entry.kept = entry.data
                return nil, "No space left on device"
            end
            entry.data = entry.data .. text
            entry.kept = entry.data:sub(1, math.floor(#entry.data / 2))
            return self
        end,
        flush = function() return true end,
        sync = function() step(); entry.kept = entry.data; return true end,
        close = function() return true end,
    }
end
os.rename = function(from, to)
    if not onDisk(from) then return real.rename(from, to) end
    step()
    if not disk[from] then return nil, "No such file" end
    disk[to], disk[from] = disk[from], nil
    if to == FILE then
        saves = saves + 1
        table.insert(log, "save")
    end
    return true
end
os.remove = function(path)
    if not onDisk(path) then return real.remove(path) end
    if not disk[path] then return nil, "No such file" end
    step()
    disk[path] = nil
    return true
end
dofile = function(path) -- luacheck: ignore
    if not onDisk(path) then return real.dofile(path) end
    assert(disk[path], "cannot open " .. path)
    return assert(loadstring(disk[path].data, "=" .. path))()
end
os.time = function() return wall end

local function powerCut()
    for _, entry in pairs(disk) do entry.data = entry.kept end
    cut_at, full = nil, false
end
local function put(path, text, age)
    disk[path] = text and { data = text, kept = text, mtime = wall - (age or 0) } or nil
end

---- KOReader: its own settings, serializer, writer and task queue --------------------------

local function read(path)
    local file = assert(real.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end
local function cutOut(text, from, to, what)
    local first = assert(text:find(from, 1, true), what .. " moved")
    return text:sub(first, assert(text:find(to, first, true), what .. " changed") - 1)
end

local ffiUtil = {
    template = function(text) return text end,
    fsyncOpenedFile = function(file)
        if type(file) == "table" then return file.sync() end
        return file:flush()
    end,
    fsyncDirectory = function() return true end,
}
assert(loadstring("local util = ...\n" .. cutOut(read(stock .. "/ffi/util.lua"),
    "local function __genOrderedIndex(t)", "--[[--\nThe util.template function", "orderedPairs")))(ffiUtil)
mods["ffi/util"] = ffiUtil
local util = {}
assert(loadstring("local util, ffiUtil = ...\n" .. cutOut(read(stock .. "/frontend/util.lua"),
    "function util.writeToFile(", "--[[--\nReplaces invalid UTF-8", "writeToFile")))(util, ffiUtil)
mods.util = util

local lfs = { attributes = function(path, name)
    if onDisk(path) then
        local entry = disk[path]
        if not entry then return nil end
        return name == "mode" and "file" or entry.mtime
    end
    local file = real.open(path, "rb")
    if not file then return nil end
    file:close()
    return name == "mode" and "file" or 0
end }
mods["libs/libkoreader-lfs"] = lfs
local warnings = 0
mods.logger = { dbg = noop, info = noop, warn = function() warnings = warnings + 1 end, err = noop }
mods.gettext = setmetatable({}, { __call = function(_, text) return text end })
mods.dbg = { guard = noop, is_on = false, v = noop }
mods["ui/event"] = { new = function(_, name) return { handler = "on" .. name } end }
mods["ui/geometry"] = { new = function(_, region) return region end }
local clock = 100e6
mods["ui/time"] = {
    now = function() clock = clock + 1; return clock end,
    s = function(seconds) return math.floor(seconds * 1e6) end,
    to_s = function(value) return value / 1e6 end,
}
local LuaSettings = require("luasettings")
local dump = require("dump")

local Device, UIManager, Theme
local stock_only = false

-- Fern starts: the settings are read from storage, then the user patches load.
local function boot()
    local size = function() return 100 end
    local screen = { beforePaint = noop, afterPaint = noop, refreshPartial = noop, refreshFull = noop,
        getWidth = size, getHeight = size }
    Device = { screen = screen, input = {}, _UIManagerReady = noop, screen_saver_mode = false }
    mods.device = Device
    G_reader_settings = LuaSettings:open(FILE) -- luacheck: ignore
    mods["ui/uimanager"], mods["apps/reader/readerui"] = nil, nil
    UIManager = require("ui/uimanager")
    if not stock_only then real.dofile(patches .. "2-fern-settings-save.lua") end
    steps, saves, warnings, log = 0, 0, 0, {}
end

-- The main loop, as UIManager:handleInput has it: due tasks, then a repaint, and again while a
-- task added another one. Touches come after it.
local function loop()
    repeat
        UIManager:_checkTasks()
        UIManager:_repaint()
    until not UIManager._task_queue_dirty
end
local function pass(seconds)
    for _ = 1, math.floor(seconds * 10 + 0.5) do
        clock, wall = clock + 100000, wall + 0.1
        loop()
    end
end
-- Something asks to be drawn, as a page turn does.
local function draw() table.insert(UIManager._refresh_func_stack, function() table.insert(log, "paint") end) end
local function touch() UIManager.event_hook:execute("InputEvent") end
local function timers() return #UIManager._task_queue end
local function stored() return LuaSettings:open(FILE).data end
local function text(data) return "-- " .. FILE .. "\nreturn " .. dump(data, nil, true) .. "\n" end
local function fresh(data, age)
    disk = {}
    put(FILE, text(data or { language = "en" }), age or 0)
    boot()
end

---- A change is on storage soon ------------------------------------------------------------

section("a theme change survives a crash", function()
    for _, place in ipairs{ "Home", "book" } do
        fresh()
        if place == "book" then
            mods["apps/reader/readerui"] = { instance = { view = { state = { page = 12 } } } }
        end
        Theme = real.dofile(patches .. "KoboTheme.lua")
        touch()
        check(Theme.set("palette", "rose"), place .. ": palette changed")
        local key
        for name, value in pairs(G_reader_settings.data) do if value == "rose" then key = name end end
        assert(key, "the palette is not in the global settings")
        eq(stored()[key], nil, place .. ": nothing is written at the tap")
        pass(2)
        eq(saves, 0, place .. ": nothing is written before the quiet time")
        pass(2)
        powerCut() -- no Exit, no flush
        eq(stored()[key], "rose", place .. ": palette after a crash")
        eq(saves, 1, place .. ": saves")
        eq(timers(), 0, place .. ": timers left")
    end
end)

section("every way to change a setting", function()
    fresh({ gone = 1, list = { a = 1 }, flag = true })
    G_reader_settings:delSetting("gone")
    pass(4)
    eq(stored().gone, nil, "a deleted setting")
    G_reader_settings:flipNilOrTrue("flag")
    pass(4)
    eq(stored().flag, false, "a flipped setting")
    G_reader_settings:saveSetting("flag", false)
    pass(4)
    eq(saves, 2, "saves after storing the same value again")
    -- The reading footer and Storyteller Sync keep a table from the settings and change it in place.
    local list = G_reader_settings:readSetting("list")
    touch()
    list.a = 2
    pass(4)
    eq(stored().list.a, 2, "a table changed in place")
    G_reader_settings:child("list"):saveSetting("a", 3)
    pass(4)
    eq(stored().list.a, 3, "a child setting")
    eq(stored().flag, false, "the rest of the file after a child setting")
    G_reader_settings:reset({ only = "this" })
    pass(4)
    eq(stored().only, "this", "settings replaced as a whole")
    eq(saves, 5, "saves")
end)

section("how many saves", function()
    fresh()
    for i = 1, 10 do
        touch()
        G_reader_settings:saveSetting("level", i)
        pass(0.3)
    end
    eq(timers(), 1, "timers during ten quick changes")
    pass(20)
    eq(saves, 1, "saves for ten quick changes")
    eq(stored().level, 10, "last of ten quick changes")

    for _ = 1, 100 do touch(); pass(0.5) end
    pass(20)
    eq(saves, 1, "saves for touches without a change")
    G_reader_settings:saveSetting("level", 11)
    pass(1)
    G_reader_settings:saveSetting("level", 10)
    pass(20)
    eq(saves, 1, "saves for a change taken back")
    eq(timers(), 0, "timers while nothing changes")

    local first_save
    for i = 1, 60 do
        touch()
        G_reader_settings:saveSetting("level", 100 + i)
        pass(1)
        if saves > 1 and not first_save then first_save = i end
    end
    check(first_save and first_save <= 14, "a long series is saved in between, first after " .. tostring(first_save))
    check(saves >= 5 and saves <= 7, "saves during a minute of changes: " .. saves - 1)
    pass(5)
    eq(stored().level, 160, "last change of the long series")
end)

-- The reported crash: a reader set up Fern for a while, and nothing had been saved.
section("a crash in the middle of a setup session", function()
    local longest = 15
    for _, turning in ipairs{ false, true } do
        for crash = 5, 90, 5 do
            fresh()
            local state = { page = 1 }
            mods["apps/reader/readerui"] = { instance = { view = { state = state } } }
            for second = 1, crash do
                touch()
                G_reader_settings:saveSetting("choice" .. second, second)
                if turning then state.page = state.page + 1 end
                pass(1)
            end
            powerCut()
            boot() -- the next start
            local kept = 0
            while G_reader_settings:has("choice" .. kept + 1) do kept = kept + 1 end
            check(crash - kept <= longest, ("crash after %d s%s: the last %d s are gone, more than %d"):format(
                crash, turning and " of changes and page turns" or "", crash - kept, longest))
        end
    end
end)

---- Never in a page turn ---------------------------------------------------------------------

section("page turns", function()
    fresh()
    local state = { page = 1 }
    mods["apps/reader/readerui"] = { instance = { view = { state = state } } }
    G_reader_settings:saveSetting("a", 1)
    pass(2.8)
    state.page = 2 -- narration turns the page as the save comes due
    pass(0.5)
    eq(saves, 0, "a save right after a page turn")
    pass(1)
    eq(saves, 1, "the save once the page is there")

    -- A task that ran just before the save asked for a drawing: that goes first.
    G_reader_settings:saveSetting("a", 2)
    UIManager:scheduleIn(2.95, function() table.insert(UIManager._refresh_func_stack, noop) end)
    pass(3.4)
    eq(saves, 1, "a save ahead of a pending drawing")
    pass(1)
    eq(saves, 2, "the save after the drawing")

    -- Turning quickly without a stop: the save looks for a gap, but not without end.
    G_reader_settings:saveSetting("a", 3)
    local function turn(times)
        for _ = 1, times do
            touch()
            state.page = state.page + 1
            pass(0.5)
        end
    end
    turn(28)
    eq(saves, 2, "saves while pages turn quickly")
    turn(3)
    eq(saves, 3, "the save after the longest wait")
    eq(stored().a, 3, "setting changed before the page turns")
    pass(20)
    eq(saves, 3, "saves once the pages stop")

    -- A window under a full-screen one stays in UIManager's _dirty list: it must not block saves.
    local covered = { paintTo = noop }
    UIManager._window_stack = { { widget = covered }, { widget = { covers_fullscreen = true } } }
    UIManager._dirty[covered] = true
    G_reader_settings:saveSetting("a", 4)
    pass(4)
    eq(stored().a, 4, "a save with a covered window waiting to be drawn")
end)

-- The longest wait ends with a repaint waiting: the repaint goes first, the save right after it.
section("a repaint waiting at the longest wait", function()
    local function start(state)
        fresh()
        mods["apps/reader/readerui"] = { instance = { view = { state = state } } }
        G_reader_settings:saveSetting("a", 1)
    end
    -- Whether anything waited to be drawn when the save began, and how long it took to come.
    local function untilSaved(each)
        local ahead
        local rename = os.rename
        os.rename = function(from, to) -- luacheck: ignore
            if to == FILE then
                ahead = next(UIManager._refresh_func_stack) ~= nil or next(UIManager._dirty) ~= nil
            end
            return rename(from, to)
        end
        local seconds = 0
        while saves == 0 and seconds < 30 do
            each()
            pass(0.1)
            seconds = seconds + 0.1
        end
        os.rename = rename -- luacheck: ignore
        return ahead, seconds
    end

    -- A page turn before every single pass, without end.
    local state = { page = 1 }
    start(state)
    local ahead, seconds = untilSaved(function()
        touch()
        state.page = state.page + 1
        log = {}
        draw()
    end)
    eq(ahead, false, "page turns: a repaint waits while the save is written")
    eq(table.concat(log, " "), "paint save", "page turns: order in the pass of the save")
    check(seconds > 14 and seconds < 15.2, "page turns: saved after " .. seconds .. " s")

    -- A visible window waits to be drawn, without a refresh of its own.
    start({ page = 1 })
    local window = { paintTo = function() table.insert(log, "paint") end }
    UIManager._window_stack = { { widget = window } }
    ahead, seconds = untilSaved(function()
        touch()
        log = {}
        UIManager._dirty[window] = true
    end)
    eq(ahead, false, "a window: it waits to be drawn while the save is written")
    eq(table.concat(log, " "), "paint save", "a window: order in the pass of the save")
    check(seconds < 15.2, "a window: saved after " .. seconds .. " s")

    -- Two tasks of one pass draw, one on each side of the save: they stay one repaint.
    start({ page = 1 })
    ahead = untilSaved(function()
        touch()
        log = {}
        UIManager:schedule(clock, draw)
        UIManager:schedule(clock + 100000, draw)
    end)
    eq(ahead, false, "two drawings: one waits while the save is written")
    eq(table.concat(log, " "), "paint paint save", "two drawings: order in the pass of the save")

    -- A task that asks for another drawing in every round of the loop, ahead of the save.
    start({ page = 1 })
    local rounds, at_save
    ahead, seconds = untilSaved(function()
        rounds = 0
        local function again()
            if saves > 0 and not at_save then at_save = rounds end
            rounds = rounds + 1
            draw()
            if rounds < 20 then UIManager:nextTick(again) end
        end
        UIManager:nextTick(again)
        touch()
    end)
    eq(ahead, false, "endless drawing: a repaint waits while the save is written")
    check(at_save and at_save <= 3, "endless drawing: rounds before the save: " .. tostring(at_save))
    check(seconds < 15.2, "endless drawing: saved after " .. seconds .. " s")
end)

---- A timer that is gone, or late ----------------------------------------------------------------

section("a lost timer", function()
    -- The queue is dropped, and the next change comes while the lost timer would still be running.
    fresh()
    G_reader_settings:saveSetting("a", 1)
    pass(1)
    UIManager._task_queue = {}
    pass(0.5)
    G_reader_settings:saveSetting("a", 2)
    eq(timers(), 1, "timers after a change with the queue dropped")
    pass(3.2)
    eq(stored().a, 2, "a change right after the queue was dropped")
    eq(saves, 1, "its saves")

    -- Dropped again and again: the wait still counts from the first unsaved change.
    fresh()
    local seconds = 0
    while saves == 0 and seconds < 40 do
        G_reader_settings:saveSetting("a", seconds)
        UIManager._task_queue = {}
        touch()
        pass(1)
        seconds = seconds + 1
    end
    check(seconds <= 15, "a queue dropped every second: saved after " .. seconds .. " s")
end)

section("late timers", function()
    -- Work that blocks for five seconds and then changes a setting, over and over.
    fresh()
    local seconds = 0
    while saves == 0 and seconds < 60 do
        clock, wall, seconds = clock + 5e6, wall + 5, seconds + 5
        G_reader_settings:saveSetting("a", seconds)
        eq(timers(), 1, "timers after " .. seconds .. " s of blocking work")
        loop()
    end
    -- The first change came after five seconds, and the save can only run between two blocks.
    check(seconds - 5 <= 15, "blocking work: saved " .. seconds - 5 .. " s after the first change")
end)

section("the position sheet's hook on scheduleIn", function()
    -- 2-fern-reading-sync.lua hands UIManager a wrapped task in place of the one it was given.
    fresh()
    local schedule, wrapped = UIManager.scheduleIn, 0
    function UIManager:scheduleIn(delay, action, ...)
        wrapped = wrapped + 1
        return schedule(self, delay, function(...) return action(...) end, ...)
    end
    G_reader_settings:saveSetting("a", 1)
    touch()
    touch()
    eq(timers(), 1, "timers")
    G_reader_settings:flush()
    eq(timers(), 0, "timers after a stock save")
    eq(wrapped, 0, "tasks taken by the hook")
end)

---- Sleep, Exit, restart, USB storage ----------------------------------------------------------

section("stock saves", function()
    -- Sleep: KOReader shows the Sleep screen, flushes, then tells everyone.
    fresh()
    G_reader_settings:saveSetting("a", 1)
    eq(timers(), 1, "timer before sleep")
    Device.screen_saver_mode = true
    G_reader_settings:flush()
    eq(stored().a, 1, "setting at sleep")
    eq(saves, 1, "saves at sleep")
    eq(timers(), 0, "timers left at sleep")
    G_reader_settings:saveSetting("b", 1)
    touch()
    eq(timers(), 0, "timers from a change while asleep")
    pass(30)
    eq(saves, 1, "saves while asleep")
    Device.screen_saver_mode = false
    pass(30)
    eq(timers() + saves, 1, "work at wake")
    touch()
    pass(4)
    eq(stored().b, 1, "a change made while asleep, after the first touch")

    -- Asleep before the timer fires, without a flush.
    G_reader_settings:saveSetting("b", 2)
    Device.screen_saver_mode = true
    pass(10)
    eq(saves, 2, "a timer that finds the Kobo asleep")
    eq(timers(), 0, "timers after it")

    -- Exit, restart and USB storage: a flush, then the queue is dropped, then close().
    fresh()
    G_reader_settings:saveSetting("a", 1)
    G_reader_settings:flush()
    UIManager._gated_quit = noop
    UIManager:quit(86)
    G_reader_settings:saveSetting("closed_rotation_mode", 1)
    G_reader_settings:close()
    eq(stored().closed_rotation_mode, 1, "setting changed by Exit itself")
    eq(timers(), 0, "timers left at Exit")

    -- Startup questions drop the queue too, and Fern goes on.
    fresh()
    G_reader_settings:saveSetting("a", 1)
    UIManager._task_queue = {}
    pass(5)
    G_reader_settings:saveSetting("a", 2)
    pass(4)
    eq(stored().a, 2, "a change after the queue was dropped")

    -- An unchanged file is written again, as stock does, and byte for byte the same.
    local data = { s = 'a "b"\n', n = 1.5, t = { 1, 2, { x = false } }, [3] = true }
    fresh(data, 100)
    G_reader_settings:flush()
    eq(saves, 1, "a flush without a change still writes")
    eq(disk[FILE].data, text(data), "file format")
    stock_only = true
    fresh(data, 100)
    G_reader_settings:flush()
    local by_stock = disk[FILE].data
    stock_only = false
    eq(by_stock, text(data), "file format of the stock writer")
end)

section("a save that changes nothing", function()
    local function saved()
        fresh({ language = "en", list = { 1, 2 } }, 100)
        G_reader_settings:saveSetting("a", 1)
        G_reader_settings:flush()
        saves, steps = 0, 0
    end
    local function again(what, wanted)
        G_reader_settings:flush()
        eq(saves, wanted, what .. ": saves")
        eq(disk[FILE].data, text(G_reader_settings.data), what .. ": the file")
        powerCut()
        eq(stored().a, G_reader_settings.data.a, what .. ": after a cut")
    end
    saved()
    touch()
    wall = wall + 100
    again("nothing changed", 0)
    eq(steps, 0, "nothing changed: storage is left alone")
    eq(timers(), 0, "nothing changed: the timer goes, as after any save")
    G_reader_settings:saveSetting("a", 1)
    again("the same value set again", 0)
    G_reader_settings:saveSetting("a", 2)
    again("another value", 1)
    G_reader_settings.data.list[2] = 3
    again("a change inside a table", 2)
    G_reader_settings:delSetting("list")
    again("a setting less", 3)
    -- Somebody replaced the file: same size, same time.
    saved()
    local entry = disk[FILE]
    local other = entry.data:gsub('"en"', '"es"')
    disk[FILE] = { data = other, kept = other, mtime = entry.mtime }
    again("a replaced file", 1)
    saved()
    disk[FILE] = nil
    again("a removed file", 1)
    saved()
    disk[FILE].data = disk[FILE].data:sub(1, 20)
    again("a damaged file", 1)
    -- A failed save: the file still holds the one before it.
    saved()
    local names = real.dofile(T.plugin() .. "/btnames.lua")
    full = true
    eq(names.set("A", "Guest", "Speaker"), nil, "full disk reports an unsaved nickname")
    eq(names.nickname("A"), nil, "failed nickname did not leak into memory")
    G_reader_settings:saveSetting("a", 2)
    G_reader_settings:flush()
    full = false
    eq(stored().a, 1, "a full disk keeps the last file")
    again("after a failed save", 1)
end)

---- A cut at every step -------------------------------------------------------------------------

-- The reader turned Wi-Fi off. The launcher (nickelmenu/wifi.py, kept_off) looks for that line in
-- the settings file alone, never in the backup, and turns Wi-Fi on without it.
local function is(data, value)
    return data.value == value and data.language == "en" and data.fern_wifi_user_off == true
end
local whole = function(value) return text({ fern_wifi_user_off = true, language = "en", value = value }) end
local function keptOff()
    local entry = disk[FILE]
    return entry ~= nil and ("\n" .. entry.data):find('\n[ \t]*%["fern_wifi_user_off"%] = true,[ \t]*\n') ~= nil
end
-- `true` marks the states whose settings file is complete: from there on it must always be.
local states = {
    { "a good file and backup", function() put(FILE, whole(1), 100); put(OLD, whole(0), 200) end, true },
    { "a file saved a moment ago", function() put(FILE, whole(1), 5); put(OLD, whole(0), 200) end, true },
    { "a file without a backup", function() put(FILE, whole(1), 100) end, true },
    { "a file cut halfway, a good backup", function() put(FILE, whole(9):sub(1, 40), 100); put(OLD, whole(1), 200) end },
    { "an emptied file, a good backup", function() put(FILE, "", 100); put(OLD, whole(1), 200) end },
    { "only a backup", function() put(OLD, whole(1), 100) end },
    { "leftovers of a cut save", function()
        put(FILE, whole(1), 100); put(OLD, whole(0), 200); put(NEW, "-- cut", 100); put(COPY, "-- cut", 100)
    end, true },
    { "room for one more copy", function() put(FILE, whole(1), 100); put(OLD, whole(0), 200); capacity = 3 * #whole(1) end, true },
    { "room for one more copy, no backup", function() put(FILE, whole(1), 100); capacity = 2 * #whole(1) end, true },
}

-- Cut save number one at each of its steps, start again, and cut the next save at each of its
-- steps too. Returns how many of those starts found neither the last good settings nor newer ones,
-- how many cuts left no complete settings file, and how many damaged a good backup.
local function lost()
    local bad, tried, gone, spoiled = 0, 0, 0, 0
    local function look(complete, backup)
        if complete then
            local data = disk[FILE] and disk[FILE].data
            local good = data == whole(1) or data == whole(2) or data == whole(3)
            if not good or not keptOff() then gone = gone + 1 end
        end
        local old = disk[OLD] and disk[OLD].data
        if backup and old ~= whole(0) and old ~= whole(1) and old ~= whole(2) then spoiled = spoiled + 1 end
    end
    local function save(value, at)
        G_reader_settings:saveSetting("value", value)
        steps, cut_at = 0, at
        local ok, err = pcall(G_reader_settings.flush, G_reader_settings)
        if not ok and err ~= CUT then error(err, 0) end
        powerCut()
        return ok
    end
    for _, state in ipairs(states) do
        for at = 1, 20 do
            local whole_save
            for again = 1, 20 do
                disk, capacity = {}, nil
                state[2]()
                boot()
                assert(is(G_reader_settings.data, 1), state[1] .. ": the start state does not load")
                local backup = disk[OLD] ~= nil
                whole_save = save(2, at)
                look(state[3], backup)
                wall = wall + 100
                boot()
                tried = tried + 1
                local value = G_reader_settings.data.value
                if not is(G_reader_settings.data, 1) and not is(G_reader_settings.data, 2) then
                    bad = bad + 1
                    break
                end
                local finished = save(3, again)
                look(state[3] or whole_save, backup)
                boot()
                if not is(G_reader_settings.data, value) and not is(G_reader_settings.data, 3) then bad = bad + 1 end
                if finished then break end
            end
            if whole_save then break end
        end
    end
    capacity = nil
    return bad, tried, gone, spoiled
end

section("a cut never loses the settings", function()
    local launcher = read(patches .. "../nickelmenu/wifi.py")
    check(launcher:find([[rb'^[ \t]*\["fern_wifi_user_off"\] = true,[ \t]*$', re.M)]], 1, true), "the launcher's test changed")
    stock_only = true
    local bad, tried, gone, spoiled = lost()
    check(bad > 0 and gone > 0, "the stand-in storage shows the stock faults")
    stock_only = false
    bad, tried, gone, spoiled = lost()
    check(tried > 100, "cuts tried: " .. tried)
    eq(bad, 0, "starts without good settings, of " .. tried)
    eq(gone, 0, "cuts that leave no complete settings file for the launcher")
    eq(spoiled, 0, "cuts that damage a good backup")
end)

section("a backup that cannot be written", function()
    disk = {}
    put(FILE, whole(1), 100)
    put(OLD, whole(0), 200)
    boot()
    local rename = os.rename
    os.rename = function(from, to) -- luacheck: ignore
        if to == OLD then return nil, "Input/output error" end
        return rename(from, to)
    end
    G_reader_settings:saveSetting("value", 2)
    pass(4)
    os.rename = rename -- luacheck: ignore
    eq(disk[FILE].data, whole(2), "the settings are saved")
    eq(disk[OLD].data, whole(0), "the older backup stays")
    check(not disk[NEW] and not disk[COPY], "nothing is left beside them")
end)

-- Storage almost full: the settings get the room before their backup does.
section("room for one more copy only", function()
    local function start(backup, by_stock)
        disk, capacity = {}, nil
        put(FILE, whole(1), 100)
        put(OLD, backup, 200)
        capacity = used() + #whole(2)
        stock_only = by_stock or false
        boot()
        stock_only = false
        G_reader_settings:saveSetting("value", 2)
    end
    start(nil, true)
    G_reader_settings:flush()
    eq(disk[FILE].data, whole(2), "the stock writer saves")

    for name, backup in pairs{ ["no backup"] = false, ["an older backup"] = whole(0) } do
        start(backup or nil)
        pass(4)
        eq(disk[FILE].data, whole(2), name .. ": the settings are saved")
        eq(disk[OLD] and disk[OLD].data, backup or nil, name .. ": the backup stays as it was")
        check(not disk[NEW] and not disk[COPY], name .. ": nothing is left beside them")
        eq(warnings, 0, name .. ": lines in the log")

        -- The copy that a power cut left halfway has taken the room: the next save gets it back.
        start(backup or nil)
        put(COPY, whole(1), 100)
        eq(used(), capacity, name .. ": the leftover copy fills the storage")
        pass(4)
        eq(disk[FILE].data, whole(2), name .. ", a leftover copy: the settings are saved")
        check(not disk[NEW] and not disk[COPY], name .. ", a leftover copy: nothing is left beside them")
    end

    -- With room for both, the backup is made.
    start()
    capacity = capacity + #whole(1)
    pass(4)
    eq(disk[FILE].data, whole(2), "room for two copies: the settings are saved")
    eq(disk[OLD] and disk[OLD].data, whole(1), "room for two copies: the backup")
    capacity = nil
end)

section("a damaged file never replaces the backup", function()
    disk = {}
    put(FILE, whole(9):sub(1, 40), 100)
    put(OLD, whole(1), 200)
    boot()
    G_reader_settings:saveSetting("value", 2)
    pass(4)
    eq(disk[FILE].data, whole(2), "the new file")
    eq(disk[OLD].data, whole(1), "the good backup")
    wall = wall + 100
    G_reader_settings:saveSetting("value", 3)
    pass(4)
    eq(disk[OLD].data, whole(2), "the backup moves on to the next good file")
    check(not disk[NEW] and not disk[COPY], "nothing is left beside the settings file")
end)

---- Saves that fail, values that cannot be saved ---------------------------------------------------

section("a full disk", function()
    fresh({ fern_wifi_user_off = true, language = "en", value = 1 }, 100)
    put(OLD, whole(0), 200)
    full = true
    G_reader_settings:saveSetting("value", 2)
    pass(4)
    eq(disk[FILE].data, whole(1), "the last good file")
    eq(disk[OLD].data, whole(0), "its backup")
    check(not disk[NEW] and not disk[COPY], "the unfinished file is removed")
    eq(warnings, 1, "one line in the log")
    eq(timers(), 0, "no tries on their own")
    for _ = 1, 10 do touch(); pass(4) end
    eq(warnings, 1, "tries within a minute")
    full = false
    pass(30)
    touch()
    pass(4)
    eq(stored().value, 2, "the change once there is room")
end)

section("values the file cannot hold", function()
    fresh({ language = "en" })
    local loop = { name = "loop" }
    loop.itself = loop
    for key, value in pairs{ call = noop, low = -math.huge, none = 0 / 0, loop = loop, good = { 1, 2 } } do
        G_reader_settings:saveSetting(key, value)
    end
    pass(4)
    local data = stored()
    eq(data.language, "en", "the settings still read")
    eq(data.good and data.good[2], 2, "the other values")
    eq(data.loop and data.loop.name, "loop", "a table that contains itself")
    eq(data.call or data.low or data.none, nil, "values that cannot be saved")
    touch()
    pass(20)
    eq(saves, 1, "saves because of them")
end)

---- Only the global settings, and only a KOReader it knows ------------------------------------------

section("other files", function()
    fresh()
    local other = LuaSettings:open("/fern/other.lua")
    other:saveSetting("a", 1)
    eq(timers(), 0, "timers from another settings file")
    eq(other.flush, LuaSettings.flush, "the save of another settings file")
    pass(20)
    eq(disk["/fern/other.lua"], nil, "another settings file is not saved for it")
end)

section("an unknown KOReader", function()
    disk = {}
    put(FILE, whole(1), 0)
    local sync = ffiUtil.fsyncDirectory
    ffiUtil.fsyncDirectory = nil
    boot()
    ffiUtil.fsyncDirectory = sync
    eq(G_reader_settings.flush, LuaSettings.flush, "flush")
    eq(G_reader_settings.saveSetting, LuaSettings.saveSetting, "saveSetting")
    eq(rawget(UIManager.event_hook, "InputEvent"), nil, "input hook")
end)

section("real files", function()
    FILE = tmp .. "/settings.reader.lua"
    boot()
    for value = 1, 2 do
        G_reader_settings:saveSetting("value", value)
        pass(4)
        eq(real.dofile(FILE).value, value, "the file")
    end
    eq(real.dofile(FILE .. ".old").value, 1, "the backup")
    check(not real.open(FILE .. ".new") and not real.open(FILE .. ".old.new"), "nothing is left beside them")
end)

T.finish()
