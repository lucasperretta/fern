-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- Home's download queue and its workers (StorytellerHome.lua).
-- - One download runs at a time. Every further tapped book waits, with no limit
--   and no notice, and starts when the one before it ends. First tapped, first
--   served.
-- - A waiting book has the queued download badge and the same handle as when it
--   runs. Download next moves it ahead of the other waiting books; Remove from
--   queue takes it out at once and discards its earlier partial and resume
--   checkpoint, never a running download's. A book that Download next passed
--   no longer waits for a connection event: it starts after the moved book.
-- - The queue is saved whenever it changes, before any Home book sheet is told.
--   After a restart it is back in its order, the interrupted book first, and
--   goes on when Fern opens with Wi-Fi connected or on the next connection event.
-- - A download that lost its connection stays first and is tried again on the
--   next connection event. Any other failure (a missing book, a bad file, a
--   worker the kernel killed) leaves the queue, and the next book starts.
-- - A download the server closes while Wi-Fi stays connected is tried again by
--   itself after 5, 20 and 60 s, from its resume checkpoint. A try that received
--   new bytes starts the count over. After three tries in a row without new
--   bytes it waits for a connection event or a tap (behind the other waiting books:
--   download-queue-tries.lua). One try is pending at most;
--   it is dropped when its book starts, is removed, canceled or passed by
--   Download next, when the reader signs out, when Wi-Fi goes away, when the
--   Kobo sleeps and when Fern closes. It never starts without Wi-Fi and never
--   asks for Wi-Fi, and nothing holds off sleep between two tries.
-- - A finished download whose publish step fails leaves the queue as a failed
--   download and is never downloaded again; a file already moved into Home stays.
-- - Home shows one notice for a run of failures; a tap on the queue begins a new run.
-- - An error while the queue goes on after a download (the next launch, its
--   sheet update, a failure notice) is logged and does not leave the poll.
-- - Signing out ends the queue and discards its partials and resume checkpoints,
--   the running download's only after its worker has stopped. Nothing starts
--   signed out or without Wi-Fi.
-- - The free-space check counts the running download and the waiting books.
-- - The automatic sleep timer is held off exactly while a download runs.
-- - On Linux a worker raises its own out-of-memory score right after the fork, and
--   one that kept a protected score does not run.
-- The file system, the worker processes, the server and the sleep timer are stand-ins (support/queue.lua,
-- support/controller.lua). A server fault and an expired sign-in: download-queue-tries.lua. A sign-out in a book,
-- storage that fails and the kept queue: download-queue-kept.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local files, sizes, workers, notices, redraws = H.files, H.sizes, H.workers, H.notices, H.redraws
local dir, sign_in, stored = H.dir, H.sign_in, H.settings
local MB, books, LOST, score, PluginShare, plugins, chooser = Q.MB, Q.books, Q.LOST, Q.score, Q.PluginShare, Q.plugins, Q.chooser
local startFern, openHome, freshFern, runTicks, poll, finish, killedByKernel = Q.startFern, Q.openHome, Q.freshFern, Q.runTicks, Q.poll, Q.finish, Q.killedByKernel
local pendingTry, tryIn, tryDue, wifiConnects, wifiDrops, sleepHeld, cut = Q.pendingTry, Q.tryIn, Q.tryDue, Q.wifiConnects, Q.wifiDrops, Q.sleepHeld, Q.cut
local tap, badge, handle, failure, localPath, running, waiting, partial, partialFiles, saved = Q.tap, Q.badge, Q.handle, Q.failure, Q.localPath, Q.running, Q.waiting, Q.partial, Q.partialFiles, Q.saved

-- A badge lies on a cover, so its refresh is dithered as the cover's own is.
local function likeItsCover(n)
    local last = H.redraw
    return last.widget == chooser.ui and last.box == Q.boxes[n] and last.mode == "ui" and last.dither == true
end

