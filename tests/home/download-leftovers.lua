-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- The hidden partials of downloads that nothing can go on from (StorytellerHome.lua).
-- - A failed download leaves the queue and keeps its partial for the next tap. The partial goes once no tap can go
--   on from it: after another sign-in or a sign-out, when the book is on the Kobo or gone from the server, and when
--   a crash took its checkpoint. So do the partials an earlier version left, in Home and where downloads went before.
-- - What a download can go on from stays: a partial of the queue, of a kept queue, and one of the current sign-in
--   with a checkpoint. So does every other file.
-- - The folders are read once for a sign-in and after a catalog refresh, never as Fern closes.
-- The server, the workers and the files are stand-ins (support/queue.lua, support/controller.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local lfs = require("libs/libkoreader-lfs")
local files = H.files
local MB, books = Q.MB, Q.books
local startFern, openHome, freshFern, runTicks, finish = Q.startFern, Q.openHome, Q.freshFern, Q.runTicks, Q.finish
local tap, handle, running, waiting, partial, partialFiles = Q.tap, Q.handle, Q.running, Q.waiting, Q.partial, Q.partialFiles

local REFUSED = { "This book is missing in Storyteller.", "error", bytes = MB }
-- The folders Fern listed, but not its own cache.
local listed, list = {}, lfs.dir
function lfs.dir(folder)
    if folder:sub(1, 6) ~= "/data/" then listed[#listed + 1] = folder end
    return list(folder)
end

local function partialOf(n, key, folder)
    return (folder or "/Books") .. "/.storyteller-" .. books[n].uuid .. "-" .. key .. ".part"
end
local function leave(path, checkpoint)
    files[path] = "part of a book"
    files[path .. ".resume"] = checkpoint ~= false and "checkpoint" or nil
end
local function restart()
    startFern()
    openHome()
    runTicks()
end
-- Book 1 failed for good, with a partial and its checkpoint: it is not in the queue.
local function failed()
    freshFern()
    tap(1)
    Q.answers[books[1].uuid] = REFUSED
    finish()
    T.check(handle(1) == nil and partialFiles(1) == 2, "a failed book leaves the queue and keeps its partial and checkpoint")
end
local function refreshCatalog()
    Q.view.refresh = nil
    Q.view:refresh(false)
    finish()
end

-- ── What a tap goes on from ─────────────────────────────────────────────
failed()
restart()
refreshCatalog()
T.eq(partialFiles(1), 2, "after a restart and a catalog refresh the failed book's partial is still there")
Q.answers = {}
tap(1)
finish()
T.eq(Q.found[#Q.found], MB, "and a tap goes on from it")
T.eq(partialFiles(1), 0, "nothing is left of it once the book is on the Kobo")

-- ── Another sign-in, or none ────────────────────────────────────────────
failed()
Q.signIn("a9a100000001")
Q.view:useCurrentAccount()
T.eq(partialFiles(1), 0, "a new sign-in: the partial of the earlier one goes without a tap on its book")

failed()
Q.signIn(nil)
Q.view:useCurrentAccount()
T.eq(partialFiles(1), 0, "signed out on Home: it goes too")

failed()
Q.signIn(nil) -- in a book, with nothing in the queue; then Fern closes
listed = {}
Q.home.stopWorkers()
T.eq(#listed, 0, "Fern closes without reading a folder")
restart()
T.eq(partialFiles(1), 0, "signed out in a book: it goes when Fern opens")

-- ── An update, a power cut ──────────────────────────────────────────────
-- An earlier version left these: its queue-less downloads were cut and never tapped again.
freshFern()
leave(partialOf(3, "0123456789ab"))
leave(partialOf(4, "0123456789ab"), false)
files[partialOf(5, "0123456789ab") .. ".resume.tmp"] = "a checkpoint being written"
leave(partial(6), false) -- this sign-in's, but its checkpoint never reached the storage
leave(partial(7))
files[partial(7) .. ".resume"] = "" -- or as an empty file
files["/Books/A book.epub"], files["/Books/.hidden"] = "book", "the reader's"
local near = { ".storyteller-notes.part", ".storyteller-cafe-draft.part", ".storyteller-cafe-0123456789ab.part" }
for _, key in ipairs({ "my copy", "0123456789a", "0123456789abc", "0123456789AB", "0123456789ag" }) do
    near[#near + 1] = ".storyteller-" .. books[8].uuid .. "-" .. key .. ".part"
end
for _, uuid in ipairs({ books[8].uuid:sub(2), "0" .. books[8].uuid, books[8].uuid:gsub("-", "0"), (books[8].uuid:gsub("^0", "g")) }) do
    near[#near + 1] = ".storyteller-" .. uuid .. "-0123456789ab.part"
end
near[#near + 1] = " .storyteller-" .. books[8].uuid .. "-0123456789ab.part"
for _, name in ipairs(near) do leave("/Books/" .. name) end
files[partialOf(8, "0123456789ab") .. ".epub"] = "the reader's"
leave(partial(9))
restart()
for name, path in pairs({ ["with a checkpoint"] = partialOf(3, "0123456789ab"), ["without one"] = partialOf(4, "0123456789ab"),
        ["this sign-in's without a checkpoint"] = partial(6), ["with an empty checkpoint"] = partial(7) }) do
    T.check(not files[path] and not files[path .. ".resume"], "an old partial goes when Fern opens: " .. name)
end
T.check(not files[partialOf(5, "0123456789ab") .. ".resume.tmp"], "and a checkpoint left alone")
T.check(files["/Books/A book.epub"] and files["/Books/.hidden"]
    and files[partialOf(8, "0123456789ab") .. ".epub"], "every other file stays")
for _, name in ipairs(near) do
    T.check(files["/Books/" .. name] and files["/Books/" .. name .. ".resume"], "a name that is only near stays: " .. name)
end
T.eq(partialFiles(9), 2, "and this sign-in's partial with its checkpoint")

-- ── The book is on the Kobo, or gone from the server ────────────────────
failed()
files["/Books/Copied.epub"] = "book"
Q.view.local_books = { [books[1].uuid] = "/Books/Copied.epub" }
refreshCatalog()
T.eq(partialFiles(1), 0, "a book that came to the Kobo another way needs no partial")

failed()
Q.view.local_books = { [books[1].uuid] = "/Books/Deleted.epub" }
refreshCatalog()
T.eq(partialFiles(1), 2, "a copy that is gone again counts for nothing")

failed()
local first = table.remove(books, 1)
refreshCatalog()
T.check(not files["/Books/.storyteller-" .. first.uuid .. "-5ec2e7000000.part"], "a book the server no longer has: its partial goes")
table.insert(books, 1, first)

failed()
local normalize = H.model.normalize
H.model.normalize = function(raw) return { unpack(raw, 2) } end
refreshCatalog()
T.eq(partialFiles(1), 2, "a book the server has but Home can't offer now keeps it")
H.model.normalize = normalize

failed()
local all = {}
for n = #books, 1, -1 do all[n], books[n] = books[n], nil end
refreshCatalog()
for n, book in ipairs(all) do books[n] = book end
T.eq(partialFiles(1), 2, "an empty catalog proves nothing")

failed()
Q.catalog_failure = { "Storyteller network request failed.", "error" }
refreshCatalog()
Q.catalog_failure = nil
T.eq(partialFiles(1), 2, "nor does a refresh that failed")

-- ── The queue and a kept queue ──────────────────────────────────────────
freshFern()
tap(1); tap(2); tap(3)
Q.answers[books[1].uuid] = Q.cut(MB)
Q.wifiDrops()
finish()
leave(partial(2), false)
H.home_folder = "/Books/" -- the setting may end in a slash
restart()
T.check(waiting(1) and waiting(2) and partialFiles(1) == 2 and partialFiles(2) == 1, "the queue's partials stay, with a checkpoint or without")
H.home_folder = "/Books"
Q.answers = {}
Q.wifiConnects()
T.check(running(1), "the first book downloads")
files[partial(1)], files[partial(1) .. ".resume"] = "bytes", nil
Q.view.refresh = nil
Q.view:refresh(false)
finish()
T.check(running(1) and files[partial(1)], "a running download keeps its partial")

for _, account in ipairs({ "reader-A", false }) do
    local what = account and "a kept queue" or "a kept queue whose account nobody named"
    Q.refusedQueue(account or nil, 1, 2)
    T.eq(partialFiles(1), 2, what .. ": the first book has a partial")
    Q.signIn(nil)
    Q.view:useCurrentAccount()
    T.eq(partialFiles(1), 2, what .. " keeps it after Logout")
    restart()
    T.eq(partialFiles(1), 2, "and after a restart")
    Q.signIn("a9a100000001")
    restart()
    T.eq(partialFiles(1), 2, "and after another sign-in that the server has not named yet")
end

-- A queue file that names it is enough, also one Fern had not seen yet.
failed()
leave(partialOf(2, "0123456789ab"))
files["/data/cache/storyteller-home/0123456789ab/queue.json"] = H.json({ books = { { uuid = books[2].uuid, folder = "/Books", book = books[2] } } })
Q.signIn(nil)
Q.view:useCurrentAccount()
T.check(partialFiles(1) == 0 and files[partialOf(2, "0123456789ab")], "what a queue file on storage names stays")

-- ── Storage that does not answer ────────────────────────────────────────
-- An earlier sign-in's queue file names book 2, and book 3's partial has that key too. Signed out, then Fern looks.
local cache, open = "/data/cache/storyteller-home/", nil
local its_queue = cache .. "0123456789ab/queue.json"
local function lookWith(text)
    failed()
    leave(partialOf(2, "0123456789ab"))
    leave(partialOf(3, "0123456789ab"))
    files[its_queue] = text or H.json({ books = { { uuid = books[2].uuid, folder = "/Books", book = books[2] } } })
    H.logged = {}
    Q.signIn(nil)
    Q.view:useCurrentAccount()
end
local function bothStay(what)
    T.check(files[partialOf(2, "0123456789ab")] and files[partialOf(3, "0123456789ab")], what .. ": every partial of that sign-in stays")
end
open = H.open
for _, case in ipairs({ { "a queue file that can't be opened" },
        { "a queue file that can't be read", { read = function() return nil, "Input/output error", 5 end, close = function() return true end } } }) do
    function H.open(path, ...)
        if path == its_queue then return case[2], true end
        return open(path, ...)
    end
    lookWith()
    bothStay(case[1])
    T.eq(partialFiles(1), 0, case[1] .. ": another sign-in's leftover goes")
end
H.open = open
lookWith("half a queue")
T.check(not files[partialOf(2, "0123456789ab")] and not files[partialOf(3, "0123456789ab")], "a damaged queue file lets its partials go")

local attributes, listing = lfs.attributes, lfs.dir
local function cacheFolder(mode, errno)
    function lfs.dir(folder)
        if folder == cache then error("cannot open " .. folder) end
        return listing(folder)
    end
    function lfs.attributes(path, ...)
        if path == cache then return mode, mode == nil and "no answer" or nil, errno end
        return attributes(path, ...)
    end
end
for what, answer in pairs({ ["is there"] = { "directory" }, ["gives no answer"] = { nil, 5 } }) do
    cacheFolder(answer[1], answer[2])
    lookWith()
    bothStay("a cache folder that can't be listed and " .. what)
    T.eq(partialFiles(1), 2, "nothing at all is removed this time")
end
cacheFolder(nil, 2)
lookWith()
T.eq(partialFiles(1), 0, "a cache folder that is missing holds no queue: the leftovers go")
lfs.attributes, lfs.dir = attributes, listing

-- ── Other folders, and how often ────────────────────────────────────────
freshFern()
tap(2)
finish()
Q.chooser.path, H.home_folder = "/New", "/New" -- the reader chose another Home folder
leave(partialOf(3, "0123456789ab"))
leave(partialOf(3, "0123456789ab", "/New"))
leave(partialOf(3, "0123456789ab", "/Elsewhere"))
listed = {}
restart()
T.check(not files[partialOf(3, "0123456789ab", "/New")], "the Home folder is cleared")
T.check(not files[partialOf(3, "0123456789ab")], "and the one an earlier download went to")
T.check(files[partialOf(3, "0123456789ab", "/Elsewhere")], "a folder Fern knows nothing of is not read")
table.sort(listed)
T.eq(table.concat(listed, " "), "/Books /New", "each folder is read once")
listed = {}
Q.wake()
Q.wifiConnects()
Q.view:useCurrentAccount()
T.eq(#listed, 0, "and not again on a wake or a connection")
Q.chooser.path, H.home_folder = "/Books", "/Books"
T.finish()
