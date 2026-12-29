-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/KoboBatteryIcon.lua patches/KoboClockPopup.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua
-- covers: patches/kobo-status-bar.lua patches/kobo-status-popups.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The status bar at the top of Home: the place of each mark, what a tap on it opens, the search field over it,
-- and its clock and battery, which are read once a minute while Home shows and not at all when it doesn't.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local H = T.use("bars")
local home, slot = H.home, H.slot
local BB, manager = require("ffi/blitbuffer"), k.ui.manager
local datetime = require("datetime")
local time = "19:42"
datetime.secondsToHour = function() return time end
local second = "00"
os.date = (function(date) return function(format, ...) return format == "%S" and second or date(format, ...) end end)(os.date)
local chooser = H.start()
home.paint()
local HEIGHT = H.chrome.StatusBar.height()
local pixels = H.chrome.StatusBar.pixels

local function marks(where) -- of the bar on the screen now
    local status, width = H.status(), k.screen:getWidth()
    local s = status.slots
    local function near(i, inset, state)
        local at = s[i].icon_x + (s[i].icon_ink.left + s[i].icon_ink.right) / 2
        local want = inset > 0 and inset or width + inset
        check(math.abs(at - want) <= 1 and at >= s[i].region.x and at < s[i].region.x + s[i].region.w,
            ("%s: mark %d is centered at %d%s"):format(where, i, want, state))
    end
    local function centers(state)
        near(slot.BATTERY, 110, state); near(slot.WIFI, 266, state); near(slot.BLUETOOTH, 378, state)
        near(slot.SCREEN, -378, state); near(slot.ROTATION, -244, state); near(slot.SEARCH, -110, state)
    end
    check(HEIGHT == 117 and chooser.title_bar:getHeight() == HEIGHT and status.dimen.h == HEIGHT and status.width == width,
        where .. ": as wide as the screen, 39 units high")
    check(status.first_slot == slot.BATTERY and not s[slot.BACK].icon, where .. ": Home has no Back")
    centers("")
    for _, state in ipairs({ { "idle", "idle", "wifi-idle", "bluetooth-idle" }, { "connected", "linked", "wifi", "bluetooth" },
            { "off", "off", "wifi-off", "bluetooth-off" } }) do
        H.radios = { wifi = state[1], bluetooth = state[2] }
        status:refreshRadios(false)
        check(s[slot.WIFI].icon_name == state[3] and s[slot.BLUETOOTH].icon_name == state[4], where .. ": the radios, " .. state[1])
        centers(", radios " .. state[1])
    end
    local clock = s[slot.CLOCK]
    check(math.abs(clock.label_x + (clock.label_ink.left + clock.label_ink.right) / 2 - (width / 2 - 5)) <= 1,
        where .. ": the clock is just left of the center")
    check(clock.label.face.orig_font == "noto/NotoSerif-Bold.ttf" and k.screen:scaleBySize(clock.label.face.orig_size) == 53,
        where .. ": in a bold serif")
    -- Touch regions meet in each group and stay clear of the clock.
    check(s[slot.BATTERY].region.x == 0 and s[slot.SEARCH].region.x + s[slot.SEARCH].region.w == width, where .. ": edge to edge")
    for _, pair in ipairs({ { slot.BATTERY, slot.WIFI }, { slot.WIFI, slot.BLUETOOTH }, { slot.SCREEN, slot.ROTATION },
            { slot.ROTATION, slot.SEARCH } }) do
        eq(s[pair[1]].region.x + s[pair[1]].region.w, s[pair[2]].region.x, where .. ": neighbors meet, " .. pair[1] .. " and " .. pair[2])
    end
    check(s[slot.BLUETOOTH].region.x + s[slot.BLUETOOTH].region.w < clock.region.x
        and clock.region.x + clock.region.w < s[slot.SCREEN].region.x, where .. ": the clock keeps a gap on both sides")
    local tall = true
    for i = slot.BATTERY, slot.SEARCH do tall = tall and s[i].region.h == HEIGHT - 1 and s[i].region.w >= pixels(24) end
    check(tall, where .. ": every mark is easy to hit")
end

