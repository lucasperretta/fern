-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg icons/lucide-fine/*.svg
-- covers: patches/*.lua patches/storyteller-home/*.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- tier: everyday
-- A finger that moves down from Home's top edge opens the panel while it is still on the screen, as in a book.
-- The rest of that touch does nothing, and every other touch does what it did. The touches go through stock's own
-- gesture detector, and Home and the book have stock's own menu modules.
require("jit.opt").start("maxtrace=8000", "sizemcode=128", "maxmcode=65536", "maxside=4000", "tryside=64")
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
-- It is always the same minute: the status bar's clock would draw its own update when the minute changes.
local now, realTime, realDate = os.time({ year = 2026, month = 6, day = 15, hour = 10 }), os.time, os.date
os.time = function(at) return at and realTime(at) or now end
os.date = function(format, at) return realDate(format, at or now) end
local H = T.use("bars")
local home, manager, screen = H.home, k.ui.manager, k.screen
local Event = require("ui/event")
for _, name in ipairs({ "document/credocument", "ui/data/ocr" }) do
    T.module(name, setmetatable({}, { __index = function() return function() return {} end end }))
end
local W = T.use("widgets")
T.module("ui/widget/imagewidget", W.IconWidget)
local icon = W.IconWidget.init
function W.IconWidget:init() self.icon = self.icon or self.file; return icon(self) end
for _, name in ipairs({ "apps/cloudstorage/cloudstorage", "ui/widget/keyvaluepage" }) do T.module(name, {}) end
package.loaded["apps/filemanager/filemanagermenu"], package.loaded["apps/reader/modules/readermenu"] = nil, nil
local FileManagerMenu, ReaderMenu = require("apps/filemanager/filemanagermenu"), require("apps/reader/modules/readermenu")
local stock_menus = 0 -- how often KOReader's own menu was asked for
for _, Menu in ipairs({ FileManagerMenu, ReaderMenu }) do
    Menu.onShowMenu = function() stock_menus = stock_menus + 1; return true end
    Menu.setUpdateItemTable = function(self) self.tab_item_table = { { { id = "one", text = "One", callback = function() end } } } end
end
H.start()
T.patch("2-kobo-menu-panel")
W.TextWidget.use_xtext = false -- the panel's titles

-- ── A finger on the screen ──────────────────────────────────────────────
local input = k.device.input
input.main_finger_slot, input.tap_interval_override, input.disable_double_tap = 0, false, true
local held = {} -- the timer of each finger that rests
function input:setTimeout(slot, _, done, from, delay) held[slot] = { done = done, due = from + delay } end
function input:clearTimeout(slot) held[slot] = nil end
local GestureDetector = require("device/gesturedetector")
local detector = GestureDetector:new{ screen = screen, input = input }
input.gesture_detector = detector
local updates, gestures = {}, {}
for _, mode in ipairs({ "UI", "Partial", "FlashUI", "Full", "Fast" }) do
    screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h)
        updates[#updates + 1] = ("%s %d,%d %dx%d"):format(mode, x, y, w, h)
    end
end
local function frame() k.ui.tick(); manager:_repaint(); local list = table.concat(updates, "; "); updates = {}; return list end
local waiting -- while the screen is busy: the gestures that reach Home together, after it
local function send(ges)
    if waiting then waiting[#waiting + 1] = ges; return end
    ges = detector:adjustGesCoordinate(ges)
    gestures[#gestures + 1] = ges.ges .. (ges.direction and " " .. ges.direction or "")
    manager:sendEvent(Event:new("Gesture", ges))
end
-- One report of the touch screen for one finger; x is nil when it lifts. The places are the picture's.
local function report(slot, x, y)
    local tev = detector.active_contacts[slot] and detector.active_contacts[slot].current_tev or { slot = slot }
    if x and screen:getRotationMode() == 1 then x, y = y, screen:getWidth() - x end
    tev.id, tev.x, tev.y, tev.timev = x and slot or -1, x or tev.x, y or tev.y, k.clock
    for _, ges in ipairs(detector:feedEvent({ tev })) do send(ges) end
end
-- A finger from the first place to the last, then up; `pause` is the time between two reports. Returns the updates
-- of each step; `watch` is called after each of them.
local function drag(points, pause, watch)
    gestures = {}
    local list = {}
    for i = 1, #points + 1 do
        k.clock = k.clock + (pause or 20) * 1000
        for slot = 0, 1 do
            local timer = held[slot]
            if timer and timer.due <= k.clock then
                local ges = timer.done()
                held[slot] = nil
                if ges then send(ges) end
            end
        end
        report(0, points[i] and points[i][1], points[i] and points[i][2])
        list[i] = frame()
        if watch then watch(i) end
    end
    return list
end
local SLOW = 200 -- six reports take longer than a swipe may
local function ui() return home.manager.instance end
local function panel() return ui()._kobo_panel end
local function shut(what)
    if panel() then panel():closeMenu() end
    frame()
    check(not panel(), what .. ": the panel closes")
end
local function picture()
    local size = screen.bb.stride * screen.bb:getHeight()
    local copy = require("ffi").new("uint8_t[?]", size)
    require("ffi").copy(copy, screen.bb.data, size)
    return copy
end
local function down(x) return { { x, 20 }, { x, 60 }, { x + 4, 120 }, { x + 6, 190 }, { x + 6, 600 }, { x + 6, 900 } } end

-- ── Home ────────────────────────────────────────────────────────────────
frame()
local page = function() return home.chooser().page end
for _, sideways in ipairs({ false, true }) do
    home.rotate(sideways)
    frame()
    local width = screen:getWidth()
    for _, night in ipairs({ false, true }) do
        if screen.night_mode ~= night then screen:toggleNightMode() end
        manager:setDirty("all", "full"); frame()
        package.loaded.kobo_menu_panel.show("home", ui(), ui().menu); frame()
        local usual = picture() -- the panel as every other way opens it
        shut("the usual panel")
        for _, pause in ipairs({ 20, SLOW }) do
            local what = ("%s, %s, %s"):format(sideways and "sideways" or "upright", night and "Night" or "Light",
                pause == SLOW and "a slow drag" or "a swipe")
            local opened, first
            local list = drag(down(width / 2), pause, function(i)
                if panel() and not opened then opened, first = i, panel() end
            end)
            eq(opened, 3, what .. ": the panel opens while the finger is still moving")
            check(gestures[2] == "pan south" and gestures[#gestures] == (pause == SLOW and "pan_release" or "swipe south"),
                what .. ": the touch is the one it should be: " .. table.concat(gestures, ", "))
            eq(list[3], ("FlashUI 0,0 %dx%d"):format(width, first and first.top + first.dimen.h or 0), what .. ": with one update, the usual one")
            list[3] = ""
            eq(table.concat(list), "", what .. ": and no other")
            eq(panel(), first, what .. ": the same panel stays")
            check(require("ffi").C.memcmp(usual, screen.bb.data, require("ffi").sizeof(usual)) == 0, what .. ": the usual picture")
            shut(what)
        end
    end
    if screen.night_mode then screen:toggleNightMode() end
end
home.rotate(false)
frame()

do -- Wherever the finger goes next, nothing happens; the next touch counts again.
    local acted = 0
    for name, rest in pairs({
        left = { { 300, 400 }, { 100, 420 } }, right = { { 900, 400 }, { 1200, 420 } }, ["back up"] = { { 632, 500 }, { 640, 90 }, { 640, 5 } },
        ["over a row"] = { { 632, 300 }, { 632, 330 } }, ["off the panel"] = { { 632, 1300 }, { 632, 1670 } } }) do
        for _, pause in ipairs({ 20, SLOW }) do
            local points = { { 632, 20 }, { 632, 120 } }
            for _, point in ipairs(rest) do points[#points + 1] = point end
            local before, first = page(), nil
            local list = drag(points, pause, function(i)
                if i == 2 then
                    first = panel()
                    for _, method in ipairs({ "onMenuSelect", "switchMenuTab", "onNextPage", "onPrevPage", "backToUpperMenu" }) do
                        local own = first[method]
                        first[method] = function(...) acted = acted + 1; return own(...) end
                    end
                end
            end)
            check(first and panel() == first, "then " .. name .. ": the panel stays open")
            eq(table.concat(list, "", 3), "", "then " .. name .. ": nothing is drawn")
            eq(acted, 0, "then " .. name .. ": no row, tab or page of the panel moves")
            eq(page(), before, "then " .. name .. ": Home keeps its page")
            local bottom = first.dimen.y + first.dimen.h
            drag({ { 640, bottom - 20 }, { 640, bottom - 120 }, { 640, bottom - 200 } }) -- a new touch: up, which closes it
            check(not panel(), "then " .. name .. ": the next touch counts")
        end
    end
end

do -- A second finger that taps while the first is still down.
    drag({ { 632, 20 }, { 632, 120 }, { 632, 180 } }, 20, function(i)
        if i ~= 3 then return end
        local first = panel()
        for _ = 1, 2 do
            report(1, 200, 1500); k.clock = k.clock + 20000; report(1)
            eq(gestures[#gestures], "tap", "a second finger taps")
            eq(frame(), "", "its tap draws nothing")
            check(panel() == first, "and does not close the panel")
            k.clock = k.clock + 200000
        end
    end)
    check(panel(), "nor does the lift of the first")
    drag({ { 632, 1500 } })
    check(not panel(), "a tap beside the panel then closes it")
end

-- A thumb lands once the panel is open, and stays. When the finger that opened the panel is gone, the next touch counts.
for _, sideways in ipairs({ false, true }) do
    home.rotate(sideways)
    frame()
    for _, pause in ipairs({ 20, SLOW }) do
        for _, step in ipairs({ 4, 6 }) do
            for _, target in ipairs({ "a category", "×", "beside the panel" }) do
                local what = ("a thumb that rests, %s, %s, landing %s the finger's last movement"):format(
                    sideways and "sideways" or "upright", pause == SLOW and "a slow drag" or "a swipe", step == 4 and "before" or "after")
                local first
                local list = drag(down(632), pause, function(i)
                    first = first or panel()
                    if i == step then report(1, 1000, screen:getHeight() - 60) end
                end)
                local lifted = gestures[#gestures]
                check(first and panel() == first, what .. ": the panel stays open")
                eq(table.concat(list, "", 4), "", what .. ": nothing is drawn")
                local x, y, tab = 200, screen:getHeight() - 60, first.cur_tab
                if target ~= "beside the panel" then
                    local place = first.parts.rail[tab == 2 and 3 or 2].widget.dimen
                    for _, part in ipairs(target == "×" and first.parts.head or {}) do
                        if part.widget.icon_name == "x" then place = part.widget.dimen end
                    end
                    x, y = place.x + place.w / 2, place.y + place.h / 2
                end
                k.clock = k.clock + 1000000
                report(1, 1001, screen:getHeight() - 61) -- it trembles; without this the tap would be one of two fingers
                drag({ { x, y } })
                eq(gestures[#gestures], "tap", what .. ": the next touch is a tap")
                if target == "a category" then
                    check(panel() == first and first.cur_tab ~= tab, what .. ", lift " .. lifted .. ": a tap on a category counts")
                else
                    check(not panel(), what .. ", lift " .. lifted .. ": a tap closes the panel: " .. target)
                end
                local open = panel()
                report(1); frame()
                eq(panel(), open, what .. ": the thumb's lift does nothing")
                if open then shut(what) end
            end
        end
    end
end
home.rotate(false)
frame()

-- What the fingers did while the screen drew the panel reaches it in one go, after the lift.
for _, thumb in ipairs({ false, true }) do
    for _, pause in ipairs({ 20, SLOW }) do
        local what = ("while the screen is busy, %s%s"):format(pause == SLOW and "a slow drag" or "a swipe", thumb and ", a thumb lands" or "")
        local first
        drag(down(632), pause, function(i)
            if i == 3 then first, waiting = panel(), {} end
            if i == 4 and thumb then report(1, 1000, 1500) end
        end)
        local late = waiting
        waiting = nil
        for _, ges in ipairs(late) do send(ges) end
        eq(frame(), "", what .. ": nothing is drawn: " .. table.concat(gestures, ", "))
        check(first and panel() == first, what .. ": the panel stays open")
        if thumb then k.clock = k.clock + 1000000; report(1, 1001, 1501) end
        drag({ { 632, 1600 } })
        check(not panel(), what .. ": the next tap closes it")
        report(1)
    end
end

do -- A hand that rests on the screen all along, and a thumb.
    report(2, 2, 1000) -- beside the covers
    drag(down(632), 20, function(i) if i == 5 then report(1, 1000, 1500) end end)
    check(panel(), "a hand on the screen: the panel opens and stays: " .. table.concat(gestures, ", "))
    k.clock = k.clock + 1000000
    report(1, 1001, 1501)
    drag({ { 632, 1600 } })
    check(not panel(), "a hand on the screen: the next tap closes it")
    report(1); report(2); frame()
end

do -- The panel closes under the finger, for example by an event: this touch opens no other.
    local opened = 0
    drag({ { 632, 20 }, { 632, 100 }, { 632, 130 }, { 632, 180 } }, 20, function(i)
        if i == 2 then package.loaded.kobo_menu_panel.close(ui()); frame() end
        if i > 2 and panel() then opened = opened + 1 end
    end)
    check(opened == 0 and not panel(), "a panel closed under the finger does not come back")
    drag(down(632))
    check(panel(), "the next drag opens it")
    shut("once more")
    drag(down(632), SLOW, function(i) if i == 3 then shut("under a slow drag") end end)
    check(not panel(), "nor does it come back at the end of a slow drag")
    drag(down(632))
    check(panel(), "and the next drag opens it again")
    shut("again")
end

-- ── What stays as it was ────────────────────────────────────────────────
do
    local function lift(what, points, pause, opens)
        local moving = false
        drag(points, pause, function(i) if i <= #points and panel() then moving = true end end)
        check(not moving, what .. ": nothing opens while the finger moves")
        eq(panel() ~= nil, opens or false, what .. (opens and ": the panel opens at the lift, as before" or ": no panel"))
        if panel() then shut(what) end
        eq(#k.ui.windows(), 1, what .. ": Home alone is on the screen")
    end
    lift("a swipe from below the edge zone", { { 632, 500 }, { 632, 700 }, { 632, 1000 } })
    lift("a slow one", { { 632, 500 }, { 632, 700 }, { 632, 1000 } }, 2 * SLOW)
    lift("a swipe up from the bottom", { { 632, 1660 }, { 632, 1500 }, { 632, 1200 } }, 20, true)
    lift("a slow drag up from the bottom", { { 632, 1660 }, { 632, 1500 }, { 632, 1200 } }, 2 * SLOW)
    lift("a swipe that leaves the zone before it is one", { { 100, 200 }, { 100, 400 } }, 20, true)
    lift("a swipe from beside the zone into it", { { 290, 220 }, { 325, 310 }, { 400, 600 } })
    lift("a sideways swipe over the status bar", { { 300, 60 }, { 500, 62 }, { 900, 64 } })
    local opened, popups = {}, H.status().popups
    local open = popups.open
    popups.open = function(action) opened[#opened + 1] = action end
    local wifi = H.status().slots[H.slot.WIFI].region
    local x = wifi.x + wifi.w / 2
    lift("a tap on the Wi-Fi mark", { { x, 40 } })
    lift("a tap of a finger that slips", { { x, 40 }, { x + 3, 42 } }, SLOW)
    eq(table.concat(opened, " "), "wifi wifi", "a tap on the Wi-Fi mark opens its popup")
    lift("a hold on it", { { x, 40 }, { x, 41 }, { x, 41 } }, SLOW)
    check(table.concat(gestures, " "):find("^touch hold"), "a hold is one: " .. table.concat(gestures, " "))
    lift("a held finger that then moves down", { { x, 40 }, { x, 41 }, { x, 41 }, { x, 140 }, { x, 600 } }, SLOW)
    check(table.concat(gestures, " "):find("hold_pan south"), "it moves: " .. table.concat(gestures, " "))
    popups.open = open

    -- The mouse wheel, as stock's SDL device sends it.
    home.chooser():onGotoPage(2)
    local at = require("ui/geometry"):new{ x = 0, y = 0, w = 0, h = 0 }
    manager:sendEvent(Event:new("Pan", nil, { ges = "pan", distance = 200, relative = { x = 0, y = 200 }, pos = at,
        time = k.clock, mousewheel_direction = 2, direction = "south" }))
    check(not panel(), "the mouse wheel over the top edge opens nothing")
    eq(page(), 1, "and goes to the page before")

    -- The Search field takes what begins on it.
    local Field = W.class{ dimen = require("ui/geometry"):new{ x = 0, y = 0, w = 1264, h = 117 } }
    home.chooser()._library_search_overlay = Field:new{}
    lift("a drag from the Search field", { { 632, 20 }, { 632, 130 }, { 632, 190 }, { 632, 600 } })
    home.chooser()._library_search_overlay = nil

    ui().menu.activation_menu = "tap"
    lift("the menu opens with a tap only", down(632))
    ui().menu.activation_menu = "swipe_tap"
    home.show("/library/Sea")
    lift("a folder", down(632), 20, true)
    lift("a folder, slowly", down(632), SLOW)
    home.show("/library")

    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    stock_menus = 0
    lift("the panel is off", down(632))
    eq(stock_menus, 1, "KOReader's menu opens at the lift")
    G_reader_settings:delSetting("kobo_menu_panel_off")
    -- A panel that cannot open: tried once while the finger moves, then KOReader's menu at the lift.
    local bar, tries, warn = H.chrome.StatusBar.height, 0, package.loaded.logger.warn
    package.loaded.logger.warn = function() end
    H.chrome.StatusBar.height = function() tries = tries + 1; error("broken on purpose") end
    stock_menus = 0
    local points = down(632)
    table.insert(points, 4, { 632, 170 })
    lift("a panel that cannot open", points)
    check(tries == 2 and stock_menus == 1, "is tried once in the drag and once at the lift, then KOReader's menu opens: " .. tries .. ", " .. stock_menus)
    H.chrome.StatusBar.height, package.loaded.logger.warn = bar, warn
    drag(down(632))
    check(panel(), "a panel that works again opens")
    shut("and closes")
end

do -- A book: the same drag opens its panel at the same step. What follows goes to that panel, as before.
    local reader = require("ui/widget/container/inputcontainer"):extend{ covers_fullscreen = true }:new{ document = {} }
    reader.menu = ReaderMenu:new{ ui = reader }
    reader.menu:initGesListener()
    reader[1] = reader.menu
    manager:show(reader, "full"); frame()
    for _, pause in ipairs({ 20, SLOW }) do
        local opened, seen = nil, 0
        drag(down(632), pause, function(i)
            local open = reader._kobo_panel
            if open and not opened then
                opened = i
                local own = open.handleEvent
                function open:handleEvent(event)
                    if event.handler == "onGesture" then seen = seen + 1 end
                    return own(self, event)
                end
            end
        end)
        eq(opened, 3, "a book's panel opens at the same step of the drag")
        eq(seen, 4, "and it still sees the rest of the touch")
        reader._kobo_panel:closeMenu(); frame()
    end
end
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
