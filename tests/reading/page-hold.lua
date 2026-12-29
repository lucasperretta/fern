-- run-host:
-- covers: patches/2-physical-page-hold.lua
-- tier: everyday
-- With Act on button down off, holding a page button (2-physical-page-hold.lua) jumps to the first or last page
-- of Home, or to the beginning or end of the book, once and on release. A tap still turns one page however late it
-- is handled; windows above, subfolders, modifiers and a turned screen keep stock's page turn or drop the press.
-- With it on, the default, the page turns once as the button goes down and a hold does nothing.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local eq = T.eq
local k = T.koreader()
local UIManager, Input = k.ui.manager, k.device.input
T.module("apps/filemanager/filemanagerutil", { getHomeFolder = function() return "/Books/" end })

-- Stock's side: which logical key a button gives, and the page turns that reach the windows.
local FORWARD, BACK = 194, 193
local rotation, inverse, turned = 0, false, {}
function k.screen.getRotationMode() return rotation end
function Input:handleKeyBoardEv(event)
    local forward = (event.code == FORWARD) ~= inverse
    return { handler = event.handler, args = { { key = forward and "RPgFwd" or "RPgBack", modifiers = event.modifiers or {} } } }
end
function UIManager:handleInputEvent(event) turned[#turned + 1] = event.handler .. ":" .. event.args[1].key end
Input.event_map = { [FORWARD] = "RPgFwd", [BACK] = "RPgBack", [116] = "Power" }
function Input:handlePowerManagementOnlyEv(event) return event.value == 0 and "PowerRelease" or nil end
T.patch("2-physical-page-hold")

-- Wake up on page-turn button press: on by default, set once, so turning it off holds over a restart.
eq(G_reader_settings:isTrue("pageturn_power"), true, "page buttons wake the Kobo by default")
G_reader_settings:delSetting("pageturn_power") -- what KOReader's switch does when it is turned off
T.patch("2-physical-page-hold")
eq(G_reader_settings:hasNot("pageturn_power"), true, "turned off: stays off at the next start")
G_reader_settings:delSetting("fern_page_wake_initialized")
G_reader_settings:makeFalse("pageturn_power")
T.patch("2-physical-page-hold")
eq(G_reader_settings:isFalse("pageturn_power"), true, "an explicit off from before is kept")
-- Input is also held back awake, such as while a book opens: only a sleeping Kobo takes a page button for power.
local Device = require("device")
Device.screen_saver_mode = false
for _, code in ipairs({ FORWARD, BACK }) do
    eq(Input:handlePowerManagementOnlyEv{ code = code, value = 0 }, nil, "awake: a page button never sends it to sleep")
end
eq(Input:handlePowerManagementOnlyEv{ code = 116, value = 0 }, "PowerRelease", "awake: the power button still works")
Device.screen_saver_mode = true
for _, code in ipairs({ FORWARD, BACK }) do
    eq(Input:handlePowerManagementOnlyEv{ code = code, value = 0 }, "PowerRelease", "asleep: a page button wakes it")
end
Device.screen_saver_mode = false
local function onDown(on) G_reader_settings:saveSetting("audiobook_settings", { page_buttons_on_down = on }) end
onDown(false)

local chooser = { name = "filemanager", path = "/Books", page = 3, page_num = 7 }
local home = { file_chooser = chooser }
chooser.ui = home
function chooser:onFirstPage() self.page = 1 end
function chooser:onLastPage() self.page = self.page_num end
local jumps = {}
local reader = { name = "ReaderUI", document = {} }
function reader:handleEvent(event)
    if event.handler:find("^onGoTo") then jumps[#jumps + 1] = event.handler end
end
local dialog = { name = "dialog" }

local function show(...)
    k.ui.reset()
    for _, window in ipairs({ ... }) do UIManager:show(window) end
end
local function emit(code, name, modifiers, time)
    local event = Input:handleKeyBoardEv{ code = code, handler = "on" .. name, modifiers = modifiers, time = time }
    if event then UIManager:handleInputEvent(event) end
end
local function press(code, modifiers) emit(code, "KeyPress", modifiers, { sec = 123, usec = 100000 }) end
local function release(code, duration_us)
    local us = 100000 + duration_us
    emit(code, "KeyRelease", nil, { sec = 123 + math.floor(us / 1000000), usec = us % 1000000 })
end
local function hold(code, duration_us) press(code); release(code, duration_us) end

-- A quick tap with a delayed dispatch, including an unexpected repeat, must turn one page.
show(home)
press(FORWARD)
eq(#turned, 0, "tap: nothing before the release")
emit(FORWARD, "KeyRepeat")
eq(#turned, 0, "tap: a repeat does nothing")
k.ui.advance(2) -- the release is handled late
release(FORWARD, 80000)
eq(chooser.page, 3, "tap: no jump")
eq(#turned, 2, "tap: one press and one release reach the page")
eq(turned[1], "onKeyPress:RPgFwd", "tap: the press")
eq(turned[2], "onKeyRelease:RPgFwd", "tap: the release")

-- Holds jump once on release, including across the seconds boundary.
press(FORWARD)
eq(chooser.page, 3, "hold: nothing before the release")
emit(FORWARD, "KeyRepeat"); release(FORWARD, 550000)
eq(chooser.page, 7, "hold forward: the last page of Home")
hold(BACK, 1200000)
eq(chooser.page, 1, "hold back: the first page of Home")
eq(#turned, 2, "holds turn no page")

-- Logical direction is preserved even when buttons are inverted.
inverse = true
hold(BACK, 600000)
eq(chooser.page, 7, "inverted buttons: the lower button goes to the last page")
inverse = false

-- An open book under the minified player still jumps via stock reader actions.
local minified = { _plugin_chrome = true, _minimized = true, ui_widget = reader }
show(reader, minified, { toast = true })
hold(FORWARD, 600000)
eq(table.concat(jumps, ","), "onGoToEnd", "book, hold forward: the end")
hold(BACK, 600000)
eq(table.concat(jumps, ","), "onGoToEnd,onGoToBeginning", "book, hold back: the beginning")
eq(#turned, 2, "book: holds turn no page")

-- Modifiers, subfolders, and dialogs retain stock behavior.
press(FORWARD, { Shift = true })
eq(#turned, 3, "a modifier: stock's key")
show(reader, dialog, minified)
press(FORWARD)
eq(#turned, 4, "a dialog above the book: stock's key")
show(home); chooser.path = "/Books/Subfolder"
press(BACK)
eq(#turned, 5, "a subfolder: stock's key")
chooser.path = "/Books"

-- Ignore a release after the view or rotation changes.
chooser.page, jumps = 3, {}
press(FORWARD); show(home, dialog); release(FORWARD, 600000)
eq(chooser.page, 3, "a dialog opened during the hold: no jump")
eq(#turned, 5, "a dialog opened during the hold: no page turn")
show(home)
press(FORWARD); rotation = 1; inverse = true; release(FORWARD, 100000)
eq(#turned, 5, "the screen turned during a tap: no page turn")
rotation, inverse = 0, false
press(FORWARD); show(reader); release(FORWARD, 600000)
eq(#jumps, 0, "a book opened during the hold: no jump in it")
eq(#turned, 5, "a book opened during the hold: no page turn")

jumps = {}
show(reader)
press(FORWARD); reader.document = {}; release(FORWARD, 600000)
eq(#jumps, 0, "another book in the same window during the hold: no jump in it")
eq(#turned, 5, "another book in the same window during the hold: no page turn")

-- An event without timing can still turn a page but cannot trigger a jump.
show(home)
emit(FORWARD, "KeyPress"); emit(FORWARD, "KeyRelease")
eq(chooser.page, 3, "no timing: no jump")
eq(#turned, 7, "no timing: the page turns")

-- ── Act on button down, on by default ───────────────────────────────────
local function got(expected, what)
    eq(table.concat(turned, " "), expected, what)
    turned = {}
end
turned, jumps, chooser.page = {}, {}, 3
for _, saved in ipairs({ "nothing", "older" }) do
    G_reader_settings:saveSetting("audiobook_settings", saved == "older"
        and { page_buttons_press = "volume", page_buttons_hold = "play_speed" } or nil)
    for name, window in pairs({ Home = home, book = reader }) do
        local what = ("on down, %s, %s saved: "):format(name, saved)
        show(window)
        press(FORWARD)
        got("onKeyPress:RPgFwd", what .. "the page turns before the release")
        for _ = 1, 3 do emit(FORWARD, "KeyRepeat") end
        got("", what .. "repeats do nothing")
        release(FORWARD, 1500000)
        got("onKeyRelease:RPgFwd", what .. "only the release follows")
        hold(BACK, 600000)
        got("onKeyPress:RPgBack onKeyRelease:RPgBack", what .. "a hold is one press")
        hold(FORWARD, 80000); hold(FORWARD, 80000)
        got("onKeyPress:RPgFwd onKeyRelease:RPgFwd onKeyPress:RPgFwd onKeyRelease:RPgFwd", what .. "two presses, two turns")
    end
end
eq(#jumps, 0, "on down: no jump in the book")
eq(chooser.page, 3, "on down: no jump on Home")
eq(G_reader_settings:readSetting("audiobook_settings").page_buttons_on_down, nil, "a press saves nothing")

-- What goes on to stock still does, with its repeats.
show(reader, dialog)
press(FORWARD); emit(FORWARD, "KeyRepeat"); release(FORWARD, 80000)
got("onKeyPress:RPgFwd onKeyRepeat:RPgFwd onKeyRelease:RPgFwd", "on down, a dialog in front: stock's key")
show(reader)
press(FORWARD, { Shift = true }); emit(FORWARD, "KeyRepeat")
got("onKeyPress:RPgFwd onKeyRepeat:RPgFwd", "on down, a modifier: stock's key")
k.device.screen_saver_mode = true
press(FORWARD); emit(FORWARD, "KeyRepeat"); release(FORWARD, 80000)
got("onKeyPress:RPgFwd onKeyRepeat:RPgFwd onKeyRelease:RPgFwd", "on down, the Sleep screen: stock's key")
k.device.screen_saver_mode = false

-- Whatever happens between down and release: one turn, and the next press is a new one.
for what, between in pairs({
    ["a window opened"] = function() show(reader, dialog) end,
    ["another book"] = function() reader.document = {} end,
    ["Home came back"] = function() show(home) end,
    ["the screen turned"] = function() rotation = 1; inverse = true end,
}) do
    show(reader)
    press(FORWARD); between(); emit(FORWARD, "KeyRepeat"); release(FORWARD, 900000)
    got("onKeyPress:RPgFwd", "on down, " .. what .. ": the one turn from the press")
    rotation, inverse = 0, false
    show(reader)
    hold(BACK, 80000)
    got("onKeyPress:RPgBack onKeyRelease:RPgBack", "on down, " .. what .. ": the next press turns once")
end
press(FORWARD) -- asleep before the release
turned = {}
press(FORWARD); release(FORWARD, 80000)
got("onKeyPress:RPgFwd onKeyRelease:RPgFwd", "on down: a press whose release never came leaves nothing behind")

-- A release during sleep never reaches UIManager. Closing the book must
-- free the reader and document before another press of the same button.
local weak = setmetatable({}, { __mode = "v" })
local function closeAfterSleep()
    local book = { name = "ReaderUI", document = {} }
    weak[1], weak[2] = book, book.document
    show(book)
    press(FORWARD)
    Device.screen_saver_mode = true
    eq(Input:handlePowerManagementOnlyEv{ code = FORWARD, value = 0 }, "PowerRelease", "wake still works")
    Device.screen_saver_mode = false
    book.document = nil
    show(home)
end
closeAfterSleep()
collectgarbage()
collectgarbage()
eq(weak[1], nil, "the interrupted press lets go of the reader")
eq(weak[2], nil, "the interrupted press lets go of the document")
got("onKeyPress:RPgFwd", "the interrupted press turned one page")
show(reader)

-- The setting counts at the press, without a restart.
onDown(false)
press(FORWARD); onDown(true); release(FORWARD, 80000)
got("onKeyPress:RPgFwd onKeyRelease:RPgFwd", "turned on while the button is down: one turn, on the release")
press(FORWARD); onDown(false); emit(FORWARD, "KeyRepeat"); release(FORWARD, 900000)
got("onKeyPress:RPgFwd onKeyRelease:RPgFwd", "turned off while the button is down: one turn, no jump")
eq(#jumps, 0, "a changed setting: no jump")
hold(FORWARD, 600000)
eq(table.concat(jumps, ","), "onGoToEnd", "off again: a hold jumps")
T.finish()
