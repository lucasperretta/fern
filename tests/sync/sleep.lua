-- run-host:
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Storyteller Sync when the Kobo goes to sleep, behind the Sleep screen and without a word:
--   * with Wi-Fi on, one write of the page reached before Wi-Fi powers off;
--   * with Wi-Fi off, after a change worth it, a quiet connection for that write, then Wi-Fi off again.
--   * a Keep Kobo choice that is not saved yet: no wait and no write; the next save makes it.
-- Both writes are bounded, so sleep never waits long. A write whose answer was lost is still known as this Kobo's own.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, server, k = T.check, T.eq, W.server, W.k
local network, manager, device = require("ui/network/manager"), k.ui.manager, k.device
local SuspendSync = require("StorytellerSuspendSync")

-- ── The Kobo ────────────────────────────────────────────────────────────
-- Fern's quiet Wi-Fi as the radio-fault patch defines it: quiet, bounded, the saved choice untouched, on_done once.
local wifi_on, connected, battery = false, false, 80
local calls, radio
local quiet = network.quietWifi
quiet.generation = 0
function network.isWifiOn() return wifi_on end
function network.isConnected() return connected end
function network:disableWifi()
    calls.off = calls.off + 1
    calls.off_while_connecting = calls.off_while_connecting or quiet.connection ~= nil
    if quiet.cleanup then T.failed("never cut short the quiet power-off") end
    quiet:cancel()
    wifi_on, connected = false, false
end
function quiet:cancel()
    self.generation = self.generation + 1
    self.connection, self.cleanup = nil, nil
    network.pending_connection = false
end
function quiet:radioFault() return self.fault == true end
function quiet:connectFor(seconds, on_done)
    calls.request, calls.seconds = calls.request + 1, seconds
    if radio.connect_error then error("connectFor failed") end
    if connected and not self.connection then return on_done(true) end
    if self:radioFault() then return on_done(false, "radio_fault") end
    if self.suspended or self.disabling or self.cleanup then return on_done(false, "unavailable") end
    local generation, finished = self.generation, false
    local function finish(ok, reason)
        if finished then return end
        finished = true
        on_done(ok, reason)
    end
    local function fail()
        self.connection = nil
        network.pending_connection = false
        wifi_on = true
        self.cleanup = {}
        finish(false, "failed")
        manager:scheduleIn(radio.cleanup_after, function() self.cleanup = nil; wifi_on = false end)
    end
    self.connection = {}
    network.pending_connection = true
    manager:scheduleIn(seconds, function() finish(false, "timeout") end)
    -- The worker's own deadline: stopped a moment later, then the quiet path powers off.
    manager:scheduleIn(seconds + 0.05, function()
        if self.generation == generation and self.connection then fail() end
    end)
    if radio.connect_after then
        manager:scheduleIn(radio.connect_after, function()
            if self.generation ~= generation or not self.connection then return end
            if not radio.connect_ok then return fail() end
            self.connection = nil
            network.pending_connection = false
            wifi_on, connected = true, true
            finish(true)
        end)
    end
