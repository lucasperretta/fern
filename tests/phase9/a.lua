-- run-host:
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua
-- covers: forks/audiobook.koplugin/ferntimer.lua forks/audiobook.koplugin/audiobookplayer.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: patches/2-fern-read-timer.lua patches/FernWindow.lua patches/FernNumber.lua
-- covers: forks/audiobook.koplugin/miniicon.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- The Sleep timer window, the Playlist window and Reading timer's windows, each above the code that
-- keeps the timer or the tracks: the plugin's own main.lua and mediasync.lua, and stock's plugin.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
T.use("widgets")
local check, eq, UI = T.check, T.eq, k.ui.manager
local real_time, noop = os.time, function() end
local BASE = real_time{ year = 2026, month = 12, day = 26, hour = 15, min = 20, sec = 0 }
local STARTED = k.clock
os.time = function(t) return t and real_time(t) or BASE + math.floor((k.clock - STARTED) / 1000000) end
T.module("audiobook_gettext", function(s) return s end)
T.patch("KoboTheme").tintedIcon = function(file)
    return { file = file, getSize = noop, paintTo = noop, free = noop }
end
local W, N = T.patch("FernWindow"), T.patch("FernNumber")
G_reader_settings:saveSetting("twelve_hour_clock", true)

-- Every text a window draws, so a test reads what the reader reads.
local function texts(win)
    local list = {}
    for _, item in ipairs(win.items) do
        if item.widget and item.widget.text then list[#list + 1] = item.widget.text end
    end
    return "|" .. table.concat(list, "|") .. "|"
end
local function says(win, text, message)
    check(texts(win):find("|" .. text .. "|", 1, true), (message or "") .. ": “" .. text .. "” in " .. texts(win))
end
local function on(win, id)
    local c = assert(win:control(id), "no control " .. id)
    return c.enabled ~= false and (type(c.enabled) ~= "function" or c.enabled())
end
local function top() return UI:getTopmostVisibleWidget() end

-- ── The plugin's own timer ──────────────────────────────────────────────
local App = dofile(T.plugin() .. "/main.lua")
T.upvalue(App._showSleepTimerDialog, "UIManager", UI)
T.upvalue(App._stopSleepTimerWithUndo, "T", require("ffi/util").template)
T.upvalue(App.onSuspend, "Device", k.device)
k.device._beforeSuspend, k.device._afterResume = noop, noop
local undo
package.loaded.kobo_undo = { show = function(spec) undo = spec end }
local signs = 0
package.loaded.kobo_status_sign = { show = function() signs = signs + 1 end }
local store = {}
local function newPlugin(document)
    local ui = { document = document, handleEvent = noop, paintTo = noop }
    UI:show(ui)
    return setmetatable({ ui = ui, _init_ok = true, stops = 0,
        getSetting = function(_, key, default) if store[key] == nil then return default end return store[key] end,
        setSetting = function(_, key, value) store[key] = value end,
        stopReadAlong = function(self) self.stops = self.stops + 1 end }, { __index = App })
end
local Timer = dofile(T.plugin() .. "/ferntimer.lua")
local app = newPlugin({ file = "/books/one.epub" })
local function minutesLeft() return app:getSleepTimerRemaining() / 60 end

-- 1. The lengths: six at a tap, 5 minutes a step, and nothing starts before Start timer.
local redraws = 0
local options = { after = function() redraws = redraws + 1 end, above = 1500 }
local win = Timer.show(app, options)
eq(top(), win)
eq(win.dimen.w, 1072)
says(win, "Sleep timer", "title")
says(win, "15 min", "the first time")
says(win, "Narration pauses at 3:35 PM", "before the start")
check(not win:control("close"), "Cancel takes the place of the ×")
for _, case in ipairs({ { 15, "15 min", 3, 35 }, { 30, "30 min", 3, 50 }, { 45, "45 min", 4, 5 },
        { 60, "1 h", 4, 20 }, { 120, "2 h", 5, 20 }, { 180, "3 h", 6, 20 } }) do
    win:activate("preset:" .. case[1])
    says(win, ("Narration pauses at %d:%02d PM"):format(case[3], case[4]), case[2])
    check(select(2, texts(win):gsub("|" .. case[2] .. "|", "")) >= 1, case[2] .. " is the number")
end
eq(app:getSleepTimerRemaining(), 0, "choosing a length starts nothing")
win:activate("plus")
says(win, "3 h 5 min", "one step more")
win:activate("cancel")
check(win.closed and app:getSleepTimerRemaining() == 0 and redraws == 0, "Cancel starts nothing")
eq(store.sleep_timer_last_minutes, nil, "Cancel remembers nothing")
eq(#k.ui.manager._task_queue, 0, "a closed window leaves nothing scheduled")

for length, seconds in pairs({ [15] = 900, [30] = 1800, [45] = 2700, [60] = 3600, [120] = 7200, [180] = 10800 }) do
    win = Timer.show(app, options)
    win:activate("preset:" .. length)
    win:activate("primary")
    eq(app:getSleepTimerRemaining(), seconds, length .. " minutes, in seconds")
    eq(app._sleep_timer_minutes, length, "the row General settings marks")
    app:_cancelSleepTimer()
end
eq(redraws, 6, "each start redraws the row")

-- 2. The limits, and a remembered length off the 5-minute grid.
for _, case in ipairs({ { 1, 5 }, { 7, 5 }, { 13, 15 }, { 500, 235 }, { "broken", 15 } }) do
    store.sleep_timer_last_minutes = case[1]
    win = Timer.show(app, options)
    says(win, Timer.length(case[2]), "opens at the length set last, " .. tostring(case[1]))
    eq(on(win, "minus"), case[2] > 5, "− at " .. case[2])
    eq(on(win, "plus"), case[2] < 235, "+ at " .. case[2])
    if case[2] == 235 then
        win:activate("plus")
        says(win, "3 h 55 min", "no length above it")
        win:activate("minus")
        says(win, "3 h 50 min", "one step less")
    end
    win:close()
end
eq(Timer.length(60), "1 h")
eq(Timer.length(65), "1 h 5 min")

-- 3. The hour as the reader's clock shows it, also after midnight, and it moves with the clock.
store.sleep_timer_last_minutes = 180
G_reader_settings:saveSetting("twelve_hour_clock", false)
win = Timer.show(app, options)
says(win, "Narration pauses at 18:20", "24-hour time")
k.ui.advance(60)
says(win, "Narration pauses at 18:21", "a minute later")
win:close()
k.ui.advance(7 * 3600 - 60)
win = Timer.show(app, options)
says(win, "Narration pauses at 1:20", "after midnight")
win:onBack()
check(win.closed and app:getSleepTimerRemaining() == 0, "Back starts nothing")
G_reader_settings:saveSetting("twelve_hour_clock", true)

-- 4. A running timer: its time, a later end, and Stop timer with the Undo.
app:_startSleepTimer(12)
store.sleep_timer_last_minutes = 45
redraws = 0
win = Timer.show(app, options)
says(win, "12 min", "running")
says(win, "Narration pauses at 10:32 PM", "running")
check(win:control("close") and not win:control("preset:15") and not win:control("cancel"), "the running view has × and no lengths")
local paints = #k.ui.refreshes
k.ui.advance(59)
eq(#k.ui.refreshes, paints, "no redraw within a minute")
k.ui.advance(1)
says(win, "11 min", "a minute later")
says(win, "Narration pauses at 10:32 PM", "the end stays")
win:activate("add:5")
eq(minutesLeft(), 16, "+5 min")
eq(app._sleep_timer_minutes, 17, "no longer the length it was started with")
win:activate("add:15")
eq(minutesLeft(), 31, "+15 min")
says(win, "31 min", "the window stays with the new time")
eq(redraws, 2, "the row follows")
eq(store.sleep_timer_last_minutes, 45, "a later end is not the length to open at")
check(not win.closed)
win:activate("primary")
check(win.closed and app:getSleepTimerRemaining() == 0, "Stop timer stops at once")
eq(undo.text, "Timer stopped · 31 min left")
eq(undo.above, 1500, "the Undo bar stays above the player")
eq(redraws, 3)
k.ui.advance(120)
undo.undo()
eq(minutesLeft(), 29, "Undo puts the same end back")
eq(redraws, 4, "and the row follows")
app:_cancelSleepTimer()

-- The longest time left is that of the longest length.
app:_startSleepTimer(230)
win = Timer.show(app, options)
win:activate("add:15")
eq(minutesLeft(), 235, "+15 min stops at 3 h 55 min")
check(not on(win, "add:5") and not on(win, "add:15"), "nothing more to add")
local ends = app._sleep_timer_end
win:activate("add:5")
eq(app._sleep_timer_end, ends)
win:close()
app:_cancelSleepTimer()

-- 5. The timer ends, or is stopped elsewhere, below the open window.
app:_startSleepTimer(5)
win = Timer.show(app, options)
k.ui.advance(5 * 60 + 6)
check(win.closed, "the end closes the window")
eq(app.stops, 1, "the narration pauses once")
eq(signs, 1)
app:_startSleepTimer(20)
win = Timer.show(app, options)
app:_cancelSleepTimer()
win:activate("add:15")
check(win.closed and app:getSleepTimerRemaining() == 0, "+15 min never revives a stopped timer")
-- The Kobo wakes: the window shows the time left then, without waiting for its next minute.
app:_startSleepTimer(20)
win = Timer.show(app, options)
BASE = BASE + 8 * 60
win:onResume()
says(win, "12 min", "after the wake")
BASE = BASE + 30 * 60
win:onResume()
check(win.closed, "an end that passed in sleep leaves no window")
app:_cancelSleepTimer()

-- 6. The book closes under the window: it reaches neither the closed book's timer nor the next one's.
win = Timer.show(app, options)
local old = app
UI:close(app.ui)
app.ui.document = nil
app = newPlugin({ file = "/books/two.epub" })
redraws = 0
win:activate("primary")
check(old:getSleepTimerRemaining() == 0 and app:getSleepTimerRemaining() == 0 and redraws == 0, "Start after the book closed")
-- A timer from Home stays Home's after a later end, so it goes on in the book that opens.
local home = newPlugin(nil)
home:_startSleepTimer(30)
eq(home._sleep_timer_from_home, true)
win = Timer.show(home, {})
win:activate("add:15")
eq(home._sleep_timer_from_home, true, "+15 min keeps it Home's timer")
eq(home:getSleepTimerRemaining() / 60, 45)
win:activate("primary")
undo.undo()
eq(home._sleep_timer_from_home, true, "and so does the Undo, without a player")
home:_cancelSleepTimer()

-- 7. Keys, and both orientations.
win = Timer.show(app, options)
win:onNext()
eq(win.focus, "preset:15")
win:onNext()
win:onActivate()
says(win, "Narration pauses at " .. require("datetime").secondsToHour(os.time() + 1800, true), "a length chosen with the keys")
local height = win.dimen.h
k.screen:setRotationMode(1)
win:onSetDimensions()
eq(win.dimen.w, 1072)
eq(win.dimen.h, height)
check(win.dimen.x > 200 and win.dimen.y > 0 and win.dimen.y + win.dimen.h < 1264, "it fits a wide screen")
for _, c in ipairs(win.controls) do
    check(c.x >= 0 and c.x + c.w <= win.dimen.w and c.h >= 90, c.id .. " is inside and large enough")
end
says(win, "30 min", "the choice stays")
win:close()
k.screen:setRotationMode(0)

-- 8. The player opens the same window, and only its own start tells its bars.
local Player = dofile(T.plugin() .. "/audiobookplayer.lua")
local sets, bar = 0
bar = setmetatable({ plugin = app, dimen = { x = 0, y = 1500, w = 1264, h = 100 }, updateSleepTimer = noop,
    on_sleep_timer_set = function(minutes) sets = sets + 1; app:_startSleepTimer(minutes) end }, { __index = Player })
bar:onSleepTimer()
win = top()
win:activate("preset:15")
win:activate("primary")
check(sets == 1 and minutesLeft() == 15, "started from the player")
bar:onSleepTimer()
win = top()
check(win:control("add:5"), "a second tap shows the timer that runs")
eq(minutesLeft(), 15, "and stops nothing by itself")
win:activate("primary")
eq(undo.above, 1500, "the Undo bar above the bottom player")
app:_cancelSleepTimer()

-- 8b. One Sleep timer window at a time. Every caller loads the file for itself, as the players do.
store.sleep_timer_last_minutes = 15
local Second = dofile(T.plugin() .. "/ferntimer.lua")
local under = Timer.show(app, options)
win = Second.show(app, options)
check(under.closed and top() == win, "the second window takes the place of the first")
win:activate("preset:60"); win:activate("primary")
eq(app:getSleepTimerRemaining(), 3600)
under:activate("primary")
eq(app:getSleepTimerRemaining(), 3600, "the first one's button changes nothing any more")
app:_cancelSleepTimer()
-- A timer that began another way while the window was open keeps its length too.
win = Timer.show(app, options)
win:activate("preset:15")
app:_startSleepTimer(120)
win:activate("primary")
eq(app:getSleepTimerRemaining(), 7200, "Start timer replaces no timer that began after the window opened")
check(top() ~= win and top().control and top():control("add:5"), "it shows the timer that runs")
if top().close then top():close() end
eq(package.loaded.fern_sleep_timer_window, nil, "a closed window is forgotten")
eq(#k.ui.manager._task_queue, 1, "only the timer itself is scheduled")
app:_cancelSleepTimer()

-- 9. Without Fern's window every caller keeps its own picker.
local frame = W.frame
W.frame = nil
eq(Timer.show(app, options), false)
eq(Timer.playlist({}), false)
W.frame = frame

-- ── Playlist ────────────────────────────────────────────────────────────
local MediaSync = dofile(T.plugin() .. "/mediasync.lua")
local function session(count, at)
    local files, played = {}, {}
    for i = 1, count do files[i] = { name = ("Part %03d.mp3"):format(i), path = "/audio/" .. i } end
    local ms = setmetatable({ playlist_files = files, current_playlist_idx = at, played = played,
        media_engine = { current_path = files[at].path }, _bridgeKindleA2dpForTrackChange = function(_, go) go() end,
        plugin = { _playAudioFile = function(_, path) played[#played + 1] = path end } }, { __index = MediaSync })
    return ms, Timer.playlist(ms)
end
local ms, list = session(3, 2)
says(list, "Playlist", "title")
for i, id in ipairs({ "close", "shuffle", "loop", "track:1", "track:2", "track:3" }) do eq(list.controls[i].id, id, "order") end
list:activate("loop")
check(ms.loop_enabled and not list.closed, "Loop, and the list stays")
local notice = top()
eq(notice.text, "Loop enabled.")
UI:close(notice)
list:activate("track:3")
check(ms.played[1] == "/audio/3" and ms.current_playlist_idx == 3 and #ms.played == 1, "a track plays")
check(list.closed and ms._chapter_menu == nil and ms._chapter_menu_window == nil, "and the list closes")
list = Timer.playlist(ms)
-- The next track starts by itself: the mark moves, and never to Shuffle or Loop.
ms.current_playlist_idx = 1
ms:_markOpenList()
eq(ms._chapter_menu.item_table.current, 1)
local function marked()
    for _, item in ipairs(list.items) do
        if item.w == 1040 then
            for _, c in ipairs(list.controls) do if c.y == item.y then return c.id end end
        end
    end
end
eq(marked(), "track:1", "the marked row")
list:activate("shuffle")
check(ms.is_shuffled and not list.closed)
if top() ~= list then UI:close(top()) end
eq(ms.playlist_files[ms.current_playlist_idx].path, "/audio/1", "Shuffle keeps the track that plays")
eq(marked(), "track:" .. ms.current_playlist_idx)
ms:_closeModalMenu()
check(list.closed and ms._chapter_menu == nil and ms._chapter_menu_window == nil, "the lock screen's own close")
ms:_markOpenList()
-- Many tracks: the page of the current one, then pages.
ms, list = session(120, 60)
check(list.dimen.h <= 1640, "it fits the screen")
check(list:control("track:60"), "opens at the track that plays")
local first
for _, c in ipairs(list.controls) do first = first or c.id:match("^track:(%d+)") end
list:activate("next")
check(not list:control("track:60") and list:control("prev"))
list:activate("prev")
check(list:control("track:" .. first))
ms.current_playlist_idx = 118
ms:_markOpenList()
check(list:control("track:" .. first), "a new track leaves the reader's page")
list:onBack()
check(list.closed and ms._chapter_menu_window == nil)
ms, list = session(1, 1)
check(not on(list, "shuffle"), "one track cannot be shuffled")
list:close()

-- ── What opens them, once main.lua and mediasync.lua have their line ─────
local function source(name)
    local file = assert(io.open(T.plugin() .. "/" .. name)); local text = file:read("*a"); file:close(); return text
end
if source("main.lua"):find("ferntimer.lua", 1, true) and source("mediasync.lua"):find("ferntimer.lua", 1, true) then
    local menu, drawn = { handleEvent = noop, paintTo = noop }, 0
    function menu:updateItems() drawn = drawn + 1 end
    UI:show(menu)
    T.upvalue(App.init, "PLUGIN_PATH", T.plugin() .. "/")
    app:_showSleepTimerDialog(menu)
    win = top()
    win:activate("preset:30")
    win:activate("primary")
    check(minutesLeft() == 30 and drawn == 1, "the panel's row starts it and redraws")
    app:_showSleepTimerDialog(menu)
    check(top():control("add:5"), "the panel's row shows the timer that runs")
    UI:close(menu)
    top():activate("primary")
    eq(drawn, 1, "a closed panel is not redrawn")
    ms:showPlaylist()
    eq(top(), ms._chapter_menu_window)
    ms:_closeModalMenu()
else
    print("SKIP the panel's row and the Playlist button: main.lua and mediasync.lua do not open these windows yet")
end

-- ── Reading timer ──────────────────────────────────────────────────────────
for _, name in ipairs({ "checkbutton", "confirmbox", "datetimewidget", "infomessage", "notification" }) do
    package.loaded["ui/widget/" .. name] = nil
end
local stock_windows = {}
for _, name in ipairs({ "confirmbox", "datetimewidget", "infomessage", "notification", "checkbutton" }) do
    T.module("ui/widget/" .. name, { new = function(_, o)
        o.kind, o.handleEvent, o.paintTo, o.free, o.addWidget = name, noop, noop, noop, noop
        stock_windows[#stock_windows + 1] = o
        return o
    end })
end
-- The stock list of actions is a local table behind registerAction.
local settingsList = {}
T.module("dispatcher", { registerAction = function(_, name, value)
    if settingsList[name] == nil then settingsList[name] = value end
end })
local meta = dofile(T.stock() .. "/plugins/readtimer.koplugin/_meta.lua")
local plugins_on, plugins_off = { { name = "other", fullname = "Other" } }, { { name = "readtimer", fullname = meta.fullname } }
local plugins = T.use("stock-plugin")
local loader = require("pluginloader")
loader.loadPlugins = function() return plugins_on, plugins_off end
loader.genPluginManagerSubItem = function(self)
    local rows = {}
    for _, list in ipairs({ self:loadPlugins() }) do
        for _, plugin in ipairs(list) do rows[#rows + 1] = plugin.fullname end
    end
    return rows
end
T.patch("2-fern-read-timer")
local ReadTimer = plugins.load("readtimer")
-- The first book or Home starts the plugin before the patch meets it.
local rows, triggers, later = {}, {}, nil
local home = plugins.new(ReadTimer, { registerPostInitCallback = function(_, fn) later = fn end, menu = { registerToMainMenu = noop },
    profiles = { registerAutoExecTrigger = function(_, trigger) triggers[#triggers + 1] = trigger.text end } })
for _ = 1, 2 do
    home:onShowAlarm()
    check(top().spec, "first Home opens the Fern alarm")
    says(top(), "Alarm", "first Home")
    top():activate("cancel")
    home:onShowTimer()
    check(top().spec, "first Home opens the Fern interval")
    says(top(), "Interval", "first Home")
    top():activate("cancel")
end
later()
ReadTimer.addToMainMenu({ scheduled = function() return ReadTimer.running end, remaining = function() return 60 end, settings = {} }, rows)
-- One name for the feature, wherever the plugin names it.
eq(rows.read_timer.text_func(), "Reading timer")
ReadTimer.running = true
check(rows.read_timer.text_func():find("^Reading timer %("), rows.read_timer.text_func())
ReadTimer.running = nil
eq(settingsList.show_alarm.title, "Reading timer: set alarm"); eq(settingsList.show_timer.title, "Reading timer: set interval")
eq(settingsList.start_timer.title, "Reading timer: start"); eq(settingsList.stop_timer.title, "Reading timer: stop")
eq(settingsList.start_timer_not_running.title, "Reading timer: start if not running")
eq(triggers[1], "on reading timer expiry")
eq(table.concat(require("pluginloader"):genPluginManagerSubItem(), "|"), "Other|Reading timer", "Manage plugins, also while it is off")
local closed_menu = 0
local panel = { closeMenu = function() closed_menu = closed_menu + 1 end, updateItems = noop }
local footer = 0
local reader = plugins.new(ReadTimer, { document = {}, registerPostInitCallback = noop, menu = { registerToMainMenu = noop },
    bookinfo = { expandString = function(_, text) return text end },
    view = { footer = { settings = {}, addAdditionalFooterContent = function() footer = footer + 1 end,
        removeAdditionalFooterContent = function() footer = footer - 1 end } } })
-- Interval: 30 minutes the first time, the three lengths, a minute a step, the number window.
reader:onShowTimer(panel)
win = top()
says(win, "Interval", "title")
says(win, "30 min", "the first time")
win:activate("minus:interval")
says(win, "29 min", "a minute less")
win:activate("plus:interval", true)
says(win, "39 min", "a hold, ten more")
win:activate("value:interval")
check(top() ~= win and top():control("primary"), "a tap on the number opens the number window")
top():close()
win:activate("cancel")
check(not reader:scheduled() and closed_menu == 0, "Cancel sets nothing")
reader:onShowTimer(panel)
win = top()
for i, label in ipairs({ "Auto-reschedule", "Show timer in alt status bar", "Show timer in status bar" }) do
    check(win:control("switch:" .. i), label)
end
win:activate("switch:3")
check(reader.settings.show_value_in_footer and footer == 1, "a switch keeps its own action")
win:activate("switch:3")
check(not reader.settings.show_value_in_footer and footer == 0)
win:activate("preset:60")
win:activate("primary")
eq(closed_menu, 1)
eq(reader.last_interval_time, 3600)
eq(top().text, "Timer will expire in " .. require("datetime").secondsToClockDuration(nil, 3600, true) .. ".")
UI:close(top())
-- The end asks, Done being the main answer.
reader.settings.expiry_message_text = "Time for a break"
k.ui.advance(3600)
win = top()
says(win, "Time for a break", "the reader's own message is the title")
says(win, "You set this timer 60 minutes ago.", "below it")
win:activate("repeat")
check(win.closed and reader:scheduled(), "Repeat sets it again")
k.ui.advance(3600)
win = top()
win:activate("done")
check(win.closed and not reader:scheduled() and reader.last_interval_time == 0, "Done ends it")
-- Alarm: the clock's hour, both halves going round, and the stock's way to set it.
reader:onShowAlarm(panel)
win = top()
local now = os.date("*t")
says(win, ("%02d"):format(now.hour), "the hour now")
check(not win:control("switch:3") and win:control("switch:2"), "an alarm has no Auto-reschedule")
local got
reader.setAlarm = function(_, t) got = t end
for _ = 1, 24 do win:activate("plus:hours") end
win:activate("minus:minutes")
win:activate("primary")
eq(got.hour, now.hour, "24 hours on is the same hour")
eq(got.min, (now.min - 1) % 60)
-- A fault in Fern's window opens stock's.
W.frame = function() error("broken") end
reader:onShowTimer(panel)
eq(top().kind, "datetimewidget")
W.frame = frame
T.finish()
