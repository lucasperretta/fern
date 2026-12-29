-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-fern-system-notices.lua patches/2-kobo-menu-panel.lua patches/2-material-library-icons.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua patches/KoboAbout.lua
-- covers: patches/KoboBatteryIcon.lua patches/KoboMenuPanel.lua patches/KoboPopup.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua patches/KoboStatusPopups.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua
-- covers: patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua
-- covers: patches/kobo-popup-icons/book-action-sync.svg
-- covers: patches/kobo-popup-icons/sync-turned-135.svg patches/kobo-popup-icons/sync-turned-45.svg
-- covers: patches/kobo-popup-icons/sync-turned-90.svg patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/kobo-theme-menu.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The sync icon beside the clock turns from the tap on Sync until its result: on the screen before the worker
-- starts, one small update at a time, never over what lies on the status bar, and with nothing left behind it.
-- Home, its footer, its panel and the Storyteller controller are the real ones. The worker never runs: the test
-- writes its result. After each step the screen must be what a paint of every window gives (`clean`).
require("jit.opt").start("maxtrace=8000", "sizemcode=128", "maxmcode=65536")
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local ffi, BB = require("ffi"), require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local H = T.use("bars")
local home, manager, screen = H.home, k.ui.manager, k.screen
for _, name in ipairs({ "document/credocument", "ui/data/ocr" }) do
    T.module(name, setmetatable({}, { __index = function() return function() return {} end end }))
end
local Widgets = T.use("widgets")
T.module("ui/widget/imagewidget", Widgets.IconWidget)
local makeIcon, paintIcon = Widgets.IconWidget.init, Widgets.IconWidget.paintTo
function Widgets.IconWidget:init() self.icon = self.icon or self.file; return makeIcon(self) end
function Widgets.IconWidget:paintTo(bb, x, y) -- each turned picture is a bar at another place, up to the edges
    local angle = tonumber((self.file or ""):match("sync%-turned%-(%d+)%.svg$"))
    if not angle then return paintIcon(self, bb, x, y) end
    bb:paintRect(x, y + math.floor(angle / 9), self.width, 6, BB.COLOR_BLACK)
end
local FileManagerMenu = require("apps/filemanager/filemanagermenu")
for _, name in ipairs({ "onSetDimensions", "onTapShowMenu", "onSwipeShowMenu", "initGesListener" }) do FileManagerMenu[name] = function() end end

local detector = { contact_count = 0, active_contacts = {} }
k.device.input.gesture_detector = detector

-- The time on the clock changes only when the test says so.
local datetime, time = require("datetime"), "19:42"
datetime.secondsToHour = function() return time end

