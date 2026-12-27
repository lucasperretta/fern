-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-icons/ink/timer.svg patches/kobo-popup-icons/book-action-download.svg
-- covers: patches/kobo-popup-icons/book-action-sync.svg patches/kobo-popup-icons/ssh-terminal.svg
-- covers: patches/kobo-popup-icons/sync-warning.svg
-- scans: patches/kobo-popup-icons/*.svg
-- tier: everyday
-- The status bar's sign beside the clock, and the clock itself: every mark sits at its approved center in both
-- orientations, a notice comes, times out and goes with a refresh of its own slot, the date and the USB action
-- share that slot, and a minute tick repaints only the digits that changed.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local bar = T.use("status-bar")
local BB, Geom = require("ffi/blitbuffer"), require("ui/geometry")
local StatusBar, manager, refreshes = bar.StatusBar, k.ui.manager, bar.refreshes
local Sign = package.loaded.kobo_status_sign
local height, pixels = StatusBar.height(), StatusBar.pixels
local CLOCK, SCREEN, SEARCH, SIGN = 5, 6, 8, 9
local frame, stale = bar.frame, bar.stale
-- When a scheduled function is due, in seconds from now, or nil.
local function due(fn)
    for _, task in ipairs(manager._task_queue) do
        if task.action == fn then return (task.time - k.clock) / 1000000 end
    end
end

-- ── Glyphs: existing ones only ──────────────────────────────────────────
local EXPECT = {
    sync = { "book-action-sync" }, ["sync-failed"] = { "sync-warning" },
    download = { "book-action-download" }, timer = { "menu/timer" }, ["ssh-on"] = { "ssh-terminal" },
}
for kind, want in pairs(EXPECT) do
    local sign = Sign.kinds[kind]
    check(sign and sign.glyph == want[1] and sign.badge == want[2], kind .. ": the existing glyph " .. want[1])
    for _, name in ipairs(want) do
        local row = name:match("^menu/(.+)$")
        local path = row and "/patches/kobo-menu-icons/ink/" .. row or "/patches/kobo-popup-icons/" .. name
        local file = io.open(T.repo .. path .. ".svg")
        check(file ~= nil, kind .. ": a glyph file " .. name)
        if file then file:close() end
    end
end
for kind in pairs(Sign.kinds) do check(EXPECT[kind], "a checked sign kind " .. kind) end
do
    local list, glyphs = io.popen("ls " .. T.quote(T.repo .. "/patches/kobo-popup-icons")), 0
    for name in list:lines() do
        glyphs = glyphs + 1
        check(not name:match("^sign%-"), "no sign-only glyph: " .. name)
    end
    list:close()
    check(glyphs > 0, "the popup glyphs were listed")
end

-- ── Where the marks sit ─────────────────────────────────────────────────
-- Centers measured on the approved design at 1264 px; false: no mark there.
local HOME = { false, 110, 266, 378, 632, 886, 1020, 1154 }
local BOOK = { 68, 231, 365, 456, 632, 886, 1020, 1154 }
local function orientation(landscape)
    k.screen:setRotationMode(landscape and k.screen.DEVICE_ROTATED_CLOCKWISE or k.screen.DEVICE_ROTATED_UPRIGHT)
end
for _, landscape in ipairs({ false, true }) do
    orientation(landscape)
    local width = k.screen:getWidth()
    eq(width, landscape and 1680 or 1264, "the width of the screen")
    for _, reader in ipairs({ false, true }) do
        for _, twelve in ipairs({ false, true }) do
            local where = ("%d px, %s, %s"):format(width, reader and "reader" or "Home", twelve and "12-hour" or "24-hour")
            k.settings.twelve_hour_clock = twelve
            Sign.show{ kind = "timer" }
            local status = bar.open(reader)
            frame(status):free()
            local slots = status.slots
            local clock, sign = slots[CLOCK], slots[SIGN]
            eq(clock.label.text, twelve and "12:59" or "19:42", where .. ": the time")
            eq(clock.period and clock.period.text, twelve and "PM" or nil, where .. ": AM or PM")
            local edge = 0
            for _, i in ipairs({ 1, 2, 3, 4, CLOCK, SIGN, SCREEN, 7, SEARCH }) do
                local slot, of = slots[i], where .. ", mark " .. i
                if i >= status.first_slot then
                    local r = slot.region
                    check(r.x >= edge and r.w >= pixels(24), of .. ": its own touch area, wide enough")
                    edge = r.x + r.w
                    local ink = slot.icon_ink or slot.label_ink
                    local x = slot.icon_x or slot.label_x
                    check(x + ink.left >= r.x and x + ink.right <= edge, of .. ": its ink is inside that area")
                    local center = x + (ink.left + ink.right) / 2
                    eq(status:slotAt({ x = center, y = 30 }), slot, of .. ": a tap on the ink")
                    if i ~= SIGN and not (i == CLOCK and twelve) then
                        local target = i == CLOCK and width / 2 - 5
                            or (reader and BOOK or HOME)[i] + (i > CLOCK and width - 1264 or 0)
                        check(math.abs(center - target) < 2, of .. ": its center is " .. target)
                    end
                end
            end
            eq(edge, width, where .. ": the areas reach the edge")
            check(not reader or slots[1].icon_name == "home", where .. ": the first mark in a book")
            local top, bottom = clock.ink_region.y, clock.ink_region.y + clock.ink_region.h
            if clock.period_region then
                top = math.min(top, clock.period_region.y)
                bottom = math.max(bottom, clock.period_region.y + clock.period_region.h)
                eq(clock.period_x, width / 2 + 41, where .. ": the suffix starts at its approved place")
            end
            check(math.abs((top + bottom) / 2 - status.dimen.h / 2) <= 1, where .. ": the clock is centered in the bar")
            check(sign.icon and not sign.label, where .. ": a notice only paints its icon")
            check(sign.icon_x >= sign.region.x and sign.icon_x + sign.icon_size <= slots[SCREEN].region.x,
                where .. ": the sign is inside its slot")
            check(sign.icon_size == 41
                and math.abs(sign.icon_x + (sign.icon_ink.left + sign.icon_ink.right) / 2 - (width / 2 + 138)) < 1,
                where .. ": the sign has the approved size and center")
            eq(status:slotAt({ x = sign.icon_x, y = 30 }), sign, where .. ": the sign's left edge is tappable")
            status:free()
            Sign.clear()
        end
    end
end
orientation(false)
k.settings.twelve_hour_clock = nil

-- ── What shares the slot ────────────────────────────────────────────────
do -- The date, where the calendar cannot open: here its file is missing beside the bar.
    local folder = T.folder() .. "/"
    for _, name in ipairs({ "kobo-status-bar.lua", "KoboPressFeedback.lua", "KoboThemeLoad.lua", "KoboTheme.lua",
        "KoboBatteryIcon.lua" }) do
        assert(T.run(("ln -s %s/patches/%s %s"):format(T.quote(T.repo), name, T.quote(folder))))
    end
    local status = bar.open(false, dofile(folder .. "kobo-status-bar.lua"))
    local before = frame(status)
    bar.settle()
    status.slots[CLOCK].action()
    local after = frame(status)
    check(status.slots[SIGN].label and status.slots[SIGN].label.text == "date", "the clock shows the date in the sign slot")
    check(#refreshes == 1 and stale(before, after) == 0, "showing the date repaints just the sign slot")
    Sign.show{ kind = "timer" }
    check(not Sign.current.expire, "an event under the date is not marked seen")
    status.slots[SIGN].action()
    eq(status.slots[SIGN].sign.kind, "timer", "closing the date keeps the pending timer sign")
    Sign.clear()

    -- Over a sign that stays, as during a USB connection: today's date, and a tap on it does not act on the sign.
    local asked = 0
    Sign.show{ kind = "usb", glyph = "usb-data", text = "USB", persistent = true, on_tap = function() asked = asked + 1 end }
    bar.clock = nil -- stock's own date
    status.slots[CLOCK].action()
    local shown = status.slots[SIGN].label and status.slots[SIGN].label.text
    eq(shown, "2026-06-15", "the clock shows today's date")
    bar.clock = { day = "19:42", twelve = "12:59 PM" }
    status.slots[SIGN].action()
    check(status.slots[SIGN].sign and status.slots[SIGN].sign.kind == "usb" and asked == 0, "closing the date brings the USB sign back")
    status.slots[SIGN].action()
    eq(asked, 1, "the next tap is for the USB sign")
    Sign.clear("usb")
    before:free(); after:free(); status:free()
end

do
    local status = bar.open(false)
    local tapped = 0
    Sign.show{ kind = "usb", glyph = "usb-data", text = "USB", persistent = true,
        on_tap = function() tapped = tapped + 1 end }
    frame(status):free()
    status:refresh(true, true)
    eq(status.slots[SIGN].sign.kind, "usb", "the USB action stays available")
    Sign.show{ kind = "sync" }
    eq(status.slots[SIGN].sign.kind, "sync", "a live notice can temporarily replace USB")
    status.slots[SIGN].action()
    eq(status.slots[SIGN].sign.kind, "usb", "USB returns when the notice clears")
    status.slots[SIGN].action()
    status.slots[SIGN].action()
    eq(tapped, 2, "tapping the USB action keeps it available")
    Sign.clear("usb")
    check(not status.slots[SIGN].sign, "unplugging clears the USB icon")
    status:free()
end

-- ── A notice comes and goes ─────────────────────────────────────────────
-- Where every mark except the sign is.
local function marks(status)
    local xs = {}
    for i = 1, SEARCH do xs[i] = tostring(status.slots[i].icon_x or status.slots[i].label_x) end
    return table.concat(xs, " ")
end
for _, reader in ipairs({ true, false }) do
    for _, kind in ipairs({ "sync", "sync-failed", "download", "timer" }) do
        local where = (reader and "reader " or "home ") .. kind
        Sign.clear()
        local status = bar.open(reader)
        local before, places = frame(status), marks(status)
        bar.settle()
        Sign.show{ kind = kind }
        local after = frame(status)
        check(#refreshes == 1 and refreshes[1].mode == "ui", where .. ": the sign queues one refresh")
        local slot, r = status.slots[SIGN], refreshes[1].region
        check(r and r.x >= slot.region.x - 1 and r.x + r.w <= slot.region.x + slot.region.w + 1,
            where .. ": the refresh stays in the sign's slot")
        eq(marks(status), places, where .. ": no other mark moves")
        eq(stale(before, after), 0, where .. ": stale pixels after the sign came")
        before:free(); after:free()

        before = frame(status)
        bar.settle()
        Sign.clear(kind)
        after = frame(status)
        eq(#refreshes, 1, where .. ": clearing queues one refresh")
        eq(stale(before, after), 0, where .. ": stale pixels after the sign left")
        before:free(); after:free()

        Sign.show{ kind = kind }
        before = frame(status)
        eq(due(Sign.current.expire), kind == "sync-failed" and 10 or 5, where .. ": notice timeout")
        bar.settle()
        Sign.current.expire()
        after = frame(status)
        eq(Sign.current, nil, where .. ": the notice leaves at its timeout")
        check(#refreshes == 1 and refreshes[1].region.h < height, where .. ": expiry refreshes only the icon")
        eq(stale(before, after), 0, where .. ": stale pixels after expiry")
        before:free(); after:free(); status:free()
    end
end

do
    local status = bar.open(false)
    Sign.show{ kind = "timer" }
    frame(status):free()
    bar.hide()
    Sign.current.expire()
    check(status.slots[SIGN].sign ~= nil, "a hidden bar is not told of the expiry")
    manager:show(bar.window)
    frame(status):free()
    eq(status.slots[SIGN].sign, nil, "the returning bar removes the expired notice")
    status:free()
end

-- ── Touching a mark paints nothing ──────────────────────────────────────
for _, landscape in ipairs({ false, true }) do
    orientation(landscape)
    for _, night in ipairs({ false, true }) do
        k.screen.night_mode = night
        local where = (landscape and "landscape" or "portrait") .. (night and ", night" or ", day")
        local status = bar.open(false)
        local before = frame(status)
        local slot, y = status.slots[SCREEN], math.floor(height / 2)
        check(status:slotAt({ x = slot.region.x - 1, y = y }) ~= slot and status:slotAt({ x = slot.region.x, y = y }) == slot,
            where .. ": the Screen area starts at its edge")
        bar.settle()
        local tasks = #manager._task_queue
        bar.gesture(status, "touch", slot.region.x, y)
        local touched = frame(status)
        check(#refreshes == 0 and #manager._task_queue == tasks and stale(before, touched) == 0,
            where .. ": touching Screen leaves the status bar unchanged")
        eq(table.concat(bar.opened, " "), "", where .. ": touching Screen opens nothing yet")
        bar.gesture(status, "release", slot.region.x, y)
        eq(table.concat(bar.opened, " "), "", where .. ": nor does lifting the finger without a tap")
        status:handleEvent(require("ui/event"):new("Suspend"))
        check(#refreshes == 0 and #manager._task_queue == 0, where .. ": release and suspend leave no repaint")
        touched:free(); before:free(); status:free()
    end
end
orientation(false)
k.screen.night_mode = false

-- ── The minute tick ─────────────────────────────────────────────────────
local function tick(before, status, message)
    bar.settle()
    status:refresh(true, true)
    local after = frame(status)
    check(#refreshes >= 1 and #refreshes <= 2 and refreshes[1].mode == "ui", message .. ": one or two refreshes")
    local r = refreshes[1].region
    check(r.w < status.slots[CLOCK].region.w and r.h < height / 2, message .. ": the ink is refreshed, not the clock slot")
    eq(stale(before, after), 0, message .. ": stale pixels")
    before:free()
    return after
end
do -- The clock changes with the minute, wherever in it the bar opened.
    k.ui.reset()
    k.ui.advance(60 - tonumber(os.date("%S")) + 25)
    local status = bar.open(false)
    frame(status):free()
    bar.clock.day = "19:43"
    k.ui.advance(34)
    eq(status.slots[CLOCK].label.text, "19:42", "the clock stays until the minute is over")
    k.ui.advance(1)
    eq(status.slots[CLOCK].label.text, "19:43", "the clock changes as the minute does")
    bar.clock.day = "19:44"
    k.ui.advance(60)
    eq(status.slots[CLOCK].label.text, "19:44", "and at the next one")
    bar.clock.day = "19:42"
    status:onCloseWidget()
    status:free()
end
k.settings.twelve_hour_clock = true
do
    local status = bar.open(true)
    local before = frame(status)
    local clock, sign = status.slots[CLOCK], status.slots[SIGN]
    local period_x = clock.period_x
    bar.clock.twelve = "1:00 AM"
    before = tick(before, status, "from PM to AM")
    check(clock.period.text == "AM" and clock.period_x == period_x, "the suffix changes in place")
    Sign.show{ kind = "sync-failed" }
    before:free()
    before = frame(status)
    local sign_x = sign.icon_x
    bar.clock.twelve = "10:00 AM"
    before = tick(before, status, "a longer hour")
    check(sign.icon_x == sign_x and clock.period_x == period_x and Sign.current,
        "the notice and AM keep their positions when the hour gains a digit")
    check(#refreshes == 1 and refreshes[1].region.x + refreshes[1].region.w < clock.period_x,
        "an ordinary tick only updates the digits")
    before:free(); status:free()
    Sign.clear()
end
do
    bar.clock.twelve = " 9.58 a. m."
    local status = bar.open(false)
    Sign.show{ kind = "sync-failed" }
    local before = frame(status)
    local clock, sign = status.slots[CLOCK], status.slots[SIGN]
    check(clock.label.text == "9.58" and clock.period.text == "a. m." and clock.period:getSize().w <= 65,
        "a localized clock suffix fits its fixed position")
    check(sign.icon_x >= clock.period_region.x + clock.period_region.w + 3,
        "the sign leaves room for a wider localized suffix")
    local wider_x = sign.icon_x
    bar.clock.twelve = "9:58 PM"
    before = tick(before, status, "a shorter suffix")
    check(sign.icon_x <= wider_x
        and math.abs(sign.icon_x + (sign.icon_ink.left + sign.icon_ink.right) / 2 - (1264 / 2 + 138)) < 1,
        "the sign is centered at its approved position for a short suffix")
    bar.clock.twelve = "오전 9:58분"
    before = tick(before, status, "a prefix format")
    check(clock.label.text == bar.clock.twelve and not clock.period, "a localized prefix format stays whole")
    Sign.clear()
    local after = frame(status)
    eq(stale(before, after), 0, "clearing the sign restores its moved paint area")
    before:free(); after:free(); status:free()
end
k.settings.twelve_hour_clock = nil

T.finish()
