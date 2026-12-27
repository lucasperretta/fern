-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- Signing out while Home's download queue waits, and storage that fails (StorytellerHome.lua).
-- - Signing out ends a waiting queue, also in a book: seen when Home opens, on the next event or when
--   Fern closes. The files of another account stay.
-- - A queue that can't be saved keeps its last good file and goes on in memory. The save is tried again
--   at the next change of the queue, download end, connection event or wake, and when Fern closes. An
--   emptied queue counts as saved only when its file was removed or is known to be absent.
-- The server, the workers, the files and the sleep timer are stand-ins (support/queue.lua, support/controller.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local files, workers = H.files, H.workers
local dir, stored = H.dir, H.settings
local MB, books = Q.MB, Q.books
local startFern, openHome, freshFern, runTicks, finish = Q.startFern, Q.openHome, Q.freshFern, Q.runTicks, Q.finish
local tryIn, wifiDrops, cut = Q.tryIn, Q.wifiDrops, Q.cut
local wake = Q.wake
local tap, handle, running, waiting, partialFiles, saved = Q.tap, Q.handle, Q.running, Q.waiting, Q.partialFiles, Q.saved

local queue_file = dir .. "queue.json"
local before
-- ── Signing out in a book ends a waiting queue ──────────────────────────
-- The queue waits for Wi-Fi, so no worker and no try notices the sign-out. The
-- reader opens a book (Home is gone) and signs out there.
local OTHER = "07e200000000" -- an invented sign-in
local other_file = "/data/cache/storyteller-home/" .. OTHER .. "/queue.json"
local other_partial = "/Books/.storyteller-" .. books[1].uuid .. "-" .. OTHER .. ".part"
local function waitingInBook()
    freshFern()
    tap(1); tap(2)
    Q.answers[books[1].uuid] = cut(MB)
    wifiDrops()
    finish()
    T.check(saved() == "1,2" and partialFiles(1) == 2 and tryIn() == nil, "a waiting queue with a partial and its checkpoint")
    -- Files of another account on the same Kobo, for the same book.
    files[other_file] = H.json({ books = {
        { uuid = books[1].uuid, folder = "/Books", book = books[1] },
    } })
    files[other_partial], files[other_partial .. ".resume"] = "another account's partial", "checkpoint"
    Q.view:dispose()
    before = #workers
end
local function ended(label)
    T.check(files[queue_file] == nil, label .. ": the saved queue is gone")
    T.eq(partialFiles(1, 2), 0, label .. ": with its partial and resume checkpoint")
    T.check(files[other_file] and files[other_partial] and files[other_partial .. ".resume"],
        label .. ": another account's files stay")
    T.eq(#workers, before, label .. ": nothing starts")
end
waitingInBook()
stored.storyteller_sync = nil
openHome()
Q.view:useCurrentAccount()
ended("a new Home after signing out in a book")
-- Signed in as someone else in the book.
waitingInBook()
stored.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = OTHER }
openHome()
Q.view:useCurrentAccount()
ended("a new Home after signing in as someone else")
T.check(waiting(1) and handle(1).partial == other_partial, "whose own saved queue is back")
-- A wake in the book, without Wi-Fi.
waitingInBook()
stored.storyteller_sync, H.connected = nil, false
H.listener.onResume({})
runTicks()
ended("a wake after signing out in a book")
-- Fern closes from the book.
waitingInBook()
stored.storyteller_sync = nil
Q.home.stopWorkers()
ended("Fern closing after signing out in a book")
-- Fern opened straight into a book, without Wi-Fi: Home never showed the queue.
waitingInBook()
H.connected = false
startFern()
runTicks()
T.eq(saved(), "1,2", "a queue Home has not shown yet stays while its reader is signed in")
stored.storyteller_sync = nil
Q.home.stopWorkers()
ended("signing out before Home was ever shown")
-- Still signed in: closing Fern from a book keeps it.
waitingInBook()
Q.home.stopWorkers()
T.check(saved() == "1,2" and partialFiles(1) == 2, "without a sign-out the waiting queue stays for the next start")

-- ── A queue that can't be saved ─────────────────────────────────────────

for _, step in ipairs({ "open", "write", "close", "rename" }) do
    local label = "a failed " .. step .. ": "
    freshFern()
    tap(1); tap(2)
    H.broken, H.logged = step, {}
    tap(3)
    T.check(running(1) and waiting(2) and waiting(3), label .. "the tapped book still joins the queue")
    T.eq(saved(), "1,2", label .. "the last good file stays")
    T.check(not files[queue_file .. ".new"], label .. "no half-written file is left")
    T.check(table.concat(H.logged, "\n"):find("could not save the download queue", 1, true), label .. "the log says so")
    wake()
    T.eq(saved(), "1,2", label .. "a safe point that fails again leaves the good file")
    H.broken = nil
    wake()
    T.eq(saved(), "1,2,3", label .. "the next safe point saves the queue as it is now")
    local writes = H.cache_writes
    wake()
    T.eq(H.cache_writes, writes, label .. "and a saved queue is not written again")
    startFern()
    openHome()
    T.check(handle(1) and handle(2) and handle(3), label .. "a restart brings every book back")
end
-- A book taken out while storage fails does not come back.
freshFern()
tap(1); tap(2); tap(3)
H.broken = "write"
T.check(Q.view:removeFromQueue(books[2].uuid, Q.state) and saved() == "1,2,3", "a removal that could not be saved")
H.broken = nil
H.connected = false
wake()
T.eq(saved(), "1,3", "is saved at the next wake, also without Wi-Fi")
H.connected = true
H.broken = "rename"
T.check(Q.view:cancelDownload(books[1].uuid, Q.state, handle(1)) and saved() == "1,3", "a cancel that could not be saved")
H.broken = nil
finish()
T.eq(saved(), "", "is saved when the next download ends")
tap(6); tap(7)
H.broken = "open"
T.check(Q.view:removeFromQueue(books[7].uuid, Q.state) and saved() == "6,7", "a removal just before Fern closes")
H.broken = nil
Q.home.stopWorkers()
T.eq(saved(), "6", "is saved as Fern closes")
startFern()
openHome()
T.check(handle(6) and not handle(7), "so the removed book does not come back")
-- The saved file of an emptied queue can't be removed.
H.broken = "remove"
T.check(Q.view:removeFromQueue(books[6].uuid, Q.state) and saved() == "6", "an emptied queue whose file could not be removed")
H.broken = nil
wake()
T.eq(files[queue_file], nil, "is removed at the next safe point")
-- The same, and the look at the file fails too: that is not proof it is gone.
tap(6)
H.broken, H.unreadable, H.logged = "remove", queue_file, {}
T.check(Q.view:cancelDownload(books[6].uuid, Q.state, handle(6)) and saved() == "6",
    "a canceled book whose saved queue could neither be removed nor looked at")
T.check(table.concat(H.logged, "\n"):find("could not save the download queue", 1, true), "the log says so")
wake()
T.eq(saved(), "6", "a safe point that fails again changes nothing")
H.broken, H.unreadable = nil, nil
wake()
T.eq(files[queue_file], nil, "the next safe point removes it")
startFern()
openHome()
T.check(not handle(6), "so the canceled book does not start again")
-- A file that is known to be absent is no failed save.
tap(6)
files[queue_file], H.logged = nil, {}
Q.view:cancelDownload(books[6].uuid, Q.state, handle(6))
T.check(not table.concat(H.logged, "\n"):find("could not save the download queue", 1, true), "an absent file is no failed save")
-- The save fails as Fern closes too: the good file outlives the closing Fern,
-- whose queue is empty by then, also when an event still arrives.
freshFern()
tap(6); tap(7); tap(8)
H.broken = "write"
T.check(Q.view:removeFromQueue(books[8].uuid, Q.state), "a removal that could not be saved")
Q.home.stopWorkers()
H.broken = nil
wake()
T.eq(saved(), "6,7,8", "the closing Fern never replaces the saved queue with its empty one")
startFern()
openHome()
runTicks()
T.check(running(6) and waiting(7), "the next start has the waiting books")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
T.finish()
