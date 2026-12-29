-- run-host:
-- covers: patches/FernHills.lua
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua
-- covers: patches/2-fern-book-info.lua patches/FernStatistics.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/FernHardcoverCover.lua
-- covers: patches/FernHardcover.lua
-- tier: everyday
-- Book status, the end of a book, its information and Reading statistics over stock's own classes:
-- 1. a status, a rating and a review are saved when they are chosen, and closing or Cancel saves nothing;
-- 2. the end of the book runs stock's own actions, and none of them when it is closed;
-- 3. the reworded questions answer stock: Cancel cancels, the main action confirms once;
-- 4. the week holds seven calendar days, also across midnight, a new year and a change of the clock;
-- 5. a reset waits for its question, and Sleep still gets the plugin's own page;
-- 6. with the plugin's own records, every page means the same day, a day's reset erases that day only,
--    and ← goes back to where a list was opened;
-- 7. over stock's own book information: what is cut can be read, a book without a cover says so, and closing
--    the question about saved metadata keeps the archive;
-- 8. a sheet that is open while the screen turns fits it again; ← keeps the page of the list it came from;
--    a long list builds only the rows on the page.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true, settings = { lastfile = "/mnt/The Quiet Sea.epub" } }
local widgets = T.use("widgets")
local check, eq, UIManager = T.check, T.eq, k.ui.manager
local _ = require("gettext")
local template = require("ffi/util").template
package.loaded["libs/libkoreader-lfs"].currentdir = function() return "/data" end
T.module("ui/widget/scrollhtmlwidget", {})
local plugins = T.use("stock-plugin")
local cached = {}
T.module("ui/widget/booklist", { setBookInfoCacheProperty = function(_, key, value) cached[key] = value end, getBookInfo = function() return {} end })
-- The field only holds a text here: typing is stock's.
local typed
T.module("ui/widget/inputdialog", { new = function(_, o)
    o.getInputText = function() return typed end
    o.onShowKeyboard = function() end
    return widgets.class():new(o)
end })
local FileChooser = { getNextOrPreviousFileInFolder = function() return false end }
T.module("ui/widget/filechooser", { new = function() return FileChooser end })
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
T.module("apps/filemanager/filemanagerutil", {})
T.module("apps/filemanager/filemanagerbookinfo", {})
T.module("ui/widget/bookmetadataarchive", {})
T.module("docsettings", { getSidecarStorage = function(id) return id end })
T.module("ui/quickstart", { quickstart_filename = "/quickstart.html" })
T.module("ui/widget/bookstatuswidget", {})

