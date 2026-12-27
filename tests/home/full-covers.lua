-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- Home's full-size covers (StorytellerHome.lua, startFullCovers
-- and pruneFullCovers). The grid keeps its small covers; large screens use a
-- full-size copy, covers/full/<cover_hash>.<ext>, kept only for downloaded books.
-- - After the small covers, a refresh fetches the original (Transport.cover with
--   full) for each download whose file is on the Kobo, once per cover_hash, and
--   only on connected Wi-Fi.
-- - A finished download fetches its full-size copy.
-- - Books linked by their sidecar: FernStorytellerCover leaves a marker
--   (covers/full/<hash>.want with the book's path); Home fetches for it when
--   asked, when Wi-Fi connects and when a book opens, never offline.
-- - The refresh removes copies no download uses (file gone, cover_hash changed),
--   and nothing else in the folder.
-- - A cover that changed in Storyteller: the one before it stays, small, full-size
--   and as thumbnails, until the new small cover is here. Then it goes.
-- - Home leaves the marker itself when it lists a sidecar-linked book, one tick
--   later and once; a download needs none.
-- - Three failures in a row end a batch. A cover the server refused is left out
--   for an hour, then asked again after the others; Sync asks again at once,
--   also after the others, the one refused longest ago first. The same holds
--   for the small covers, so refused covers cannot keep the rest of the
--   catalog without its covers, however often the reader taps Sync.
-- - At most one cover worker runs at a time, small or full-size, for either
--   account; the one that had to wait starts when the other ends.
-- - A download that ends while the small covers are still being fetched, or
--   just as Wi-Fi drops, gets its copy when they finish or Wi-Fi connects.
-- The controller runs alone (support/controller.lua); the server is a stand-in.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local files, links, eq, check = H.files, H.links, T.eq, T.check
H.model.normalize = function(raw) return raw end -- the catalog below is written as Home keeps it

-- A worker does its work at once and has ended when it is next polled, unless hold() keeps it running until
-- release(). `requests` holds every cover asked for; `events` cover worker starts, clears of a cover staging
-- file, and scheduled tasks, in order. overlaps: cover workers started while another one was alive.
local requests, events, overlaps = {}, {}, 0
local held = {}
function H.fork(worker)
    local list, before = requests, #requests
    worker.task()
    worker.ended = true
    if #list > before then
        for _, other in ipairs(H.workers) do
            if other.covers and not other.reaped then overlaps = overlaps + 1 end
        end
        worker.covers = true
        events[#events + 1] = "start"
    end
end
function H.removing(path) if path:match("%.download$") then events[#events + 1] = "clear" end end
local function hold(job) H.workers[job.pid].ended, held[job.pid] = false, true end
local function release()
    for pid in pairs(held) do H.workers[pid].ended = true end
    held = {}
end
-- One round of the scheduled ticks and job polls; settle() goes on until none are left.
local function round()
    for _, task in ipairs(H.tasks) do
        local fn = task.fn
        task.fn = function() events[#events + 1] = "poll"; fn() end
    end
    H.run()
end
local function settle() while #H.tasks > 0 do round() end end

-- The server: every cover request is recorded; scripted answers by hash.
local answers, small_answers = {}, {}
local catalog_books
local drop_after_download = false
-- "aaaa…" is logged as "a", "0a0a…" as "0a".
local function label(cover_hash)
    return cover_hash:sub(1, 1) == cover_hash:sub(2, 2) and cover_hash:sub(1, 1) or cover_hash:sub(1, 2)
end
local Transport = {
    catalog = function() return catalog_books end,
    cover = function(_, book, _, partial, full)
        requests[#requests + 1] = (full and "full:" or "small:") .. label(book.cover_hash)
        local answer = (full and answers or small_answers)[book.cover_hash]
        if answer then return nil, answer.message, answer.failure end
        files[partial] = full and "FULL" or "SMALL"
        return true, { extension = "webp" }
    end,
    download = function(_, _, partial)
        files[partial] = "EPUB"
        if drop_after_download then H.connected = false end
        return true, "epub"
    end,
}
local Home = H.start(Transport)

-- ── The library ─────────────────────────────────────────────────────────
local function hash(letter) return string.rep(letter, 64) end
local small_dir, full_dir = H.dir .. "covers/", H.dir .. "covers/full/"
local function book(n, letter) return { uuid = "uuid-" .. n, title = "Book " .. n, cover_hash = hash(letter), file_size = 10 } end
local A, B, C = book(1, "a"), book(2, "b"), book(3, "c")
catalog_books = { A, B, C }
for _, letter in ipairs({ "a", "b", "c", "d", "e" }) do files[small_dir .. hash(letter) .. ".webp"] = "SMALL" end
files["/Books/one.epub"] = "EPUB"
files["/Books/four.epub"] = "EPUB"
local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local view = Home.new(chooser, function() return true end, function() end)
local state = assert(view.state, "signed in")
state.books = { A, B, C }
state.downloads = {
    ["uuid-1"] = { path = "/Books/one.epub", book = A },
    ["uuid-2"] = { path = "/Books/two.epub", book = B }, -- its file was deleted
    ["uuid-4"] = { path = "/Books/four.epub", book = book(4, "d") }, -- no longer in the catalog
}
-- Leftovers: a deleted book's copy, an older cover's copy, and files Home never wrote.
files[full_dir .. hash("b") .. ".webp"] = "FULL"
files[full_dir .. hash("9") .. ".jpg"] = "FULL"
files[full_dir .. "notes.txt"] = "keep"
files[full_dir .. hash("a"):sub(2) .. ".webp"] = "keep" -- not a cover_hash name

-- manual: the reader tapped Sync (the default here); false: Home refreshed by itself.
local function refresh(manual)
    requests = {}
    state.last_access = nil
    view:refresh(manual ~= false)
    settle()
end
local function only(kind)
    local kept = {}
    for _, request in ipairs(requests) do
        if request:sub(1, #kind) == kind then kept[#kept + 1] = request end
    end
    return table.concat(kept, " ")
end

-- ── A refresh: prune, then the full-size copies of downloaded books ─────
refresh()
eq(table.concat(requests, " "), "full:a full:d", "only downloads still on the Kobo get a full-size copy, after the small covers")
eq(files[full_dir .. hash("a") .. ".webp"], "FULL", "the copy is named by its cover_hash")
eq(files[full_dir .. hash("d") .. ".webp"], "FULL", "a download the catalog no longer lists keeps its record's cover")
eq(files[full_dir .. hash("b") .. ".webp"], nil, "a deleted book's copy is removed")
eq(files[full_dir .. hash("9") .. ".jpg"], nil, "a copy no download uses is removed")
eq(files[full_dir .. "notes.txt"], "keep", "other files are left alone")
eq(files[full_dir .. hash("a"):sub(2) .. ".webp"], "keep", "names that are not a cover_hash are left alone")
eq(files[small_dir .. hash("b") .. ".webp"], "SMALL", "the small covers are never removed")
eq(files[full_dir .. ".download"], nil, "no partial file is left")

refresh()
eq(#requests, 0, "a copy already saved is not fetched again")

-- ── A changed cover: the small cover first, then the new full-size copy ──
local A2 = book(1, "f")
catalog_books = { A2, B, C }
refresh()
eq(table.concat(requests, " "), "small:f full:f", "a changed cover gets its small cover, then its full-size copy")
eq(files[full_dir .. hash("a") .. ".webp"], nil, "the old cover's copy is removed once the new cover is here")
eq(files[full_dir .. hash("f") .. ".webp"], "FULL", "the new cover's copy is saved")

-- ── A changed cover while Wi-Fi drops, and the next Sync ────────────────
-- Nothing but the cover changed, of a downloaded book and of one that is only in Storyteller. Another book has
-- the same old cover as that one.
local lfs = require("libs/libkoreader-lfs")
local listdir, listings = lfs.dir, 0
function lfs.dir(path)
    if path:find("thumbs", 1, true) then listings = listings + 1 end
    return listdir(path)
end
local function thumb(letter) return small_dir .. "thumbs/" .. hash(letter) .. "-400x560.png" end
local twin = book(8, "c")
catalog_books = { A2, B, C, twin }
refresh()
for _, letter in ipairs({ "b", "c", "f" }) do files[thumb(letter)] = "THUMB" end
local A3, B3, C3 = book(1, "a0"), book(2, "b0"), book(3, "c0")
for _, one in ipairs({ A3, B3, C3 }) do one.cover_hash = one.cover_hash:sub(1, 64) end
local function lost() return { message = "Storyteller network request failed.", failure = "offline" } end
for _, one in ipairs({ A3, B3, C3 }) do small_answers[one.cover_hash] = lost() end
catalog_books = { A3, B3, C3, twin }
refresh()
eq(only("small:"), "small:a0 small:b0 small:c0", "all changed covers are asked for, on the screen or not")
for letter, what in pairs({ f = "a downloaded book", b = "a book on another page", c = "and one more" }) do
    eq(files[small_dir .. hash(letter) .. ".webp"], "SMALL", what .. ": the old cover stays while the new one is missing")
    eq(files[thumb(letter)], "THUMB", what .. ": with its thumbnail")
end
eq(files[full_dir .. hash("f") .. ".webp"], "FULL", "and the full-size copy")
eq(view:coverFor(state.books[1]), small_dir .. hash("f") .. ".webp", "Home shows the old cover meanwhile")
small_answers[A3.cover_hash], small_answers[B3.cover_hash], small_answers[C3.cover_hash] = nil, nil, nil
refresh(false)
eq(table.concat(requests, " "), "small:a0 small:b0 small:c0", "the next refresh finishes it")
eq(view:coverFor(state.books[1]), small_dir .. A3.cover_hash .. ".webp", "Home shows the new cover")
eq(files[full_dir .. A3.cover_hash .. ".webp"], "FULL", "and its full-size copy is here")
for _, path in ipairs({ small_dir .. hash("f") .. ".webp", small_dir .. hash("b") .. ".webp", thumb("f"), thumb("b"), full_dir .. hash("f") .. ".webp" }) do
    eq(files[path], nil, "the old cover is gone: " .. path)
end
eq(files[small_dir .. hash("c") .. ".webp"] .. files[thumb("c")], "SMALLTHUMB", "but not one that another book still has")
eq(state.downloads["uuid-1"].book.cover_hash, A3.cover_hash, "the download record has the new cover")
eq(H.value(H.dir .. "downloads.json")["uuid-1"].book.cover_hash, A3.cover_hash, "also the saved one")
for _, saved in ipairs(H.value(H.dir .. "catalog.json").books) do eq(saved.cached_cover, nil, "the saved catalog no longer names an old cover") end
listings = 0
local before = files[H.dir .. "catalog.json"]
refresh()
eq(#requests .. " " .. listings, "0 0", "unchanged covers: nothing is asked and no folder of thumbnails is read")
check(files[H.dir .. "catalog.json"] == before, "and the catalog is not written")
lfs.dir = listdir
-- Back to the covers before, for the rest of this test.
state.downloads["uuid-1"].book = A2
for _, name in ipairs({ "b", "f" }) do files[small_dir .. hash(name) .. ".webp"] = "SMALL" end
catalog_books = { A2, B, C }
refresh()

-- A cover that arrives is drawn on Home, and only when it is on the page.
local rebuilds, rebuild = 0, view.rebuild
function view:rebuild(...) rebuilds = rebuilds + 1; return rebuild(self, ...) end
local late = book(6, "7")
catalog_books = { A2, B, C, late }
view:watchCover(A2)
refresh()
eq(view:coverFor(late), small_dir .. hash("7") .. ".webp", "a new cover is saved")
eq(rebuilds, 1, "a new cover of a book on another page redraws nothing: only the catalog did")
late = book(6, "8")
catalog_books = { A2, B, C, late }
view:watchCover(late)
refresh()
eq(rebuilds, 3, "Home is drawn once more when a cover it waits for arrives")
H.os.remove(small_dir .. hash("7") .. ".webp")
H.os.remove(small_dir .. hash("8") .. ".webp")
view.rebuild = rebuild
catalog_books = { A2, B, C }
refresh()

-- ── No Wi-Fi, no request ────────────────────────────────────────────────
H.os.remove(full_dir .. hash("f") .. ".webp")
H.connected = false
refresh()
eq(#requests, 0, "nothing is fetched without a connection")
H.connected = true

-- ── Failures ────────────────────────────────────────────────────────────
-- Three network failures in a row end the batch; the next refresh tries again.
local extra = {}
for i, letter in ipairs({ "1", "2", "3", "4" }) do
    local b = book(10 + i, letter)
    extra[#extra + 1] = b
    files["/Books/extra" .. i .. ".epub"] = "EPUB"
    files[small_dir .. hash(letter) .. ".webp"] = "SMALL"
    state.downloads[b.uuid] = { path = "/Books/extra" .. i .. ".epub", book = b }
    answers[hash(letter)] = { message = "Storyteller network request failed.", failure = "offline" }
end
answers[hash("f")] = { message = "Storyteller network request failed.", failure = "offline" }
refresh()
eq(table.concat(requests, " "), "full:1 full:2 full:3", "three failures in a row end the batch")
answers[hash("1")] = { message = "Storyteller returned an invalid response body.", failure = "error" }
answers[hash("2")], answers[hash("3")], answers[hash("4")], answers[hash("f")] = nil, nil, nil, nil
refresh()
eq(table.concat(requests, " "), "full:1 full:2 full:3 full:4 full:f", "the next refresh tries again")
-- The server refused cover 1. It is left out for an hour, not for the session:
-- a server that was restarting answers again later.
refresh(false)
eq(#requests, 0, "a cover the server refused is not asked again right away")
H.now = H.now + 3599
refresh(false)
eq(#requests, 0, "nor just under an hour later")
H.now = H.now + 1
H.os.remove(full_dir .. hash("2") .. ".webp") -- another copy is missing too
refresh(false)
eq(table.concat(requests, " "), "full:2 full:1", "after an hour it is asked again, after the others")
refresh(false)
eq(#requests, 0, "refused again: left out for another hour")
-- Sync asks again at once.
answers[hash("1")] = nil
refresh()
eq(table.concat(requests, " "), "full:1", "Sync asks for a refused cover again at once")
eq(files[full_dir .. hash("1") .. ".webp"], "FULL", "and its copy is saved once the server answers")
-- A Sync that ends while a fetch still runs must not lose the fetch's result.
H.os.remove(full_dir .. hash("1") .. ".webp")
answers[hash("1")] = { message = "Storyteller returned HTTP 503.", failure = "error" }
requests = {}
package.loaded.storyteller_home_full_covers()
round() -- the tick: the fetch starts
check(state.full_covers_job, "the fetch runs")
if state.full_covers_job then hold(state.full_covers_job) end
state.last_access = nil
view:refresh(true)
round() -- the Sync ends while the fetch still runs
release()
settle()
check(state.full_covers_job == nil, "a fetch that ends after a Sync still finishes")
refresh(false)
eq(#requests, 0, "and its refusal is kept")
answers[hash("1")] = nil
refresh()

-- ── A finished download fetches its full-size copy ──────────────────────
local E = book(5, "e")
state.books = { A2, B, C, E }
catalog_books = state.books
requests = {}
local signs = {}
package.loaded.kobo_status_sign.show = function(sign) signs[#signs + 1] = sign end
view:startDownload(E.uuid, state)
eq(#signs, 0, "starting a download does not show a completion sign")
settle()
check(state.downloads[E.uuid] and files[state.downloads[E.uuid].path] == "EPUB", "the download finished")
eq(#signs, 1, "the completed download shows one sign")
eq(signs[1].kind, "download", "the sign indicates a download")
eq(signs[1].detail, E.title, "tapping the sign can identify the downloaded book")
eq(table.concat(requests, " "), "full:e", "the finished download gets its full-size copy")
eq(files[full_dir .. hash("e") .. ".webp"], "FULL", "and keeps it")

-- ── Sidecar-linked books: markers ───────────────────────────────────────
local G, G2 = book(6, "6"), book(7, "7")
links["/Books/sideloaded.epub"] = G.uuid
links["/Books/sideloaded-2.epub"] = G2.uuid
state.books = { A2, B, C, E, G, G2 }
catalog_books = state.books
files["/Books/sideloaded.epub"] = "EPUB"
for _, letter in ipairs({ "6", "7" }) do files[small_dir .. hash(letter) .. ".webp"] = "SMALL" end
files["/Books/sideloaded-2.epub"] = "EPUB"
local function mark(letter, path) files[full_dir .. hash(letter) .. ".want"] = path end
local request = package.loaded.storyteller_home_full_covers
check(type(request) == "function", "Home offers FernStorytellerCover a way to ask")
mark("6", "/Books/sideloaded.epub")
requests = {}
H.connected = false
request()
settle()
eq(#requests, 0, "a marker fetches nothing offline")
H.connected = true
request()
request() -- asked twice in one moment: one fetch
settle()
eq(table.concat(requests, " "), "full:6", "a marked sidecar-linked book gets its full-size copy")
eq(files[full_dir .. hash("6") .. ".webp"], "FULL", "and keeps it")
-- Wi-Fi connecting, and a book opening, start the fetch outside Home.
mark("7", "/Books/sideloaded-2.epub")
requests = {}
H.listener.onNetworkConnected({})
settle()
eq(table.concat(requests, " "), "full:7", "Wi-Fi connecting fetches a marked cover")
H.os.remove(full_dir .. hash("7") .. ".webp")
requests = {}
Home.stopCatalog()
settle()
eq(table.concat(requests, " "), "full:7", "opening a book fetches a marked cover")
-- Markers for a cover the catalog no longer lists, or a book no longer here.
mark("8", "/Books/sideloaded.epub") -- not a catalog cover
mark("5", "/Books/gone.epub") -- book removed (E's hash is also a download, so its copy stays)
files[full_dir .. hash("8") .. ".webp"] = "FULL"
requests = {}
request()
settle()
eq(#requests, 0, "a marker for a cover the catalog doesn't list fetches nothing")
H.os.remove("/Books/sideloaded-2.epub")
catalog_books = state.books
refresh()
eq(files[full_dir .. hash("6") .. ".want"], "/Books/sideloaded.epub", "a live marker stays")
eq(files[full_dir .. hash("6") .. ".webp"], "FULL", "and so does its copy")
eq(files[full_dir .. hash("7") .. ".want"], nil, "a removed book's marker is dropped")
eq(files[full_dir .. hash("7") .. ".webp"], nil, "and its copy")
eq(files[full_dir .. hash("8") .. ".want"], nil, "a marker for a cover no longer listed is dropped")
eq(files[full_dir .. hash("8") .. ".webp"], nil, "and its copy")
eq(files[full_dir .. hash("5") .. ".want"], nil, "a marker whose book is gone is dropped")
eq(files[full_dir .. hash("e") .. ".webp"], "FULL", "a download's copy stays without a marker")
links["/Books/sideloaded.epub"] = G2.uuid
mark("7", "/Books/sideloaded.epub")
refresh()
eq(files[full_dir .. hash("6") .. ".want"], nil, "relinking drops the old marker")
eq(files[full_dir .. hash("6") .. ".webp"], nil, "the previous cover is gone even when still in the catalog")
eq(files[full_dir .. hash("7") .. ".webp"], "FULL", "the new link keeps its cover")

-- A download record can still name the previous edition after Book link changes.
links["/Books/one.epub"] = B.uuid
refresh()
eq(files[full_dir .. hash("f") .. ".webp"], nil, "relinking a download removes the previous cover")
eq(files[full_dir .. hash("b") .. ".webp"], "FULL", "the downloaded book uses the new link")
H.os.remove(full_dir .. hash("f") .. ".webp")
refresh()
eq(#requests, 0, "the old download record never fetches the previous cover again")

package.loaded["apps/reader/readerui"] = { instance = { document = {file = "/Books/one.epub"}, doc_settings = {
    readSetting = function(_, key) if key == "storyteller_book_uuid" then return C.uuid end end,
} } }
refresh()
eq(files[full_dir .. hash("c") .. ".webp"], "FULL", "an unsaved Book link is used for downloads")
eq(files[full_dir .. hash("b") .. ".webp"], nil, "the previous link is no longer wanted")
package.loaded["apps/reader/readerui"] = nil

-- ── Home lists a sidecar-linked book: its marker, before any large screen ──
-- Copied over USB and linked, or downloaded under an earlier sign-in: no
-- download record, so only a marker makes its full-size copy wanted.
local function pattern(two) return string.rep(two, 32) end
local function patterned(n, two)
    return { uuid = "uuid-" .. n, title = "Book " .. n, cover_hash = pattern(two), file_size = 10 }
end
local K = patterned(20, "1a")
links["/Books/usb.epub"] = K.uuid
files["/Books/usb.epub"] = "EPUB"
files[small_dir .. K.cover_hash .. ".webp"] = "SMALL"
links[state.downloads[E.uuid].path] = E.uuid -- a download carries its link too
state.books = { A2, B, C, E, G, G2, K }
catalog_books = state.books
local function listing()
    return {
        { path = "/Books/usb.epub", text = "usb.epub", is_file = true, attr = {} },
        { path = state.downloads[E.uuid].path, text = "Book 5.epub", is_file = true, attr = {} },
        { path = "/Books/plain.epub", text = "plain.epub", is_file = true, attr = {} },
    }
end
local K_marker = full_dir .. K.cover_hash .. ".want"
refresh() -- the open book above was closed: its saved link's copy comes back first
H.connected = false
requests = {}
local listed = listing()
view:items(listed)
eq(listed[1].storyteller_cover_book, K, "Home shows the linked book's Storyteller cover")
eq(files[K_marker], nil, "listing itself writes nothing")
settle()
eq(files[K_marker], "/Books/usb.epub", "one tick later the linked book has its marker, with no large screen drawn")
eq(files[full_dir .. E.cover_hash .. ".want"], nil, "a download needs no marker")
eq(#requests, 0, "and nothing is fetched without a connection")
H.connected = true
H.listener.onNetworkConnected({})
settle()
eq(table.concat(requests, " "), "full:1a", "Wi-Fi connecting fetches its full-size copy")
eq(files[full_dir .. K.cover_hash .. ".webp"], "FULL", "and keeps it")
view:items(listing())
eq(#H.tasks, 0, "listing it again schedules nothing")
refresh()
eq(files[K_marker], "/Books/usb.epub", "the refresh keeps the marker")
eq(files[full_dir .. K.cover_hash .. ".webp"], "FULL", "and the copy")
-- Online, the copy is fetched as soon as Home lists the book.
H.os.remove(K_marker)
H.os.remove(full_dir .. K.cover_hash .. ".webp")
requests = {}
view:items(listing())
settle()
eq(table.concat(requests, " "), "full:1a", "on connected Wi-Fi the copy is fetched as soon as Home lists the book")

-- ── A download that ends while the small covers are still being fetched ──
local N, P = patterned(21, "2a"), patterned(22, "2b")
files[small_dir .. P.cover_hash .. ".webp"] = "SMALL"
catalog_books = { A2, B, C, E, G, G2, K, N, P }
requests = {}
state.last_access = nil
view:refresh(false)
round() -- the catalog arrives: the small covers start (N has none yet)
check(state.covers_job, "the small covers are being fetched")
if state.covers_job then hold(state.covers_job) end
view:startDownload(P.uuid, state)
round()
round()
check(state.downloads[P.uuid], "the download finished meanwhile")
eq(only("full:"), "", "its full-size copy waits for the small covers")
release()
settle()
eq(only("full:"), "full:2b", "and is fetched as soon as they finish")

-- ── A download that ends just as Wi-Fi drops ────────────────────────────
local Q = patterned(23, "2c")
files[small_dir .. Q.cover_hash .. ".webp"] = "SMALL"
state.books[#state.books + 1] = Q
requests = {}
drop_after_download = true
view:startDownload(Q.uuid, state)
settle()
drop_after_download = false
check(state.downloads[Q.uuid], "the download finished")
eq(#requests, 0, "no copy is fetched without a connection")
H.connected = true
H.listener.onNetworkConnected({})
settle()
eq(table.concat(requests, " "), "full:2c", "Wi-Fi connecting fetches the downloaded book's copy")

-- ── Small covers: three the server refuses must not hold up the rest ────
local R1, R2, R3, S4 = patterned(31, "0a"), patterned(32, "0b"), patterned(33, "0c"), patterned(34, "0d")
for _, refused in ipairs({ R1, R2, R3 }) do
    small_answers[refused.cover_hash] = { message = "Storyteller returned HTTP 404.", failure = "error" }
end
catalog_books = { R1, R2, R3, S4, A2, B, C, E, G, G2, K, N, P, Q }
refresh(false)
eq(only("small:"), "small:0a small:0b small:0c", "three failures in a row end the small covers' batch")
refresh(false)
eq(only("small:"), "small:0d", "the next refresh goes past the refused covers")
eq(files[small_dir .. S4.cover_hash .. ".webp"], "SMALL", "so a later book gets its small cover")
refresh(false)
eq(only("small:"), "", "the refused covers are left out for an hour")
local S5 = patterned(35, "0e")
catalog_books = { R1, R2, R3, S4, S5, A2, B, C, E, G, G2, K, N, P, Q }
H.now = H.now + 3600
refresh(false)
eq(only("small:"), "small:0e small:0a small:0b small:0c", "after an hour they are asked again, after the others")
small_answers[R1.cover_hash] = nil
refresh()
eq(only("small:"), "small:0a small:0b small:0c", "Sync asks for them again at once")
eq(files[small_dir .. R1.cover_hash .. ".webp"], "SMALL", "and one the server now answers for is saved")
-- A cover that is not an image is refused too, without ending the batch.
local U, V = patterned(36, "0f"), patterned(37, "1b")
small_answers[U.cover_hash] = { message = "Storyteller returned an unsupported cover.", failure = "error" }
catalog_books = { U, V, R1, S4, S5, A2, B, C, E, G, G2, K, N, P, Q }
H.now = H.now + 3600
refresh(false)
eq(only("small:"), "small:0f small:1b", "an unsupported cover does not end the batch")
refresh(false)
eq(only("small:"), "", "and is not fetched again at every refresh")

-- ── Sync, again and again, with covers the server always refuses ────────
-- Each Sync asks the refused covers again, but after the ones never refused.
local function refuse(list, scripted)
    for _, b in ipairs(list) do
        scripted[b.cover_hash] = { message = "Storyteller returned HTTP 404.", failure = "error" }
    end
end
local W1, W2, W3 = patterned(41, "3a"), patterned(42, "3b"), patterned(43, "3c")
local W4, W5, W6 = patterned(44, "3d"), patterned(45, "3e"), patterned(46, "3f")
local X1, X2 = patterned(47, "4a"), patterned(48, "4b")
refuse({ W1, W2, W3 }, small_answers)
catalog_books = { W1, W2, W3, X1, X2 }
refresh()
eq(only("small:"), "small:3a small:3b small:3c", "the first Sync stops at the three refused covers")
refresh()
eq(only("small:"), "small:4a small:4b small:3a small:3b small:3c",
    "the next Sync fetches the later covers first, then asks the refused ones again")
eq(files[small_dir .. X2.cover_hash .. ".webp"], "SMALL", "so the later books get their covers")
-- More refused covers than one batch asks: each Sync goes on where the last stopped.
refuse({ W4, W5 }, small_answers)
refuse({ W6 }, small_answers)
catalog_books = { W1, W2, W3, W4, W5, W6, X1, X2 }
refresh()
eq(only("small:"), "small:3d small:3e small:3f", "covers never asked go first")
small_answers[W6.cover_hash] = nil
refresh()
eq(only("small:"), "small:3a small:3b small:3c", "Sync asks the ones refused longest ago")
refresh()
eq(only("small:"), "small:3d small:3e small:3f small:3a small:3b small:3c", "and the next Sync the others")
eq(files[small_dir .. W6.cover_hash .. ".webp"], "SMALL", "so one the server now answers for is reached")
-- The same for the full-size copies.
local full_books = {}
for i, two in ipairs({ "5a", "5b", "5c", "5d" }) do
    local b = patterned(50 + i, two)
    full_books[i] = b
    files["/Books/full" .. i .. ".epub"] = "EPUB"
    files[small_dir .. b.cover_hash .. ".webp"] = "SMALL"
    state.downloads[b.uuid] = { path = "/Books/full" .. i .. ".epub", book = b }
end
refuse({ full_books[1], full_books[2], full_books[3] }, answers)
catalog_books = { X1, X2 }
refresh()
check(only("full:"):match("full:5a full:5b full:5c$"), "full-size: the first Sync stops at the refused covers")
refresh()
eq(only("full:"), "full:5d full:5a full:5b full:5c", "full-size: the next Sync gets past them")
eq(files[full_dir .. full_books[4].cover_hash .. ".webp"], "FULL", "and the later book has its copy")

-- ── One cover worker at a time ──────────────────────────────────────────
for i = 1, 3 do state.downloads[full_books[i].uuid] = nil end
local function start(uuid, two) -- a downloaded book whose full-size copy is missing
    local b = patterned(uuid, two)
    files["/Books/" .. two .. ".epub"] = "EPUB"
    files[small_dir .. b.cover_hash .. ".webp"] = "SMALL"
    state.downloads[b.uuid] = { path = "/Books/" .. two .. ".epub", book = b }
    requests = {}
    package.loaded.storyteller_home_full_covers()
    round()
    check(state.full_covers_job, "a full-size worker runs")
    if state.full_covers_job then hold(state.full_covers_job) end
end
-- A catalog refresh with a new book while the full-size worker runs.
local Y1 = patterned(61, "7a")
catalog_books = { X1, X2, Y1 }
start(60, "7b")
state.last_access = nil
view:refresh(false)
round()
round()
eq(only("small:"), "", "the small covers wait for the full-size worker")
eq(state.covers_job, nil, "with no second worker")
release()
settle()
eq(table.concat(requests, " "), "full:7b small:7a", "and start when it ends; nothing is lost or fetched twice")
eq(files[small_dir .. Y1.cover_hash .. ".webp"], "SMALL", "the new book has its small cover")
-- A new full-size copy is wanted meanwhile too: both follow, one after the other.
local Y2 = patterned(62, "7c")
catalog_books = { X1, X2, Y1, Y2 }
start(63, "7d")
state.last_access = nil
view:refresh(false)
round()
local late = patterned(64, "7e")
files["/Books/7e.epub"] = "EPUB"
files[small_dir .. late.cover_hash .. ".webp"] = "SMALL"
state.downloads[late.uuid] = { path = "/Books/7e.epub", book = late }
package.loaded.storyteller_home_full_covers()
round()
release()
settle()
eq(table.concat(requests, " "), "full:7d small:7c full:7e", "waiting small covers go first, then the new full-size copy")
-- Wi-Fi drops during the wait: the small covers are not forgotten.
local Y3 = patterned(65, "8a")
catalog_books = { X1, X2, Y1, Y2, Y3 }
start(66, "8b")
state.last_access = nil
view:refresh(false)
round()
H.connected = false
release()
settle()
eq(only("small:"), "", "nothing is fetched without a connection")
H.connected = true
package.loaded.storyteller_home_full_covers()
settle()
eq(only("small:"), "small:8a", "the next event that starts a fetch brings them")
-- Sync during a small batch that left a refused cover out: asked when it ends.
local Z1, Z2, Z3 = patterned(67, "8c"), patterned(68, "8d"), patterned(69, "8e")
refuse({ Z1 }, small_answers)
catalog_books = { Z1, X1 }
refresh(false)
catalog_books = { Z1, Z2, X1 }
requests = {}
state.last_access = nil
view:refresh(false)
round()
check(state.covers_job, "a small batch runs")
if state.covers_job then hold(state.covers_job) end
view:refresh(true)
round()
release()
settle()
eq(only("small:"), "small:8d small:8c", "a Sync during a small batch asks the refused cover when the batch ends")
-- Another account signs in while the first account's worker runs.
start(70, "9a")
H.settings.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "second" }
catalog_books = { Z3 }
state.last_access = nil
view:refresh(false)
local second = view.state
check(second ~= state, "the second account has its own state")
round()
round()
eq(only("small:"), "", "the second account's covers wait for the first account's worker")
release()
settle()
eq(only("small:"), "small:8e", "and start when it ends")
eq(files["/data/cache/storyteller-home/second/covers/" .. Z3.cover_hash .. ".webp"], "SMALL", "in the second account's folder")
eq(overlaps, 0, "no cover worker ever started while another one ran")
-- Both kinds share one staging file per folder: the worker that ended clears
-- its own before the next one starts, never after.
check(not table.concat(events, " "):find("start clear", 1, true),
    "a staging file is never cleared right after the next cover worker started")
-- Signing out while a cover worker runs, with a full-size copy waiting.
local second_dir = "/data/cache/storyteller-home/second/"
local Z4, left = patterned(72, "8f"), patterned(73, "9c")
catalog_books = { Z3, Z4 }
requests = {}
second.last_access = nil
view:refresh(false)
round()
check(second.covers_job, "the second account's small batch runs")
if second.covers_job then hold(second.covers_job) end
files["/Books/9c.epub"] = "EPUB"
files[second_dir .. "covers/" .. left.cover_hash .. ".webp"] = "SMALL"
second.downloads[left.uuid] = { path = "/Books/9c.epub", book = left }
package.loaded.storyteller_home_full_covers()
round()
check(second.full_covers_waiting, "a full-size copy waits for that batch")
H.settings.storyteller_sync = nil
release()
settle()
eq(only("full:"), "", "after a sign-out no cover worker starts for the account that left")

T.eq(H.wrong_kills, 0, "every worker that was stopped was running, and was killed")
T.finish()
