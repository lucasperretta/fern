-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- Home's download queue when the server fails or refuses (StorytellerHome.lua).
-- - A book whose three tries brought no new bytes goes behind the other waiting books, which
--   download first. It gets a new count from a connection event, a tap or another book that finishes.
--   Nothing goes on by itself without one of these.
-- - A short server fault (HTTP 503) never empties the queue.
-- - An expired sign-in stops the queue with every book still in it. It goes on when a catalog refresh
--   shows that the server accepts the sign-in again, or on a tap; a connection event alone asks
--   nothing. A refresh sent before the queue stopped doesn't count.
-- - Its message shows once for an account and a refusal, also after a failed book, and waits until Home
--   is on screen: after a book, offline and after a restart too.
-- The server, the workers, the files and the sleep timer are stand-ins (support/queue.lua, support/controller.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local files, workers, notices = H.files, H.workers, H.notices
local stored = H.settings
local MB, books, LOST, EXPIRED = Q.MB, Q.books, Q.LOST, Q.EXPIRED
local SIGN_IN = "Sign-in required.\nStoryteller rejected the saved sign-in." -- what Home says of it
local startFern, openHome, freshFern, runTicks, poll, finish, clearNotices = Q.startFern, Q.openHome, Q.freshFern, Q.runTicks, Q.poll, Q.finish, Q.clearNotices
local tryIn, tryDue, wifiConnects, sleepHeld, cut, expire, useUpTries = Q.tryIn, Q.tryDue, Q.wifiConnects, Q.sleepHeld, Q.cut, Q.expire, Q.useUpTries
local signIn, showHome = Q.signIn, Q.showHome
local tap, badge, handle, failure, localPath, running, waiting, partial, partialFiles, saved = Q.tap, Q.badge, Q.handle, Q.failure, Q.localPath, Q.running, Q.waiting, Q.partial, Q.partialFiles, Q.saved

local LATER = "a9a100000001" -- an invented sign-in
local before, notices_before
-- ── A book whose tries are used up lets the others pass ─────────────────
freshFern()
H.wifi_requests = 0
tap(1); tap(2); tap(3)
Q.answers[books[1].uuid] = cut(MB)
finish()
Q.answers[books[1].uuid] = { LOST, "offline" }
useUpTries(1, true)
before = #workers
T.eq(saved(), "2,3,1", "a book whose tries are used up goes behind the other waiting books, saved at once")
T.check(running(2) and waiting(3) and waiting(1), "and the next book starts, with no event and no tap")
T.eq(Q.view:queuePlace(handle(1)), 2, "its sheet counts the books that download before it")
T.check(files[partial(1)] and files[partial(1) .. ".resume"], "it keeps its partial and resume checkpoint")
finish()
T.check(localPath(2) and running(3), "book 2 finishes and book 3 starts")
finish()
T.check(running(1) and #workers == before + 2, "finished downloads show the server answers: the book is tried again after them")
useUpTries(1)
T.eq(tryIn(), nil, "with a new count that ends the same way")
before = #workers
poll()
runTicks()
T.eq(#workers, before, "then nothing goes on by itself")
T.check(waiting(1) and saved() == "1", "the book waits, in the saved queue")
-- A tapped book does not wait behind it.
tap(4)
T.check(running(4) and saved() == "4,1", "a book tapped now downloads before it")
Q.answers[books[4].uuid] = { "Storyteller returned HTTP 404.", "error" }
finish()
T.check(running(1), "and the tap gave the waiting book a new count, also when the tapped book fails")
Q.answers[books[1].uuid] = nil
finish()
T.eq(Q.found[#Q.found], MB, "it still resumes from its checkpoint")
T.check(localPath(1) and saved() == "", "and finishes")
-- Download next on a book whose tries are used up.
freshFern()
tap(1); tap(2); tap(3)
Q.answers[books[1].uuid] = { LOST, "offline" }
useUpTries(1)
T.check(running(2) and Q.view:downloadNext(books[1].uuid, Q.state) and saved() == "2,1,3", "Download next moves it ahead again")
Q.answers[books[2].uuid] = { "Storyteller returned HTTP 404.", "error" }
finish()
T.check(running(1), "and it starts after the running download, also when that one fails")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
-- Wi-Fi is gone when the last try ends: the connection event starts it first, as before.
freshFern()
tap(1); tap(2)
Q.answers[books[1].uuid] = { LOST, "offline" }
finish()
tryDue(); finish()
tryDue(); finish()
tryDue()
H.connected = false
finish()
T.eq(saved(), "1,2", "without Wi-Fi a book keeps its place, whatever its tries")
wifiConnects()
T.check(running(1), "and the connection event starts it")

-- ── A short server fault never empties the queue ────────────────────────
-- The server answers 503 to everything for a while. Transport reports it as a
-- lost connection.
freshFern()
H.wifi_requests = 0
for n = 1, 6 do
    tap(n)
    Q.answers[books[n].uuid] = { "Storyteller returned HTTP 503.", "offline" }
end
before, notices_before = #workers - 1, #notices
for n = 1, 6 do useUpTries(n) end
T.eq(#workers, before + 24, "six books, four requests each, and no more")
T.eq(saved(), "1,2,3,4,5,6", "every book is still in the queue, in the order tapped")
T.eq(tryIn(), nil, "with no try pending")
poll()
runTicks()
T.eq(#workers, before + 24, "nothing goes on by itself")
T.check(not sleepHeld() and #notices == notices_before, "nothing keeps the Kobo awake, and no notice was shown")
wifiConnects()
T.eq(#workers, before + 25, "a connection event starts the first book")
Q.answers = {}
for _ = 1, 6 do finish() end
T.check(saved() == "" and localPath(1) and localPath(6), "and the queue runs to its end")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
-- The fault ends while the queue still tries.
freshFern()
tap(1); tap(2)
Q.answers[books[1].uuid] = { "Storyteller returned HTTP 503.", "offline" }
finish()
Q.answers = {}
tryDue()
finish()
finish()
T.eq(table.concat(Q.served, ", "), "Book 1, Book 1, Book 2", "a fault that ends within the pause costs one more request")

-- ── An expired sign-in stops the queue and keeps it ─────────────────────
freshFern()
H.wifi_requests = 0
tap(1)
Q.answers[books[1].uuid] = cut(MB)
finish()
expire()
tap(2); tap(3); tap(4)
before, notices_before = #workers, #notices
finish()
T.eq(#workers, before, "an expired sign-in: the next book is not asked for")
T.eq(saved(), "1,2,3,4", "every book stays, in the saved queue, in its order")
T.check(waiting(1) and badge(1) == true and failure(1) == nil, "the book that was running waits, not failed")
T.check(files[partial(1)] and files[partial(1) .. ".resume"], "with its partial and resume checkpoint")
T.check(#notices == notices_before + 1 and notices[#notices] == SIGN_IN, "Home shows the message once")
T.check(tryIn() == nil and not sleepHeld(), "no try is planned and nothing keeps the Kobo awake")
wifiConnects()
H.listener.onSuspend({})
H.listener.onResume({})
runTicks()
T.eq(#workers, before, "connection events and wakes do not ask with the expired sign-in")
T.check(Q.view:removeFromQueue(books[4].uuid, Q.state) and #workers == before and saved() == "1,2,3",
    "nor does Remove from queue, which works as ever")
-- The catalog refresh is the sign-in check.
Q.view.refresh = nil
Q.catalog_failure = { "Storyteller rejected the saved sign-in.", "login" }
Q.view:refresh(true)
finish()
T.eq(#workers, before + 1, "a refresh the server refuses starts no download")
Q.catalog_failure = nil
Q.view:refresh(true)
Q.answers = {}
finish()
T.check(running(1) and #workers == before + 3, "a refresh the server accepts lets the queue go on")
finish()
T.eq(Q.found[#Q.found], MB, "from the first book's checkpoint")
finish()
finish()
T.check(saved() == "" and localPath(1) and localPath(2) and localPath(3), "to its end")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
-- A tap asks once more, and says why nothing downloads.
freshFern()
expire()
tap(1); tap(2)
finish()
before, notices_before = #workers, #notices
tap(3)
T.eq(#workers, before + 1, "a tap tries the first book once")
finish()
T.check(#workers == before + 1 and #notices == notices_before + 1, "the queue stops again, with its message")
T.check(Q.view:downloadNext(books[3].uuid, Q.state) and running(3), "Download next is such a tap too")
finish()
T.eq(saved(), "3,1,2", "the queue is kept")
-- A restart keeps it, and asks once.
startFern()
openHome()
runTicks()
T.eq(#workers, before + 3, "after a restart one request finds the sign-in still expired")
finish()
T.eq(#workers, before + 3, "and the queue stops again")
T.eq(saved(), "3,1,2", "with every book")
-- Signing out keeps it out of sight; see the kept queues below.
files[partial(3)], files[partial(3) .. ".resume"] = "part of the book", "checkpoint"
stored.storyteller_sync = nil
Q.view:useCurrentAccount()
T.check(saved() == "3,1,2" and partialFiles(3) == 2, "signing out leaves a stopped queue on storage, partials included")
stored.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = LATER }
Q.answers = {}
openHome()
wifiConnects()
T.eq(#workers, before + 3, "and signing in again alone does not bring it back")
tap(5)
T.check(running(5), "a later sign-in downloads as ever")
wifiConnects()
finish()
T.check(localPath(5) and saved() == "3,1,2", "to the end, and the earlier queue is still on storage")

-- ── An older catalog answer doesn't restart a stopped queue ─────────────
freshFern()
H.wifi_requests = 0
Q.view.refresh = nil
tap(1); tap(2)
local download = #workers
Q.view:refresh(true)
local catalog = #workers
T.check(catalog == download + 1, "a catalog request is sent while a book downloads")
expire()
finish(download)
T.check(waiting(1) and saved() == "1,2", "then the sign-in expires and the queue stops")
finish(catalog)
T.eq(#workers, catalog, "the answer to the earlier request starts nothing")
wifiConnects()
T.check(waiting(1) and waiting(2), "and the queue is still stopped at the next event")
-- One sent during an earlier stop is older than the stop that follows a tap.
Q.view:refresh(true)
catalog = #workers
tap(3)
download = #workers
T.check(download == catalog + 1 and running(1), "a tap asks once more while a new request is on its way")
finish(download)
finish(catalog)
T.eq(#workers, download, "refused again: the answer to a request from before the second stop starts nothing")
Q.view:refresh(true)
Q.answers = {}
finish()
T.check(running(1) and #workers == download + 2, "a request sent after the stop lets the queue go on")
finish(); finish(); finish()
T.eq(saved(), "", "to its end")
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")

-- ── A failed book doesn't hide the expired sign-in ──────────────────────
local MISSING = "Storyteller returned HTTP 404."
local function shown(text)
    local count = 0
    for _, notice in ipairs(notices) do if notice == text then count = count + 1 end end
    return count
end
freshFern()
Q.view.refresh = nil
clearNotices()
tap(1); tap(2); tap(3); tap(4)
expire()
Q.answers[books[1].uuid] = { MISSING, "error" }
finish()
finish()
T.check(shown(MISSING) == 1 and saved() == "2,3,4", "a missing book fails, with its message")
T.check(shown(SIGN_IN) == 1 and #notices == 2, "the expired sign-in found next in the same run shows its own")
-- The same run goes on, until the server refuses the sign-in once more.
Q.view:refresh(true)
Q.answers[books[2].uuid] = { MISSING, "error" }
finish()
finish()
T.check(saved() == "3,4" and #notices == 2, "a second failed book of the run shows nothing")
finish()
T.check(shown(SIGN_IN) == 2 and #notices == 3, "a new refusal shows its message")
tap(5)
finish()
T.check(shown(SIGN_IN) == 3 and #notices == 4, "a tap that is refused again shows it again")
-- The other way round: the sign-in message doesn't hide a failed book.
Q.view:refresh(true)
Q.answers = { [books[3].uuid] = { MISSING, "error" } }
finish()
finish()
T.check(shown(MISSING) == 2 and failure(3) == MISSING, "nor does the sign-in message hide a book that fails later in the run")

-- ── The message about an expired sign-in waits for Home ─────────────────
-- The refusal comes while a book is open. Later, offline, the queue waits.
freshFern()
signIn(H.sign_in.auth_token)
clearNotices()
tap(1); tap(2)
Q.view:dispose()
expire()
finish()
T.eq(#notices, 0, "a refusal while a book is open shows nothing there")
H.connected = false
showHome()
T.check(#notices == 1 and notices[1] == SIGN_IN, "Home shows it when the reader comes back, without Wi-Fi")
showHome()
T.eq(#notices, 1, "once")
startFern()
showHome()
T.eq(#notices, 1, "also after a restart")
-- Fern closes before Home was on screen again.
freshFern()
signIn(H.sign_in.auth_token)
clearNotices()
tap(1); tap(2)
Q.view:dispose()
expire()
finish()
Q.home.stopWorkers()
H.connected = false
startFern()
showHome()
T.check(#notices == 1 and waiting(1) and waiting(2), "after a restart Home still says why the books wait")
-- A second account has its own message.
freshFern()
signIn(H.sign_in.auth_token)
clearNotices()
tap(1)
expire()
finish()
T.eq(#notices, 1, "the first account's refusal")
signIn("someone else")
openHome()
tap(2)
finish()
T.eq(#notices, 2, "the second account's refusal shows too, in the same run of Fern")
-- Nothing waits any more: nothing to say.
freshFern()
signIn(H.sign_in.auth_token)
clearNotices()
tap(1)
Q.view:dispose()
expire()
finish()
H.connected = false
-- The queue is emptied on Home before it says anything.
openHome()
Q.view:removeFromQueue(books[1].uuid, Q.state)
Q.view.refresh = nil
Q.view:refresh(false)
T.eq(#notices, 0, "an emptied queue has no message")
T.finish()