local ReaderStatus = require("apps/reader/modules/readerstatus")
local said = {}
local warn = package.loaded.logger.warn
package.loaded.logger.warn = function(...) said[#said + 1] = table.concat({ tostring((...)), tostring(select(2, ...)) }, " ") end
local Info = T.patch("2-fern-book-info")
eq(#said, 2, "the stand-ins without stock's methods keep stock's windows: information and archive")
package.loaded.logger.warn = warn

local flushed = 0
local summary = { status = "reading", modified = "2026-12-01" }
local settings = { readSetting = function(_, key) if key == "summary" then return summary end end, flush = function() flushed = flushed + 1 end }
local ui = { document = { file = "/mnt/The Quiet Sea.epub", getPageCount = function() return 50 end }, doc_settings = settings, doc_props = { display_title = "The Quiet Sea", authors = "Mara Hallow" },
    getCurrentPage = function() return 50 end, menu = { registerToMainMenu = function() end } }
local ran = {}
local function note(name) return function() ran[#ran + 1] = name end end
ui.gotopage = { onGoToBeginning = note("beginning") }
k.device.performHapticFeedback = function() end
local status = setmetatable({ ui = ui, document = ui.document, onOpenNextOrPreviousFileInFolder = note("next"), deleteFile = note("delete"), openFileBrowser = note("browser") },
    { __index = ReaderStatus })
local function top()
    local stack = UIManager._window_stack
    return stack[#stack] and stack[#stack].widget
end
local function count() return #UIManager._window_stack end
local function clear() while count() > 0 do UIManager:close(top()) end end
local function canvas() return top().canvas or top() end
local function tap(id, held)
    local c = canvas()
    check(c:control(id), "no control " .. id)
    c:activate(id, held)
end
-- Everything inside the sheet, the sheet in the middle of the screen, its buttons in place.
local function fits(name)
    top():handleEvent({ handler = "onSetDimensions", args = {} })
    local c, sw, sh = canvas(), k.screen:getWidth(), k.screen:getHeight()
    local d, out = c.dimen, 0
    check(d.x >= 0 and d.y >= 0 and d.x + d.w <= sw and d.y + d.h <= sh, name .. ": the sheet stands on the screen")
    check(math.abs(2 * d.x + d.w - sw) <= 1, name .. ": in its middle")
    for _i, item in ipairs(c.items) do
        local w = item.widget and item.widget:getSize().w or item.w
        if item.x < 0 or item.x + w > d.w then out = out + 1 end
    end
    for _i, t in ipairs(c.controls) do if t.x < 0 or t.x + t.w > d.w or t.y + t.h > d.h then out = out + 1 end end
    eq(out, 0, name .. ": nothing is drawn or answers outside it")
    return d.w
end
-- How often an icon is on the screen.
local function icons(name)
    local n = 0
    for _i, item in ipairs(canvas().items) do
        if item.widget and tostring(item.widget.file):find("/" .. name .. ".svg", 1, true) then n = n + 1 end
    end
    return n
end

local function hasHills()
    for _, part in ipairs(canvas().items) do
        local widget = part.widget
        if widget and (widget.image or widget[1] and widget[1].image) then return true end
    end
end
-- 1. Book status.
local closed = 0
status:onShowBookStatus(function() closed = closed + 1 end)
check(hasHills(), "Book status shows Hills")
tap("close")
eq(summary.status, "reading", "× changes nothing")
eq(flushed, 0, "and writes nothing")
eq(closed, 1, "stock's close callback runs")
status:onShowBookStatus()
tap("tab2")
eq(summary.status, "abandoned", "On hold")
eq(cached.status, "abandoned")
tap("star4")
eq(summary.rating, 4)
tap("star4")
eq(summary.rating, nil, "the same star again clears the rating")
tap("review")
typed = "A quiet book."
local buttons = top().buttons[1]
buttons[1].callback()
eq(summary.note, nil, "Cancel keeps no review")
tap("review")
top().buttons[1][2].callback()
eq(summary.note, "A quiet book.")
tap("review")
eq(top().input, "A quiet book.", "the review opens with its text")
typed = ""
top().buttons[1][2].callback()
eq(summary.note, nil, "an emptied review is removed")
tap("close")
eq(flushed, 1, "one write for all of it")
-- The screen turns while it is open, both ways.
local widths = {}
for mode = 0, 1 do
    k.screen:setRotationMode(mode)
    status:onShowBookStatus()
    widths[mode] = canvas().dimen.w
    tap("close")
end
for first = 0, 1 do
    local name = first == 0 and "to landscape" or "to portrait"
    summary.status = "reading"
    k.screen:setRotationMode(first)
    status:onShowBookStatus()
    tap("review"); typed = "Kept."; top().buttons[1][2].callback()
    eq(fits("Book status before it turns " .. name), widths[first])
    k.screen:setRotationMode(1 - first)
    eq(fits("Book status turned " .. name), widths[1 - first], "the sheet takes the other width")
    eq(summary.note, "Kept.")
    tap("tab2")
    eq(summary.status, "abandoned", "its buttons answer")
    tap("close")
    summary.status, summary.note = "reading", nil
end
k.screen:setRotationMode(0)

-- 2. The end of a book.
local function ending() clear(); ran = {}; status:onEndOfBook(); return top() end
summary.status = "reading"
ending()
check(hasHills(), "the final page shows Hills")
eq(count(), 1)
UIManager:_checkTasks()
eq(canvas():control("next_file").enabled, false, "the last file of a folder has no next one")
tap("close")
eq(#ran, 0, "× runs no action")
eq(summary.status, "reading", "and does not finish the book")
FileChooser.getNextOrPreviousFileInFolder = function() return "/mnt/Letters to the Harbor.epub" end
ending(); UIManager:_checkTasks()
tap("next_file")
eq(ran[1], "next")
eq(count(), 0)
ending(); tap("primary")
eq(summary.status, "complete", "Mark as finished")
eq(count(), 1, "and the sheet stays")
tap("primary")
eq(summary.status, "reading", "Mark as reading takes it back")
tap("star2")
eq(summary.rating, 2)
tap("more"); tap("back")
check(canvas():control("primary"), "← returns to the first actions")
tap("more"); tap("beginning")
eq(ran[1], "beginning")
ending(); tap("more"); tap("delete")
eq(ran[1], "delete", "Delete is stock's, with its question")
ending(); tap("more"); tap("status")
eq(top().name, "fern_book_status")
clear()
ending(); status:onEndOfBook()
eq(count(), 1, "a second page turn opens no second sheet")
ending()
eq(icons("skip"), 1, "Open next file has the drawn icon")
tap("more")
check(canvas():control("beginning"))
eq(icons("back"), 1, "only ← looks like Back")
for first = 0, 1 do
    k.screen:setRotationMode(first)
    ending(); fits("the end of a book")
    k.screen:setRotationMode(1 - first)
    fits("the end of a book, turned")
    tap("star3")
    eq(summary.rating, 3)
    tap("star3"); tap("more"); fits("More actions")
    k.screen:setRotationMode(first)
    fits("More actions, turned")
    eq(top().spec.title, _("More actions"), "the page that was open stays")
    tap("beginning")
    eq(ran[1], "beginning")
end
k.screen:setRotationMode(0)
ending(); tap("browser"); UIManager:_checkTasks()
eq(ran[1], "browser")
summary.status = "reading"
k.settings.kobo_reader_sheets_off = true
ending()
eq(top().canvas, nil, "off: stock's window")
clear()
k.settings.kobo_reader_sheets_off = nil

-- 3. Questions in Fern's words.
local ConfirmBox = require("ui/widget/confirmbox")
local yes, no = 0, 0
local function ask(text, ok_text, cancel_text)
    UIManager:show(ConfirmBox:new{ text = text, ok_text = ok_text, cancel_text = cancel_text, ok_callback = function() yes = yes + 1 end, cancel_callback = function() no = no + 1 end })
end
local reset = _("Reset current document settings to their default values?\n\nReading position, highlights and bookmarks will be kept.\nThe document will be reloaded.")
ask(reset, _("Reset"))
eq(top().spec.title, _("Reset the settings of this book?"))
tap("cancel")
eq(yes, 0); eq(no, 1); eq(count(), 0)
ask(reset, _("Reset"))
local c = canvas()
c:activate("primary"); c:activate("primary")
eq(yes, 1, "one tap, one reset"); eq(no, 1)
ask(template(_("Would you like to open the last document: %1?"), "The Quiet Sea.epub"), _("OK"))
top():onBack()
eq(yes, 1, "Back opens nothing"); eq(no, 2)
ask("Something else?", "OK")
check(not top()._fern_stand_in and top().ok_text == "OK", "another question stays as it is")
clear()
-- Closing the question about saved metadata is no answer; Discard is.
local saved = _[[This book was previously opened on this device.
Would you like to restore its metadata from the archive?
Discarded metadata will be removed from the archive.]]
local home = 0
T.module("apps/reader/readerui", { showFileManager = function() home = home + 1 end })
local below = widgets.class():new{}
UIManager:show(below)
yes, no = 0, 0
for _i, leave in ipairs({ function() top():onBack() end, function() top():onPageForward() end, function() top():onPageBack() end, function() tap("close") end,
        function() top():handleEvent(require("ui/event"):new("Gesture", { ges = "tap", pos = require("ui/geometry"):new{ x = 2, y = 2, w = 0, h = 0 } })) end }) do
    ask(saved, _("Restore"), _("Discard"))
    leave()
    eq(top(), below, "the question closes")
end
eq(no, 0, "Back, a page button, × and a tap outside discard nothing"); eq(yes, 0); eq(home, 0)
ask(saved, _("Restore"), _("Discard")); tap("cancel")
eq(no, 1, "the button Discard does")
ask(saved, _("Restore"), _("Discard")); tap("primary")
eq(yes, 1, "Restore restores"); eq(no, 1)
clear()
ask(saved, _("Restore"), _("Discard")); top():onBack()
eq(home, 1, "with nothing below, Library opens")
clear()
local function message(text)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text })
    local title = top().spec and top().spec.title
    clear()
    return title
end
eq(message(_("Could not open next file. Sort by date does not support this feature.")), _("No next book"))
-- A long title is shown whole.
local long = "The Slow Tide and the Lamp Keeper of the Outer Harbor, Being a True Account of Nine Winters Spent on the Long Pier"
ui.doc_props.display_title = long
local function whole()
    for _i, item in ipairs(canvas().items) do
        if item.widget and item.widget.text == long then return true end
    end
end
status:onShowBookStatus()
check(whole(), "in Book status")
ending()
check(whole(), "at the end of the book")
ui.doc_props.display_title = "The Quiet Sea"
clear()

-- 4. The week.
local SQ3 = { open = function() return { exec = function(_, sql) return T.answer(sql) end, rowexec = function() return "The Quiet Sea" end, close = function() end } end }
T.module("lua-ljsqlite3/init", SQ3)
package.path = package.path .. ";" .. T.stock() .. "/plugins/statistics.koplugin/?.lua"
T.module("dispatcher", { registerAction = function() end })
local Statistics = package.loaded.fern_statistics
local queries = {}
local rows = {}
T.answer = function(sql) queries[#queries + 1] = sql; return rows end
local query = { settings = {}, _fern_query = function(sql, ...) return T.answer(sql:format(...)) end }
local function week(now, dates, seconds, book)
    rows = dates and { dates, { 1, 1 }, seconds } or nil
    return Statistics.week(query, book, now)
end
local at = function(y, m, d, h, min) return os.time{ year = y, month = m, day = d, hour = h, min = min or 0 } end
-- A session from 23:40 to 0:35 is stored page by page: each side of midnight counts for its own day.
local days = week(at(2026, 12, 14, 0, 1), { "2026-12-13", "2026-12-14" }, { 20 * 60, 35 * 60 }, 7)
eq(#days, 7)
eq(days[6].date, "2026-12-13"); eq(days[6].minutes, 20, "before midnight")
eq(days[7].date, "2026-12-14"); eq(days[7].minutes, 35, "after midnight")
eq(days[1].date, "2026-12-08"); eq(days[1].minutes, 0, "a day without reading is empty")
eq(Statistics.duration(105), "1 min 45 s"); eq(Statistics.duration(19 * 60 + 40), "20 min", "rounded as in the bars")
eq(Statistics.duration(2 * 3600 + 18 * 60), "2 h 18 min"); eq(Statistics.duration(3599), "1 h")
check(queries[#queries]:find("start_time >= " .. at(2026, 12, 8, 0), 1, true), "from midnight of the first day")
check(queries[#queries]:find("id_book = 7", 1, true), "for one book")
eq(week(at(2026, 12, 14, 23, 59))[7].date, "2026-12-14", "one minute before midnight is still today")
eq(week(at(2027, 1, 2, 9))[1].date, "2026-12-27", "across a new year")
for _i, start in ipairs({ { 2026, 3, 12 }, { 2026, 11, 5 }, { 2026, 4, 1 }, { 2026, 10, 28 } }) do -- the weeks clocks change
    local seen = {}
    for _j, day in ipairs(week(at(start[1], start[2], start[3], 0, 30))) do seen[day.date] = true end
    local n = 0
    for _date in pairs(seen) do n = n + 1 end
    eq(n, 7, "seven different days")
end
eq(#week(at(2026, 12, 14, 12)), 7, "a database that does not answer shows an empty week")

-- 5. The plugin.
local progress_widget = widgets.class():new{}
local deleted, inserted = {}, 0
local plugin = {}
local KeyValuePage = require("ui/widget/keyvaluepage")
local db_location = "/data/settings/statistics.sqlite3"
function plugin:getTotalStats() return SQ3, db_location, {} end
function plugin:onShowTimeRange() return KeyValuePage end
function plugin:onShowReaderProgress(get_widget) if get_widget then return progress_widget end end
function plugin:getCurrentStat() return { { _("Time spent reading today"), "1" } } end
function plugin:addToMainMenu(items) items.statistics = { sub_item_table = { { text = _("Current book"), callback = note("stock") } } } end
function plugin:insertDB() inserted = inserted + 1 end
function plugin:isEnabled() return true end
function plugin:deleteBook(id) deleted[#deleted + 1] = id end
function plugin:resetCurrentBook()
    UIManager:show(ConfirmBox:new{ text = template(_("Do you want to reset statistics for book:\n%1"), "The Quiet Sea"), ok_text = _("Reset"), ok_callback = function() self:deleteBook(self.id_curr_book) end })
end
for _i, name in ipairs({ "onShowCalendarView", "onShowCalendarDayView", "onShowBookStats", "resetPerBook", "getFirstTimestamp", "resetStatsForBookForPeriod", "getBookStat",
        "getDatesFromAll", "getDaysFromPeriod", "getBooksFromPeriod", "getDatesForBook", "getTodayBookStats", "getStatsBookStatus",
        "callbackDaily", "callbackWeekly", "callbackMonthly" }) do plugin[name] = function() return {} end end
plugin.settings, plugin.id_curr_book, plugin.document, plugin.ui = {}, 7, ui.document, ui
rows = { { 7200 }, { 2 }, { 5 } }
T.answer = function(sql) return not sql:find("GROUP", 1, true) and rows or nil end
plugins.changed("statistics", plugin)
check(plugin._fern_query, "Fern knows the plugin")
eq(plugin:onShowReaderProgress(true), progress_widget, "Sleep gets the plugin's own page")
eq(count(), 0, "and nothing opens for it")
plugin:onShowBookStats()
local page = top()
eq(page.name, "fern_statistics")
tap("reset")
tap("cancel")
eq(#deleted, 0, "Cancel resets nothing")
eq(top(), page)
tap("reset"); tap("primary")
eq(deleted[1], 7, "Reset erases this book's statistics")
eq(#deleted, 1)
clear()
plugin:onShowReaderProgress()
eq(inserted, 1, "the minutes of this session count")
clear()
local items = {}
plugin:addToMainMenu(items)
ran = {}
items.statistics.sub_item_table[1].callback()
eq(#ran, 0, "Current book opens Fern's page")
eq(top().name, "fern_statistics")
clear()

-- 6. The real plugin and its database. Its records come from its own insertDB.
local ffi = require("ffi")
local has_sqlite
ffi.loadlib = function(name)
    for _i, file in ipairs({ name, "lib" .. name .. ".so.0" }) do
        local ok, lib = pcall(ffi.load, file)
        if ok then return lib end
    end
end
has_sqlite = ffi.loadlib("sqlite3") ~= nil
if not has_sqlite then print("SKIP the statistics records: no SQLite library on this computer") else
    for _i, name in ipairs({ "lua-ljsqlite3/init", "datastorage", "readhistory", "readerprogress" }) do package.loaded[name] = nil end
    local folder = T.folder()
    T.module("datastorage", { getSettingsDir = function() return folder end, getDataDir = function() return folder end })
    T.module("readhistory", { hist = {} })
    T.module("ffi/sqlite3_h", {})
    local Plugin = plugins.load("statistics")
    local annotation = { getNumberOfHighlightsAndNotes = function() return 0, 0 end }
    local props = { "The Quiet Sea", "Letters to the Harbor", "Nine Quiet Kettles", "Tide Tables", "Heather and Stone", "The Lamp Keeper" }
    local real, books
    local function book(i)
        ui.doc_props, ui.annotation = { display_title = props[i], authors = "Mara Hallow" }, annotation
        ui.document.getPageCount, ui.document.hasHiddenFlows = function() return 60 end, function() return false end
        real.document, real.doc_md5 = ui.document, "m" .. i
        real:initData()
        return real.id_curr_book
    end
    -- What onPageUpdate leaves for insertDB: a start and seconds per page.
    local function read(i, start, pages, seconds)
        book(i)
        real.page_stat = {}
        for page = 1, pages do real.page_stat[page] = { { start + (page - 1) * seconds, seconds } } end
        real:insertDB()
    end
    ui.annotation = annotation
    -- A clock of its own, Monday, December 14, 2026, 18:00: at two in the morning some sessions below would lie ahead.
    local clock, calendar_of = os.time, os.date
    local now = clock{ year = 2026, month = 12, day = 14, hour = 18 }
    os.time = function(t) return t and clock(t) or now end
    os.date = function(format, ts) return calendar_of(format, ts or now) end
    local home = plugins.new(Plugin, { menu = ui.menu })
    local first = Plugin.onShowTimeRange.f
    local function reopen(tool)
        for _, name in ipairs{ "onShowReaderProgress", "onShowTimeRange", "onShowCalendarView", "onShowCalendarDayView" } do
            for _ = 1, 2 do
                eq(tool[name](tool), nil, name .. " leaves the event for other listeners")
                check(top() and top().canvas, name .. " opens a Fern page")
                clear()
            end
        end
    end
    reopen(home)
    real = plugins.new(Plugin, ui)
    eq(Plugin.onShowTimeRange.f, first, "the next instance keeps one set of wrappers")
    reopen(real)
    check(Plugin._fern_query, "Fern knows the plugin of this version")
    local menu = {}
    real:addToMainMenu(menu)
    local start
    for _, item in ipairs(menu.statistics.sub_item_table) do
        if item.text == "Settings" then
            for _, row in ipairs(item.sub_item_table) do
                local name = row.text or row.text_func and row.text_func() or ""
                check(not name:find("Books per calendar day") and not name:find("Show hourly histogram")
                    and name ~= "Also use in calendar view", "calendar controls")
                if name:find("A day starts at") then check(not start); start = row end
            end
        end
    end
    check(start, "the one time of day")
    if start then
        real.settings.calendar_day_start_hour = 4
        real.settings.calendar_use_day_time_shift = false
        eq(start.text_func(), "A day starts at 00:00")
        local popup = package.loaded["ui/widget/datetimewidget"]
        T.module("ui/widget/datetimewidget", { new = function(_, options) return options end })
        local show, picked = UIManager.show
        UIManager.show = function(_, options) picked = options end
        start.callback({updateItems=function() end})
        UIManager.show, package.loaded["ui/widget/datetimewidget"] = show, popup
        eq(picked.hour, 0)
        picked.callback({hour=4,min=0})
        eq(Statistics.shift(real), 14400)
    end
    local today = os.date("*t")
    local function moment(back, h, min) return os.time{ year = today.year, month = today.month, day = today.day - back, hour = h, min = min } end
    local function date(back) return os.date("%Y-%m-%d", moment(back, 12, 0)) end
    local function records()
        local r = real._fern_query("SELECT start_time, id_book FROM page_stat_data ORDER BY start_time;")
        local out = {}
        for i = 1, r and #r[1] or 0 do out[i] = tonumber(r[1][i]) end
        return out
    end
    local function fill()
        if books then for _i, id in ipairs(books) do real:deleteBook(id) end end
        books = {}
        read(1, moment(3, 23, 40), 55, 60) -- 23:40 to 00:35
        read(2, moment(2, 5, 0), 10, 60)
        read(1, moment(2, 20, 0), 8, 45)
        for i = 1, 2 do books[i] = book(i) end
        book(1)
    end
    local function says(text)
        for _i, item in ipairs(canvas().items) do
            if item.widget and type(item.widget.text) == "string" and item.widget.text:find(text, 1, true) then return true end
        end
        return false
    end
    -- A tap on a row, by its text, on whichever page it stands.
    local function tapText(text)
        while true do
            local c = canvas()
            for _i, item in ipairs(c.items) do
                if item.widget and item.widget.text == text then
                    for _j, t in ipairs(c.controls) do
                        if item.x >= t.x and item.x < t.x + t.w and item.y >= t.y and item.y < t.y + t.h then return t.run() end
                    end
                end
            end
            check(c:control("next") and c:control("next").enabled, "no row " .. text)
            tap("next")
        end
    end
    local function valueOf(rows, name)
        for _i, row in ipairs(rows) do if tostring(row[1]):find(name, 1, true) == 1 then return row[2], row end end
    end
    for _i, case in ipairs({ { 0, false }, { 0, true }, { 4, false }, { 4, true } }) do
        real.settings.calendar_day_start_hour, real.settings.calendar_use_day_time_shift = case[1], case[2]
        local name = ("start %d:00, switch %s: "):format(case[1], case[2] and "on" or "off")
        fill()
        -- Four in the morning counts only with the switch on: then the whole night is one day.
        local night = case[1] == 4 and case[2]
        local expected = night and { [3] = 55, [2] = 16 } or { [3] = 20, [2] = 35 + 16 }
        eq(#records(), 73, name .. "the plugin saved its records")
        local bars, listed, all = Statistics.week(real), real:getDatesFromAll(7, "daily"), 0
        for back, minutes in pairs(expected) do
            local day = date(back)
            eq(bars[7 - back].minutes, minutes, name .. "the bar of the day")
            clear()
            local calendar = Statistics.calendar(real)
            if day:sub(1, 7) ~= date(0):sub(1, 7) then tap("prev") end
            eq(Statistics.minutes(Statistics.month(real, day:sub(1, 7))[day]), minutes, name .. "the box in the month")
            tap("day" .. tonumber(day:sub(9)))
            check(says(minutes .. " min"), name .. "the opened day says what its box says")
            eq(top().spec.title, Statistics.dayName(day))
            tap("back")
            eq(top(), calendar)
            check(tostring(valueOf(listed, back == 3 and "Friday, Dec 11" or "Saturday, Dec 12")):find(Statistics.duration(minutes * 60), 1, true) == 1, name .. "the list by day")
            all = all + minutes
        end
        clear()
        eq(all, 71)
        eq(Statistics.allRows(real)[3].value, "2", name .. "All books counts the same days")
        eq(tostring(valueOf(real:getBookStat(books[1]), _("Days reading this book"))), "2", name .. "and so does a book")
        eq(valueOf(real:getBookStat(books[2]), _("Days reading this book")), 1)
        eq(real:getStatsBookStatus().days, 2, name .. "and Book status")
        eq(#real:getDatesForBook(books[1]), 2)
        local weeks = 0
        for _j, row in ipairs(real:getDatesFromAll(0, "weekly")) do
            eq(row[1], "Dec 7 – Dec 13")
            weeks = weeks + tonumber(row[2]:match("(%d+) pages"))
        end
        eq(weeks >= 60, true, name .. "weeks have pages")
        -- A day's reset: the book and the day are named, and only their records go.
        local start = moment(3, night and 4 or 0, 0)
        local first, last = start, moment(2, night and 4 or 0, 0) - 1
        local want = {}
        for _j, ts in ipairs(records()) do if ts < first or ts > last then want[#want + 1] = ts end end
        Statistics.day(real, date(3))
        tap("book1", true)
        check(says(Statistics.dayName(date(3))) and says(props[1]), name .. "the reset names the day and the book")
        tap("cancel")
        eq(#records(), 73, name .. "Cancel erases nothing")
        tap("book1", true); tap("primary")
        eq(table.concat(records(), " "), table.concat(want, " "), name .. "the reset erases the records of that day only")
        check(says(_("No reading is saved for this day.")), name .. "and the day is empty")
        clear()
    end
    -- The hold in a list of one day erases the same records.
    real.settings.calendar_day_start_hour, real.settings.calendar_use_day_time_shift = 4, true
    fill()
    local _value, day_row = valueOf(real:getDatesFromAll(7, "daily"), "Friday, Dec 11")
    day_row.callback()
    tap("row1", true)
    check(says(Statistics.dayName(date(3))), "the question of a list names the day too")
    tap("primary")
    eq(#records(), 18, "the night is one day there too")
    eq(#top().kv_pairs, 0)
    clear()
    -- Sleep's own page keeps counting from midnight throughout.
    fill()
    eq(real:getTodayBookStats(), 0)
    real.settings.calendar_day_start_hour, real.settings.calendar_use_day_time_shift = 0, false

    -- ← and × in the lists.
    real:onShowBookStats(); tap("tab2"); tap("periods")
    eq(top().title, _("Time range statistics"))
    tap("back")
    eq(real.kv, nil, "a list that closed is forgotten")
    tap("tab1")
    local statistics = top()
    for _i, row in ipairs({ "back", "close" }) do
        tapText(_("Days reading this book"))
        eq(#top().kv_pairs, 2, "the days of this book")
        tap(row)
        eq(top(), statistics, "Days reading this book goes back to Reading statistics")
        eq(count(), 1, "and nothing old opens")
        tap("tab2"); tap("periods"); tap("row1"); tap(row)
        if row == "back" then
            eq(top().title, _("Time range statistics"), "a list inside Time range statistics goes back to it")
            tap("close")
        end
        eq(top(), statistics)
        eq(real.kv, nil)
        tap("tab1")
    end
    clear()

    eq(real:getDatesForBook(books[1])[1][1], "Saturday, December 12", "the days of a book in words")
    eq(real:getDaysFromPeriod(moment(7, 0, 0), moment(0, 0, 0))[1][1], "Saturday, Dec 12", "and those of a week or a month")
    eq(real:getDatesFromAll(30, "daily_weekday")[1][1], "Saturday, Dec 12")
    eq(real:onShowBookStats(), nil, "book statistics leave the event for other listeners")
    eq(icons("clock"), 0, "Calendar view has a calendar, not a clock")
    clear()

    -- A year of days: ← keeps the page, and only the rows on it are built.
    book(1)
    real.page_stat = { {} }
    for back = 4, 364 do real.page_stat[1][back - 3] = { moment(back, 10, 0), 60 } end
    real:insertDB()
    local Box, built = require("ui/widget/textboxwidget"), 0
    local new = Box.new
    Box.new = function(...) built = built + 1; return new(...) end
    for mode = 0, 1 do
        k.screen:setRotationMode(mode)
        real:onShowTimeRange()
        built = 0
        tapText(_("Last year by day"))
        eq(#top().kv_pairs, 363)
        check(built <= 80, "opening a year of days builds " .. built .. " texts")
        built = 0
        tap("next")
        check(built <= 80, "a page turn builds " .. built .. " texts")
        tap("next")
        eq(canvas().page, 3)
        local first
        for _i, t in ipairs(canvas().controls) do if not first and t.id:find("^row") then first = t.id end end
        tap(first)
        check(top().spec.title:find("^%u%l+day, %u%l+ %d+$"), "a day opens, named in words")
        tap("back")
        eq(top().title, _("Last year by day"))
        eq(canvas().page, 3, "← goes back to the page it came from")
        check(canvas():control(first), "with the same rows")
        while canvas().page > 1 do tap("prev") end
        local all, pages = {}, canvas().pages
        for page = 1, pages do
            for _i, t in ipairs(canvas().controls) do if t.id:find("^row") then all[#all + 1] = t.id end end
            if page < pages then tap("next") end
        end
        eq(#all, 363, "every day has its row"); eq(all[363], "row363")
        check(says("Monday, Dec 15, 2025"), "with the year once it is another")
        clear()
    end
    Box.new = new
    k.screen:setRotationMode(0)
    fill()

    -- The day page: days beside it, pages, hiding a book, and the fifth book.
    for i = 3, 6 do read(i, moment(2, 6 + i, 0), i, 60); books[i] = real.id_curr_book end
    Statistics.day(real, date(2))
    check(says("6 pages") and says("10 pages"), "each book has its pages")
    local function marks()
        local c, seen = canvas(), {}
        for i = 1, 6 do
            local target = c:control("show" .. i)
            if target then
                local look = {}
                for _j, item in ipairs(c.items) do -- what stands inside its box
                    if item.color and item.x > target.x + 26 and item.y > target.y and item.y < target.y + target.h and item.w <= 32 then
                        look[#look + 1] = tostring(item.color) .. "/" .. item.h .. "/" .. tostring(item.line)
                    end
                end
                seen[#seen + 1] = table.concat(look, " ")
            end
        end
        return seen
    end
    local looks, different = {}, 0
    repeat
        for _i, look in ipairs(marks()) do
            check(look ~= "", "a shown book has its mark")
            if not looks[look] then looks[look], different = true, different + 1 end
        end
        local more = canvas().page
        if #props > different then tap("next") end
    until #props <= different or canvas().page == more
    eq(different, 6, "no two of six books look alike")
    while canvas().page > 1 do tap("prev") end
    local shown = #canvas().items
    tap("show1")
    check(#canvas().items < shown and marks()[1] == "", "a hidden book leaves the hours")
    tap("show1")
    eq(#canvas().items, shown, "and comes back")
    eq(#records(), 73 + 18, "hiding changes no record")
    tap("prev")
    eq(top().spec.title, Statistics.dayName(date(3)), "← goes to the day before")
    eq(canvas():control("prev").enabled, false, "the first day with reading is the last to go back to")
    top():handleEvent({ handler = "onGesture", args = { { ges = "swipe", direction = "west", pos = { x = 600, y = 800 } } } })
    eq(top().spec.title, Statistics.dayName(date(2)), "a swipe goes to the next day")
    while top().spec.title ~= Statistics.dayName(date(0)) do tap("next") end
    eq(canvas():control("next").enabled, false, "today is the last")
    clear()

    -- A value that is cut opens in full.
    local long = ("The Harbor Cycle, told by the people who kept its lamps. "):rep(6)
    local list = Statistics.list{ title = "x", kv_pairs = { { "Title", long }, { "Pages", "12" }, { "More", long, callback = note("more") } } }
    UIManager:show(list)
    eq(canvas():control("row2"), nil, "a short value needs no tap")
    tap("row1")
    eq(top().spec.title, "Title")
    check(says(long), "a tap opens the whole value")
    tap("close")
    ran = {}
    tap("row3", true)
    check(says(long), "a hold does where a tap has its own action")
    tap("close"); tap("row3")
    eq(ran[1], "more")
    clear()
    os.time, os.date = clock, calendar_of
end
local other = { onShowBookStats = function() end }
local kept = other.onShowBookStats
print = function() end -- its warning
plugins.changed("statistics", other)
eq(other.onShowBookStats, kept, "a changed plugin keeps its own windows")

-- 7. Stock's own book information and its archive.
clear()
local arc, sidecars, bodies = T.folder(), {}, {}
for _i, name in ipairs({ "apps/filemanager/filemanagerbookinfo", "ui/widget/bookmetadataarchive", "apps/filemanager/filemanagerutil" }) do package.loaded[name] = nil end
local function opened(file) return { data = bodies[file], readSetting = function(self, key) return self.data[key] end, has = function(self, key) return self.data[key] ~= nil end, flush = function() end } end
T.module("docsettings", { getSidecarStorage = function(id) return "/hash" end, findCustomCoverFile = function() end, findCustomMetadataFile = function() end,
    openSettingsFile = opened, findSidecarFilesInHashLocation = function() return sidecars end, getSettingsArcFile = function() return arc .. "/x.lua" end })
T.module("document/document", {})
T.module("document/documentregistry", {})
package.loaded["ui/widget/booklist"].hasBookBeenOpened = function() return false end
package.loaded["ui/widget/booklist"].getBookRatingString = function(n) return tostring(n) end
local folder = T.folder() .. "/" .. ("a shelf with a long name/"):rep(6)
local name = ("The Quiet Sea and other tales of the outer harbor "):rep(4) .. ".epub"
local lfs = package.loaded["libs/libkoreader-lfs"]
local attributes = lfs.attributes
lfs.attributes = function(path, what)
    if path == folder .. name then return what == "mode" and "file" or what == nil and { mode = "file", size = 1200, modification = 0 } or nil end
    return attributes(path, what)
end
Info = T.patch("2-fern-book-info")
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
local displayed, found_review = 0, nil
BookInfo.onShowBookCover = function() displayed = displayed + 1 end
BookInfo.getNotebookFile = function() return "/notes.txt" end
local info = BookInfo:new{ ui = {} }
local keywords = ("harbor, lamps, winter, tide, "):rep(20)
local function show() info:show(folder .. name, { title = "The Quiet Sea", authors = "Mara Hallow", keywords = keywords }) end
local function find(id) -- the page with this row
    canvas().page = 1; canvas():refresh()
    while not canvas():control(id) and canvas():control("next") and canvas():control("next").enabled do tap("next") end
    return canvas():control(id)
end
local function reads(id, text, held)
    check(find(id), "no row " .. id)
    tap(id, held)
    eq(top().name, "fern_full_text", id .. " opens in full")
    local found
    for _i, item in ipairs(canvas().items) do found = found or item.widget and type(item.widget.text) == "string" and item.widget.text:find(text, 1, true) end
    check(found, id .. " shows all of it")
    tap("close")
end
local long_review = ("A quiet book about lamps. "):rep(12)
package.loaded["ui/widget/booklist"].hasBookBeenOpened = function() return true end
bodies.sidecar = { summary = { note = long_review } }
package.loaded["ui/widget/booklist"].getDocSettings = function() return opened("sidecar") end
show()
eq(top().name, "fern_book_information")
reads("info1", name) -- file name
reads("info5", folder:sub(-60, -2)) -- folder
reads("keywords", "tide,", true)
check(find("keywords")); tap("keywords")
eq(top().name, "fern_book_field", "a tap still opens the field")
reads("value", "tide,")
clear()
show()
for i = 6, 12 do -- the review, below the rating
    if find("info" .. i) and canvas():control("info" .. i).hold then
        tap("info" .. i, true)
        if top().name == "fern_full_text" then found_review = canvas() break end
        while top().name ~= "fern_book_information" do UIManager:close(top()) end
    end
end
check(found_review, "a long review opens in full with a hold")
found_review = nil
-- The cover: known, not known yet, and none.
clear(); show()
check(find("cover")); tap("cover")
eq(displayed, 1, "a cover nobody looked for yet is still looked for")
local info_of = { cover_fetched = "Y" }
package.loaded.bookinfomanager = { getBookInfo = function() return info_of end }
clear(); show()
check(hasHills(), "Book information shows Hills")
check(find("cover"))
local told
for _i, item in ipairs(canvas().items) do told = told or item.widget and item.widget.text == _("No cover image available.") end
check(told, "a book without a cover says so")
tap("cover")
eq(displayed, 1, "and a tap does nothing")
eq(top().name, "fern_book_information")
tap("cover", true)
eq(top().name, "fern_book_field", "a hold can still set one")
clear()
package.loaded.bookinfomanager = nil
-- The archive: a long name is read with a hold, a tap keeps its actions.
local Archive = require("ui/widget/bookmetadataarchive")
bodies.saved = { doc_props = { title = name, authors = "Mara Hallow" }, doc_path = "/mnt/x.epub", annotations = {}, metadata_arc = { datetime = "2026-12-01 10:00:00" } }
Archive.getBookList = function() return { Archive.buildItem(opened("saved")) } end
Archive:showBookList({ collections = { genBookmarkBrowserButton = function() return { text = _("Bookmarks"), enabled = false } end } })
eq(top().name, "fern_metadata_archive")
reads("book1", name, true)
clear()
-- A large archive gets only the covers it shows.
local covers, cover_of = 0, Info.cover
Info.cover = function() covers = covers + 1 end
Archive.getBookList = function()
    local list = {}
    for i = 1, 120 do
        bodies["old" .. i] = { doc_props = { title = "Tide Tables " .. i, authors = "Mara Hallow" }, doc_path = "/mnt/old" .. i .. ".epub", annotations = {},
            metadata_arc = { datetime = "2026-12-01 10:00:00" } }
        list[i] = Archive.buildItem(opened("old" .. i))
    end
    return list
end
Archive:showBookList({ collections = { genBookmarkBrowserButton = function() return { text = _("Bookmarks"), enabled = false } end } })
check(covers > 0 and covers <= 12, "one page of covers: " .. covers)
covers = 0
tap("next")
check(covers > 0 and covers <= 12, "and those of the next page: " .. covers)
while canvas().page < canvas().pages do tap("next") end
check(canvas():control("book120"), "the last book is on the last page")
Info.cover = cover_of
clear()
-- Metadata saved by hash: one row a book.
sidecars = { { "one" }, { "two", "own" } }
bodies.one = { doc_props = { title = "The Quiet Sea", authors = "Mara Hallow" }, doc_path = folder .. name }
bodies.two = { doc_props = { title = "Tide Tables" }, doc_path = "/gone.epub" }
bodies.own = { custom_props = { title = "Tide Tables, my copy" } }
BookInfo.showBooksWithHashBasedMetadata()
eq(top().name, "fern_hash_metadata")
local seen = {}
for _i, item in ipairs(canvas().items) do if item.widget and type(item.widget.text) == "string" then seen[item.widget.text] = true end end
check(seen["The Quiet Sea"] and seen["Tide Tables, my copy"], "every book, by the name the reader gave it")
check(seen[_("The file is no longer here")], "and a missing file says so")
reads("book1", name)
clear()
sidecars = {}
BookInfo.showBooksWithHashBasedMetadata()
eq(canvas():control("book1"), nil, "no book, no row")
clear()
T.finish()
