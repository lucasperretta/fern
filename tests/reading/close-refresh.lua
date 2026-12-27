-- run-host:
-- covers: patches/2-reader-close-refresh.lua
-- tier: everyday
-- The full refresh after a dialog closes over an open book (2-reader-close-refresh.lua), on stock's window
-- stack: one after the last menu, dialog or panel closes, or an untimed notice the reader taps away, and none
-- for toasts, notices closed by code, the keyboard, the narration player, the Sleep screen (nor a close under
-- it), marked overlays, a book being closed or Home. While narration starts, what is owed waits until the plugin
-- says that the page is ready, and is paid once.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check = T.check
local k = T.koreader{ ui = "stock" }
T.use("widgets")
local ui, noop = k.ui.manager, function() end
local InfoMessage = require("ui/widget/infomessage")
-- What shows, closes and repaints ask for right away, instead of driving a screen.
local requested = {}
function ui:_refresh(mode) if mode then requested[#requested + 1] = mode end end
local stock_close = ui.close
T.patch("2-reader-close-refresh")
check(ui.close ~= stock_close, "patch did not wrap UIManager:close")

-- One repaint: run the refresh callbacks queued since the last frame, as _repaint does after painting.
-- Returns every mode of the frame, asked for right away or by a callback.
local function frame()
    local modes, queued = requested, ui._refresh_func_stack
    ui._refresh_func_stack, ui._dirty, requested = {}, {}, {}
    for _, func in ipairs(queued) do modes[#modes + 1] = (func()) end
    return modes
end
local function fulls()
    local count = 0
    for _, mode in ipairs(frame()) do
        if mode == "full" then count = count + 1 end
    end
    return count
end

local function window(fields)
    fields = fields or {}
    fields.handleEvent = fields.handleEvent or noop
    return fields
end
local reader, player
local function openBook()
    k.ui.reset()
    reader = window{ name = "ReaderUI", document = {}, covers_fullscreen = true }
    player = window{ _plugin_chrome = true, ui_widget = reader, _minimized = true }
    ui:show(reader)
    frame()
end

-- A panel over a book, with the minified player above the page: one full refresh.
openBook()
ui:show(player)
local panel = window{ name = "KoboMenuPanel" }
ui:show(panel); frame()
ui:close(panel)
check(fulls() == 1, "panel close over a book should flash once")
check(fulls() == 0, "the refresh must not repeat on later frames")

-- Close and replace: the panel closes to open a sheet; flash only after the sheet closes.
local sheet = window{ name = "KoboActionSheet" }
ui:show(panel); frame()
ui:close(panel); ui:show(sheet)
check(fulls() == 0, "no flash while the replacing sheet is open")
ui:close(sheet)
check(fulls() == 1, "flash once after the replacing sheet closes")

-- Nested dialogs: only the last close flashes.
local outer, inner = window{ name = "Outer" }, window{ name = "Inner" }
ui:show(outer); ui:show(inner); frame()
ui:close(inner)
check(fulls() == 0, "a dialog still covers the book")
ui:close(outer)
check(fulls() == 1, "flash after the outer dialog closes")

-- Toasts, invisible windows and marked overlays never flash and never block the flash.
for _, overlay in ipairs({
    window{ toast = true }, window{ invisible = true }, window{ fern_no_close_flash = true },
}) do
    ui:show(overlay); frame()
    ui:close(overlay)
    check(fulls() == 0, "a passive overlay closed and flashed")
end
local marked = window{ fern_no_close_flash = true }
ui:show(panel); ui:show(marked); frame()
ui:close(panel)
check(fulls() == 1, "a marked overlay on screen must not block the flash")
ui:close(marked); frame()

-- Timed notices and the keyboard never start a flash...
for _, quiet in ipairs({ window{ timeout = 3 }, window{ timeout = 0.0 }, window{ name = "VirtualKeyboard" } }) do
    ui:show(quiet); frame()
    ui:close(quiet)
    check(fulls() == 0, "a timed notice or the keyboard flashed")
end
-- ...but one shown right after a menu closes lets the pending flash run when it goes.
local notice = window{ timeout = 2 }
ui:show(panel); frame()
ui:close(panel); ui:show(notice)
check(fulls() == 0, "no flash under a timed notice")
ui:close(notice)
check(fulls() == 1, "flash once the notice over the closed menu goes")

-- Notices that only tell (stock InfoMessage, with no timeout) start no flash either,
-- but let a pending one run; a dialog that asks, built on the same container, still flashes.
local progress = InfoMessage:new{ text = "Connecting" }
ui:show(progress); frame()
ui:close(progress)
check(fulls() == 0, "an untimed notice flashed when it closed")
progress = InfoMessage:new{ text = "Connecting" }
ui:show(panel); frame()
ui:close(panel); ui:show(progress)
check(fulls() == 0, "no flash under an untimed notice")
ui:close(progress)
check(fulls() == 1, "flash once the untimed notice over the closed menu goes")
local confirm = require("ui/widget/confirmbox"):new{ text = "Delete this book?" }
ui:show(confirm); frame()
ui:close(confirm)
check(fulls() == 1, "a dialog that asks should still flash")
-- An untimed notice the reader taps or keys away is a dialog: it flashes. A timed one stays quiet.
for _, dismiss in ipairs({ "onTapClose", "onAnyKeyPressed" }) do
    local told = InfoMessage:new{ text = "Saved" }
    ui:show(told); frame()
    told[dismiss](told)
    check(fulls() == 1, "an untimed notice dismissed by " .. dismiss .. " should flash")
end
local timed = InfoMessage:new{ text = "Saved", timeout = 3 }
ui:show(timed); frame()
timed:onTapClose()
check(fulls() == 0, "a timed notice tapped away flashed")

-- The narration player hiding, showing or rebuilding never flashes.
ui:close(player)
check(fulls() == 0, "minified player hide flashed")
ui:show(player, "ui"); frame()
player._minimized = false; player.covers_fullscreen = true
ui:close(player)
check(fulls() == 0, "bottom player close flashed")
ui:show(player); frame()
local speed = window{ _plugin_chrome = true, name = "SpeedDialog" }
ui:show(speed); frame()
ui:close(speed)
check(fulls() == 0, "a dialog over the bottom player covers no book page")
player._minimized = true; player.covers_fullscreen = false
ui:show(speed); frame()
ui:close(speed)
check(fulls() == 1, "a narration dialog over the page is a dialog")

-- While the narration plugin is still changing the page, what is owed is kept,
-- paid once when the plugin says so, and covered by a full refresh of its own.
local changing = true
reader.audiobook = { isNarrationStartPending = function() return changing end }
ui:show(panel); frame()
ui:close(panel)
check(fulls() == 0, "a close flashed a page that is still changing")
ui:fernOweRefresh(reader)
ui:fernPayRefresh(reader)
check(fulls() == 0, "paid while the page is still changing")
changing = false
check(fulls() == 0, "nothing runs before the plugin asks")
ui:fernPayRefresh(reader)
check(fulls() == 1, "the close and the start share one full refresh")
ui:fernPayRefresh(reader)
check(fulls() == 0, "nothing is owed any more")
ui:show(panel); frame()
ui:fernOweRefresh(reader, true)
ui:close(panel)
check(fulls() == 1, "the plugin's own full refresh runs")
ui:fernPayRefresh(reader)
check(fulls() == 0, "the plugin's own full refresh covers a close in its frame")
-- Under a message it pays nothing that is owed, and does not flash either.
local message = window{ timeout = 3 }
ui:fernOweRefresh(reader); ui:show(message)
ui:fernOweRefresh(reader, true)
check(fulls() == 0, "the plugin's own full refresh ran under a message")
ui:close(message)
check(fulls() == 1, "one full refresh once the message goes")
-- With nothing owed it runs as before, whatever is on top.
ui:show(message)
frame()
ui:fernOweRefresh(reader, true)
check(fulls() == 1, "the plugin's own full refresh was lost")
ui:close(message)
check(fulls() == 0, "a message left something owed")
-- A start that waits in a pause: a notice that goes by itself pays nothing.
reader.audiobook = { isNarrationStartPending = function(_, or_paused) return or_paused or false end }
ui:fernOweRefresh(reader); ui:show(message); frame()
ui:close(message)
check(fulls() == 0, "a notice that went by itself flashed a paused page")
ui:show(panel); frame()
ui:close(panel)
check(fulls() == 1, "a dialog closed while paused still pays")
reader.audiobook = nil

-- Sentence changes, seeks and page turns repaint without closing anything.
ui:setDirty("all", "ui"); ui:setDirty(reader, "partial")
check(fulls() == 0, "a repaint flashed")

-- The Sleep screen keeps stock's own refresh.
for _, name in ipairs({ "ScreenSaver", "ScreenSaverLock" }) do
    local saver = window{ name = name, covers_fullscreen = true }
    ui:show(saver); frame()
    ui:close(saver)
    check(fulls() == 0, name .. " close added a flash")
end
-- A dialog closed while the Sleep screen is up leaves nothing for after the wake.
for _, name in ipairs({ "ScreenSaver", "ScreenSaverLock" }) do
    local picker = window{ name = "HeadphonePicker" }
    local saver = window{ name = name, covers_fullscreen = true }
    ui:show(picker); ui:show(saver); frame()
    ui:close(picker)
    check(fulls() == 0, "a close under the Sleep screen flashed")
    ui:close(saver)
    check(fulls() == 0, name .. " close added a flash")
    local wake_notice = window{ timeout = 3 }
    ui:show(wake_notice); frame()
    ui:close(wake_notice)
    check(fulls() == 0, "a flash left from sleep ran after the wake")
end

-- A close that already asks for a full refresh gets no second one.
ui:show(panel); frame()
ui:close(panel, "full")
check(requested[1] == "full" and fulls() == 1, "a full close got a second full refresh")

-- A dialog closed under a report leaves its refresh to the report's own; nothing is left for a later notice.
local report = window{ covers_fullscreen = true }
ui:show(panel); ui:show(report); frame()
ui:close(panel)
check(fulls() == 0, "no flash under a report")
ui:close(report)
check(fulls() == 1, "the report's close flashes once")
local later = window{ timeout = 3 }
ui:show(later); frame()
ui:close(later)
check(fulls() == 0, "a refresh the report already gave ran again after a notice")

-- Closing the book: no flash while it tears down, nor after it is gone.
ui:show(panel); frame()
reader.tearing_down = true
ui:close(panel)
check(fulls() == 0, "flash while the book tears down")
reader.tearing_down = nil
ui:show(panel); frame()
ui:close(panel); ui:close(reader)
check(fulls() == 0, "flash after the book closed")

-- Home and closes of windows not on the stack are left alone.
k.ui.reset()
-- FileManager itself is unnamed. The child chooser owns the filemanager name.
local home = window{ covers_fullscreen = true }
home.file_chooser = { name = "filemanager", ui = home }
ui:show(home); ui:show(panel); frame()
ui:close(panel)
check(fulls() == 0, "Home got the reader's flash")
ui:close(window{ name = "Stray" }); ui:close(nil)
check(fulls() == 0, "a stray close flashed")

-- A stock full-screen report (statistics, calendar) over Home or another report.
local stats = window{ covers_fullscreen = true }
local calendar = window{ covers_fullscreen = true }
local function expectFull(message)
    check(#requested == 1 and requested[1] == "full", message)
    check(fulls() == 1, "no second full refresh queued")
end
ui:close(home, "ui")
check(#requested == 1 and requested[1] == "ui", "no intermediate flash when leaving Home to open a book")
frame()
ui:show(home, "ui")
check(#requested == 1 and requested[1] == "ui", "Home retains its existing refresh")
frame()
local timeline = window{ day_ts = 123, reader_statistics = {}, refreshTimeline = noop }
ui:show(timeline)
expectFull("opening today’s timeline refreshes once despite its missing full-screen flag")
ui:close(timeline)
expectFull("leaving the timeline refreshes the library")
ui:show(stats)
expectFull("opening statistics over the library refreshes once")
ui:setDirty(stats, "ui")
check(#requested == 1 and requested[1] == "ui", "moving through the list stays quiet")
frame()
ui:show(inner); ui:close(inner)
check(#requested == 0 and fulls() == 0, "a small popup over statistics stays quiet")
ui:show(calendar)
expectFull("opening a full-screen calendar refreshes once")
ui:close(calendar)
expectFull("returning to statistics refreshes once")
ui:close(stats)
expectFull("closing statistics to the library refreshes once")
ui:close(stats)
check(#requested == 0 and fulls() == 0, "closing a missing report stays quiet")
ui:show(stats, "full")
expectFull("an existing full refresh is retained once")
ui:show(calendar); frame()
ui:close(stats)
check(#requested == 0 and fulls() == 0, "a hidden page does not flash the page above it")
ui:close(calendar); frame()
openBook()
ui:show(stats)
expectFull("opening a report over a book refreshes once")
ui:close(stats)
expectFull("returning to a book avoids a second reader refresh")

-- Fail closed: an unknown UIManager keeps its close.
local fake_close = function() end
T.module("ui/uimanager", { close = fake_close, setDirty = noop, topdown_widgets_iter = noop })
T.patch("2-reader-close-refresh")
check(package.loaded["ui/uimanager"].close == fake_close, "patch wrapped an unknown UIManager")
T.finish()
