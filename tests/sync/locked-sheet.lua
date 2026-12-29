-- run-host:
-- covers: patches/2-fern-position-sheet.lua patches/2-fern-reading-sync.lua patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-suspend-sync.patch
-- covers: patches/storyteller-session-fixes.patch patches/storyteller-auto-sync-default.patch
-- covers: patches/storyteller-sign-in-landscape.patch patches/storyteller-home-sync.patch
-- covers: forks/audiobook.koplugin/lockscreen.lua
-- covers: patches/storyteller-continuous-sync.patch
-- tier: read-along
-- The position sheet and Audiobook Read-Along's own listening lock screen (lockscreen.lua), in the plugin as it ships.
-- 1. Open when the lock comes on: the unlock closes the sheet, as every sheet over the book. That puts the choice off,
--    like Decide later: nothing is chosen or written, and Sync now or, with Automatically sync on, the next wake or
--    Wi-Fi connection asks again.
-- 2. While locked no check opens it, whichever starts one. The bookmark accepted before stays, so automatic saves go
--    on after the unlock, and one that finds Storyteller elsewhere asks. Without one, the next Wi-Fi connection asks.
-- Each with the position sheet and with the plugin's own dialog. The player and the book page are stand-ins.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, k, server = T.check, T.eq, W.k, W.server
local function noop() end
T.use("widgets")
local connected = true
local network = require("ui/network/manager")
network.isConnected = function() return connected end
k.device.getPowerDevice = function() return { getCapacity = function() return 80 end, isFrontlightOn = noop } end
k.device.hasFrontlight = function() return false end
k.screen.getRotationMode = function() return 0 end
local manager = k.ui.manager
manager.preventStandby, manager.allowStandby, manager.event_hook, manager.event_handlers = noop, noop, { execute = noop }, {}

local LockScreen = dofile(T.plugin() .. "/lockscreen.lua")
package.loaded["audiobook_lockscreen"] = LockScreen -- as main.lua does
LockScreen.deps.coverImage, LockScreen.deps.pluginShare, LockScreen.deps.pausedSleep = noop, noop, noop
local player = { visible = true, setLockScreenMode = noop, getTallBar = function() return {} end }
local reader = { name = "ReaderUI", covers_fullscreen = true }
local listening = { _init_ok = true, ui = reader }
listening.media_sync = { isPlaying = function() return true end, playback_bar = player }

T.module("pluginloader", { createPluginInstance = function() return true end })
local ReadingSync = T.patch("2-fern-reading-sync")
local Sheet = T.patch("2-fern-position-sheet")

T.module("StorytellerAuth", {})
T.module("StorytellerQueue", {})
T.use("storyteller")()
local main = require("main") -- for what it does when Wi-Fi connects
local book, sheet
-- The book at page 10, in sync with Storyteller, and read on to page 20. Another device moves the bookmark to 40.
local function visit()
    k.ui.reset()
    manager:show(reader)
    manager:show(player)
    server.forget()
    server.read_delay, server.write_delay, connected = 0, 0, true
    server.put(10, 1000)
    W.page = 10
    book = W.open()
    book.plugin.book_sync = book
    book.plugin.settings.auto_sync, book.plugin.settings.pages_before_update = true, 5
    book:open()
    W.pass(1)
    assert(book.session and not book.dialog, "in sync")
    W.page = 20
end
local function elsewhere() server.put(40, 2000) end
local function lock() assert(LockScreen.lock(listening, "power"), "narration plays: it locks") end
local function unlock()
    LockScreen.unlock("power")
    assert(not LockScreen.isLocked(), "unlocked")
end
local function turn()
    for _ = 1, 5 do
        W.page = W.page + 1
        book:pageTurned(W.page)
    end
end
local function turnPages() turn(); W.pass(15) end -- the save falls due after ten seconds
local function asks() return book.dialog and manager:isWidgetShown(book.dialog) or false end
-- Nothing but the book page and the player, and the lock when it is on.
local function bare() return #k.ui.windows() == (LockScreen.isLocked() and 3 or 2) end
local function wifiConnects()
    connected = true
    main._onNetworkConnected(book.plugin)
    W.pass(5)
end
local function leave(writes, why)
    book:close()
    W.pass(1)
    eq(server.writes(), writes, why)
end

