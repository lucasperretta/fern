-- run-host: {patches}/2-reader-close-refresh.lua {stock}
-- Drives the stock UIManager window stack with the reader close-refresh patch:
-- one full refresh after the last menu, dialog or panel over an open book closes,
-- or an untimed notice the reader taps away, and none for toasts, notices closed by
-- code, the keyboard, the narration player, the sleep screen (nor a close under it),
-- marked overlays, a book being closed or Home.
local patch, stock = assert(arg[1], "pass the patch"), assert(arg[2], "pass the stock KOReader tree")
package.path = stock .. "/frontend/?.lua;" .. package.path
local noop = function() end
G_reader_settings = { isTrue = noop, readSetting = noop }
package.loaded.device = { input = {}, screen = {}, _UIManagerReady = noop }
package.loaded["ui/time"] = { now = function() return 0 end }
for _, name in ipairs({ "ui/geometry", "dbg", "ffi/util", "util" }) do
    package.loaded[name] = {}
end
package.loaded.dbg.guard = noop
package.loaded.gettext = function(s) return s end
package.loaded.logger = { dbg = noop, info = noop, warn = noop }
package.loaded["ui/event"] = { new = function(_, name) return { handler = "on" .. name } end }

local ui = require("ui/uimanager")
-- Record the refreshes that closes and shows request instead of driving a screen.
local requested = {}
function ui:_refresh(mode) if mode then requested[#requested + 1] = mode end end
-- A stand-in for stock InfoMessage, loaded before the patch so it can mark taps.
local Widget = require("ui/widget/widget")
local InfoMessage = Widget:extend{ modal = true, dismissable = true }
function InfoMessage:onTapClose() ui:close(self); return true end
InfoMessage.onAnyKeyPressed = InfoMessage.onTapClose
package.loaded["ui/widget/infomessage"] = InfoMessage
local stock_close = ui.close
dofile(patch)
assert(ui.close ~= stock_close, "patch did not wrap UIManager:close")

local function check(ok, message) if not ok then error(message, 2) end end

-- One repaint: run the refresh callbacks queued since the last frame, as _repaint does after painting.
local function frame()
    local modes = {}
    local funcs = ui._refresh_func_stack
    ui._refresh_func_stack = {}
    for _, func in ipairs(funcs) do
        local mode = func()
        if mode then modes[#modes + 1] = mode end
    end
    ui._dirty = {}
    requested = {}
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
    ui._window_stack, ui._refresh_func_stack, ui._dirty = {}, {}, {}
    reader = window{ name = "ReaderUI", document = {}, covers_fullscreen = true }
    player = window{ _plugin_chrome = true, ui_widget = reader, _minimized = true }
    ui:show(reader)
    frame()
end

-- 🧾 A panel over a book, with the corner player above the page: one full refresh.
openBook()
ui:show(player)
local panel = window{ name = "KoboMenuPanel" }
ui:show(panel); frame()
ui:close(panel)
check(fulls() == 1, "panel close over a book should flash once")
check(fulls() == 0, "the refresh must not repeat on later frames")

-- 🔁 Close and replace: the panel closes to open a sheet; flash only after the sheet closes.
local sheet = window{ name = "KoboActionSheet" }
ui:show(panel); frame()
ui:close(panel); ui:show(sheet)
check(fulls() == 0, "no flash while the replacing sheet is open")
ui:close(sheet)
check(fulls() == 1, "flash once after the replacing sheet closes")

-- 🪆 Nested dialogs: only the last close flashes.
local outer, inner = window{ name = "Outer" }, window{ name = "Inner" }
ui:show(outer); ui:show(inner); frame()
ui:close(inner)
check(fulls() == 0, "a dialog still covers the book")
ui:close(outer)
check(fulls() == 1, "flash after the outer dialog closes")

-- 🍞 Toasts, invisible windows and marked overlays never flash and never block the flash.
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

-- ⏱️ Timed notices and the keyboard never start a flash...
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

-- 💬 Notices that only tell (stock InfoMessage, with no timeout) start no flash either,
-- but let a pending one run; a dialog that asks, built on the same Widget base, still flashes.
local progress = InfoMessage:extend(window{ text = "Connecting" })
ui:show(progress); frame()
ui:close(progress)
check(fulls() == 0, "an untimed notice flashed when it closed")
progress = InfoMessage:extend(window{ text = "Connecting" })
ui:show(panel); frame()
ui:close(panel); ui:show(progress)
check(fulls() == 0, "no flash under an untimed notice")
ui:close(progress)
check(fulls() == 1, "flash once the untimed notice over the closed menu goes")
local confirm = Widget:extend(window{ name = "ConfirmBox" })
ui:show(confirm); frame()
ui:close(confirm)
check(fulls() == 1, "a dialog that asks should still flash")
-- 👆 An untimed notice the reader taps or keys away is a dialog: it flashes. A timed one stays quiet.
for _, dismiss in ipairs({ "onTapClose", "onAnyKeyPressed" }) do
    local told = InfoMessage:extend(window{ text = "Saved" })
    ui:show(told); frame()
    told[dismiss](told)
    check(fulls() == 1, "an untimed notice dismissed by " .. dismiss .. " should flash")
end
local timed = InfoMessage:extend(window{ text = "Saved", timeout = 3 })
ui:show(timed); frame()
timed:onTapClose()
check(fulls() == 0, "a timed notice tapped away flashed")

-- 🎧 The narration player hiding, showing or rebuilding never flashes.
ui:close(player)
check(fulls() == 0, "corner player hide flashed")
ui:show(player, "ui"); frame()
player._minimized = false; player.covers_fullscreen = true
ui:close(player)
check(fulls() == 0, "expanded player close flashed")
ui:show(player); frame()
local speed = window{ _plugin_chrome = true, name = "SpeedDialog" }
ui:show(speed); frame()
ui:close(speed)
check(fulls() == 0, "a dialog over the expanded player covers no book page")
player._minimized = true; player.covers_fullscreen = false
ui:show(speed); frame()
ui:close(speed)
check(fulls() == 1, "a narration dialog over the page is a dialog")

-- 📝 Sentence changes, seeks and page turns repaint without closing anything.
ui:setDirty("all", "ui"); ui:setDirty(reader, "partial")
check(fulls() == 0, "a repaint flashed")

-- 🌙 The sleep screen keeps stock's own refresh.
for _, name in ipairs({ "ScreenSaver", "ScreenSaverLock" }) do
    local saver = window{ name = name, covers_fullscreen = true }
    ui:show(saver); frame()
    ui:close(saver)
    check(fulls() == 0, name .. " close added a flash")
end
-- 💤 A dialog closed while the sleep screen is up leaves nothing for after the wake.
for _, name in ipairs({ "ScreenSaver", "ScreenSaverLock" }) do
    local picker = window{ name = "HeadphonePicker" }
    local saver = window{ name = name, covers_fullscreen = true }
    ui:show(picker); ui:show(saver); frame()
    ui:close(picker)
    check(fulls() == 0, "a close under the sleep screen flashed")
    ui:close(saver)
    check(fulls() == 0, name .. " close added a flash")
    local wake_notice = window{ timeout = 3 }
    ui:show(wake_notice); frame()
    ui:close(wake_notice)
    check(fulls() == 0, "a flash left from sleep ran after the wake")
end

-- ⚡ A close that already asks for a full refresh gets no second one.
ui:show(panel); frame()
ui:close(panel, "full")
check(requested[1] == "full" and fulls() == 0, "a full close got a second full refresh")

-- 📕 Closing the book: no flash while it tears down, nor after it is gone.
ui:show(panel); frame()
reader.tearing_down = true
ui:close(panel)
check(fulls() == 0, "flash while the book tears down")
reader.tearing_down = nil
ui:show(panel); frame()
ui:close(panel); ui:close(reader)
check(fulls() == 0, "flash after the book closed")

-- 🏠 Home and closes of windows not on the stack are left alone.
ui._window_stack = {}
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
    check(fulls() == 0, "no second full refresh queued")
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

-- 🛡️ Fail closed: an unknown UIManager keeps its close.
local fake_close = function() end
package.loaded["ui/uimanager"] = { close = fake_close, setDirty = noop, topdown_widgets_iter = noop }
dofile(patch)
check(package.loaded["ui/uimanager"].close == fake_close, "patch wrapped an unknown UIManager")

print("Reader close refresh: menus, nesting, overlays, notices, taps, dialogs, player, sleep, teardown and Home passed.")
