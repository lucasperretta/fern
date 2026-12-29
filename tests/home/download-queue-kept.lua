-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- The kept queue of an expired sign-in (StorytellerHome.lua).
-- - The queue of a sign-in the server refused is kept without a trace on screen when the reader signs
--   out. It goes on, partials included, only when the server names the same account on the same server
--   for the next sign-in, and ends when it names another one. Unknown stays unknown. A crash at any
--   write of it loses no book and resumes no wrong partial.
-- - The first data of a download sent after the refusal takes it back, so a sign-out ends the queue
--   again. The refusal is flushed to storage, with one write, and stays flushed when Home shows its
--   message. A server that names no account is asked once for a connection or a catalog refresh, not
--   for each try.
-- The server, the workers, the files and the sleep timer are stand-ins (support/queue.lua, support/controller.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local files, sizes, workers, notices = H.files, H.sizes, H.workers, H.notices
local dir, sign_in, stored = H.dir, H.sign_in, H.settings
local MB, books, EXPIRED = Q.MB, Q.books, Q.EXPIRED
local startFern, openHome, freshFern, runTicks, poll, finish, clearNotices = Q.startFern, Q.openHome, Q.freshFern, Q.runTicks, Q.poll, Q.finish, Q.clearNotices
local tryDue, wifiConnects, sleepHeld, cut, expire = Q.tryDue, Q.wifiConnects, Q.sleepHeld, Q.cut, Q.expire
local wake, signIn, showHome, refusedQueue = Q.wake, Q.signIn, Q.showHome, Q.refusedQueue
local tap, badge, handle, failure, localPath, running, waiting, partial, partialFiles = Q.tap, Q.badge, Q.handle, Q.failure, Q.localPath, Q.running, Q.waiting, Q.partial, Q.partialFiles

local queue_file = dir .. "queue.json"
local ORIGINAL = { server_url = sign_in.server_url, auth_token = sign_in.auth_token }
local before
-- ── A kept queue ────────────────────────────────────────────────────────
local LATER = "/data/cache/storyteller-home/a9a100000001/queue.json"
local function record(path) return H.value(path or queue_file) end
local function numbers(path)
    local list = {}
    for _, item in ipairs((record(path) or {}).books or {}) do list[#list + 1] = tostring(tonumber(item.uuid:sub(1, 8), 16)) end
    return table.concat(list, ",")
end
local function laterPartial(n, key) return "/Books/.storyteller-" .. books[n].uuid .. "-" .. (key or "a9a100000001") .. ".part" end
-- The catalog request and the question who signed in are workers too.
local function finishAll()
    for _ = 1, 40 do
        local ran = false
        for pid = 1, #workers do
            if not workers[pid].ended then ran = true; finish(pid) end
        end
        if not ran then return end
    end
    error("the workers never end")
end
-- Nothing of the earlier queue on screen: no badge, no sheet, no place, no message.
local function nothingShown(label)
    for n = 1, 4 do
        T.check(badge(n) == nil and handle(n) == nil and failure(n) == nil, label .. ": book " .. n .. " looks untouched")
    end
    T.eq(#notices, 0, label .. ": no message")
end
H.wifi_requests = 0

-- The fingerprint is saved while the sign-in works, from the download's own worker.
freshFern()
Q.accounts, Q.identity_asked = { [ORIGINAL.auth_token] = "reader-A" }, {}
signIn(ORIGINAL.auth_token)
before = #workers
tap(1); tap(2)
T.eq(#Q.identity_asked, 0, "a tap waits for no question")
workers[#workers].task()
poll()
T.check(record().account == "reader-A" and record().refused == false, "the queue's file gets the account's fingerprint while the first book downloads")
T.eq(#workers, before + 1, "without another worker")
workers[#workers].ended = true
poll()
finish()
T.eq(#Q.identity_asked, 1, "the server is asked once for a sign-in")
-- Sign out in the file browser has no Home controller to end the queue.
-- A successful catalog reply can be waiting for its poll at that point.
refusedQueue("reader-A", 1, 2)
Q.view.refresh = nil
Q.view:refresh(true)
local catalog = workers[Q.state.catalog_job.pid]
catalog.task()
catalog.ended = true
assert(H.value(catalog.output).books)
Q.view:dispose()
signIn(nil)
poll()
openHome()
Q.view:useCurrentAccount()
T.check(numbers() == "1,2" and record().refused and partialFiles(1) == 2,
    "a late catalog success after Sign out preserves the kept queue and checkpoint")

-- What the file holds.
refusedQueue("reader-A", 1, 2, 3)
T.check(record().account == "reader-A" and record().refused == true, "a refusal is saved with the queue")
for field in pairs(record()) do
    T.check(field == "books" or field == "account" or field == "refused" or field == "notice", "no other field: " .. field)
end
for _, item in ipairs(record().books) do
    for field in pairs(item) do T.check(field == "uuid" or field == "folder" or field == "book", "nor in a book: " .. field) end
end

-- The same account signs in again.
local function signOutHere()
    signIn(nil)
    Q.view:useCurrentAccount()
    Q.state = Q.view.state
    clearNotices()
end
-- The new sign-in has its own Home; books' records come with its catalog.
local function signInAgain(token)
    signIn(token)
    Q.answers = {}
    openHome()
    Q.view.refresh = nil
end
-- The file browser has no Home controller when a retry result is waiting for its poll.
for _, outcome in ipairs{ "failure", "completed", "completion without a reply" } do
    refusedQueue("reader-A", 1, 2)
    Q.answers[books[1].uuid] = outcome == "failure" and { "fixture terminal failure", "error" } or nil
    tap(3) -- also retries the first book
    local old = Q.state
    local retry = workers[assert(handle(1).pid)]
    assert(running(1) and not retry.ended)
    retry.task()
    assert(H.value(retry.output))
    if outcome == "completion without a reply" then files[retry.output] = nil end
    retry.ended = true
    Q.view:dispose()
    signIn(nil)
    poll()
    if outcome == "failure" then
        T.eq(numbers(), "1,2,3", "a late failure leaves every book in the kept queue")
        T.check(partialFiles(1) == 2 and sizes[partial(1)] == MB, "the checkpoint and partial stay")
    else
        local record = old.downloads[books[1].uuid]
        T.check(record and files[record.path] == "EPUB" and H.sidecars[record.path].storyteller_book_uuid == books[1].uuid,
            outcome .. " is recorded and linked after sign-out")
        T.eq(numbers(), "2,3", "only the finished book leaves the kept queue")
    end
    Q.accounts["a9a100000001"] = "reader-A"
    signInAgain("a9a100000001")
    Q.found = {}
    Q.view:refresh(false)
    finishAll()
    T.check(files["/Books/Book 1.epub"] == "EPUB" and localPath(2) and localPath(3),
        outcome .. ": all three books are available")
    T.eq(#Q.found, outcome == "failure" and 3 or 2, "finished books need no second download")
    if outcome == "failure" then T.eq(Q.found[1], MB, "the first book resumes at the same checkpoint") end
end

refusedQueue("reader-A", 1, 2, 3)
H.logged = {}
signOutHere()
T.check(numbers() == "1,2,3" and partialFiles(1) == 2, "after Logout the refused queue stays on storage")
before = #workers
wifiConnects()
T.eq(#workers, before, "signed out, nothing is asked")
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
nothingShown("signed in again, not yet verified")
T.check(not sleepHeld(), "and nothing holds off sleep")
Q.view:refresh(false)
nothingShown("while the server is asked")
local log_text = table.concat(H.logged, "\n")
T.check(not log_text:find("queue", 1, true) and not log_text:find("kept", 1, true), "the log tells nothing either")
finishAll()
T.check(localPath(1) and localPath(2) and localPath(3), "verified: every book arrives")
T.eq(Q.found[#Q.found - 2], MB, "the first one from its checkpoint")
T.check(files[queue_file] == nil and files[LATER] == nil and partialFiles(1, 2, 3) == 0, "nothing of either queue is left")
T.check(not files[laterPartial(1)] and not files[laterPartial(1) .. ".resume"], "nor of the partials")
T.eq(#notices, 0, "no message on the way")

-- Verified, and shown as waiting; then an explicit Logout ends it at once.
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
Q.answers[books[1].uuid] = cut(MB)
Q.view:refresh(false)
finish() -- the catalog
nothingShown("signed in again, the catalog is here, not yet verified")
finish() -- who signed in
T.check(numbers(LATER) == "1,2" and running(1) and waiting(2) and badge(2) == true, "the books are back in the new sign-in's queue")
T.check(record(LATER).account == "reader-A" and record(LATER).refused == false, "with its fingerprint")
T.check(files[laterPartial(1)] and sizes[laterPartial(1)] == MB and files[laterPartial(1) .. ".resume"]
    and not files[queue_file] and partialFiles(1) == 0, "the partial and its checkpoint took the new name")
signIn(nil)
Q.view:useCurrentAccount()
T.check(files[LATER] == nil and not files[laterPartial(1)] and not files[laterPartial(1) .. ".resume"],
    "a Logout before any refusal ends the queue at once")

-- Another account on the same server, and the same name on another server: other
-- fingerprints (Transport.identity).
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"] = "reader-B"
signInAgain("a9a100000001")
before = #Q.served
wifiConnects()
finishAll()
T.check(files[queue_file] == nil and partialFiles(1, 2) == 0, "another account: the earlier queue ends with its partials")
T.check(#Q.served == before and files[LATER] == nil, "nothing of it is downloaded")
nothingShown("another account")

-- No answer: offline, a server that names no account.
refusedQueue("reader-A", 1, 2)
signOutHere()
H.connected = false
before = #workers
signIn("a9a100000001")
Q.view:useCurrentAccount()
signInAgain("a9a100000001")
Q.view:refresh(false)
wake()
T.eq(#workers, before, "offline nothing is asked")
nothingShown("offline")
Q.accounts["a9a100000001"] = nil
wifiConnects()
finishAll()
T.check(numbers() == "1,2" and partialFiles(1) == 2 and files[LATER] == nil, "no usable answer: the queue stays on storage")
nothingShown("no usable answer")
local asked = #Q.identity_asked
for _ = 1, 3 do
    wake()
    finishAll()
end
T.eq(#Q.identity_asked, asked, "and the server is not asked over and over")
Q.home.stopWorkers()
startFern()
signInAgain("a9a100000001")
runTicks()
finishAll()
nothingShown("still unknown after a restart")
-- Known at last.
Q.accounts["a9a100000001"] = "reader-A"
wifiConnects()
finishAll()
T.check(localPath(1) and localPath(2) and files[queue_file] == nil, "a later answer brings it back")

-- A queue saved without a fingerprint: by an earlier version, or never named.
for _, case in ipairs({ "an earlier version's queue", "a queue the server never named" }) do
    refusedQueue(nil, 1, 2)
    if case == "an earlier version's queue" then
        files[queue_file] = H.json({ books = record().books })
        startFern()
    else
        signOutHere()
    end
    Q.accounts["a9a100000001"] = "reader-A"
    signInAgain("a9a100000001")
    clearNotices()
    runTicks()
    Q.view:refresh(false)
    wifiConnects()
    finishAll()
    T.check(numbers() == "1,2" and partialFiles(1) == 2 and files[LATER] == nil, case .. " stays on storage")
    nothingShown(case)
    -- The new sign-in's own download makes its account known: still no proof.
    tap(3)
    finishAll()
    T.check(localPath(3) and record(LATER) == nil and numbers() == "1,2", case .. " stays there once the account is known")
    nothingShown(case .. ", the account known")
end
-- An earlier version's queue of the sign-in that still works gets its fingerprint.
freshFern()
files[queue_file] = H.json({ books = { { uuid = books[1].uuid, folder = "/Books", book = books[1] },
    { uuid = books[2].uuid, folder = "/Books", book = books[2] } } })
signIn(ORIGINAL.auth_token)
Q.accounts = { [ORIGINAL.auth_token] = "reader-A" }
startFern()
openHome()
runTicks()
finish()
T.check(numbers() == "2" and record().account == "reader-A", "an update of Fern takes over the queue of a working sign-in")

-- An answer that comes after a second sign-in counts for its own sign-in only.
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"], Q.accounts["a9a100000002"] = "reader-A", "reader-B"
signInAgain("a9a100000001")
Q.view.refresh = function() end -- the catalog is not asked here
wifiConnects()
local late = #workers
signIn("a9a100000002")
openHome()
Q.view.refresh = function() end
T.check(late == #workers and #Q.identity_asked == 1, "one question is on its way")
finish(late)
T.eq(Q.identity_asked[2], "a9a100000001", "it was about the earlier sign-in")
nothingShown("a late answer about the earlier sign-in")
T.check(numbers() == "1,2" and files[LATER] == nil, "and nothing is taken over")
wifiConnects()
finishAll()
T.check(files[queue_file] == nil and partialFiles(1, 2) == 0, "the second sign-in's own answer decides")

-- The catalog's refusal counts as well, with a book still downloading.
freshFern()
signIn(ORIGINAL.auth_token)
Q.accounts = { [ORIGINAL.auth_token] = "reader-A", ["a9a100000001"] = "reader-A" }
clearNotices()
tap(1); tap(2)
files[partial(1)], files[partial(1) .. ".resume"], sizes[partial(1)] = "part", "checkpoint", 2 * MB
workers[#workers].task = function() end
files[workers[#workers].output .. ".progress"] = H.json({ label = "20%", account = "reader-A" })
poll()
download = #workers
Q.view.refresh = nil
Q.catalog_failure = { "Storyteller rejected the saved sign-in.", "login" }
Q.view:refresh(true)
finish(#workers)
Q.catalog_failure = nil
T.check(running(1) and record().refused == true, "the running download goes on")
signOutHere()
T.check(workers[download].ended and numbers() == "1,2" and partialFiles(1) == 2, "Logout stops it and keeps the queue")
signInAgain("a9a100000001")
Q.view:refresh(false)
finishAll()
T.check(localPath(1) and localPath(2) and Q.found[#Q.found - 1] == 2 * MB, "and the same account goes on from there")
-- Accepted again after a refusal: a later Logout is one like any other.
refusedQueue("reader-A", 1, 2)
Q.view.refresh = nil
H.connected = true
Q.view:refresh(true)
workers[#workers].task()
workers[#workers].ended = true
poll()
T.check(record().refused == false and record().notice == nil, "the server accepted the sign-in again")
signOutHere()
T.check(files[queue_file] == nil and partialFiles(1, 2) == 0, "so Logout ends the queue")

-- Logout in a book, before Home knows: after the refusal it is kept, by a wake
-- and by Fern closing too.
for _, moment in ipairs({ "a wake", "Fern closing" }) do
    refusedQueue("reader-A", 1, 2)
    Q.view:dispose()
    signIn(nil)
    if moment == "a wake" then wake() else Q.home.stopWorkers() end
    T.check(numbers() == "1,2" and partialFiles(1) == 2, moment .. " after Logout in a book keeps a refused queue")
end
-- Fern was restarted without Wi-Fi in between: it still knows of the refusal.
refusedQueue("reader-A", 1, 2)
H.connected = false
startFern()
openHome()
runTicks()
signOutHere()
T.check(numbers() == "1,2" and partialFiles(1) == 2, "Logout after a restart keeps a refused queue too")
-- Logout before a refusal, then a crash: the queue ends at the next start.
freshFern()
signIn(ORIGINAL.auth_token)
Q.accounts = { [ORIGINAL.auth_token] = "reader-A", ["a9a100000001"] = "reader-A" }
tap(1); tap(2)
Q.answers[books[1].uuid] = cut(MB)
finish()
T.check(record().refused == false and partialFiles(1) == 2, "a queue that was never refused")
signIn(nil)
startFern()
runTicks()
T.check(files[queue_file] == nil and partialFiles(1, 2) == 0, "Logout and a crash: it ends when Fern opens")

-- ── The refusal is taken back by a download that receives data ──────────
-- One passing 401 for the catalog alone. The running download was sent before it.
local function catalogRefused()
    Q.view.refresh = nil
    Q.catalog_failure = { "Storyteller rejected the saved sign-in.", "login" }
    Q.view:refresh(true)
    finish()
    Q.catalog_failure = nil
end
-- The transfer's data arrives, Home looks at it, then the test does its part and
-- the worker goes no further.
local function whileReceiving(pid, act)
    Q.on_data = function()
        Q.on_data = nil
        poll()
        act()
        error("the worker ends here")
    end
    workers[pid].task()
    Q.on_data = nil
end
freshFern()
signIn(ORIGINAL.auth_token)
Q.accounts = { [ORIGINAL.auth_token] = "reader-A" }
tap(1); tap(2)
download = #workers
catalogRefused()
T.check(record().refused == true, "a refusal of the catalog alone is noted")
Q.on_data = poll
finish(download)
Q.on_data = nil
T.check(localPath(1) and record().refused == true, "data of a download sent before the refusal takes nothing back")
T.check(running(2), "the next download is sent after it")
whileReceiving(#workers, function()
    T.check(record().refused == false, "and its first data shows that the sign-in works")
    signOutHere()
    T.check(files[queue_file] == nil and partialFiles(1, 2) == 0, "so Logout ends the queue at once, while the download runs")
end)
-- The queue had stopped, and a tap asks once more. The connection breaks before
-- Home looked: the result tells it too.
refusedQueue("reader-A", 1, 2)
tap(3)
Q.answers = { [books[1].uuid] = cut(MB) }
finish()
T.check(waiting(1) and record().refused == false and record().notice == nil, "a transfer that broke off had been accepted as well")
signOutHere()
T.check(files[queue_file] == nil and partialFiles(1, 2, 3) == 0, "Logout ends that queue too")
-- Refused once more after the download was sent: the later refusal counts.
refusedQueue("reader-A", 1, 2)
tap(3)
download = #workers
catalogRefused()
Q.answers = {}
whileReceiving(download, function()
    T.check(record().refused == true, "data of a download sent before the latest refusal takes nothing back")
    signOutHere()
    T.check(numbers() == "1,2,3", "and Logout keeps the queue")
end)

-- ── A server that names no account holds up no download ─────────────────
freshFern()
signIn(ORIGINAL.auth_token)
Q.accounts, Q.identity_asked = {}, {}
Q.view.refresh = nil
tap(1); tap(2)
Q.answers[books[1].uuid] = cut(MB)
finish()
T.eq(#Q.identity_asked, 1, "the first download asks for the account")
for _ = 1, 3 do tryDue(); finish() end
T.check(#Q.served >= 4 and #Q.identity_asked == 1, "its tries don't ask again")
Q.answers = {}
tryDue()
finishAll()
T.check(localPath(1) and localPath(2) and #Q.identity_asked == 1, "nor does the next book")
Q.view:refresh(true)
finishAll()
tap(3); tap(4)
finishAll()
T.check(localPath(3) and localPath(4), "two books more")
T.eq(#Q.identity_asked, 2, "one of them asks again after a catalog refresh")
Q.view.refresh = function() end
wifiConnects()
tap(5); tap(6)
finishAll()
T.check(localPath(5) and localPath(6), "and two on the next connection")
T.eq(#Q.identity_asked, 3, "again one asks")

-- ── The refusal stays flushed to storage ────────────────────────────────
local function refuseNow(on_home)
    freshFern()
    signIn(ORIGINAL.auth_token)
    Q.accounts = { [ORIGINAL.auth_token] = "reader-A" }
    clearNotices()
    tap(1); tap(2)
    Q.answers[books[1].uuid] = cut(MB)
    finish()
    if not on_home then Q.view:dispose() end
    expire()
    tryDue()
    writes = H.cache_writes
    finish()
end
refuseNow(true)
T.check(#notices == 1 and record().refused == true and record().notice == nil, "a refusal on Home shows its message")
T.check(H.cache_writes == writes + 1 and H.flushed[queue_file], "with one write of the queue, flushed")
refuseNow(false)
T.check(record().notice == EXPIRED and H.cache_writes == writes + 1 and H.flushed[queue_file], "in a book: one write too, with the message")
H.connected = false
showHome()
T.check(#notices == 1 and record().notice == nil and record().refused == true, "Home shows it later")
T.check(H.cache_writes == writes + 2 and H.flushed[queue_file], "and that write is flushed as well")
Q.view:removeFromQueue(books[2].uuid, Q.state)
T.check(numbers() == "1" and not H.flushed[queue_file], "a later change of the queue is an ordinary save, nothing waits for it")
signOutHere()
T.check(numbers() == "1" and record().refused == true and H.flushed[queue_file], "but the queue is flushed when Logout keeps it")

-- An empty queue leaves nothing behind.
refusedQueue("reader-A", 1)
Q.view:removeFromQueue(books[1].uuid, Q.state)
signOutHere()
T.eq(files[queue_file], nil, "an emptied queue: nothing is kept")
before = #Q.identity_asked
signInAgain("a9a100000001")
Q.view:refresh(false)
finishAll()
T.eq(#Q.identity_asked, before + 1, "the new sign-in is checked once even with an empty queue")
T.check(not Q.running(1) and not Q.localPath(1), "the check cannot restore a book removed from the queue")

-- A book the new sign-in already has in its queue, or has on the Kobo.
refusedQueue("reader-A", 1, 2, 3)
files["/Books/Book 3.epub"] = "EPUB"
files[dir .. "downloads.json"] = H.json({ [books[3].uuid] = { path = "/Books/Book 3.epub", book = books[3] } })
signOutHere()
signInAgain("a9a100000001")
Q.view:useCurrentAccount()
tap(2)
Q.accounts["a9a100000001"] = "reader-A"
finishAll()
T.check(localPath(1) and localPath(2), "the queue goes on around a book tapped meanwhile")
T.eq(files["/Books/Book 3.epub"], "EPUB", "a book on the Kobo is not downloaded again or touched")
T.check(not files["/Books/Book 2 (00000002-1).epub"] and not files["/Books/Book 3 (00000003-1).epub"], "no book arrives twice")

-- Logout stopped a worker that had just moved the finished file to its place.
refusedQueue("reader-A", 1, 2)
files["/Books/Book 1.epub"] = "EPUB"
files["/data/cache/storyteller-home/finished-" .. books[1].uuid .. ".json"] =
    H.json({ path = "/Books/Book 1.epub", size = 4, modified = 1000 })
signOutHere()
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
Q.served = {}
Q.view:refresh(false)
finishAll()
T.check(localPath(1) == "/Books/Book 1.epub" and files["/Books/Book 1.epub"] == "EPUB" and localPath(2),
    "a finished book is recorded as it is")
T.check(#Q.served == 1 and Q.served[1] == "Book 2" and partialFiles(1) == 0, "and not downloaded again")

-- The address was changed and changed back: the sign-in is the same one.
refusedQueue("reader-A", 1, 2)
signIn("someone else")
Q.view:useCurrentAccount()
T.check(numbers() == "1,2", "kept while the address differs")
stored.storyteller_sync = ORIGINAL
Q.answers = {}
openHome()
T.check(waiting(1) and waiting(2) and partialFiles(1) == 2, "back at once with the very same sign-in")
Q.found = {}
wifiConnects()
finishAll()
T.check(localPath(1) and localPath(2) and files[queue_file] == nil, "to its end")
T.eq(Q.found[1], MB, "from the first book's checkpoint")
-- The same with a restart in between.
refusedQueue("reader-A", 1, 2)
signIn("someone else")
clearNotices()
startFern()
openHome()
runTicks()
nothingShown("another address after a restart")
stored.storyteller_sync = ORIGINAL
Q.answers, Q.found = {}, {}
openHome()
wifiConnects()
finishAll()
T.check(localPath(1) and localPath(2) and Q.found[1] == MB, "changed back after a restart, it goes on from the checkpoint")

-- Storage refuses the new queue: nothing is taken over yet, nothing is lost.
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
Q.view:refresh(false)
finish()
H.broken = "write"
finish()
T.check(numbers() == "1,2" and partialFiles(1) == 2 and files[LATER] == nil, "a full disk: the earlier queue stays whole")
nothingShown("a full disk")
H.broken = nil
wifiConnects()
finishAll()
T.check(localPath(1) and localPath(2) and files[queue_file] == nil, "and is taken over at the next safe point")
-- The old file can't be removed: a book canceled since doesn't come back.
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
Q.view:refresh(false)
finish()
H.broken = "remove"
finish()
T.check(numbers() == "1,2" and numbers(LATER) == "1,2", "the old file could not be removed")
T.check(Q.view:removeFromQueue(books[2].uuid, Q.state), "a book is taken out of the new queue")
wake()
T.check(not handle(2) and numbers(LATER) == "1", "it does not come back at the next safe point")
H.broken = nil
Q.home.stopWorkers()
T.eq(files[queue_file], nil, "and the old file goes as Fern closes")
startFern()
openHome()
runTicks()
T.check(handle(1) and not handle(2), "so it does not come back later")

-- A crash before the old file went, then a start without Wi-Fi: the fingerprint
-- in the new queue is enough to finish.
refusedQueue("reader-A", 1, 2)
signOutHere()
Q.accounts["a9a100000001"] = "reader-A"
signInAgain("a9a100000001")
Q.view:refresh(false)
finish()
H.broken = "remove"
finish()
H.broken, H.connected = nil, false
startFern()
runTicks()
T.check(files[queue_file] == nil and numbers(LATER) == "1,2", "a crash before the old file went: the next start removes it, also offline")

-- ── A crash at each write ───────────────────────────────────────────────
-- From the refusal to the end, storage takes one more change each round, then none.
-- Whatever the crash leaves, the next start with the same sign-in brings every book.
local function crashRounds(label, prepare, step, verify)
    for round = 0, 60 do
        prepare()
        H.writes_left = round
        pcall(step)
        local crashed = H.writes_left < 0
        H.writes_left = nil
        verify(label .. ", crash at change " .. round .. ": ")
        if not crashed then
            T.check(round > 2, label .. ": the rounds reached its writes (" .. round .. ")")
            return
        end
    end
    error("no end of the crash rounds")
end
local function sameAccountEnds(message)
    startFern()
    Q.accounts["a9a100000001"] = "reader-A"
    signInAgain("a9a100000001")
    runTicks()
    wifiConnects()
    finishAll()
    T.check(localPath(1) and localPath(2), message .. "both books arrive")
    T.check(files["/Books/Book 1.epub"] == "EPUB" and files["/Books/Book 2.epub"] == "EPUB", message .. "whole")
    T.check(not files["/Books/Book 1 (00000001-1).epub"], message .. "and once")
    T.check(files[queue_file] == nil and files[LATER] == nil, message .. "no queue is left")
    T.check(partialFiles(1, 2) == 0 and not files[laterPartial(1)] and not files[laterPartial(1) .. ".resume"],
        message .. "no partial is left")
end
-- The crash comes before the reader can sign out: the refused sign-in is still there.
crashRounds("the refusal", function()
    refusedQueue("reader-A", 1, 2)
    Q.view:downloadNext(books[2].uuid, Q.state) -- asks once more
end, finish, function(message)
    startFern()
    openHome()
    runTicks()
    T.check(handle(1) and handle(2), message .. "both books still wait")
    finish()
    T.check(record().refused == true, message .. "the next refusal is saved")
    signOutHere()
    sameAccountEnds(message)
end)
local writes
refusedQueue("reader-A", 1, 2)
writes = H.cache_writes
signOutHere()
T.eq(H.cache_writes, writes, "signing out itself has nothing to write")
crashRounds("taking over", function()
    refusedQueue("reader-A", 1, 2)
    signOutHere()
    Q.accounts["a9a100000001"] = "reader-A"
    signInAgain("a9a100000001")
    Q.found = {}
    Q.view.refresh = function() end
    wifiConnects()
    -- The question's answer is written before the crash.
    workers[#workers].task()
    workers[#workers].ended = true
end, poll, function(message)
    T.check(files[queue_file] ~= nil or files[LATER] ~= nil, message .. "the queue is on storage")
    local whole = files[partial(1)] and files[partial(1) .. ".resume"]
        or files[laterPartial(1)] and files[laterPartial(1) .. ".resume"]
        or files[partial(1)] and files[laterPartial(1) .. ".resume"]
    T.check(whole, message .. "the partial and its checkpoint are")
    sameAccountEnds(message)
    T.eq(Q.found[1], MB, message .. "the first book goes on from its checkpoint")
end)
crashRounds("another account", function()
    refusedQueue("reader-A", 1, 2)
    signOutHere()
    Q.accounts["a9a100000001"] = "reader-B"
    signInAgain("a9a100000001")
    Q.view.refresh = function() end
    wifiConnects()
    workers[#workers].task()
    workers[#workers].ended = true
end, poll, function(message)
    startFern()
    signInAgain("a9a100000001")
    runTicks()
    finishAll()
    T.check(files[queue_file] == nil and partialFiles(1, 2) == 0 and files[LATER] == nil, message .. "the queue ends all the same")
    nothingShown(message)
end)
T.eq(H.wifi_requests, 0, "Wi-Fi was never turned on or asked for")
T.finish()