for _, own in ipairs({ false, true }) do
    package.loaded.fern_position_sheet = not own and Sheet or nil
    local kind = own and "the plugin's dialog, " or "the position sheet, "

    -- ── 1. Open when the lock comes on ──────────────────────────────────
    local function openThenLock(leaveLock)
        visit()
        elsewhere()
        book:autoWake(1)
        W.pass(5)
        assert(asks(), "an automatic check asks")
        sheet = book.dialog
        check(own or sheet.name == "fern_position_sheet", kind .. "the one under test")
        lock()
        check(manager:isWidgetShown(sheet), kind .. "it waits under the listening lock screen")
        turnPages()
        eq(server.writes(), 0, kind .. "locked: narration's page turns choose nothing")
        leaveLock()
        check(bare(), kind .. "the unlock shows the page")
    end
    local again = {
        ["a wake"] = function() book:autoWake(1) end,
        ["Sync now"] = function() book:compareAsync() end,
        ["Sync now, the plugin's own check"] = function() book:compare(true) end,
    }
    for how, happens in pairs(again) do
        openThenLock(how == "a wake" and LockScreen._onSuspend or unlock) -- sleep ends the lock too
        local page = W.page
        turnPages()
        check(server.writes() == 0 and W.page == page + 5, kind .. "put off: no save over Storyteller's position, no jump")
        happens()
        W.pass(5)
        check(asks() and book.dialog ~= sheet, kind .. how .. " asks again")
        W.tap(book.dialog, "Keep Kobo")
        W.pass(5)
        check(server.writes() == 1 and server.get().locator.page == W.page, kind .. "the answer is saved")
        turnPages()
        check(server.writes() == 2 and server.get().locator.page == W.page, kind .. "and automatic saves go on")
        leave(2, kind .. "closing has nothing to add")
    end
    openThenLock(unlock)
    leave(0, kind .. "put off, then closed: nothing written")
    eq(server.get().locator.page, 40, kind .. "Storyteller keeps its position")

    -- The same from the row of Sync now: the panel and the sheet both close, and the row is free.
    visit()
    elsewhere()
    local item = { text = "Sync now", callback = function() book:compare(true) end }
    ReadingSync.answering(item, book.plugin, "storytellersync")
    local menu = { name = "panel", updateItems = noop }
    manager:show(menu)
    item.callback(menu)
    W.pass(5)
    assert(asks() and item._fern_job, "the row waits for the choice")
    lock()
    unlock()
    check(bare() and not book.dialog and not item._fern_job, kind .. "the unlock ends the row's wait too")
    leave(0, kind .. "from the row: nothing written")

    -- ── 2. While locked nothing opens ───────────────────────────────────
    local ways = {
        ["an automatic check"] = function() book:autoWake(1) end,
        ["an automatic save"] = turnPages,
        ["Sync now after an automatic save"] = function()
            server.write_delay = 3
            turn()
            W.wait(function() return book.auto_job_writes end, 15)
            book:compare(true)
            assert(book.settling, "the check waits for it")
            W.pass(0.5)
            elsewhere() -- while the save is on its way
        end,
    }
    for how, happens in pairs(ways) do
        visit()
        if how == "Sync now after an automatic save" then
            happens()
            manager:close(k.ui.windows()[3]) -- its notice
            lock()
        else
            elsewhere()
            lock()
            happens()
        end
        W.pass(8)
        check(not book.dialog and bare(), kind .. "locked, " .. how .. ": no sheet opens")
        check(not book.waiting_for_wifi, kind .. "locked, " .. how .. ": the accepted bookmark needs no wait for Wi-Fi")
        local writes, page = server.writes(), W.page
        unlock()
        turnPages()
        check(asks(), kind .. how .. ": the next automatic save asks")
        check(server.writes() == writes and W.page == page + 5, kind .. how .. ": and writes nothing")
        W.tap(book.dialog, "Keep Kobo")
        W.pass(8)
        check(server.writes() == writes + 1 and server.get().locator.page == W.page, kind .. how .. ": the answer is saved")
        leave(writes + 1, kind .. how .. ": closing has nothing to add")
    end

    -- The second question of a Keep Kobo that is running: Storyteller moved once more.
    visit()
    elsewhere()
    book:compare(true)
    server.read_delay = 2
    W.tap(book.dialog, "Keep Kobo")
    server.put(60, 3000)
    lock()
    W.pass(8)
    server.read_delay = 0
    check(not book.dialog and bare() and server.writes() == 0, kind .. "locked, Keep Kobo finds another position: no sheet opens")
    unlock()
    turnPages()
    check(asks() and server.writes() == 0, kind .. "the next automatic save asks about it")
    leave(0, kind .. "unanswered: nothing written")

    -- Opened without Wi-Fi, which comes back while locked. No bookmark was accepted yet, so no automatic save asks:
    -- the question waits for the next connection, whether or not Automatically sync is on.
    for _, auto in ipairs({ true, false }) do
        local case = kind .. (auto and "Automatically sync on: " or "Automatically sync off: ")
        local function backWhileLocked()
            visit()
            book:close()
            book, connected = W.reopen(), false
            book.plugin.book_sync, book.plugin.settings.auto_sync = book, auto
            elsewhere()
            book:open()
            W.pass(1)
            lock()
            wifiConnects()
            check(not book.dialog and bare(), case .. "locked, Wi-Fi is back: no sheet opens")
            check(book.waiting_for_wifi, case .. "and the question waits for the next connection")
            unlock()
            server.forget()
            if auto then turnPages() end
            check(not asks() and server.requests() == 0, case .. "no automatic save without an accepted bookmark")
        end
        backWhileLocked()
        wifiConnects()
        check(asks() and server.requests() == 1, case .. "the next connection asks, after one check")
        W.tap(book.dialog, "Keep Kobo")
        W.pass(5)
        check(server.writes() == 1 and server.get().locator.page == W.page, case .. "the answer is saved")
        wifiConnects()
        check(not asks(), case .. "answered: a later connection doesn't ask again")
        leave(1, case .. "closing has nothing to add")

        -- Sync now asks in its place, and the wait is over. After Decide later only Automatically sync asks again.
        backWhileLocked()
        book:compareAsync()
        W.pass(5)
        check(asks(), case .. "Sync now asks before the next connection")
        W.tap(book.dialog, "Decide later")
        server.forget()
        wifiConnects()
        check(asks() == auto and server.requests() == (auto and 1 or 0), case .. "then a connection asks as after any Decide later")
        leave(0, case .. "unanswered: nothing written")

        -- Sync now without Wi-Fi, after a choice put off: its check on the next connection stays a quiet one.
        visit()
        book.plugin.settings.auto_sync = auto
        elsewhere()
        book:compare(true)
        W.tap(book.dialog, "Decide later")
        connected = false
        book:compareAsync()
        manager:close(k.ui.windows()[3]) -- its notice
        eq(book.waiting_for_wifi, "manual", case .. "Sync now without Wi-Fi waits for it")
        lock()
        wifiConnects()
        check(bare() and not book.waiting_for_wifi, case .. "locked: its quiet check asks nothing and leaves no wait behind")
        unlock()
        leave(0, case .. "nothing written")
    end
end
T.finish()
