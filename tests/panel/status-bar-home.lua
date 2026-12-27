-- run-host:
-- covers: patches/kobo-status-bar.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/KoboBatteryIcon.lua
-- tier: everyday
-- The Home control in the status bar while the panel is open in a book. On touch its square turns black with a
-- white house. A finished tap or a long press goes Home and leaves the mark for Home's own drawing to cover; every
-- other end of the touch takes it away and leaves the book open. The fingers here go through stock's gesture detector.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local BACK, BATTERY, SEARCH = 1, 2, 8
local X, Y = 60, 50 -- a place on the Home control
local WHITE, BLACK = { 255, 255, 255 }, { 0, 0, 0 }

for _, form in ipairs({ { "portrait", 1264, 1680 }, { "landscape", 1680, 1264 } }) do
    local shape, width = form[1], form[2]
    local k = T.koreader({ width = width, height = form[3] })
    local bar = T.use("status-bar")
    local Event, BB = require("ui/event"), require("ffi/blitbuffer")
    local ui, manager, refreshes, opened = k.ui, k.ui.manager, bar.refreshes, bar.opened
    local height = bar.StatusBar.height()
    local RAIL, LINE = 136, 2
    local BOX_W, BOX_H = RAIL - LINE, height - LINE

    -- ── Fingers ─────────────────────────────────────────────────────────
    local detector, timers, status
    local sent = {} -- the gestures KOReader made of them
    local function send(gestures)
        for _, gesture in ipairs(gestures) do
            sent[#sent + 1] = gesture.ges
            status:handleEvent(Event:new("Gesture", detector:adjustGesCoordinate(gesture)))
        end
    end
    local slots = {}
    -- One input frame: { slot, x, y } moves or lands a finger, { slot } lifts it.
    local function fingers(...)
        local frame = {}
        for i, f in ipairs({ ... }) do
            local slot = slots[f[1]] or { slot = f[1] }
            slots[f[1]] = slot
            slot.id, slot.x, slot.y, slot.timev = f[2] and f[1] + 1 or -1, f[2] or slot.x, f[3] or slot.y, k.clock
            frame[i] = slot
        end
        send(detector:feedEvent(frame))
    end
    -- Time passes: KOReader's long press timer, then the bar's own.
    local function pass(seconds)
        local due = k.clock + seconds * 1000000
        for _, timer in ipairs(timers) do
            if not timer.done and timer.at <= due then
                timer.done = true
                ui.advance((timer.at - k.clock) / 1000000)
                local gesture = timer.run()
                if gesture then send({ gesture }) end
            end
        end
        ui.advance((due - k.clock) / 1000000)
    end

    local function open(reader)
        if status then status:free() end
        ui.reset()
        status = bar.open(reader ~= false)
        status.host._kobo_panel = { visible = true, show_parent = status.show_parent, rail_w = RAIL, rail_line_w = LINE }
        timers, slots, sent = {}, {}, {}
        detector = require("device/gesturedetector"):new{ screen = k.screen, active_contacts = {}, contact_count = 0,
            previous_tap = {}, input = { main_finger_slot = 0, disable_double_tap = true,
                setTimeout = function(_, _, _, run, at, delay) timers[#timers + 1] = { run = run, at = at + delay } end,
                clearTimeout = function() end } }
        k.device.input.gesture_detector = detector
        k.screen.bb:fill(BB.COLOR_WHITE)
        status:paintTo(k.screen.bb, 0, 0)
        bar.settle()
        bar.vsyncs = 0
    end
    local function black(bb) return bar.is(bb or k.screen.bb, 1, 1, BLACK) end
    local function isBox(refresh, mode)
        local r = refresh and refresh.region
        return r and refresh.mode == mode and r.x == 0 and r.y == 0 and r.w == BOX_W and r.h == BOX_H
    end

    -- ── At rest, and the square ─────────────────────────────────────────
    for _, look in ipairs({ "Light", "Night", "gray" }) do
        k.screen.night_mode, k.settings.color_rendering = look == "Night", look ~= "gray" and nil
        package.loaded.kobo_theme.invalidate()
        local where = shape .. ", " .. look .. ": "
        open()
        eq(status.slots[BACK].icon_name, "home", where .. "the house with a door")
        eq(status.slots[BACK].icon_size, status.slots[SEARCH].icon_size, where .. "as large as its neighbors")
        local rest = bar.frame(status)
        fingers({ 0, X, Y })
        check(black(), where .. "the mark is on the screen at the touch itself")
        check(#refreshes == 1 and isBox(refreshes[1], "fast"), where .. "one quick refresh, of the square only")
        local pressed = bar.frame(status)
        check(black(pressed), where .. "a repaint of the panel keeps the mark")
        local slot = status.slots[BACK]
        local iy = math.floor((height - slot.icon_size) / 2)
        local wrong, outside = 0, 0
        for y = 0, height - 1 do
            for x = 0, width - 1 do
                local r, g, b = bar.rgb(pressed, x, y)
                if x < BOX_W and y < BOX_H then
                    -- The stand-in icon is a solid block, 3 and 6 px inside its square.
                    local ink = x >= slot.icon_x + 3 and x < slot.icon_x + slot.icon_size - 3
                        and y >= iy + 6 and y < iy + slot.icon_size - 6
                    local want = ink and WHITE or BLACK
                    if r ~= want[1] or g ~= want[2] or b ~= want[3] then wrong = wrong + 1 end
                elseif not bar.is(rest, x, y, { r, g, b }) then
                    outside = outside + 1
                end
            end
        end
        eq(wrong, 0, where .. "black from edge to edge between the separators, with a white house")
        eq(outside, 0, where .. "the separators and the rest of the bar stay as they are")
        rest:free()
        pressed:free()
    end
    k.screen.night_mode, k.settings.color_rendering = false, nil
    package.loaded.kobo_theme.invalidate()

    -- ── How a touch can end ─────────────────────────────────────────────
    -- Everything but a finished tap: the mark goes, and nothing brings the book closer to Home.
    local function leaves(name, run, action, from)
        open()
        local rest = bar.frame(status)
        fingers({ 0, from or X, Y })
        check(status.home_pressed, shape .. ", " .. name .. ": marked first")
        local before = bar.frame(status)
        bar.settle()
        run()
        check(not status.home_pressed, shape .. ", " .. name .. ": the mark is gone")
        eq(table.concat(opened, " ") .. table.concat(bar.events, " "), action or "", shape .. ", " .. name .. ": the book stays open")
        local after = bar.frame(status)
        check(#refreshes == 1 and isBox(refreshes[1], "ui") and refreshes[1].widget == status.show_parent
            and bar.stale(before, after) == 0 and bar.stale(after, rest) == 0, shape .. ", " .. name .. ": one refresh of the square brings the bar back")
        for _, bb in ipairs({ rest, before, after }) do bb:free() end
    end
    open()
    fingers({ 0, X, Y })
    pass(0.1)
    fingers({ 0, X + 20, Y })
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": a finished tap goes Home")
    check(status.home_pressed and black() and #refreshes == 1, shape .. ": and the mark stays, with no refresh of its own")
    status:handleEvent(Event:new("CloseWidget"))
    pass(5)
    check(not status.home_pressed and #refreshes == 1, shape .. ": closing the panel after the tap asks for nothing more")

    leaves("a slide off the control, then a long press", function() fingers({ 0, BOX_W + 5, Y }); pass(0.6); fingers({ 0 }) end,
        nil, BOX_W - 20)
    leaves("a second finger, then a long press", function()
        pass(0.05); fingers({ 1, 700, 900 }); pass(0.6); fingers({ 0 }); fingers({ 1 })
    end)
    leaves("a second finger on the control, then a long press", function()
        pass(0.05); fingers({ 1, X + 40, Y }); pass(0.6); fingers({ 1 }); fingers({ 0 })
    end)
    leaves("a swipe", function() fingers({ 0, X + 300, Y }); fingers({ 0 }) end)
    leaves("a finger that slides down into the panel", function() fingers({ 0, X, Y + 200 }); pass(3); fingers({ 0 }) end)
    leaves("a short slide to the next control", function() fingers({ 0, BOX_W + 5, Y }); fingers({ 0 }) end,
        "ShowBatteryStatistics", BOX_W - 20)
    leaves("a second finger, both lifted at once", function()
        pass(0.05); fingers({ 1, 700, 900 }); pass(0.05); fingers({ 0 }, { 1 })
    end)
    leaves("a second finger, the first lifted late", function()
        pass(0.05); fingers({ 1, 700, 900 }); pass(0.4); fingers({ 0 }); fingers({ 1 })
    end)
    leaves("a second finger on the control too", function()
        pass(0.05); fingers({ 1, X + 40, Y }); pass(0.4); fingers({ 1 }); fingers({ 0 })
    end)
    leaves("a touch whose end never comes", function() ui.advance(1.1) end)
    k.settings.ges_hold_interval_ms = 1500
    open()
    fingers({ 0, X, Y })
    ui.advance(1.4)
    check(status.home_pressed, shape .. ": a longer time for a long press keeps the mark as long")
    ui.advance(0.7)
    check(not status.home_pressed, shape .. ": and no longer")
    k.settings.ges_hold_interval_ms = nil

    -- ── A long press ────────────────────────────────────────────────────
    -- It goes Home once, before the finger lifts, and what the finger does after that is no gesture anymore.
    local function goesHome(name, press, rest)
        open()
        press()
        eq(table.concat(opened, " ") .. table.concat(bar.events, " "), "back", name .. ": goes Home while the finger is down")
        local marked = status.home_pressed
        sent = {}
        rest()
        eq(table.concat(sent, " "), "", name .. ": the rest of the touch is no gesture")
        eq(detector.contact_count, 0, name .. ": and its fingers are forgotten when they lift")
        eq(table.concat(opened, " "), "back", name .. ": one press goes Home once")
        fingers({ 0, 700, 900 })
        fingers({ 0 })
        eq(table.concat(sent, " "), "touch tap", name .. ": the next tap is a tap again")
        return marked
    end
    local function lift() fingers({ 0 }); pass(5) end
    open()
    fingers({ 0, X, Y })
    pass(0.45)
    check(#opened == 0 and status.home_pressed and black(), shape .. ": before the time for a long press only the mark")
    pass(0.1)
    eq(table.concat(opened, " "), "back", shape .. ": then the way Home")
    check(status.home_pressed and black() and #refreshes == 1, shape .. ": the mark stays, with no refresh of its own")
    eq(bar.vsyncs, 2, shape .. ": and waits for the mark's own update, as a tap does")
    status:handleEvent(Event:new("CloseWidget"))
    pass(5)
    check(not status.home_pressed and #refreshes == 1, shape .. ": closing the panel after it asks for nothing more")
    local function press() fingers({ 0, X, Y }); pass(0.55) end
    check(goesHome(shape .. ", a long press, lifted", press, lift), shape .. ": marked until then")
    goesHome(shape .. ", a long press that slides on", press, function()
        fingers({ 0, X + 10, Y })
        fingers({ 0, X + 300, Y + 400 })
        pass(1)
        fingers({ 0, 700, 1000 })
        lift()
    end)
    -- KOReader makes one gesture of two fingers of it, halfway between them.
    for _, thumb in ipairs({ "just landed", "resting" }) do
        for first = 0, 1 do
            local where = shape .. ", a long press beside a thumb " .. thumb .. (first == 0 and "" or ", the thumb lifted last")
            check(goesHome(where, function()
                fingers({ 0, 700, 900 })
                pass(thumb == "resting" and 2 or 0.05)
                fingers({ 1, X, Y })
                pass(0.55)
                eq(sent[#sent], "two_finger_hold", where .. ": what KOReader makes of it")
            end, function()
                fingers({ first })
                fingers({ 1 - first, 800, 1100 })
                fingers({ 1 - first })
            end), where .. ": marked until then")
        end
    end
    open()
    fingers({ 0, 700, 900 })
    pass(2)
    fingers({ 1, BOX_W - 20, Y })
    fingers({ 1, BOX_W + 5, Y })
    pass(0.6)
    check(#opened == 0 and not status.home_pressed, shape .. ": off the control beside a thumb, a long press leaves the book open")
    open()
    fingers({ 2, 700, 900 })
    pass(2)
    fingers({ 0, X, Y })
    pass(0.55)
    eq(sent[#sent] .. " " .. table.concat(opened, " "), "hold back", shape .. ": a thumb that is a third contact leaves it one finger's")
    -- The Kobo turned: the detector has the fingers where the unturned screen has them.
    local turned = k.screen:getRotationMode()
    for mode = 1, 3 do
        k.screen:setRotationMode(mode)
        open()
        local w, h = k.screen:getWidth(), k.screen:getHeight()
        local function at(x, y)
            if mode == 1 then return y, w - x elseif mode == 2 then return w - x, h - y end
            return h - y, x
        end
        local tx, ty = at(700, 900)
        local cx, cy = at(X, Y)
        fingers({ 0, tx, ty })
        pass(2)
        fingers({ 1, cx, cy })
        pass(0.55)
        eq(sent[#sent] .. " " .. table.concat(opened, " "), "two_finger_hold back", shape .. ": beside a thumb, turned to " .. mode)
    end
    k.screen:setRotationMode(turned)

    -- After a second finger, the next tap counts again, and so does the next long press.
    open()
    fingers({ 0, X, Y })
    fingers({ 1, 700, 900 })
    fingers({ 0 }, { 1 })
    pass(1)
    fingers({ 0, X, Y })
    pass(0.55)
    eq(table.concat(opened, " "), "back", shape .. ": a long press after two fingers goes Home")
    open()
    fingers({ 0, X, Y })
    fingers({ 1, 700, 900 })
    fingers({ 0 }, { 1 })
    pass(1)
    fingers({ 0, X, Y })
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": a tap after two fingers goes Home")

    -- KOReader drops a tap that comes too soon beside the last one, and says nothing: the mark outlives its touch.
    open()
    detector.ges_tap_interval = 300000
    fingers({ 0, BOX_W + 5, Y })
    fingers({ 0 })
    pass(0.1)
    fingers({ 0, BOX_W - 20, Y })
    fingers({ 0 })
    eq(table.concat(opened, " "), "", shape .. ": the dropped tap does nothing")
    check(status.home_pressed, shape .. ": and leaves its mark")
    pass(0.8)
    bar.settle()
    fingers({ 0, X, Y })
    pass(0.3)
    check(status.home_pressed and #refreshes == 0, shape .. ": a new touch keeps the mark, for its own time")
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": and its tap goes Home")

    -- A thumb was down before the finger on the control, as when it holds the Kobo: both count for nothing.
    for _, thumb in ipairs({ "just landed", "resting", "in the same frame" }) do
        local where = shape .. ", a thumb " .. thumb .. ": "
        open()
        if thumb == "in the same frame" then
            fingers({ 0, 700, 900 }, { 1, X, Y })
        else
            fingers({ 0, 700, 900 })
            pass(thumb == "resting" and 2 or 0.05)
            bar.settle()
            fingers({ 1, X, Y })
        end
        check(status.home_pressed and black() and #refreshes == 1 and isBox(refreshes[1], "fast"), where .. "the mark")
        pass(0.35)
        fingers({ 1 })
        eq(table.concat(opened, " "), "back", where .. "and the way Home")
        check(status.home_pressed and #refreshes == 1, where .. "and the mark stays")
    end
    -- KOReader drops no tap of its two main fingers together, so the thumb is a third contact here.
    open()
    detector.ges_tap_interval = 300000
    fingers({ 2, 700, 900 })
    pass(2)
    fingers({ 0, BOX_W + 5, Y })
    fingers({ 0 })
    pass(0.1)
    fingers({ 0, BOX_W - 20, Y })
    fingers({ 0 })
    check(#opened == 0 and status.home_pressed, shape .. ": a dropped tap beside a thumb leaves its mark")
    pass(0.4)
    fingers({ 0, X, Y })
    check(status.home_pressed, shape .. ": the next touch beside the thumb keeps it")
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": and its tap goes Home")

    -- A finger that lands after the touch on the control counts, whatever else is down.
    open()
    fingers({ 2, 700, 900 })
    pass(2)
    fingers({ 0, X, Y })
    fingers({ 1, X + 40, Y })
    check(not status.home_pressed, shape .. ": beside a thumb, a later finger takes the mark away")
    pass(0.35)
    fingers({ 0 })
    eq(table.concat(opened, " "), "", shape .. ": and the book stays open")
    open()
    fingers({ 0, X, Y }, { 1, 700, 900 })
    fingers({ 2, 700, 700 })
    pass(0.35)
    fingers({ 0 })
    check(not status.home_pressed and #opened == 0, shape .. ": two later fingers leave the book open too")
    -- One that stays is a resting thumb for the next tap.
    fingers({ 0, X, Y })
    check(status.home_pressed, shape .. ": the next touch beside them has its mark")
    pass(0.35)
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": and goes Home")

    -- ── The panel closes, or the Kobo goes to sleep ─────────────────────
    open()
    fingers({ 0, X, Y })
    status:handleEvent(Event:new("CloseWidget"))
    pass(5)
    check(not status.home_pressed and #refreshes == 1 and #opened == 0, shape .. ": the panel closing takes the mark along")
    leaves("sleep with the page left on", function() status:handleEvent(Event:new("Suspend")) end)
    for _, wake in ipairs({ false, true }) do
        open()
        fingers({ 0, X, Y })
        status:handleEvent(Event:new("Suspend"))
        if wake then status:handleEvent(Event:new("Resume")) end
        pass(0.6)
        fingers({ 0 })
        check(not status.home_pressed and #opened == 0, shape .. ": sleep before the time for a long press leaves the book open"
            .. (wake and ", also after a wake" or ""))
    end
    -- A window that opens over the panel takes the rest of the touch, and then closes.
    open()
    fingers({ 0, X, Y })
    local listen = status.handleEvent
    status.handleEvent = function() end
    pass(0.6)
    fingers({ 0 })
    status.handleEvent = listen
    pass(1)
    check(not status.home_pressed and #opened == 0, shape .. ": under a window that opens, a long press leaves the book open and no mark")
    open()
    fingers({ 0, X, Y })
    manager:show({ covers_fullscreen = true })
    bar.settle()
    status:handleEvent(Event:new("Suspend"))
    pass(5)
    check(not status.home_pressed and #refreshes == 0 and #opened == 0, shape .. ": under the Sleep screen the mark goes without a refresh")

    -- ── What draws no mark ──────────────────────────────────────────────
    open()
    for i = BATTERY, SEARCH do
        local region = status.slots[i].region
        fingers({ 0, region.x + math.floor(region.w / 2), Y })
        check(not status.home_pressed and #refreshes == 0, shape .. ": no mark on control " .. i)
        pass(0.6)
        fingers({ 0 })
        eq(sent[#sent - 1] .. " " .. sent[#sent] .. table.concat(opened, " ") .. table.concat(bar.events, " "), "hold hold_release",
            shape .. ": a long press there is the panel's, and whole")
        bar.settle()
    end
    fingers({ 0, X, height + 5 })
    check(not status.home_pressed and #refreshes == 0, shape .. ": no mark for a touch under the bar")
    open()
    status.host._kobo_panel = nil -- KOReader's own menu
    fingers({ 0, X, Y })
    check(not status.home_pressed and #refreshes == 0, shape .. ": no mark without the panel")
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": where the house goes Home as before")
    open()
    fingers({ 0, X, Y })
    fingers({ 1, 700, 900 })
    fingers({ 0 }, { 1 })
    status.host._kobo_panel = nil
    fingers({ 0, X, Y })
    fingers({ 0 })
    eq(table.concat(opened, " "), "back", shape .. ": also after two fingers on the panel")
    for _, thumb in ipairs({ false, true }) do
        open()
        status.host._kobo_panel = nil
        if thumb then fingers({ 1, 700, 900 }); pass(2) end
        fingers({ 0, X, Y })
        pass(0.55)
        eq(table.concat(opened, " "), "back", shape .. ": and with a long press" .. (thumb and " beside a thumb" or ""))
        check(#refreshes == 0, shape .. ": still without a mark")
    end
    for _, second in ipairs({ X + 40, 700 }) do
        open()
        status.host._kobo_panel = nil
        fingers({ 0, X, Y })
        fingers({ 1, second, Y })
        pass(0.6)
        eq(#opened, 0, shape .. ": there too a later finger ends the long press")
    end
    open(false)
    fingers({ 0, X, Y })
    check(not status.home_pressed and #refreshes == 0, shape .. ": no mark on Home's status bar")
    pass(0.6)
    eq(#opened, 0, shape .. ": nor a way out of Home with a long press")

    -- ── Waiting for the screen ──────────────────────────────────────────
    open()
    fingers({ 0, X, Y })
    eq(bar.vsyncs, 1, shape .. ": the mark waits for the update before it")
    fingers({ 0 })
    eq(bar.vsyncs, 2, shape .. ": the tap waits for the mark's own update, as every status bar tap does")
    open()
    fingers({ 0, X, Y })
    fingers({ 0, X + 300, Y })
    check(not status.home_pressed and bar.vsyncs == 2, shape .. ": taking the mark away waits for the mark's own update")
    status:free()
    status = nil
end
T.finish()