-- The network, the account and the workers.
local online, workers = true, {}
H.network.isWifiOn, H.network.isConnected = function() return online end, function() return online end
k.settings.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "token", sync_forward = 1 }
local tmpname, output = os.tmpname, nil
os.tmpname = function() output = tmpname(); return output end
local util, starts = require("ffi/util"), true
util.df = function() return 1e12, 1e12 end
require("util").makePath = function() return true end
local forked -- called as a worker starts
util.runInSubProcess = function()
    if forked then forked() end
    if not starts then return false end
    workers[#workers + 1] = { pid = 90000000 + #workers, output = output }
    return workers[#workers].pid
end
util.isSubProcessDone = function(pid) return workers[pid - 90000000 + 1].ended == true end
package.loaded.ffi = setmetatable({ os = "Other", C = setmetatable({ getpid = function() return 1 end,
    kill = function(pid) workers[pid - 90000000 + 1].ended = true end }, { __index = ffi.C }) }, { __index = ffi })
require("logger").warn, require("logger").info = function() end, function() end
T.atexit(function()
    package.loaded.ffi, os.tmpname = ffi, tmpname
    for _, worker in ipairs(workers) do os.remove(worker.output) end
end)
local function finish(result)
    local worker = workers[#workers]
    assert(not worker.ended, "a worker is running")
    local file = assert(io.open(worker.output, "wb"))
    file:write(require("json").encode(result))
    file:close()
    worker.ended = true
end

-- What reaches the screen, when, and the update's number, as the Kobo's framebuffer counts them.
local updates, home_paints, running = {}, 0, false -- running: the update before is still on its way
for _, mode in ipairs({ "UI", "Partial", "FlashUI", "Full", "Fast" }) do
    screen["refresh" .. mode .. "Imp"] = function(self, x, y, w, h, dither)
        rawset(self, "marker", (rawget(self, "marker") or 0) + 1)
        updates[#updates + 1] = { mode = mode, x = x, y = y, w = w, h = h, at = k.clock / 1e6, dither = dither == true,
            running = running }
    end
end
rawset(screen, "marker", 0)

H.start()
T.patch("2-kobo-menu-panel")
Widgets.TextWidget.use_xtext = false -- the panel's titles
local Sign, SIGN = package.loaded.kobo_status_sign, H.slot.SIGN
local function controller() return home.chooser()._storyteller_home end
local function settle() -- what waits is drawn, and forgotten
    for _ = 1, 3 do manager:_checkTasks(); manager:_repaint() end
    updates, home_paints = {}, 0
end
local function step(seconds) -- the main loop: what is due runs, then what is dirty is painted
    local stop = k.clock + math.floor(seconds * 1e6 + 0.5)
    while true do
        local task = manager._task_queue[#manager._task_queue]
        if not task or task.time > stop then break end
        k.clock = math.max(k.clock, task.time)
        manager:_checkTasks()
        manager:_repaint()
    end
    k.clock = math.max(k.clock, stop)
    manager:_checkTasks()
    manager:_repaint()
end
local function watchHome()
    local window = home.manager.instance
    if window.test_watched then return end
    window.test_watched = true
    local paint = window.paintTo
    function window:paintTo(...) home_paints = home_paints + 1; return paint(self, ...) end
end
local function planned(bar) -- how many pictures are to come
    local count = 0
    for _, task in ipairs(manager._task_queue) do if task.action == (bar or H.status()).turn_next then count = count + 1 end end
    return count
end
local function pixels(bb, r) -- of an area as it looks upright
    local copy = BB.new(r.w, r.h, bb:getType())
    copy:setInverse(bb:getInverse())
    copy:blitFrom(bb, 0, 0, r.x, r.y, r.w, r.h)
    local text = ffi.string(copy.data, copy.stride * r.h)
    copy:free()
    return text
end
local function clean(message)
    local all = { x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() }
    local shown = pixels(screen.bb, all)
    local real, seen = screen.bb, home_paints
    local copy = BB.new(all.w, all.h, real:getType())
    copy:setInverse(real:getInverse())
    copy:blitFrom(real, 0, 0, 0, 0, all.w, all.h)
    screen.bb = copy
    for _, window in ipairs(manager._window_stack) do window.widget:paintTo(copy, window.x, window.y) end
    screen.bb = real
    check(shown == pixels(copy, all), message .. ": the screen is what a paint of every window gives")
    copy:free()
    home_paints = seen
end
local function box() -- the square of the icon, on the screen
    local b = H.status().slots[SIGN].turn_box
    return b and { x = b.x, y = b.y, w = b.w, h = b.h }
end
local function angle() -- the picture on the screen, or nil when it is none of them
    local b, slot = box(), H.status().slots[SIGN]
    if not b or pixels(screen.bb, b) ~= slot.turn_shown then return nil end
    return H.status().turn_step * 45
end
local function pressSync() H.press("refresh-cw") end
local function same(update, r) return update.mode == "UI" and update.x == r.x and update.y == r.y and update.w == r.w and update.h == r.h end
settle()
watchHome()
if workers[1] and not workers[1].ended then finish({ books = {} }); step(1) end
settle()
eq(Sign.current, nil, "the refresh Home makes by itself shows no sign")

-- ── The plug of a USB cable, as the Kobo hears it ───────────────────────
local prompts, usb = 0, { isEnabled = function() return true end, requireConfirmation = function() return true end }
function usb:start() prompts = prompts + 1 end -- stock's Share or Cancel
function usb:dismiss() end
T.module("ui/elements/mass_storage", usb)
k.device.canToggleMassStorage, k.device.hasBattery = function() return true end, function() return false end
T.patch("2-fern-system-notices")

-- ── From the tap to the result, in every look of the screen ─────────────
for _, look in ipairs({ { false, false }, { true, false }, { false, true }, { true, true } }) do
    local landscape, night = look[1], look[2]
    local where = (landscape and "sideways" or "upright") .. (night and ", Night mode" or ", Light mode")
    if night ~= (screen.night_mode or false) then screen:toggleNightMode() end
    home.rotate(landscape)
    settle()
    watchHome()
    manager:setDirty(home.manager.instance, "ui")
    settle()
    local bare = pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 })
    -- Today's sign, as every other notice comes.
    Sign.show({ kind = "sync" })
    settle()
    local todays = pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 })
    Sign.clear()
    settle()
    check(pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 }) == bare and bare ~= todays, where .. ": the bar without it")

    local at_start
    forked = function()
        at_start = { updates = #updates, paints = home_paints,
            bar = pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 }) }
    end
    pressSync()
    forked = nil
    check(at_start, where .. ": Sync starts its worker")
    eq(at_start.updates, 1, where .. ": by then one update is on its way to the screen")
    check(at_start.bar == todays, where .. ": it shows today's sign, pixel for pixel")
    eq(at_start.paints, 0, where .. ": Home is not painted for it")
    local b = box()
    local first = updates[1]
    check(first.mode == "UI" and first.x <= b.x and first.y <= b.y and first.x + first.w >= b.x + b.w
        and first.y + first.h >= b.y + b.h and first.w <= 64 and first.h <= 64, where .. ": a small update of the usual kind")
    check(b.w == 47 and b.h == 47, where .. ": the square has room for the turned arrows")
    local clock = H.status().slots[H.slot.CLOCK]
    check(b.x >= clock.ink_region.x + clock.ink_region.w, where .. ": beside the time")

    updates = {}
    local seen = { tostring(angle()) }
    for i = 1, 5 do
        step(0.39)
        eq(#updates, i - 1, where .. ": picture " .. i .. " waits its time")
        step(0.01)
        eq(#updates, i, where .. ": then it comes")
        check(same(updates[i], b), where .. ": over the icon's square alone")
        seen[#seen + 1] = tostring(angle())
        clean(where .. ", picture " .. i)
    end
    eq(table.concat(seen, " "), "0 45 90 135 0 45", where .. ": four pictures a turn")
    eq(home_paints, 0, where .. ": and Home is painted for none of them")

    finish({ books = {} })
    step(1)
    eq(planned(), 0, where .. ": the result ends it")
    check(Sign.current and Sign.current.kind == "sync" and not Sign.turning, where .. ": with today's sign")
    check(pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 }) == todays, where .. ": as it looks today")
    updates = {}
    step(4)
    eq(#updates, 0, where .. ": which stands still")
    step(2)
    check(not Sign.current and pixels(screen.bb, { x = 0, y = 0, w = screen:getWidth(), h = 117 }) == bare, where .. ": and leaves nothing behind")
    clean(where .. ", after it")
end
screen:toggleNightMode()
home.rotate(false)
settle()
watchHome()

local function start()
    if Sign.current then Sign.clear() end
    settle()
    pressSync()
    step(0.4)
    eq(angle(), 45, "it turns")
    updates, home_paints = {}, 0
end
local function stop()
    finish({ books = {} })
    step(1)
    eq(planned(), 0, "nothing goes on")
    Sign.clear()
    settle()
end

do -- One that is late comes once, and the next has its full time after it.
    start()
    k.clock = k.clock + 3e6
    step(0)
    check(#updates == 1 and angle() == 90, "after a pause of the main loop one picture comes, not all that were missed")
    step(0.39)
    eq(#updates, 1, "the next one is not hurried")
    step(0.01)
    eq(#updates, 2, "it comes in its turn")
    -- Another update of the screen, sent in between.
    step(0.3)
    manager:setDirty(nil, "ui", Geom:new{ x = 0, y = 900, w = 100, h = 100 })
    step(0)
    step(0.1)
    eq(#updates, 3, "a picture is left out when something else has just been sent")
    step(0.4)
    check(#updates == 4 and same(updates[4], box()), "and comes when that has had its time")
    -- A finger on the screen.
    detector.contact_count = 1
    step(0.4)
    eq(#updates, 4, "none starts in the way of a tap that has just begun")
    step(0.4)
    eq(#updates, 5, "a finger that stays doesn't stop it")
    detector.contact_count = 0
    step(0.4)
    eq(#updates, 6, "nor one that lifts")
    -- A second press, and a tap on the icon.
    local count, before = #workers, angle()
    pressSync()
    step(0)
    check(#workers == count and planned() == 1, "a second press starts nothing twice")
    check(#updates == 6 and angle() == before, "nor from the beginning")
    updates = {}
    step(0.8)
    eq(#updates, 2, "and it turns no faster")
    H.tapSlot(SIGN)
    step(0)
    check(#k.ui.windows() == 1 and Sign.turning and planned() == 1, "a tap on the icon alone does nothing")
    stop()
end

do -- Home stays usable. What lies over the icon is not painted over.
    start()
    local r = box()
    local cover = { paintTo = function(_, bb) bb:paintRect(r.x + 20, 0, 400, 300, BB.COLOR_WHITE) end, handleEvent = function() end }
    manager:show(cover, "ui")
    step(0)
    updates = {}
    step(2)
    eq(#updates, 0, "nothing is drawn under a window")
    clean("with a window over the icon")
    manager:close(cover, "ui")
    step(0)
    clean("as it closes")
    updates = {}
    step(0.8)
    check(#updates > 0 and same(updates[#updates], r), "it turns on when the status bar is free again")
    clean("turning again")

    local below = { paintTo = function(_, bb) bb:paintRect(100, 700, 400, 300, BB.COLOR_WHITE) end, handleEvent = function() end }
    manager:show(below, "ui")
    step(0.8)
    updates = {}
    step(0.8)
    eq(#updates, 2, "a window elsewhere doesn't stop it")
    clean("with a window elsewhere")
    manager:close(below, "ui")
    step(1)

    -- The Search field is a part of Home's window. Stock's text field doesn't load here, so a plain one stands in.
    local field = Widgets.class{ dimen = Geom:new{ w = screen:getWidth(), h = 117 } }:new{}
    function field:paintTo(bb, x, y) bb:paintRect(x, y, self.dimen.w, self.dimen.h, BB.COLOR_WHITE); bb:paintRect(x + 50, y + 40, 300, 40, BB.COLOR_BLACK) end
    controller().attachSearch = function(self) return self.search_open and field or nil end
    controller().search_open = true
    home.chooser():updatePageInfo()
    step(0)
    check(home.chooser()._library_search_overlay, "Search covers the status bar")
    updates = {}
    step(2)
    eq(#updates, 0, "nothing is drawn over the Search field")
    clean("with Search open")
    controller().search_open = false
    home.chooser():updatePageInfo()
    step(0)
    check(not home.chooser()._library_search_overlay, "Search closes")
    step(0.8)
    clean("after Search")
    check(angle() and planned() == 1, "and it turns on")
    controller().search_open = true
    home.chooser():updatePageInfo()
    step(0)
    finish({ books = {} })
    step(1)
    Sign.clear()
    settle()
    updates = {}
    pressSync()
    step(1)
    clean("Sync pressed with Search open")
    check(planned() == 1, "waits for its place")
    controller().search_open = false
    home.chooser():updatePageInfo()
    step(0.8)
    check(angle(), "and turns once Search closes")
    clean("then")
    controller().attachSearch = nil

    home.chooser():onNextPage()
    step(0)
    clean("after a page turn")
    home.chooser():onPrevPage()
    step(1.2)
    updates = {}
    step(0.4)
    eq(#updates, 1, "it turns on after page turns")
    clean("after two")
    stop()
end

do -- The clock, and other notices.
    start()
    time = "23:58"
    H.status():refresh(true, true)
    step(0)
    clean("as the minute changes")
    step(1.2)
    clean("after it")
    check(planned() == 1 and angle(), "it still turns")
    time = "19:42"
    H.status():refresh(true, true)
    step(0.8)

    Sign.show({ kind = "download" })
    step(0.8)
    eq(H.status().slots[SIGN].sign.kind, "download", "a notice that comes meanwhile shows")
    clean("with that notice")
    step(5)
    check(H.status().slots[SIGN].sign == Sign.turning, "after its time the sync icon is back")
    updates = {}
    step(0.8)
    check(#updates > 0, "and turns")
    clean("after the notice")
    stop()

end

do -- A USB cable.
    usb:start()
    settle()
    check(prompts == 0 and H.status().slots[SIGN].sign.kind == "usb", "without a Sync the plug shows the USB sign")
    usb:dismiss()
    start()
    usb:start()
    check(prompts == 1 and not Sign.persistent, "while the icon turns the plug opens the question at once, not a sign hidden behind it")
    step(0.8)
    check(angle(), "and the icon turns on")
    usb:dismiss()
    Sign.show({ kind = "download" })
    settle()
    usb:start()
    check(prompts == 2 and not Sign.persistent, "so it does with a notice in the icon's place")
    usb:dismiss()
    stop()

    usb:start()
    settle()
    check(prompts == 2 and Sign.persistent, "after the Sync it is the sign again")
    updates = {}
    pressSync()
    check(angle() == 0 and #updates == 1, "at the tap on Sync the icon takes the place of that sign at once")
    clean("in the place of the USB sign")
    H.tapSlot(SIGN)
    check(prompts == 3 and Sign.turning, "a tap there still opens the USB question")
    step(0.8)
    check(angle(), "and doesn't end the turning")
    finish({ books = {} })
    step(1)
    Sign.clear("sync")
    step(0)
    eq(H.status().slots[SIGN].sign.kind, "usb", "which comes back")
    clean("with the USB sign back")
    usb:dismiss()
    settle()
end

do -- What a picture asks of the screen, and when.
    rawset(screen, "hw_dithering", true)
    for _, dithered in ipairs({ true, false }) do
        local covers = dithered and "Home with covers" or "Home without a cover"
        local window = home.manager.instance
        settle()
        window.dithered = dithered or nil
        pressSync()
        step(1.2)
        check(#updates == 4, covers .. ": four pictures")
        for i, update in ipairs(updates) do eq(update.dither, dithered, covers .. ": the dithering of picture " .. i) end
        stop()
    end
    rawset(screen, "hw_dithering", nil)

    -- An update still on its way at the tap. Only the Libra Colour in color waits.
    local model, color, wait = k.device.model, rawget(screen, "isColorEnabled"), rawget(manager, "waitForVSync")
    k.device.model = "Kobo_monza"
    rawset(screen, "isColorEnabled", function() return true end)
    local bar = { x = 0, y = 0, w = screen:getWidth(), h = 117 }
    local bare, at_wait = pixels(screen.bb, bar), nil
    function manager.waitForVSync() at_wait = at_wait or pixels(screen.bb, bar); running = false end
    running = true
    pressSync()
    check(#updates == 1 and not updates[1].running, "the first picture waits for the update before it")
    check(at_wait == bare, "and is not painted into it")
    stop()
    running = false
    k.device.model = model
    rawset(screen, "isColorEnabled", color)
    rawset(manager, "waitForVSync", wait)

    -- Between the paint and its update the main loop is busy for 0.1 s.
    local repaint = manager._repaint
    function manager:_repaint()
        if #self._refresh_func_stack > 0 then k.clock = k.clock + 0.1e6 end
        return repaint(self)
    end
    pressSync()
    for _ = 1, 200 do step(0.01) end
    check(#updates > 3, "it turns")
    for i = 2, #updates do
        check(math.abs(updates[i].at - updates[i - 1].at - 0.5) < 0.015, "picture " .. i .. " starts 0.4 s after the one before it was sent")
    end
    manager._repaint = repaint
    stop()
end

do -- The panel leaves the status bar in sight, with its own fill.
    start()
    local ui, rows = home.manager.instance, {}
    for i = 1, 3 do rows[i] = { id = "row" .. i, text = "Row " .. i, callback = function() end } end
    package.loaded.kobo_menu_panel.show("home", ui, { tab_item_table = { rows } })
    if check(ui._kobo_panel, "the panel opens") then
        step(0.8)
        clean("with the panel open")
        updates = {}
        step(0.8)
        check(#updates == 2 and angle(), "it turns above the panel")
        clean("above the panel")
        ui._kobo_panel:closeMenu()
        step(0.8)
        clean("with the panel closed again")
        check(angle(), "it turns on")
    end
    stop()
end

do -- Sleep, a rotation, a folder and a book.
    start()
    local bar = H.status()
    bar:onSuspend()
    eq(planned(bar), 0, "nothing is planned while the Kobo sleeps")
    step(3)
    eq(#updates, 0, "or drawn")
    bar:onResume()
    step(0.8)
    check(planned(bar) == 1 and #updates > 0, "after waking it turns while Sync still works")

    local old = setmetatable({ bar = bar }, { __mode = "v" })
    home.rotate(true)
    eq(planned(bar), 0, "a rotation ends the old status bar's pictures")
    settle()
    watchHome()
    check(H.status() ~= bar and planned() == 1 and #manager._task_queue > 0, "the new one goes on")
    step(0.8)
    check(angle(), "turned the other way")
    clean("after a rotation")
    bar = nil -- luacheck: ignore
    for i in ipairs(k.ui.refreshes) do k.ui.refreshes[i] = nil end -- the test's own record holds what it drew
    require("jit").flush() -- compiled code can hold what it last ran on
    for _ = 1, 4 do collectgarbage() end
    eq(old.bar, nil, "the old status bar is not held in memory")
    home.rotate(false)
    settle()
    watchHome()

    bar = H.status()
    home.show("/library/Sea")
    eq(planned(bar), 0, "none in a folder above Home")
    settle()
    home.show()
    settle()
    check(planned() == 1, "back on Home it goes on")

    local closing = H.status()
    updates = {}
    local Home = getmetatable(controller()).__index
    Home.stopCatalog()
    check(planned(closing) == 0 and not Sign.turning, "a book that opens ends it")
    step(0)
    eq(#updates, 0, "and nothing is painted for that")
    manager:setDirty(home.manager.instance, "ui")
    settle()
    eq(H.status().slots[SIGN].sign, nil, "Home comes back without it")

    start()
    Home.stopWorkers()
    check(planned() == 0 and not Sign.turning, "so does Exit")
    step(0)
    eq(#updates, 0, "without a paint")
    manager:setDirty(home.manager.instance, "ui")
    settle()
end

do -- Who turns it, and every other end.
    k.clock = k.clock + 10e6
    settle()
    local count = #workers
    controller().state.last_access = nil -- long ago
    controller():refresh(false)
    step(0.9) -- so that no picture is due with the result
    check(#workers == count + 1 and not Sign.turning and #updates == 0, "a refresh that Home makes by itself turns nothing")
    pressSync()
    step(0.4)
    check(#workers == count + 1 and angle() == 45, "a press while it runs does")
    finish({ error = "Storyteller rejected the saved sign-in.", failure = "login" })
    while controller():catalogStatus() == "refreshing" do step(0.01) end
    check(not Sign.turning and planned() == 0, "a failure ends it at once")
    step(1)
    check(planned() == 0 and Sign.current and Sign.current.kind == "sync-failed", "a failure ends it with today's sign")
    eq(H.buttons()["refresh-cw"].warning, true, "and the Sync badge")
    clean("after a failure")
    Sign.clear()
    settle()

    controller():refresh(true)
    step(0.4)
    check(angle() == 45, "Retry in the popup turns it, too")
    finish({ error = "no route", failure = "offline" })
    step(1)
    eq(controller():catalogStatus(), "unreachable", "a first network failure is no result yet")
    step(3)
    check(planned() == 1 and Sign.turning and not Sign.current, "it turns until the quiet retry")
    count = #workers
    step(2)
    eq(#workers, count + 1, "which comes")
    finish({ error = "no route", failure = "offline" })
    step(1)
    check(planned() == 0 and Sign.current.kind == "sync-failed", "and has the last word")
    Sign.clear()
    settle()

    controller():refresh(true)
    finish({ error = "no route", failure = "offline" })
    k.clock = k.clock + 0.5e6 -- a late picture, so that none is due with the retry
    step(0.5)
    online = false
    local retry = controller().state.retry
    while retry.waiting do step(0.01) end
    check(not Sign.turning, "the retry that can't run ends it at once")
    step(1)
    check(planned() == 0 and not Sign.turning and not Sign.current, "without Wi-Fi there is no retry, and it stops")
    clean("after that")
    online = true

    starts = false
    controller().state.retry = nil
    controller():refresh(true)
    step(0)
    check(planned() == 0 and not Sign.turning, "a worker that can't start leaves nothing turning")
    clean("after that, too")
    starts = true
    Sign.clear()
    settle()

    -- Another sign-in: the earlier one's request is not what the icon shows.
    controller():refresh(true)
    step(0.4)
    check(angle() == 45, "it turns for this sign-in")
    k.settings.storyteller_sync = { server_url = "https://other.invalid", auth_token = "other" }
    step(0.4)
    check(planned() == 0 and not Sign.turning, "and stops with it")
    clean("after signing in elsewhere")
    k.settings.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "token", sync_forward = 1 }
    finish({ books = {} })
    step(1)
    if Sign.current then Sign.clear() end
    settle()

    -- The controller lost its way: the icon looks for itself.
    Sign.turn(function() return false end)
    step(0.4)
    check(planned() == 0 and not Sign.turning, "it never turns longer than Sync works")
    clean("at the very end")
end

do -- The three turned pictures are the sign's own icon, in its own size and stroke.
    local folder = T.repo .. "/patches/kobo-popup-icons/"
    local function read(name) local file = assert(io.open(folder .. name .. ".svg")); local text = file:read("*a"); file:close(); return text end
    local sign = read(Sign.kinds.sync.glyph)
    for _, turned in ipairs({ 45, 90, 135 }) do
        local text = read("sync-turned-" .. turned)
        eq(text:match(' d="(.-)"'), sign:match(' d="(.-)"'), turned .. ": the same arrows")
        eq(text:match('stroke%-width="(.-)"'), sign:match('stroke%-width="(.-)"'), turned .. ": with the same stroke")
        local offset, scale, by = text:match("translate%((%d+) %d+%) scale%(([%d.]+)%) rotate%((%d+) 12 12%)")
        eq(tonumber(by), turned, turned .. ": turned that far")
        check(tonumber(offset) == 3 and math.abs(tonumber(scale) - 41 / 24) < 1e-6 and text:match('viewBox="0 0 47 47"'), turned .. ": as large")
    end
end

eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