end
device.suspend_wait_timeout = 15
device.getPowerDevice = function() return { getCapacity = function() return battery end } end
device.rescheduleSuspend = function(_, seconds) calls.reschedule[#calls.reschedule + 1] = seconds end

-- ── What happens to it ──────────────────────────────────────────────────
-- A linked book opened with Wi-Fi at this page; no request made yet that a case counts.
local function openBook(page, chapter)
    W.page, W.chapter = page, chapter or 1
    local book, before = W.open(), connected
    connected = true
    book:open()
    W.wait(function() return not book.opening end)
    connected = before
    server.forget()
    return book
end
-- A new case: Wi-Fi off, the bookmark on page 10, the book open there.
local function start()
    SuspendSync.backoff_until = nil
    k.ui.reset()
    server.hang(false)
    server.answer = nil
    server.put(10, 1)
    calls = { request = 0, off = 0, reschedule = {} }
    radio = { connect_after = 2, connect_ok = true, cleanup_after = 1 }
    wifi_on, connected, battery = false, false, 80
    quiet.connection, quiet.cleanup, quiet.suspended, quiet.fault = nil, nil, nil, nil
    network.pending_connection, network.wifi_was_on = false, false
    k.settings.wifi_was_on, k.settings.auto_restore_wifi = false, nil
    device.screen_saver_mode = false
    local book = openBook(10)
    return book, SuspendSync:new(book)
end
local function wifiStaysOnByChoice() network.wifi_was_on, k.settings.wifi_was_on, k.settings.auto_restore_wifi = true, true, true end
-- The stock order: the Sleep screen is up, Wi-Fi powers off (NetworkDisconnecting), then the Suspend event.
local function sleep(book, sync)
    device.screen_saver_mode = true
    if wifi_on or connected then
        book:writeBeforeWifiOff()
        quiet.suspended = true
        network:disableWifi()
    end
    quiet.suspended = true
    sync:onSuspend()
    -- Later Suspend handlers (the quiet-wake patch) stop whatever they find.
    if wifi_on or quiet.connection or quiet.cleanup then network:disableWifi() else quiet:cancel() end
end
local function wake(sync)
    device.screen_saver_mode, quiet.suspended = false, false
    sync:onResume()
end
local function finish(sync) W.wait(function() return not sync:active() end, 40) end
local function connecting() return quiet.connection ~= nil end
local function writes() return table.concat(select(2, server.requests()), " ") end
local function reads() return (server.requests()) end
local function sent() return table.concat(select(3, server.requests()), " ") end -- the times of the writes, in ms
local function killedAfter(worker, start_time) return worker.stopped and (worker.stopped - start_time) / 1000000 end

-- ── Wi-Fi on ────────────────────────────────────────────────────────────
local book, sync = start()
W.page, wifi_on, connected = 11, true, true
W.pass(60) -- a while after the book opened
local now = k.clock / 1000
sleep(book, sync)
check(writes() == "11" and reads() == 2, "one write and its readback before Wi-Fi off")
eq(sent(), tostring(now), "it carries the time the sleep began")
check(#k.ui.windows() == 0 and calls.request == 0 and #calls.reschedule == 0, "silent, no Wi-Fi bring-up, no hold")
check(book.session.position.page == 11 and book.session.remote.timestamp == now, "the session takes the write as accepted")
connected = true
book:close()
eq(writes(), "11", "close after a sleep write must not write again")
openBook(11)
eq(#k.ui.windows(), 0, "the next open sees no conflict")

book, sync = start()
server.put(30, 5)
W.page, wifi_on, connected = 14, true, true
sleep(book, sync)
check(reads() == 1 and writes() == "" and #k.ui.windows() == 0, "another device moved on: sleep reads, writes nothing and says nothing")
eq(server.get().locator.page, 30, "the other device's position stays")
connected = true
book:close()
eq(writes(), "", "nor does closing write")
openBook(14)
check(#k.ui.windows() == 1 and k.ui.windows()[1].buttons, "the conflict is offered at the next open")

-- No bookmark on Storyteller yet: the first one carries its time like any other.
start()
server.put(nil)
book = openBook(10)
sync = SuspendSync:new(book)
W.page, wifi_on, connected = 12, true, true
W.pass(60)
now = k.clock / 1000
sleep(book, sync)
check(writes() == "12" and sent() == tostring(now), "no bookmark yet: sleep writes the first one, with the time the sleep began, not " .. sent())

book, sync = start()
wifi_on, connected = true, true
sleep(book, sync)
check(reads() == 0 and calls.request == 0, "same page: no request, even with Wi-Fi on")

book, sync = start()
server.hang(true)
W.page, wifi_on, connected = 13, true, true
device.screen_saver_mode = true
local began, count = k.clock, #W.workers
book:writeBeforeWifiOff()
eq(killedAfter(W.workers[count + 1], began), 3, "a hung server: the worker is killed after 3 s")
local elapsed = (k.clock - began) / 1000000
check(elapsed < 3.05, "and sleep goes on as soon as it has ended, not after " .. elapsed)
eq(#W.workers, count + 1, "it was the one worker")
eq(W.state(W.workers[count + 1]), "collected", "and it is collected before Wi-Fi powers off")
server.hang(false)
check(writes() == "" and book.session.position.page == 10, "nothing was written and the session knows it")
network:disableWifi()
sync:onSuspend()
W.pass(3) -- a bring-up would start only after the Suspend event
eq(calls.request, 0, "a failed attempt for this position is not retried with a bring-up")
check(W.idle(), "and nothing is left waiting")

-- A killed worker that takes long to end holds sleep half a second more, no longer, and is collected later.
book, sync = start()
server.hang(true)
W.page, wifi_on, connected = 13, true, true
W.gone_after = 1.2
began, count = k.clock, #W.workers
book:writeBeforeWifiOff()
elapsed = (k.clock - began) / 1000000
check(elapsed >= 3.5 and elapsed < 3.55, "a killed worker that does not end holds sleep half a second more, not " .. elapsed - 3)
check(W.running(W.workers[count + 1]) and W.collects(W.workers[count + 1]), "it is collected once it has ended")
W.gone_after = 0.001
server.hang(false)

-- KOReader's debug logging adds a guard that refuses to unschedule nothing. With it on, the write still counts and
-- its result file goes.
local name, result = os.tmpname, nil
os.tmpname = function() result = name(); return result end -- luacheck: ignore
local function saved()
    book = start()
    W.page, wifi_on, connected = 20, true, true
    local ok, err = pcall(book.writeBeforeWifiOff, book)
    local left = io.open(result, "rb")
    if left then left:close() end
    return ok and book.session.position.page == 20 and not left, tostring(err)
end
check(saved(), "debug off: saved")
local unschedule, dbg = manager.unschedule, dofile(T.stock() .. "/frontend/dbg.lua")
dbg:turnOn()
local source = assert(io.open(T.stock() .. "/frontend/ui/uimanager.lua", "rb")):read("*a")
local first = assert(source:find("dbg:guard(UIManager, 'unschedule',", 1, true), "stock's guard")
local _, last = assert(source:find("end)", first, true))
assert(loadstring("local dbg, UIManager = ...\n" .. source:sub(first, last)))(dbg, manager)
check(not pcall(manager.unschedule, manager, nil), "stock's debug guard is in place")
check(saved(), "debug on: saved")
manager.unschedule = unschedule

-- ── Wi-Fi off ───────────────────────────────────────────────────────────
book, sync = start()
W.page = 11
sleep(book, sync)
W.wait(W.idle)
check(reads() == 0 and writes() == "" and calls.request == 0 and calls.off == 0 and #calls.reschedule == 0,
    "one page on: no request and no Wi-Fi attempt")

book, sync = start()
W.page = 13
W.pass(60)
now = k.clock / 1000 + 2000 -- the connection takes 2 s, then the worker starts at once
sleep(book, sync)
finish(sync)
eq(calls.seconds, 15, "the connection gets at most the 15 s that the sleep write has in all")
eq(sent(), tostring(now), "the write carries the time its worker began")
check(calls.request == 1 and writes() == "13" and #k.ui.windows() == 0, "three pages on: one quiet connection and one write")
check(calls.off == 1 and not calls.off_while_connecting and not wifi_on, "Wi-Fi off again after the write")
check(quiet.suspended, "the sleep flag is back on after the bring-up starts")
check(network.wifi_was_on == false and k.settings.wifi_was_on == false, "the saved Wi-Fi choice is unchanged")
-- 2 s for the connection and 0.25 s until the plugin asks for the worker's result leave 12.75 of the 15 s.
eq(table.concat(calls.reschedule, " "), "30 12.75", "hold the suspend for at most 30 s, then return to the stock 15 s schedule")
connected = true
book:close()
eq(writes(), "13", "close after a deferred write must not write again")
openBook(13)
eq(#k.ui.windows(), 0, "the next open sees no conflict after a deferred write")

-- Going back counts as much as reading on.
book, sync = start()
W.page = 7
sleep(book, sync)
finish(sync)
check(calls.request == 1 and writes() == "7", "three pages back: one quiet connection and one write")

book, sync = start()
wifiStaysOnByChoice()
W.page = 13
sleep(book, sync)
finish(sync)
check(writes() == "13" and calls.off == 1 and not wifi_on, "Wi-Fi restores itself on wake: still off for sleep")
check(network.wifi_was_on == true and k.settings.wifi_was_on == true, "and the choice stays on")

book, sync = start()
W.page = 12
sleep(book, sync)
W.wait(W.idle)
check(calls.request == 0 and #calls.reschedule == 0, "2 pages: no bring-up")
wake(sync)
W.page, W.chapter = 11, 2
sleep(book, sync)
finish(sync)
check(calls.request == 1 and writes() == "11", "another chapter counts even within 3 pages")

book, sync = start()
server.put(40, 9)
W.page = 20
sleep(book, sync)
finish(sync)
check(reads() == 1 and writes() == "" and calls.off == 1 and #k.ui.windows() == 0,
    "another device moved on: read only after the bring-up, then Wi-Fi off")

-- ── When it must not try, or cannot ─────────────────────────────────────
for _, case in ipairs({
    { "a radio that no longer answers", function() quiet.fault = true end },
    { "a battery at 5%", function() battery = 5 end },
}) do
    book, sync = start()
    case[2]()
    W.page = 20
    sleep(book, sync)
    W.wait(W.idle)
    check(calls.request == 0 and #calls.reschedule == 0, case[1] .. ": no attempt at all")
end

book, sync = start()
radio.connect_after = nil
W.page = 20
began = k.clock
sleep(book, sync)
finish(sync)
elapsed = (k.clock - began) / 1000000
eq(elapsed, 15, "Wi-Fi never connects: given up after 15 s")
check(reads() == 0 and calls.off == 1 and calls.off_while_connecting, "the stock Off stops the attempt")
check(#calls.reschedule == 2 and k.settings.wifi_was_on == false, "sleep goes on, the saved choice unchanged")

-- Out of range: the next locks don't power the radio up and down. After half an hour one tries again.
check(SuspendSync.backoff_until, "a failed bring-up starts the backoff")
local real_time, wall = os.time, os.time()
os.time = function() return wall end -- luacheck: ignore
local backoff = wall + 1800
local function lockAt(seconds)
    book, sync = start()
    SuspendSync.backoff_until = backoff
    wall = backoff - 1800 + seconds
    W.page = 30
    sleep(book, sync)
    W.wait(function() return W.idle() and not sync:active() end, 40)
    return calls.request, #calls.reschedule
end
local requests, holds = lockAt(0)
check(requests == 0 and holds == 0, "no bring-up during the backoff")
eq(lockAt(1799), 0, "nor a second before it ends")
eq(lockAt(1800), 1, "one attempt once it has ended")
book, sync = start()
radio.connect_after = nil
W.page = 20
sleep(book, sync)
finish(sync)
eq(SuspendSync.backoff_until, wall + 1800, "the backoff lasts half an hour")
os.time = real_time -- luacheck: ignore

book, sync = start()
server.hang(true)
W.page = 20
began, count = k.clock, #W.workers
sleep(book, sync)
finish(sync)
elapsed = (k.clock - began) / 1000000
eq(elapsed, 15, "a hung server after the bring-up: given up after 15 s")
eq(killedAfter(W.workers[count + 1], began), 15, "its worker is killed then")
check(W.collects(W.workers[count + 1]) and #W.workers == count + 1, "it is collected, and it was the only one")
server.hang(false)
check(calls.off == 1 and not wifi_on and #calls.reschedule == 2, "Wi-Fi goes off and sleep goes on")

book, sync = start()
radio.connect_ok, radio.cleanup_after = false, 3
W.page = 20
sleep(book, sync)
finish(sync)
check(calls.off == 0 and not wifi_on and not quiet.cleanup and #calls.reschedule == 2,
    "a failed connection: the quiet path's own power-off is never cut short")

book, sync = start()
radio.connect_error = true
W.page = 20
sleep(book, sync)
finish(sync)
check(quiet.suspended == true and calls.off == 0 and #calls.reschedule == 2, "an error in the connection: the sleep flag is back and sleep goes on")

-- ── The reader is back, or something else takes over ────────────────────
book, sync = start()
W.page = 20
sleep(book, sync)
W.wait(connecting)
wake(sync)
finish(sync)
check(reads() == 0 and writes() == "", "no write once the user is back")
check(calls.off == 1 and not calls.off_while_connecting and not wifi_on, "off as the user left it")
eq(#calls.reschedule, 1, "no suspend after a wake")
check(k.settings.wifi_was_on == false, "the saved Wi-Fi choice is unchanged after a wake")

book, sync = start()
wifiStaysOnByChoice()
W.page = 20
sleep(book, sync)
W.wait(connecting)
wake(sync)
finish(sync)
check(calls.off == 0 and wifi_on and connected and k.settings.wifi_was_on == true, "woken while connecting, Wi-Fi on by choice: it stays on")

book, sync = start()
server.hang(true)
W.page, count = 20, #W.workers
sleep(book, sync)
W.wait(function() return #W.workers == count + 1 end)
wake(sync)
finish(sync)
check(W.collects(W.workers[count + 1]), "woken during the write: the worker is collected")
server.hang(false)
check(writes() == "" and calls.off == 1 and #calls.reschedule == 1, "woken during the write: the worker is killed and Wi-Fi goes back off")

book, sync = start()
radio.connect_after = nil
W.page = 20
sleep(book, sync)
W.wait(connecting)
quiet:cancel()
finish(sync)
check(calls.off == 0 and #calls.reschedule == 2, "another caller cancels the connection: stop without touching Wi-Fi")

book, sync = start()
radio.connect_after = nil
W.page = 20
sleep(book, sync)
W.wait(connecting)
sync:abandon()
check(not sync:active() and calls.off == 0 and #calls.reschedule == 1, "closing the book abandons the job without touching Wi-Fi")

-- ── Keep Kobo, then sleep ───────────────────────────────────────────────
-- The choice at page 10 against Storyteller's page 20, on a server that stops answering. Sleep waits for nothing: the
-- choice stands, and the next save makes it. Wi-Fi going off cuts a save that is still running.
local CHECK, WRITE = "Could not check Storyteller. The Kobo position was kept.",
    "Could not confirm the Storyteller save. The Kobo position was kept."
local function saveEnded() return not book.keep_kobo_job end
local LOCKS = {
    { "locked during the check", notice = CHECK, stop = function() server.hang(true) end, running = true },
    { "locked during the write", notice = WRITE, stop = function() server.write_delay = 40 end, running = true, stored = true },
    { "locked after a failed check", stop = function() server.answer = function() return false, nil, 503 end end },
    { "locked after a refused write", stop = function() server.refuse = 409 end },
}
-- Locks after the choice, on this page, and lets the save end behind the Sleep screen.
local function lockAfterKeep(lock, page)
    local name = lock[1] .. (page == 10 and "" or ", another page")
    start()
    server.put(20, 1)
    book = openBook(10)
    book.plugin.settings.auto_sync, book.plugin.settings.pages_before_update = true, 5
    sync = SuspendSync:new(book)
    wifi_on, connected = true, true
    lock.stop()
    W.tap(book.dialog, "Keep Kobo")
    if lock.stored then W.wait(function() return server.writes() == 1 end)
    elseif lock.running then W.pass(0.1)
    else W.wait(saveEnded) end
    assert((book.keep_kobo_job ~= nil) == (lock.running or false), "the save is where the case wants it")
    server.answer, server.refuse = nil, nil
    if not lock.running then server.hang(true) end -- a try would take its whole 3 s
    W.page = page
    local workers, messages, asked, written = #W.workers, W.messages(), reads(), server.writes()
    local locked = k.clock
    sleep(book, sync)
    eq((k.clock - locked) / 1000000, 0, name .. ": sleep waits for nothing")
    W.wait(saveEnded, 40)
    check(#W.workers == workers and reads() == asked and server.writes() == written, name .. ": the lock asks and writes nothing itself")
    check(calls.request == 0 and #calls.reschedule == 0, name .. ": no bring-up and no hold")
    -- The failed save's own notice is as old as the save; the lock adds none.
    check(W.messages() == messages + (lock.running and 1 or 0) and (not lock.running or W.said() == lock.notice),
        name .. ": no other notice over the Sleep screen than the save's own")
    server.hang(false)
    server.write_delay = 0
    W.pass(60)
    return name, W.messages()
end
local function wakeWithWifi()
    wifi_on, connected = true, true
    wake(sync)
end
local function reopen()
    connected = true
    book = W.reopen()
    book:open()
    W.wait(W.idle, 40)
end
local CHANCES = {
    { "waking", function()
        wakeWithWifi()
        book:autoWake(1) -- as main.lua does on Resume
        W.pass(5)
    end },
    { "page turns", function()
        wakeWithWifi()
        for turn = 1, 5 do W.page = W.page + 1; book:pageTurned(W.page) end
        W.pass(15)
    end, moved = 5 },
    { "closing", function() wakeWithWifi(); book:close() end, closes = true },
    { "the next visit", function() wake(sync); connected = false; book:close(); reopen(); book:close() end, closes = true },
}
for _, lock in ipairs(LOCKS) do
    for _, page in ipairs(lock.running and { 10, 12 } or { 10 }) do
        for _, chance in ipairs(CHANCES) do
            local name, messages = lockAfterKeep(lock, page)
            local refused = lock[1]:find("refused") and "10 " or "" -- the write that the server refused
            chance[2]()
            local wanted = page + (chance.moved or 0)
            local all = refused .. (lock.stored and (wanted == 10 and "10" or "10 " .. wanted) or wanted)
            eq(writes(), all, name .. ", then " .. chance[1] .. ": the page is saved, once")
            eq(server.get().locator.page, wanted, name .. ", then " .. chance[1] .. ": Storyteller has it")
            check(W.messages() == messages and not book.dialog, name .. ", then " .. chance[1] .. ": no question and no notice")
        end
        for _, chance in ipairs(CHANCES) do
            local name, messages = lockAfterKeep(lock, page)
            server.put(30, k.clock / 1000) -- another device, after the lock
            local written = server.writes()
            chance[2]()
            check(server.writes() == written and server.get().locator.page == 30,
                name .. ", another device, then " .. chance[1] .. ": its position stays")
            if chance.closes and not book.dialog and W.messages() == messages then reopen() end
            check(W.said():find("Choose a reading position", 1, true) and W.said():find("30.0%", 1, true),
                name .. ", another device, then " .. chance[1] .. ": the sheet asks")
        end
    end
end
-- Woken at once: the save goes on by itself.
start()
server.put(20, 1)
book = openBook(10)
sync = SuspendSync:new(book)
wifi_on, connected = true, true
server.read_delay = 0.5
W.tap(book.dialog, "Keep Kobo")
W.pass(0.1)
sleep(book, sync)
wakeWithWifi()
W.wait(saveEnded)
server.read_delay = 0
check(writes() == "10" and server.get().locator.page == 10, "woken at once: the running save finishes, once")

-- Moved on to another page after the failed save: a page like any other, with the sleep write and its limit.
for _, hung in ipairs({ false, true }) do
    start()
    server.put(20, 1)
    book = openBook(10)
    sync = SuspendSync:new(book)
    wifi_on, connected = true, true
    server.answer = function() return false, nil, 503 end
    W.tap(book.dialog, "Keep Kobo")
    W.wait(saveEnded)
    server.answer = nil
    W.page = 11
    server.hang(hung)
    began = k.clock
    sleep(book, sync)
    server.hang(false)
    elapsed = (k.clock - began) / 1000000
    if hung then check(writes() == "" and elapsed >= 3 and elapsed < 3.05, "a page turned since: the sleep write's own limit, not " .. elapsed)
    else check(writes() == "11" and elapsed < 0.1, "a page turned since: the sleep write saves it") end
end
-- With Wi-Fi off, an unsaved choice alone is no reason to turn it on.
start()
server.put(20, 1)
book = openBook(10)
sync = SuspendSync:new(book)
W.tap(book.dialog, "Keep Kobo")
sleep(book, sync)
W.pass(5)
check(calls.request == 0 and #calls.reschedule == 0 and reads() == 0, "Wi-Fi off, same page: no bring-up, no hold")
wake(sync)
W.page = 13
sleep(book, sync)
finish(sync)
check(calls.request == 1 and writes() == "13", "Wi-Fi off, three pages on: one quiet connection saves the page")

-- ── A write whose answer was lost ───────────────────────────────────────
-- The server stored it, then the worker was killed while it read the position back. The bookmark there is this
-- Kobo's own, so the write at closing goes on from it.
local function lose(how)
    book, sync = start()
    W.page, wifi_on, connected = 20, true, true
    server.answer = function()
        if server.writes() > 0 then W.sleep(20) end
        return true, server.get(), 200
    end
    how()
    server.answer = nil
    assert(server.get().locator.page == 20, "the write reached the server")
    assert(book.session.position.page == 10, "its answer did not reach the session")
end
local function onSleep() book:writeBeforeWifiOff() end
local function reopenedAsks()
    local shown = W.messages()
    W.open():compare(false)
    return W.messages() > shown and W.said() or "nothing"
end
local function afterwards(case)
    W.page = 30 -- the user reads on, then closes the book
    local before = server.writes()
    book:close()
    check(server.writes() == before + 1 and server.get().locator.page == 30, case .. ": close saves page 30")
    eq(reopenedAsks(), "nothing", case .. ": reopening shows no prompt")
end
lose(onSleep)
afterwards("A (Wi-Fi off bound)")

lose(function()
    wifi_on, connected = false, false
    sleep(book, sync)
    W.wait(function() return server.get().locator.page == 20 end)
    wake(sync)
    finish(sync)
    connected = true
end)
afterwards("B (wake during write)")

lose(onSleep)
W.page = 25 -- wake, read on, lock again
book:writeBeforeWifiOff()
check(server.get().locator.page == 25 and book.session.position.page == 25, "C (second sleep): the second sleep writes page 25")
afterwards("C (second sleep)")

lose(onSleep)
server.put(50, server.get().timestamp + 1) -- another device, a later timestamp
W.page = 30
count = server.writes()
book:close()
check(server.writes() == count and server.get().locator.page == 50, "D (foreign change): close keeps the other device's page 50")
check(reopenedAsks():find("Choose a reading position", 1, true), "D (foreign change): reopening asks")
T.finish()