startFern()
openHome()
runTicks()
T.eq(#workers, 0, "an empty queue starts nothing when Fern opens")
local working = package.loaded.storyteller_home_working
T.eq(working(), false, "no download, catalog or cover at work: Sleep screen covers may be prepared")
T.check(not sleepHeld(), "automatic sleep is stock with nothing to download")

-- ── One at a time, first tapped first served, no limit ──────────────────
local network = require("ui/network/manager")
local taken = 0
network.quietWifi = { releaseBookWifi = function() taken = taken + 1 end }
for n = 1, 5 do tap(n) end
T.eq(taken, 1, "starting a download takes over Wi-Fi from a book")
network.quietWifi = nil
T.eq(#workers, 1, "five taps start one worker")
T.eq(#notices, 0, "a tap on a further book shows no notice")
T.check(running(1), "the first tapped book is the running download")
T.eq(working(), true, "while one runs, no Sleep screen cover is prepared")
T.eq(saved(), "1,2,3,4,5", "the queue is saved in the order tapped, the running download first")
for n = 2, 5 do
    T.check(waiting(n), "book " .. n .. " waits")
    T.eq(badge(n), true, "a waiting book has the queued download badge (book " .. n .. ")")
    T.eq(redraws[Q.boxes[n]], 1, "joining the queue repaints the badge once (book " .. n .. ")")
    T.eq(Q.sheet_updates[books[n].uuid], 1, "joining the queue updates an open Home book sheet once (book " .. n .. ")")
end
tap(2)
T.eq(#workers, 1, "a second tap on a waiting book adds nothing")
-- Progress belongs to the running download only.
do
    local previous, count = H.manager.topdown_widgets_iter, redraws[Q.boxes[1]]
    local windows = { {}, { covers_fullscreen = true }, chooser.ui }
    function H.manager.topdown_widgets_iter()
        local i = 0
        return function() i = i + 1; return windows[i] end
    end
    files[handle(1).output .. ".progress"] = H.json({ label = "41%" })
    poll()
    T.eq(redraws[Q.boxes[1]], count, "a covered badge sends no refresh")
    table.remove(windows, 2)
    T.eq(badge(1), "41%", "the first uncovered tile reads the new percentage")
    H.manager.topdown_widgets_iter = previous
end
files[handle(1).output .. ".progress"] = H.json({ label = "42%" })
poll()
T.eq(badge(1), "42%", "the running download shows its percentage")
T.check(likeItsCover(1), "its badge is refreshed dithered, as its cover is")
T.eq(badge(2), true, "the waiting book keeps the queued download badge")

local held = handle(2)
finish()
T.eq(localPath(1), "/Books/Book 1.epub", "the finished book is on the Kobo")
T.check(#H.signs == 1 and H.signs[1].kind == "download" and H.signs[1].detail == "Book 1", "the status sign says that this book was downloaded")
T.eq(#workers, 2, "the next book starts when the running one finishes")
T.check(handle(2) == held and running(2), "book 2 runs with the handle it waited with")
T.check(waiting(3), "book 3 still waits")
T.eq(redraws[Q.boxes[2]], 1, "starting from the queue repaints nothing: the badge already shows queued")
T.eq(Q.sheet_updates[books[2].uuid], 3, "an open Home book sheet hears that its book moved up, then started")
T.eq(saved(), "2,3,4,5", "a finished book leaves the saved queue")

-- ── A failure of the download itself does not stop the queue ────────────
Q.answers[books[2].uuid] = { "Storyteller returned HTTP 404.", "error" }
H.logged = {}
finish()
local log = table.concat(H.logged, "\n")
T.check(log:find("download failed Storyteller returned HTTP 404.", 1, true) and not log:find(books[2].uuid, 1, true),
    "the log gives the cause of a failure and not the book")
T.eq(failure(2), "Storyteller returned HTTP 404.", "the failure is kept for the Home book sheet")
T.eq(badge(2), nil, "a failed book goes back to the available download badge")
T.eq(notices[#notices], "Storyteller returned HTTP 404.", "the failure is shown on Home")
T.eq(#H.signs, 1, "a failed download never shows the sign of a finished one")
T.check(running(3) and waiting(4), "the next book starts after a failure")
T.eq(saved(), "3,4,5", "a failed book leaves the saved queue")
-- A worker the kernel killed.
files[partial(3)], files[partial(3) .. ".resume"] = "half a book", "checkpoint"
H.logged = {}
local shown = #notices
killedByKernel()
T.eq(failure(3), "Couldn’t download the book.", "a killed worker is a failed download")
T.eq(#notices, shown, "a second failure without a new tap shows no second notice on Home")
T.eq(#H.signs, 1, "a killed worker shows no sign either")
T.eq(badge(3), nil, "the killed download's tile goes back to the available download badge")
T.eq(redraws[Q.boxes[3]], 2, "the killed download's badge is repainted")
T.check(files[partial(3)] == "half a book" and files[partial(3) .. ".resume"] == "checkpoint",
    "the killed download keeps its partial and resume checkpoint")
T.check(table.concat(H.logged, "\n"):find("download worker ended without a result", 1, true),
    "the log names a worker that ended without a result")
T.check(running(4) and waiting(5), "the next book starts after a worker was killed")
T.eq(saved(), "4,5", "the killed download is not tried again by itself")
T.eq(table.concat(Q.served, ", "), "Book 1, Book 2", "books were served in the order tapped")

-- ── A lost connection keeps the book first ──────────────────────────────
local before, notices_before = #workers, #notices
files[handle(4).output .. ".progress"] = H.json({ label = "30%" })
poll()
Q.answers[books[4].uuid] = { "Couldn’t download the book.", "offline" }
wifiDrops()
finish()
T.check(waiting(4), "a download that lost its connection stays in the queue")
T.eq(badge(4), true, "and goes back to the queued download badge")
T.eq(#notices, notices_before, "without a failure notice")
T.eq(#H.signs, 1, "and without a sign")
T.eq(failure(4), nil, "and without a failure on its sheet")
T.eq(saved(), "4,5", "it stays first in the saved queue")
T.eq(#workers, before, "nothing starts while the connection is gone")
T.check(not sleepHeld(), "a queue that waits for Wi-Fi does not keep the Kobo awake")
T.eq(tryIn(), nil, "and no try is planned without Wi-Fi")
poll()
runTicks()
T.eq(#workers, before, "no timer tries again")
H.listener.onResume({})
runTicks()
T.eq(#workers, before, "a wake without Wi-Fi starts nothing")
Q.answers[books[4].uuid] = nil
wifiConnects()
T.eq(#workers, before + 1, "the next connection event tries the same book again")
T.check(running(4) and waiting(5), "book 4 runs again; book 5 still waits")
T.check(sleepHeld(), "automatic sleep is held off while it downloads")
-- The quiet retry inside the worker failed too: the same rule.
Q.answers[books[4].uuid] = { "Couldn’t download the book.", "retry" }
finish()
T.check(waiting(4), "a failed retry is a lost connection too")
T.eq(#workers, before + 1, "Wi-Fi still reports connected, but no event came: nothing starts at once")
T.eq(tryIn(), 5, "it is tried again after a pause (see the server closing a download below)")
-- A wake reconnects Wi-Fi while the worker still holds its dead connection.
H.listener.onResume({})
runTicks()
T.eq(#workers, before + 2, "a wake with Wi-Fi connected tries again")
T.eq(tryIn(), nil, "and the pending try is dropped: the download runs")
H.listener.onSuspend({})
wifiConnects()
T.eq(#workers, before + 2, "a connection event changes nothing while the download runs")
finish()
T.eq(#workers, before + 3, "a connection event that came while the worker ran counts: it is tried again at once")
T.eq(tryIn(), nil, "with no pause, so no try is planned for it")
finish()
T.check(waiting(4), "and only once")
T.eq(#workers, before + 3, "no loop: nothing starts at once without a new event")
T.eq(tryIn(), 5, "the next try waits for its pause")
Q.answers[books[4].uuid] = nil
tap(6)
T.eq(#workers, before + 4, "a tap also tries the first book again")
T.check(running(4) and waiting(5) and waiting(6), "the first book runs; the tapped one waits its turn")
T.eq(tryIn(), nil, "and the pending try is dropped")

-- ── The sheet's two actions on a waiting book ───────────────────────────
tap(7)
T.eq(saved(), "4,5,6,7", "four books")
local ahead, is_next = Q.view:queuePlace(handle(5))
T.check(ahead == 1 and is_next, "book 5 has one book ahead and is already next")
ahead, is_next = Q.view:queuePlace(handle(7))
T.check(ahead == 3 and not is_next, "book 7 has three books ahead")
T.eq(Q.view:queuePlace(handle(4)), nil, "the running download has no place to show")
T.check(not Q.view:downloadNext(books[5].uuid, Q.state), "Download next does nothing for the book that is already next")
T.check(not Q.view:downloadNext(books[4].uuid, Q.state), "nor for the running download")
before = #workers
Q.sheet_updates = {}
T.check(Q.view:downloadNext(books[7].uuid, Q.state), "Download next moves a waiting book")
T.eq(saved(), "4,7,5,6", "ahead of the other waiting books, behind the running download, saved at once")
T.eq(#workers, before, "the running download is not interrupted")
T.check(running(4), "book 4 still runs")
T.check(Q.sheet_updates[books[7].uuid] == 1 and Q.sheet_updates[books[5].uuid] == 1 and Q.sheet_updates[books[6].uuid] == 1,
    "the sheets of the books that changed place hear about it")
ahead, is_next = Q.view:queuePlace(handle(7))
T.check(ahead == 1 and is_next, "book 7 is next now")
files[partial(5)], files[partial(5) .. ".resume"] = "an earlier partial", "checkpoint"
files[partial(5) .. ".resume.tmp"] = "a checkpoint being written"
files[partial(4)], files[partial(4) .. ".resume"] = "the running download", "checkpoint"
T.check(Q.view:removeFromQueue(books[5].uuid, Q.state), "Remove from queue takes a waiting book out")
T.eq(saved(), "4,7,6", "and out of the saved queue at once")
T.check(not handle(5) and badge(5) == nil, "the book goes back to the available download badge")
T.eq(redraws[Q.boxes[5]], 2, "its badge is repainted")
T.check(likeItsCover(5), "and stays dithered, as its cover is")
T.check(not files[partial(5)] and not files[partial(5) .. ".resume"] and not files[partial(5) .. ".resume.tmp"],
    "its earlier partial and resume checkpoint files are discarded")
T.check(files[partial(4)] == "the running download" and files[partial(4) .. ".resume"] == "checkpoint",
    "the running download's partial and resume checkpoint stay")
T.eq(H.kills, 0, "leaving the queue stops no worker")
T.eq(#workers, before, "and starts none")
T.check(not Q.view:removeFromQueue(books[4].uuid, Q.state), "Remove from queue is not for the running download")
T.check(running(4) and files[partial(4)] == "the running download" and files[partial(4) .. ".resume"] == "checkpoint",
    "which keeps running, with its partial and resume checkpoint")
T.check(not Q.view:removeFromQueue(books[9].uuid, Q.state), "nor for a book that is not in the queue")
ahead = Q.view:queuePlace(handle(6))
T.eq(ahead, 2, "the books behind move up")

-- ── Cancel download ─────────────────────────────────────────────────────
-- The Home book sheet holds the handle it showed while the book waited.
held = handle(7)
files[partial(4)], files[partial(4) .. ".resume"] = "part of book 4", "checkpoint"
T.check(Q.view:cancelDownload(books[4].uuid, Q.state, handle(4)), "the running download can be canceled")
T.eq(H.kills, 1, "canceling stops its worker")
T.check(not files[partial(4)] and not files[partial(4) .. ".resume"], "and discards its partial download")
T.eq(saved(), "7,6", "and takes it out of the saved queue")
T.check(handle(7) == held and running(7), "the next book starts after a cancel")
T.check(Q.view:cancelDownload(books[7].uuid, Q.state, held), "the handle from the queue cancels the running download")
T.check(running(6), "and the queue goes on")
T.check(not Q.view:cancelDownload(books[7].uuid, Q.state, held), "a stale handle cancels nothing")
T.eq(#H.signs, 1, "a canceled download shows no sign")
Q.view:startDownload(books[7].uuid, Q.state)
T.check(handle(7) and handle(7) ~= held, "a new download of the same book has its own handle")
T.check(not Q.view:cancelDownload(books[7].uuid, Q.state, held) and saved() == "6,7",
    "which the earlier handle does not cancel")
T.check(Q.view:removeFromQueue(books[7].uuid, Q.state) and running(6), "book 6 runs alone again")
finish()
T.eq(saved(), "", "an empty queue has no saved copy")
T.check(files[dir .. "queue.json"] == nil, "the saved file is removed")
T.check(not sleepHeld(), "an empty queue does not keep the Kobo awake")

-- ── The free-space check counts the queue ───────────────────────────────
-- 24 MB stay free. Book 7 runs with 4 of its 10 MB on disk; book 8 waits with a
-- 3 MB checkpoint; book 9 waits with a partial that has no checkpoint.
tap(7); tap(8); tap(9)
files[partial(7)], sizes[partial(7)] = "running", 4 * MB
files[partial(8)], sizes[partial(8)] = "checkpointed", 3 * MB
files[partial(8) .. ".resume"] = "checkpoint"
files[partial(9)], sizes[partial(9)] = "no checkpoint", 9 * MB
local needed = (6 + 7 + 10 + 10 + 24) * MB
notices_before = #notices
H.free_space = needed - 1
tap(10)
T.eq(notices[#notices], "There is not enough space to download this book.", "the queue's books count against free space")
T.eq(H.notice.timeout, nil, "a space error stays until it is tapped")
T.check(#notices == notices_before + 1 and not handle(10), "a book that does not fit does not join the queue")
H.free_space = needed
tap(10)
T.check(#notices == notices_before + 1 and waiting(10), "a book that fits joins the queue")
H.free_space = 1e12

-- ── The queue survives Fern closing ─────────────────────────────────────
T.eq(saved(), "7,8,9,10", "before Fern closes")
files[partial(7) .. ".resume"] = "checkpoint"
before = #workers
local kills_before = H.kills
Q.home.stopWorkers()
T.eq(H.kills, kills_before + 1, "closing Fern stops the running worker")
T.eq(#workers, before, "and starts nothing")
T.eq(saved(), "7,8,9,10", "the saved queue stays, the interrupted book first")
T.check(files[partial(7)] and files[partial(7) .. ".resume"], "the interrupted download keeps its resume checkpoint")
-- Book 9 arrives another way before the restart.
files["/Books/Book 9.epub"] = "EPUB"
files[dir .. "downloads.json"] = H.json({ [books[9].uuid] = { path = "/Books/Book 9.epub", book = books[9] } })
H.connected = false
startFern()
openHome()
runTicks()
T.eq(#workers, before, "after a restart without Wi-Fi nothing starts")
T.check(waiting(7) and waiting(8) and waiting(10), "the queue is back")
T.eq(badge(8), true, "with the queued download badge")
T.check(not handle(9), "a book that is on the Kobo by now is left out")
T.eq(Q.view:queuePlace(handle(10)), 2, "in its order")
T.check(not sleepHeld(), "a restored queue that waits for Wi-Fi does not keep the Kobo awake")
wifiConnects()
T.eq(#workers, before + 1, "the queue goes on when Wi-Fi connects")
T.check(running(7) and waiting(8), "the interrupted book is first again")
T.check(files[partial(7)] and files[partial(7) .. ".resume"], "and still has its resume checkpoint")
T.check(sleepHeld(), "automatic sleep is held off again")
-- A crash, a power loss or a Kobo restart: no orderly close.
H.connected = true
startFern()
runTicks()
T.eq(#workers, before + 2, "when Fern opens with Wi-Fi connected the queue goes on without a tap, on Home or not")
openHome()
T.check(running(7) and waiting(8) and waiting(10), "the interrupted book first, the others behind it")
T.eq(saved(), "7,8,10", "the saved queue follows")

-- ── Signing out ends the queue ──────────────────────────────────────────
-- Book 7 downloads; books 8 and 10 wait, book 8 with an earlier partial.
files[partial(7)], files[partial(7) .. ".resume"] = "the running download", "checkpoint"
files[partial(7) .. ".resume.tmp"] = "a checkpoint being written"
files[partial(8)], files[partial(8) .. ".resume"] = "an earlier partial", "checkpoint"
files[partial(8) .. ".resume.tmp"] = "a checkpoint being written"
T.eq(partialFiles(7, 8, 10), 6, "the queue's partials and resume checkpoints before signing out")
Q.watched = { partial = partial(7), worker = workers[#workers] }
kills_before = H.kills
stored.storyteller_sync = nil
poll()
T.eq(H.kills, kills_before + 1, "signing out stops the running download within a poll")
T.eq(saved(), "", "and clears the saved queue")
T.eq(partialFiles(7), 0, "the stopped download's partial and resume checkpoint files are discarded")
T.check(not Q.watched.live, "only after its worker has stopped")
T.eq(partialFiles(8, 10), 0, "and so are the waiting books' earlier partials: no partial of that queue is left")
Q.watched = nil
T.check(not sleepHeld(), "signed out, nothing keeps the Kobo awake")
before = #workers
wifiConnects()
T.eq(#workers, before, "nothing starts while signed out")
stored.storyteller_sync = sign_in
wifiConnects()
T.eq(#workers, before, "signing in again does not bring the queue back")
startFern()
openHome()
runTicks()
T.eq(#workers, before, "nor does a restart")
T.check(not handle(7) and not handle(8) and not handle(10), "no book is running or waiting")
-- Signed out while every book waits (no Wi-Fi), noticed when Home is shown.
H.connected = false
files[dir .. "queue.json"] = H.json({ books = {
    { uuid = books[8].uuid, folder = "/Books", book = books[8] },
    { uuid = books[10].uuid, folder = "/Books", book = books[10] },
} })
files[partial(10)], files[partial(10) .. ".resume"] = "an earlier partial", "checkpoint"
startFern()
openHome()
T.check(waiting(8) and waiting(10), "a saved queue waits for Wi-Fi")
stored.storyteller_sync = nil
Q.view:useCurrentAccount()
T.eq(saved(), "", "Home showing the signed-out state clears the saved queue")
T.eq(partialFiles(8, 10), 0, "and discards the waiting books' partials and resume checkpoints")
stored.storyteller_sync = sign_in
H.connected = true
Q.view:useCurrentAccount()
runTicks()
T.eq(#workers, before, "and nothing starts afterwards")
Q.state = Q.view.state

-- ── A worker that cannot start ──────────────────────────────────────────
-- Book 11 runs; book 12 waits. The fork fails when the queue reaches book 12.
openHome()
tap(11); tap(12)
local util = require("ffi/util")
local runInSubProcess = util.runInSubProcess
util.runInSubProcess = function() return nil end
finish()
util.runInSubProcess = runInSubProcess
T.eq(failure(12), "Couldn’t start the download.", "a book that cannot start is a failed download")
T.check(not handle(12), "it leaves the queue")
T.eq(saved(), "", "and the saved queue")
tap(12)
T.check(running(12), "and can be tapped again")

-- ── The sleep timer is held off only while a download runs ──────────────
-- Book 12 runs. Another hold (the listening lock screen) keeps its own pause.
T.check(sleepHeld(), "held off while book 12 downloads")
PluginShare.pause_auto_suspend = true
T.check(sleepHeld(), "another hold's pause is seen")
T.check(PluginShare.pause_auto_suspend == true, "and left as it was")
PluginShare.pause_auto_suspend = false
-- KOReader applies the patch to each new timer; the timer is wrapped once.
T.eq(table.concat(plugins.names, " "), "autosuspend", "only the automatic sleep timer is patched")
plugins.run("autosuspend", Q.AutoSuspend)
T.check(sleepHeld(), "wrapped once, however often the patch is applied")
T.check(Q.view:cancelDownload(books[12].uuid, Q.state, handle(12)), "cancel")
T.check(not sleepHeld(), "released by a cancel")
tap(12)
T.check(sleepHeld(), "held off again")
killedByKernel()
T.check(not sleepHeld(), "released when the worker dies")
Q.answers[books[12].uuid] = { "Storyteller returned HTTP 500.", "error" }
tap(12)
finish()
T.check(not sleepHeld(), "released when the last download failed")
Q.answers[books[12].uuid] = nil
tap(12)
Q.home.stopWorkers()
T.check(not sleepHeld(), "released when Fern exits")
T.check(Q.view:removeFromQueue(books[12].uuid, Q.state) == nil and saved() == "12", "the queue stays saved for the next start")
-- A timer KOReader has changed is left alone.
local changed = setmetatable({}, { __index = {} })
plugins.run("autosuspend", changed)
T.check(rawget(changed, "_schedule") == nil, "a sleep timer without the stock check is not patched")

-- ── The worker's out-of-memory score (Linux) ────────────────────────────
startFern()
openHome()
T.check(Q.view:removeFromQueue(books[12].uuid, Q.state), "clean up")
H.system.os = "Linux"
for n = 1, 12 do Q.answers[books[n].uuid] = { "server unavailable", "error" } end
local function runWorker(n)
    Q.served = {}
    tap(n)
    finish()
    return #Q.served
end
score.writes, Q.parent_checks = {}, 0
T.eq(runWorker(5), 1, "a worker with a raised score runs its download")
T.eq(table.concat(score.writes, ","), "1000", "the worker makes itself the kernel's first choice")
T.eq(Q.parent_checks, 1, "and still asks for the parent-death signal")
T.eq(failure(5), "server unavailable", "its result is published")
-- The score cannot be raised and is still protected: the worker does not run.
score.writable, score.value, H.logged = false, "-1000", {}
T.eq(runWorker(5), 0, "a worker that kept a protected score downloads nothing")
T.eq(failure(5), "Couldn’t download the book.", "that download fails")
T.check(table.concat(H.logged, "\n"):find("kept a protected out-of-memory score", 1, true), "and the log says why")
-- Without protection there is nothing to give up.
score.value = "0"
T.eq(runWorker(5), 1, "a worker without a protected score runs")
H.system.os = "Other"

-- ── A finished download whose publish step fails ────────────────────────
-- An empty Kobo, a fresh Fern and a server that answers every book.
for path in pairs(files) do files[path], sizes[path] = nil, nil end
-- This book's files in Home, a second copy under another name included.
local function copies(n)
    local count = 0
    for path in pairs(files) do
        if path:match("^/Books/Book " .. n .. "[ %.]") then count = count + 1 end
    end
    return count
end
startFern()
openHome()
runTicks()
Q.answers, Q.served = {}, {}
local rebuilds = 0
chooser.refreshPath = function() rebuilds = rebuilds + 1 end
-- The file is moved into Home and recorded; then the sidecar cannot be opened.
function H.open_sidecar() error("the sidecar could not be opened") end
tap(2); tap(3); tap(4)
before, notices_before, H.logged = #workers, #notices, {}
local signs_before = #H.signs
finish()
H.open_sidecar = nil
T.eq(#H.signs, signs_before, "a book that could not be published shows no sign")
T.check(not handle(2), "a book whose publish step failed is neither running nor waiting")
T.eq(saved(), "3,4", "it leaves the saved queue")
T.eq(#workers, before + 1, "one worker starts after it")
T.check(running(3) and waiting(4), "and that worker is the next book's")
T.eq(failure(2), "Couldn’t save the downloaded book.", "the failure is kept, as other failures are")
T.eq(notices[#notices], "Couldn’t save the downloaded book.", "and shown on Home")
T.eq(#notices, notices_before + 1, "once")
T.eq(localPath(2), "/Books/Book 2.epub", "the file that was moved into Home stays")
T.eq(rebuilds, 1, "and Home is drawn again to show it")
T.check(table.concat(H.logged, "\n"):find("could not publish a background job", 1, true), "the log names the failed publish step")
-- The publish step fails before the file is moved: the name cannot be made.
local filename = H.model.filename
H.model.filename = function() error("no file name") end
finish()
H.model.filename = filename
T.check(not handle(3), "a book whose publish step failed before the move leaves the queue too")
T.eq(saved(), "4", "and the saved queue")
T.check(running(4), "the next book starts")
T.eq(failure(3), "Couldn’t save the downloaded book.", "it is a failed download")
T.eq(copies(3), 0, "with no file in Home")
T.eq(#notices, notices_before + 1, "and no second notice in the same run")
finish()
T.eq(table.concat(Q.served, ", "), "Book 2, Book 3, Book 4", "no book was downloaded a second time")
T.eq(copies(2), 1, "one file of the first book exists")
T.eq(localPath(4), "/Books/Book 4.epub", "the book after them is on the Kobo")
T.eq(saved(), "", "the queue is empty")
T.check(not sleepHeld(), "and nothing keeps the Kobo awake")
T.eq(#workers, before + 2, "three workers ran for three books")

-- ── One notice for a run of failures ────────────────────────────────────
-- The server has none of the waiting books any more: they fail one after the other.
for n = 5, 12 do Q.answers[books[n].uuid] = { "Storyteller returned HTTP 404.", "error" } end
for _, n in ipairs({ 5, 6, 7, 8 }) do tap(n) end
notices_before = #notices
for _, n in ipairs({ 5, 6, 7, 8 }) do
    finish()
    T.eq(failure(n), "Storyteller returned HTTP 404.", "each failed book keeps its failure for its sheet (book " .. n .. ")")
    T.eq(badge(n), nil, "and goes back to the available download badge (book " .. n .. ")")
end
T.eq(#notices, notices_before + 1, "four failures in a row show one notice on Home")
T.eq(notices[#notices], "Storyteller returned HTTP 404.", "the first one's")
T.eq(saved(), "", "every failed book left the queue")
-- A new tap begins a new run.
tap(10); tap(11)
finish()
T.eq(#notices, notices_before + 2, "after a new tap a failure is shown on Home again")
finish()
T.eq(#notices, notices_before + 2, "and the next one in that run is not")
-- A tap while the queue works also begins a new run.
tap(12); tap(5)
finish()
T.eq(#notices, notices_before + 3, "the first failure after the taps is shown")
tap(6)
finish()
T.eq(#notices, notices_before + 4, "a tap between two failures: the second is shown too")
finish()
T.eq(#notices, notices_before + 4, "the run it began shows no more")
T.eq(saved(), "", "nothing waits")

-- ── Remove from queue discards an interrupted book's partial ────────────
-- Book 7 lost its connection far into the download and waits first.
Q.answers = { [books[7].uuid] = { "Couldn’t download the book.", "offline" } }
tap(7); tap(8)
files[partial(7)], sizes[partial(7)] = "most of a large book", 900 * MB
files[partial(7) .. ".resume"], files[partial(7) .. ".resume.tmp"] = "checkpoint", "a checkpoint being written"
finish()
T.check(waiting(7) and waiting(8) and saved() == "7,8", "the interrupted book waits first")
T.check(files[partial(7)] and files[partial(7) .. ".resume"], "with its partial and resume checkpoint")
before = #workers
T.check(Q.view:removeFromQueue(books[7].uuid, Q.state), "Remove from queue takes the interrupted book out")
T.check(not files[partial(7)] and not files[partial(7) .. ".resume"] and not files[partial(7) .. ".resume.tmp"],
    "and discards its partial and its resume checkpoint files")
T.eq(saved(), "8", "the saved queue follows")
T.check(running(8) and #workers == before + 1, "and the next book starts")
-- A handle that claims to wait while its worker still runs: the worker owns the partial.
tap(10)
files[partial(8)], files[partial(8) .. ".resume"] = "the running download", "checkpoint"
files[partial(10)] = "an earlier partial"
handle(8).waiting = true
T.check(Q.view:removeFromQueue(books[8].uuid, Q.state), "removed")
T.check(files[partial(8)] == "the running download" and files[partial(8) .. ".resume"] == "checkpoint",
    "a partial that a running job owns is never discarded")
T.check(Q.view:removeFromQueue(books[10].uuid, Q.state) and not files[partial(10)], "a waiting book's own partial is")

-- ── Download next past a book that waits for its connection ─────────────
-- Book 1 lost its connection and waits first; books 2 and 3 wait behind it.
freshFern()
Q.answers[books[1].uuid] = { "Couldn’t download the book.", "offline" }
tap(1); tap(2); tap(3)
finish()
before = #workers
T.check(waiting(1) and saved() == "1,2,3", "the book that lost its connection waits first")
Q.answers[books[1].uuid] = nil
T.check(Q.view:downloadNext(books[3].uuid, Q.state), "Download next on the last book")
T.eq(saved(), "3,1,2", "moves it ahead of the book that waits for its connection")
T.check(running(3) and #workers == before + 1, "nothing was running, so it starts")
finish()
T.eq(localPath(3), "/Books/Book 3.epub", "it finishes")
T.eq(#workers, before + 2, "the book it passed starts by itself, with no connection event and no tap")
T.check(running(1) and waiting(2), "book 1 runs; book 2 still waits")
if running(1) then finish() end
if running(2) then finish() end
T.eq(saved(), "", "the queue runs to its end")
T.eq(table.concat(Q.served, ", "), "Book 1, Book 3, Book 1, Book 2", "in the order the queue had")

-- ── An error while the queue goes on does not end Fern ──────────────────
-- KOReader runs the poll's timer callback unprotected. Book 2's Home book sheet
-- raises an error when it hears that its download started.
freshFern()
tap(1); tap(2); tap(3)
local told = Q.view.book_changed
Q.view.book_changed = function(uuid)
    if uuid == books[2].uuid and running(2) then error("the sheet could not be updated") end
    return told(uuid)
end
H.logged = {}
local survived, problem = pcall(finish)
T.check(survived, "an error in the next launch does not leave the poll (" .. tostring(problem) .. ")")
T.check(table.concat(H.logged, "\n"):find("could not continue the download queue", 1, true), "the log names it")
T.eq(localPath(1), "/Books/Book 1.epub", "the finished book is on the Kobo")
T.check(running(2) and waiting(3), "the next book's worker runs")
Q.view.book_changed = told
finish()
T.check(running(3), "and the queue goes on after it")
finish()
T.eq(saved(), "", "to its end")

-- ── The queue is saved before a Home book sheet is told ─────────────────
-- Book 5 runs; books 6 and 7 wait. Book 7's sheet raises an error when it
-- hears that its book moved up.
tap(5); tap(6); tap(7)
Q.view.book_changed = function(uuid)
    if uuid == books[7].uuid then error("the sheet could not be updated") end
    return told(uuid)
end
pcall(Q.view.removeFromQueue, Q.view, books[6].uuid, Q.state)
Q.view.book_changed = told
T.eq(saved(), "5,7", "a sheet update that raises does not skip the save: the removed book left the saved queue")
startFern()
openHome()
runTicks()
T.check(running(5) and waiting(7) and not handle(6), "so a restart does not bring the removed book back")

-- ── Signing out never discards a partial a live worker still writes ─────
-- A handle that claims to wait while its worker still runs, as above.
tap(6)
files[partial(5)], files[partial(5) .. ".resume"] = "the running download", "checkpoint"
files[partial(6)], files[partial(7)] = "an earlier partial", "an earlier partial"
handle(5).waiting = true
kills_before = H.kills
stored.storyteller_sync = nil
Q.view:useCurrentAccount()
stored.storyteller_sync = sign_in
T.eq(H.kills, kills_before, "no worker was stopped")
T.check(files[partial(5)] == "the running download" and files[partial(5) .. ".resume"] == "checkpoint",
    "a partial that a running job owns stays")
T.eq(partialFiles(6, 7), 0, "the waiting books' own partials are discarded")

-- ── A download the server closes while Wi-Fi stays connected ────────────
-- Seen on a Kobo: the server closed a download after 25 MB. Wi-Fi was connected
-- the whole time, so no connection event came and the whole queue waited.
freshFern()
tap(1); tap(2); tap(3)
Q.answers[books[1].uuid] = cut(25 * MB)
before, notices_before = #workers, #notices
finish()
T.check(waiting(1), "a download the server closed waits first")
T.eq(saved(), "1,2,3", "in the saved queue")
T.eq(badge(1), true, "with the queued download badge")
T.check(#notices == notices_before and failure(1) == nil, "and no failure notice")
T.eq(#workers, before, "nothing starts at once")
T.eq(tryIn(), 5, "with Wi-Fi connected it is tried again by itself, 5 s later")
T.check(not sleepHeld(), "nothing holds off automatic sleep between two tries")
poll()
runTicks()
T.eq(#workers, before, "no poll and no tick starts it before the pause is over")
Q.answers[books[1].uuid] = nil
tryDue()
T.eq(#workers, before + 1, "with no connection event and no tap, the download starts again")
T.check(running(1) and waiting(2) and waiting(3), "the same book first; the others still wait")
T.eq(tryIn(), nil, "no try is pending while it runs")
T.check(sleepHeld(), "automatic sleep is held off while its worker runs")
T.eq(saved(), "1,2,3", "the saved queue is unchanged")
finish()
T.eq(Q.found[#Q.found], 25 * MB, "it resumes from its checkpoint")
T.eq(localPath(1), "/Books/Book 1.epub", "and finishes")
T.check(running(2) and waiting(3), "and the waiting books follow")
finish()
finish()
T.eq(saved(), "", "to the end of the queue")
T.eq(table.concat(Q.served, ", "), "Book 1, Book 1, Book 2, Book 3", "each book once, the cut one twice")
T.check(not sleepHeld() and tryIn() == nil, "nothing is left pending or held")

-- ── A few tries; the count starts over after progress ───────────────────
freshFern()
tap(1)
-- The server does not answer at all (the worker's own quiet retry included).
Q.answers[books[1].uuid] = { LOST, "retry" }
before, notices_before = #workers, #notices
finish()
T.eq(tryIn(), 5, "the first try comes after 5 s")
tryDue()
T.eq(#workers, before + 1, "the first try")
finish()
T.eq(tryIn(), 20, "the second after 20 s")
-- The second try receives 8 MB before the server closes it.
Q.answers[books[1].uuid] = cut(8 * MB)
tryDue()
finish()
T.eq(tryIn(), 5, "a try that received new bytes starts the count over")
-- From here nothing more arrives: three tries in a row, then no more.
Q.answers[books[1].uuid] = { LOST, "offline" }
H.logged = {}
for number, pause in ipairs({ 5, 20, 60 }) do
    T.eq(tryIn(), pause, "try " .. number .. " after progress comes after " .. pause .. " s")
    tryDue()
    T.check(running(1), "try " .. number .. " runs")
    finish()
    T.eq(Q.found[#Q.found], 8 * MB, "from the checkpoint (try " .. number .. ")")
end
T.eq(#workers, before + 5, "two tries before the progress, three after it")
T.eq(tryIn(), nil, "after three tries in a row without new bytes no other is planned")
T.check(table.concat(H.logged, "\n"):find("tried again 3 times without new data", 1, true), "the log says so")
T.check(waiting(1) and saved() == "1", "the book still waits, in the saved queue")
T.check(#notices == notices_before and failure(1) == nil, "without a failure notice")
T.check(not sleepHeld(), "and nothing keeps the Kobo awake")
poll()
runTicks()
T.eq(#workers, before + 5, "nothing more starts by itself")
-- It then waits as before: a connection event or a tap.
H.listener.onResume({})
runTicks()
T.eq(#workers, before + 6, "a wake with Wi-Fi connected tries it again")
finish()
T.eq(tryIn(), 5, "and a start by an event begins a new count")
tap(3)
T.eq(#workers, before + 7, "a tap starts the first book at once")
T.check(running(1) and waiting(3), "the first book runs; the tapped one waits")
T.eq(tryIn(), nil, "and drops the pending try: the book is never started twice")
-- A try that ends with a final server answer is the download's own failure, as ever.
finish()
T.eq(tryIn(), 5, "cut again")
Q.answers[books[1].uuid] = { "Storyteller returned HTTP 404.", "error" }
tryDue()
finish()
T.eq(failure(1), "Storyteller returned HTTP 404.", "a try the server refuses is a failed download")
T.eq(notices[#notices], "Storyteller returned HTTP 404.", "with its notice")
T.check(saved() == "3" and running(3), "it leaves the queue and the next book starts")
T.eq(tryIn(), nil, "with no try left behind")

-- ── Bytes sent again are not progress ───────────────────────────────────
-- A server that ignores the resume request sends the start of the book again:
-- 2 MB, then 1 MB, then 2 MB. Each try replaces the checkpoint, and none takes
-- it further than the first did, so the count runs out and the queue is free
-- to wait instead of asking forever.
local function again(bytes) return { LOST, "offline", bytes = bytes, replace = true } end
freshFern()
tap(1)
Q.answers[books[1].uuid] = again(2 * MB)
before = #workers
finish()
T.eq(tryIn(), 5, "the first cut: a try after 5 s")
Q.answers[books[1].uuid] = again(1 * MB)
tryDue()
finish()
T.eq(tryIn(), 20, "a smaller checkpoint is no progress: the second try after 20 s")
Q.answers[books[1].uuid] = again(2 * MB)
tryDue()
finish()
T.eq(tryIn(), 60, "back where it was is no progress either: the third after 60 s")
Q.answers[books[1].uuid] = again(1 * MB)
tryDue()
finish()
T.eq(tryIn(), nil, "three tries that took the checkpoint no further: no other is planned")
T.eq(#workers, before + 3, "three tries, not an endless run")
T.check(waiting(1) and saved() == "1", "the book waits, the queue saved")
-- A later try that does go further starts the count over.
H.listener.onResume({})
runTicks()
Q.answers[books[1].uuid] = again(3 * MB)
finish()
T.eq(tryIn(), 5, "a start by an event begins a new count")
tryDue()
finish()
T.eq(tryIn(), 20, "the same 3 MB again is no progress")
Q.answers[books[1].uuid] = again(4 * MB)
tryDue()
finish()
T.eq(tryIn(), 5, "a checkpoint past the furthest one starts the count over")

-- ── No try without Wi-Fi ────────────────────────────────────────────────
freshFern()
H.wifi_requests = 0
tap(1); tap(2)
Q.answers[books[1].uuid] = cut(MB)
before = #workers
-- Wi-Fi is not connected when the download ends, and no event said so yet.
H.connected = false
finish()
T.eq(tryIn(), nil, "no try is planned while Wi-Fi is not connected")
wifiConnects()
T.eq(#workers, before + 1, "the next connection event starts it, as before")
finish()
T.eq(tryIn(), 5, "cut again on connected Wi-Fi: a try is planned")
-- Wi-Fi goes away during the pause.
wifiDrops()
T.eq(tryIn(), nil, "Wi-Fi going away drops the pending try")
T.eq(#workers, before + 1, "and starts nothing")
wifiConnects()
T.eq(#workers, before + 2, "Wi-Fi connecting starts it")
finish()
T.eq(tryIn(), 5, "cut again: a try is planned")
-- The Kobo sleeps during the pause.
H.listener.onSuspend({})
runTicks()
T.eq(tryIn(), nil, "sleep drops the pending try")
H.listener.onResume({})
runTicks()
T.eq(#workers, before + 3, "the wake with Wi-Fi connected starts it")
finish()
T.eq(tryIn(), 5, "cut again: a try is planned")
-- Wi-Fi is not connected when the try is due, and no event said so.
H.connected = false
tryDue()
T.eq(#workers, before + 3, "a try that is due without Wi-Fi starts nothing")
T.eq(tryIn(), nil, "and plans no other")
T.check(waiting(1) and saved() == "1,2", "the book waits first for the next connection event")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
Q.answers[books[1].uuid] = nil
wifiConnects()
T.eq(#workers, before + 4, "which starts it")
finish()
finish()
T.eq(saved(), "", "and the queue runs to its end")

-- ── A pending try is dropped with its book ──────────────────────────────
-- Books 1, 2 and 3; the server closes book 1, which waits for its next try.
local function cutFirst()
    freshFern()
    tap(1); tap(2); tap(3)
    Q.answers[books[1].uuid] = cut(MB)
    finish()
    Q.answers[books[1].uuid] = nil
    T.eq(tryIn(), 5, "book 1 waits for its next try")
    T.check(waiting(1) and saved() == "1,2,3", "first in the queue")
    before = #workers
    return pendingTry().fn
end
-- Remove from queue.
local dropped = cutFirst()
T.check(Q.view:removeFromQueue(books[1].uuid, Q.state), "Remove from queue on the book that waits for its try")
T.eq(tryIn(), nil, "drops the pending try")
T.check(not handle(1) and partialFiles(1) == 0, "the book leaves the queue and its partial is discarded")
T.check(saved() == "2,3" and running(2) and #workers == before + 1, "and the next book starts")
dropped()
T.eq(#workers, before + 1, "a dropped try that fires anyway starts nothing")
-- Cancel download: the sheet still showed the download when the connection was lost.
dropped = cutFirst()
T.check(Q.view:cancelDownload(books[1].uuid, Q.state, handle(1)), "Cancel download on the book that waits for its try")
T.eq(tryIn(), nil, "drops the pending try")
T.check(not handle(1) and partialFiles(1) == 0, "the book leaves the queue and its partial is discarded")
T.check(saved() == "2,3" and running(2) and #workers == before + 1, "and the next book starts")
dropped()
T.eq(#workers, before + 1, "a dropped try that fires anyway starts nothing")
-- Download next on another book.
dropped = cutFirst()
T.check(Q.view:downloadNext(books[3].uuid, Q.state), "Download next past the book that waits for its try")
T.eq(tryIn(), nil, "drops the pending try")
T.check(saved() == "3,1,2" and running(3) and #workers == before + 1, "the moved book starts")
dropped()
T.eq(#workers, before + 1, "a dropped try that fires anyway starts nothing")
finish()
T.check(running(1) and #workers == before + 2, "the passed book starts after it, by itself")
Q.answers[books[1].uuid] = { LOST, "offline" }
finish()
T.eq(Q.found[#Q.found], MB, "from its checkpoint")
T.eq(tryIn(), 5, "and has a new count when it is cut again")
-- Signing out, seen when Home shows the signed-out state.
dropped = cutFirst()
stored.storyteller_sync = nil
Q.view:useCurrentAccount()
T.eq(tryIn(), nil, "signing out drops the pending try")
T.check(saved() == "" and partialFiles(1, 2, 3) == 0, "and ends the queue, partials included")
stored.storyteller_sync = sign_in
dropped()
T.eq(#workers, before, "nothing starts, also after signing in again")
-- Signing out, seen only when the try is due.
cutFirst()
stored.storyteller_sync = nil
tryDue()
T.eq(#workers, before, "a try that is due after signing out starts nothing")
T.check(saved() == "" and partialFiles(1, 2, 3) == 0, "and ends the queue, partials included")
T.eq(tryIn(), nil, "with no other try")
stored.storyteller_sync = sign_in
-- Fern closes.
dropped = cutFirst()
Q.home.stopWorkers()
T.eq(tryIn(), nil, "Fern closing drops the pending try")
T.eq(saved(), "1,2,3", "the saved queue stays for the next start")
T.check(files[partial(1)] and files[partial(1) .. ".resume"], "with the cut book's resume checkpoint")
dropped()
T.eq(#workers, before, "and nothing starts in the closing Fern")
startFern()
runTicks()
T.eq(#workers, before + 1, "the next start goes on from the saved queue")
openHome()
T.check(running(1) and waiting(2) and waiting(3), "the cut book first")
finish()
T.eq(Q.found[#Q.found], MB, "from its checkpoint")
T.check(localPath(1) == "/Books/Book 1.epub" and running(2), "it finishes and the next book starts")
-- An error in the try's start (the Home book sheet raises) does not end Fern.
cutFirst()
told = Q.view.book_changed
Q.view.book_changed = function() error("the sheet could not be updated") end
H.logged = {}
survived, problem = pcall(tryDue)
Q.view.book_changed = told
T.check(survived, "an error while a try starts does not leave the timer (" .. tostring(problem) .. ")")
T.check(table.concat(H.logged, "\n"):find("could not try the download again", 1, true), "the log names it")
T.check(running(1) and #workers == before + 1, "the try's worker runs")
T.eq(Q.most_tries, 1, "in this whole run, never more than one try was pending")

do -- A slow transfer repeats each percentage six times.
    local transport = T.upvalue(startFern, "Transport")
    local download, rename, now = transport.download, H.os.rename, H.now
    for _, fail in ipairs({ false, true }) do
        freshFern()
        local count, writes = 0, {}
        H.os.rename = function(from, to)
            if to:match("%.progress$") then
                count = count + 1
                if fail and count == 3 then return nil end
                writes[#writes + 1] = H.value(from)
            end
            return rename(from, to)
        end
        transport.download = function(settings, book, path, progress, accepted)
            accepted()
            for second = 1, 600 do
                H.now = H.now + 1
                progress(second, 600)
            end
            return download(settings, book, path)
        end
        tap(1)
        finish()
        T.eq(count, fail and 102 or 101, "only a failed publish needs another attempt")
        T.eq(#writes, 101, "acceptance and one write for each percentage")
        T.check(writes[1].accepted and not writes[1].label, "acceptance arrives before the first number")
        for percent = 0, 99 do
            local sent = writes[percent + 2]
            T.check(sent and sent.accepted and sent.label == percent .. "%", "published " .. percent .. "%")
        end
        T.check(localPath(1) and not sleepHeld(), "completion releases the sleep hold")
        transport.download, H.os.rename, H.now = download, rename, now
    end
end


-- ── What a finished download leaves on the Kobo ─────────────────────────
freshFern()
files["/Books/Book 1.epub"] = "another book with the same title"
files["/Books/Book 1 (00000001-1).epub"] = "and a third one"
tap(1)
-- The percentage the worker writes is the one the badge shows.
Q.received = 4.27 * MB
local worker, unfinished = workers[#workers], Q.answers[books[1].uuid]
Q.answers[books[1].uuid] = cut(4 * MB)
worker.task()
poll()
T.eq(badge(1), "42%", "the badge shows the percentage its worker reported")
Q.answers[books[1].uuid], Q.received = unfinished, nil
finish()
T.eq(files["/Books/Book 1.epub"], "another book with the same title", "a download never overwrites a book with the same file name")
T.eq(files["/Books/Book 1 (00000001-1).epub"], "and a third one", "however many there are")
T.eq(localPath(1), "/Books/Book 1 (00000001-2).epub", "it gets a name of its own")
local sidecar = H.sidecars[localPath(1)]
T.eq(sidecar.storyteller_book_uuid, books[1].uuid, "the downloaded book is linked to its Storyteller edition")
T.eq(sidecar.storyteller_book_title, "Book 1", "with its title")
T.eq(sidecar.storyteller_first_open, true, "and marked for its first rotation")
-- The file cannot be moved into Home.
local signs = #H.signs
local rename = H.os.rename
H.os.rename = function(from, to) if from ~= partial(2) then return rename(from, to) end end
tap(2)
finish()
H.os.rename = rename
T.eq(failure(2), "Couldn’t save the downloaded book.", "a book that cannot be moved into Home is a failed download")
T.eq(#H.signs, signs, "and shows no sign of a finished download")
T.check(not handle(2) and localPath(2) == nil and saved() == "", "it leaves the queue and is not on the Kobo")

-- ── A tap without Wi-Fi ─────────────────────────────────────────────────
freshFern()
H.connected = false
local connects
require("ui/network/manager").willRerunWhenConnected = function(_, rerun) connects = rerun end
before = #workers
tap(3)
T.check(connects and not handle(3) and #workers == before, "a tap without Wi-Fi asks to connect and starts nothing yet")
H.connected = true
connects()
T.check(running(3), "the tapped book downloads once Wi-Fi is connected")

-- ── The Storage page hears of a change ──────────────────────────────────
-- When the running download starts and ends, once its state says so, and never for its progress.
freshFern()
local heard = {}
local function changed()
    heard[#heard + 1] = running(1) and "1 runs" or running(2) and "2 runs" or localPath(1) and "1 is here" or "none runs"
end
package.loaded.fern_storage = { transferChanged = changed }
local function hears(want, why)
    T.eq(table.concat(heard, ", "), want, why)
    heard = {}
end
tap(1)
tap(2)
hears("1 runs", "a start; a book that waits changes nothing")
files[handle(1).output .. ".progress"] = H.json({ label = "42%" })
poll()
hears("", "its progress is no change")
finish()
hears("1 is here, 2 runs", "a finished download, and the start of the next")
killedByKernel()
hears("1 is here", "a failed one")
freshFern()
tap(2)
heard = {}
Q.view:cancelDownload(books[2].uuid, Q.state, handle(2))
hears("none runs", "a canceled one")
package.loaded.fern_storage = { transferChanged = function() error("broken") end }
tap(1)
tap(2)
finish()
T.check(localPath(1) and running(2), "an error in the page stops no download")
package.loaded.fern_storage = nil
T.eq(H.wrong_kills, 0, "every worker that was stopped was running, and was killed")
T.finish()