do -- The marks, their look and their places.
    local s = H.status().slots
    local mark = s[slot.BATTERY].icon
    check(mark.look.label == "99" and mark.look.tone == "ink" and mark.look.style == "inside" and mark.look.contrast == "split",
        "the battery has its percentage inside, in ink")
    check(not s[slot.BATTERY].icon_name and not s[slot.BATTERY].label, "it is painted, with no text beside it")
    check(mark.height == 54 and mark.width > mark.height and mark.width <= pixels(62), "in a fixed width")
    check(s[slot.SCREEN].icon_name == "fern-screen" and s[slot.ROTATION].icon_name == "lock-open"
        and s[slot.SEARCH].icon_name == "fern-search" and s[slot.SEARCH].icon_size == 59, "Screen, rotation and Search")
    eq(s[slot.CLOCK].label.text, time, "and the time")
    marks("portrait")
    chooser = home.rotate(true)
    home.paint()
    marks("landscape")
    chooser = home.rotate(false)
    home.paint()
end

do -- A tap on each mark.
    local popups, opened = H.chrome.StatusPopups, {}
    local open = popups.open
    popups.open = function(action, host) opened[#opened + 1] = action; check(host == home.manager.instance, action .. " opens for Home") end
    local heard
    function home.manager.instance:onShowBatteryStatistics() heard = true; return true end
    H.tapSlot(slot.BATTERY)
    check(heard, "the battery opens its statistics")
    local held = 0
    home.manager.instance.onShowFolderMenu = function() held = held + 1 end
    H.tapSlot(slot.BATTERY, true)
    eq(held, 1, "a hold on the first mark opens the list of folders to go to")
    H.tapSlot(slot.WIFI); H.tapSlot(slot.BLUETOOTH); H.tapSlot(slot.SCREEN)
    eq(table.concat(opened, ","), "wifi,bluetooth,screen", "the radios and the screen open their popups")
    popups.open = open
    H.tapSlot(slot.CLOCK)
    check(k.ui.windows()[2] and H.status().clock_popup == k.ui.windows()[2], "the clock opens its popup")
    H.status().clock_popup:close()
    home.paint()
    -- Without the calendar's file the date shows in the bar instead.
    local load = dofile
    dofile = function(path) return path:find("KoboClockPopup", 1, true) and error("missing") or load(path) end -- luacheck: ignore
    H.tapSlot(slot.CLOCK)
    dofile = load -- luacheck: ignore
    home.paint()
    local sign = slot.SEARCH + 1 -- the date and messages
    local date = H.status().slots[sign].label
    check(#k.ui.windows() == 1 and date and date.text == require("datetime").secondsToDate(nil, false), "without the calendar the date shows in the bar")
    check(date:getSize().w <= H.status().slots[sign].region.w, "small enough for its place")
    H.tapSlot(sign)
    eq(H.status().slots[sign].label, nil, "until it is tapped")
    function home.manager.instance:onLockGSensor() k.settings.input_lock_gsensor = not k.settings.input_lock_gsensor end
    local flush, saves = G_reader_settings.flush, 0
    function G_reader_settings.flush() saves = saves + 1 end
    H.tapSlot(slot.ROTATION)
    check(k.settings.input_lock_gsensor and H.status().slots[slot.ROTATION].icon_name == "lock", "rotation is locked")
    H.tapSlot(slot.ROTATION)
    check(not k.settings.input_lock_gsensor and H.status().slots[slot.ROTATION].icon_name == "lock-open", "and released")
    eq(saves, 2, "each time saved at once")
    G_reader_settings.flush = flush
    k.screen.night_mode = true
    home.paint(); H.status():paintTo(k.screen.bb, 0, 0)
    eq(H.status().slots[slot.SCREEN].icon_name, "moon", "at night the screen's mark is a moon")
    k.screen.night_mode = false
    H.status():paintTo(k.screen.bb, 0, 0)
    eq(H.status().slots[slot.SCREEN].icon_name, "fern-screen", "and by day a screen again")
    eq(table.concat(H.events, " "), "FlushSettings FlushSettings LockGSensor LockGSensor",
        "beside the rotation lock and the saving, nothing is sent, so nothing leaves Fern")
end

do -- Whose gesture it is. What the bar takes ends there; the rest goes on to what lies below it.
    local status = H.status()
    status.date_sign = { text = "date" }
    status:signChanged()
    home.paint()
    local ran, held, actions, hold = {}, 0, {}, status.back_hold
    status.back_hold = function() held = held + 1 end
    for name, i in pairs(slot) do
        actions[i] = status.slots[i].action
        status.slots[i].action = function() ran[#ran + 1] = i end -- without an answer, as the real ones
        if name ~= "BACK" then -- which has no place at Home
            check(status.slots[i].region.w > 0, name .. " has a place")
            eq(H.slotTakes(i, "tap"), true, "a tap on " .. name .. " is the bar's")
            check(#ran == 1 and ran[1] == i, "and acts once, on " .. name)
            ran = {}
            eq(H.slotTakes(i, "hold"), name == "BATTERY", "a hold on " .. name .. (name == "BATTERY" and " is the bar's" or " goes on"))
            check(#ran == 0 and held == (name == "BATTERY" and 1 or 0), "and is no tap on " .. name)
            held = 0
        end
    end
    local beside = status.dimen.x + status.slots[slot.CLOCK].region.x - 3
    check(status:slotAt({ x = beside, y = 30 }) == nil, "beside the clock there is no mark")
    check(H.takes(status, "tap", beside, 30) == true and #ran == 0, "a tap there is the bar's, and opens nothing")
    eq(H.takes(status, "hold", beside, 30), false, "a hold there goes on")
    status.active = false
    for _, ges in ipairs({ "tap", "hold" }) do
        eq(H.slotTakes(slot.BATTERY, ges), false, "a bar that is stopped takes no " .. ges)
    end
    check(#ran == 0 and held == 0, "and does nothing")
    status.active = true
    for i, action in pairs(actions) do status.slots[i].action = action end
    status.back_hold = hold
    status.date_sign = nil
    status:signChanged()
    home.paint()
end

do -- Search: stock's file search without Storyteller, and Storyteller's field over the bar with it.
    local searches, controller, status = 0, chooser._storyteller_home, H.status()
    home.manager.instance.filesearcher = { onShowFileSearch = function() searches = searches + 1 end }
    H.storyteller(nil)
    H.tapSlot(slot.SEARCH)
    eq(searches, 1, "without Storyteller, Search looks for files")
    H.storyteller(controller)
    eq(H.status(), status, "Storyteller coming or going keeps the same status bar")
    for _, landscape in ipairs({ false, true }) do
        local where = landscape and "landscape" or "portrait"
        chooser = home.rotate(landscape)
        local width = k.screen:getWidth()
        local field = T.use("widgets").class{}:new{ dimen = require("ui/geometry"):new{ w = width, h = HEIGHT } }
        function field:paintTo(bb, x, y)
            self.at = { x, y }
            bb:fill(BB.COLOR_WHITE)
            bb:paintRect(10, 12, 40, 18, BB.COLOR_BLACK)
        end
        local fake = { attachSearch = function(self, _, w, h)
                check(w == width and h == HEIGHT, where .. ": the field covers the whole bar")
                return self.search_open and field or nil
            end, toggleSearch = function(self) self.search_open = not self.search_open end,
            catalogStatus = function() return "ready" end, serverBooksVisible = function() return true end }
        controller = chooser._storyteller_home
        H.storyteller(fake)
        home.paint()
        local strips = 0
        local background = package.loaded.kobo_home_background
        T.module("kobo_home_background", { paintStrip = function(bb, x, y, w, h, bottom)
            if not bottom then
                strips = strips + 1
                check(x == 0 and y == 0 and w == width and h == HEIGHT, where .. ": the Home background covers the bar")
                bb:paintRect(x, y, w, h, BB.Color8(174))
            end
            return true
        end })
        H.tapSlot(slot.SEARCH)
        local overlay = chooser._library_search_overlay
        if check(overlay and overlay[1] == field, where .. ": Search opens the field") then
            local canvas = BB.new(width, HEIGHT, landscape and BB.TYPE_BB8 or BB.TYPE_BBRGB32)
            overlay:paintTo(canvas, 0, 0)
            check(strips > 0 and canvas:getPixel(10, 12):getColor8().a == 0, where .. ": its text is drawn")
            eq(canvas:getPixel(width - 1, HEIGHT - 1):getColor8().a, 174, where .. ": and the background shows between")
            check(field.at[1] == 0 and field.at[2] == 0, where .. ": at the bar's place")
            local mask = overlay.mask
            overlay:paintTo(canvas, 0, 0)
            check(mask and mask == overlay.mask, where .. ": typing draws on the same mask")
            canvas:free()
            chooser:updatePageInfo()
            eq(chooser._library_search_overlay, overlay, where .. ": another page keeps the field")
            H.status().search()
            check(not fake.search_open, where .. ": Search again closes it")
            chooser:updatePageInfo()
            local left = false
            for _, widget in ipairs(chooser[1][1]) do left = left or widget == overlay end
            check(not chooser._library_search_overlay and not overlay.mask and not left, where .. ": closing Search takes it away")
        end
        T.module("kobo_home_background", background)
        H.storyteller(controller)
    end
    chooser = home.rotate(false)
    home.paint()
end

do -- Once a minute, only what changed is drawn. Asleep, nothing is.
    local status = H.status()
    local s = status.slots
    local function minute()
        local before = #manager._task_queue
        local seen = {}
        local setDirty = manager.setDirty
        function manager.setDirty(self, widget, mode, region) seen[#seen + 1] = { widget = widget, mode = mode, region = region } end
        k.ui.advance(60)
        manager.setDirty = setDirty
        eq(#manager._task_queue, before, "the next minute is planned")
        return seen
    end
    k.ui.advance(1) -- the memory cleanup after so many pages (page-cleanup.lua)
    check(#manager._task_queue == 1 and manager._task_queue[1].action == status.poll, "a shown Home reads the clock every minute")
    local scheduleIn, planned = manager.scheduleIn, nil
    function manager.scheduleIn(self, seconds, action, ...)
        if action == status.poll then planned[#planned + 1] = seconds .. " " .. select("#", ...) end
        return scheduleIn(self, seconds, action, ...)
    end
    for _, case in ipairs({ { "59", 1 }, { "17", 43 }, { "00", 60 } }) do
        second, planned = case[1], {}
        manager:unschedule(status.poll)
        status.poll()
        eq(table.concat(planned, ", "), case[2] .. " 0", "at second " .. second .. " the next look is planned once, on the minute")
    end
    manager.scheduleIn = scheduleIn
    eq(#minute(), 0, "an unchanged minute draws nothing")
    time = "19:43"
    local seen = minute()
    local ink = s[slot.CLOCK].ink_region
    check(#seen == 1 and seen[1].widget == home.manager.instance and seen[1].mode == "ui" and s[slot.CLOCK].label.text == time,
        "a new minute is one refresh")
    check(#seen == 1 and seen[1].region.x == ink.x and seen[1].region.y == ink.y and seen[1].region.w == ink.w
        and seen[1].region.h == ink.h and ink.h < HEIGHT - 1, "of the digits only")
    H.power.level = 98
    seen = minute()
    check(#seen == 1 and seen[1].region.x == 0 and seen[1].region.w == s[slot.BATTERY].region.w and s[slot.BATTERY].icon.look.label == "98",
        "a new battery level refreshes the battery only")

    -- The charger, told to every window. The Kobo can still give the old state then, so it is read again.
    local battery, radio = s[slot.BATTERY].icon, s[slot.WIFI].icon_x
    local function look(mode, label, bolt, state)
        check(battery.look.mode == mode and battery.look.label == label and battery.look.bolt == bolt, "the battery, " .. state)
    end
    local function plug(event, power)
        for _, name in ipairs({ "level", "charging", "charged" }) do H.power[name] = power[name] end
        manager:broadcastEvent(require("ui/event"):new(event))
    end
    plug("Charging", { level = 98, charging = true })
    look("charging", "98", "lead", "plugged in")
    H.power.level = 97
    k.ui.advance(2)
    look("charging", "97", "lead", "read again two seconds later")
    H.power.level = 96
    k.ui.advance(4)
    look("charging", "96", "lead", "and four seconds after that")
    plug("Charging", { level = 100, charging = true, charged = true })
    look("charged", "100", "lead", "charged")
    plug("NotCharging", { level = 100, charging = true })
    look("charging", "100", "lead", "unplugged, and the Kobo still says it charges")
    H.power.charging = false
    k.ui.advance(2)
    look("normal", "100", nil, "right two seconds later")
    k.ui.advance(4)
    for _, sample in ipairs({ { 0, "low" }, { 1, "low" }, { 14, "low" }, { 15, "normal" }, { 43, "normal" }, { 99, "normal" }, { 100, "normal" } }) do
        H.power.level = sample[1]
        minute()
        look(sample[2], tostring(sample[1]), nil, "at " .. sample[1] .. "%")
        eq(battery.look.fill, sample[1] / 100, "filled to " .. sample[1] .. "%")
    end
    H.power.level = nil
    minute()
    look("unknown", "?", nil, "with no level")
    eq(s[slot.WIFI].icon_x, radio, "no level moves the marks beside it")
    H.power.level = 98

    status:onSuspend()
    eq(#manager._task_queue, 0, "asleep, nothing is planned")
    status:onResume()
    check(status.scheduled and #manager._task_queue == 2, "awake, the clock and the radios are read again")
    k.ui.tick()

end

do -- Home's picture first, then the question to the radios, at a wake as after a book. By stock's own loop.
    local order, popups = {}, H.chrome.StatusPopups
    local status, paint, repaint = popups.status, H.chrome.StatusBar.paintTo, manager._repaint
    local seen = { wifi = "off", bluetooth = "off" } -- the last answer
    popups.status = function(_, known)
        if known then return seen end
        order[#order + 1] = "question"
        seen = { wifi = H.radios.wifi, bluetooth = H.radios.bluetooth }
        return seen
    end
    local function say(bar)
        local s = bar.slots
        return s[slot.CLOCK].label.text .. " " .. s[slot.BATTERY].icon.look.label .. " " .. s[slot.WIFI].icon_name .. " " .. s[slot.BLUETOOTH].icon_name
    end
    function H.chrome.StatusBar.paintTo(bar, ...)
        paint(bar, ...)
        order[#order + 1] = say(bar)
    end
    function manager._repaint(self)
        local refreshes = self._refresh_stack[1] or self._refresh_func_stack[1]
        repaint(self)
        if refreshes then order[#order + 1] = "screen" end
    end
    local function loop() -- UIManager:handleInput up to the wait for a touch; the clock goes on between two rounds
        repeat
            manager:_checkTasks()
            manager:_repaint()
            k.clock = k.clock + 1000
        until not manager._task_queue_dirty
    end
    local function shows(want, what)
        for i = #order, 1, -1 do order[i] = nil end
        loop()
        eq(table.concat(order, ", "), want, what)
    end
    loop()

    local bar = H.status()
    bar:onSuspend()
    time, H.power.level = "19:44", 97
    H.radios = { wifi = "off", bluetooth = "linked" }
    manager:setDirty(home.manager.instance, "full") -- the Sleep screen closes
    bar:onResume()
    shows("19:44 97 wifi-off bluetooth-off, screen, question, 19:44 97 wifi-off bluetooth, screen",
        "a wake: clock and battery, the picture, the question, then only the mark that changed")
    local last = k.ui.refreshes[#k.ui.refreshes]
    local region = bar.slots[slot.BLUETOOTH].region
    check(last.mode == "ui" and last.region.x == region.x and last.region.w == region.w, "by a small refresh of that mark")

    bar:onSuspend()
    manager:setDirty(home.manager.instance, "full")
    bar:onResume()
    local count = #k.ui.refreshes
    shows("19:44 97 wifi-off bluetooth, screen, question", "a wake with nothing changed")
    eq(#k.ui.refreshes, count, "asks for no refresh of its own")

    home.manager.instance:setupLayout()
    chooser = home.chooser()
    time, H.power.level = "19:45", 96
    H.radios = { wifi = "off", bluetooth = "off" }
    manager:setDirty(home.manager.instance, "full")
    shows("19:45 96 wifi-off bluetooth, screen, question, 19:45 96 wifi-off bluetooth-off, screen",
        "a new Home: the last answer, whichever window asked for it, with the clock and the battery of now")
    H.chrome.StatusBar.paintTo, manager._repaint, popups.status = paint, repaint, status
end

do -- In a folder above Home there is no status bar, and a new Home stops the old one.
    local status = H.status()
    check(status.active, "Home's bar runs")
    chooser:changeToPath("/library/Sea")
    check(not H.status() and not status.active and #manager._task_queue == 0, "leaving Home stops it")
    chooser:changeToPath("/library")
    home.paint()
    local again = H.status()
    check(again and again ~= status and again.active and chooser.title_bar:getHeight() == HEIGHT, "returning brings a new one")
    home.manager.instance.selected_files = {}
    chooser:updatePageInfo()
    eq(H.status(), again, "selecting books keeps it")
    home.manager.instance.selected_files = nil
    home.manager.instance:setupLayout()
    home.paint()
    chooser = home.chooser()
    check(not again.active and H.status() ~= again and H.status().active, "a Home laid out again has one running bar, not two")
    status = H.status()
    manager:close(home.manager.instance)
    k.ui.advance(61)
    check(not status.active and #manager._task_queue == 0, "a Home that is gone reads nothing")
end
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
