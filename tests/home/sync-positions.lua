-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home-sync.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-suspend-sync.patch
-- covers: patches/storyteller-session-fixes.patch patches/storyteller-auto-sync-default.patch
-- covers: patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Sync on Home and the Reading positions: a place that a closing book could not save goes to Storyteller, by the
-- close's own rules, and nothing else does. The real Home controller and the real plugin (its open and close check
-- and its sync engine), from a book that closes to the server's bookmark. The server, the files, the clock and the
-- worker processes are stand-ins: a simulation, not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local check, eq = T.check, T.eq
local function noop() end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, inner in pairs(value) do result[key] = copy(inner) end
    return result
end
local function text(value)
    if type(value) ~= "table" then return tostring(value) end
    local parts = {}
    for key, inner in pairs(value) do parts[#parts + 1] = tostring(key) .. "=" .. text(inner) end
    table.sort(parts)
    return "{" .. table.concat(parts, " ") .. "}"
end
local function same(got, expected, what) return eq(text(got), text(expected), what) end
local function uuid(n) return ("00000000-0000-4000-8000-%012d"):format(n) end

-- ── Stand-ins ───────────────────────────────────────────────────────────
-- What each book's settings file holds. An open book has its own copy until it is flushed, as in KOReader.
local sidecars, flushes = {}, 0
T.module("docsettings", {
    hasSidecarFile = function(_, path) return sidecars[path] ~= nil end,
    open = function(_, path)
        local data = copy(sidecars[path] or {})
        return {
            readSetting = function(_, key) return data[key] end,
            saveSetting = function(_, key, value) data[key] = value end,
            flush = function() sidecars[path], flushes = copy(data), flushes + 1; return true end,
        }
    end,
})
local network = require("ui/network/manager")
network.isOnline = network.isConnected
network.willRerunWhenOnline = function() return not H.connected end
T.module("readhistory", { hist = {} })
T.module("socket", { gettime = function() return H.now end })
os.time = function() return H.now end -- the sync engine's clock
local queue = {}
T.module("persist", { new = function() return {
    exists = function() return true end,
    load = function() return copy(queue) end,
    save = function(_, value) queue = copy(value); return true end,
} end })
H.manager.getElapsedTimeSinceBoot = function() return H.now * 1000000 end
T.use("widgets").plain("ui/widget/inputdialog", "ui/widget/confirmbox")
T.module("StorytellerAuth", {})
T.module("StorytellerBookmarkJob", { start = function() return noop end, run = noop })
T.module("StorytellerSuspendSync", { new = function() return { active = noop, abandon = noop } end })

-- Storyteller: bookmarks by book, and its rule for a write: refused when it has a newer one.
local server = { marks = {}, up = true, requests = {}, titles = 2 }
local function asked(what) server.requests[#server.requests + 1] = what end
local function reachable() return H.connected and server.up end
T.module("StorytellerApi", {
    getPosition = function(_, _, token, id)
        asked("read " .. token)
        if not reachable() then return false, "Network timeout", nil end
        if not server.marks[id] then return false, "not found", 404 end
        local mark = copy(server.marks[id])
        if server.after_read then server.after_read(id) end
        return true, mark, 200
    end,
    updatePosition = function(_, _, _, id, locator, timestamp)
        asked("write")
        if not reachable() then return false, "Network timeout", nil end
        if server.refuse then return false, "refused", server.refuse end
        local mark = server.marks[id]
        if mark and mark.timestamp > timestamp then return false, "conflict", 409 end
        server.marks[id] = { locator = copy(locator), timestamp = timestamp }
        if server.lose_answer then return false, "Network timeout", nil end
        return true, {}, 200
    end,
})
local function at(page) return { href = "part.xhtml", type = "application/xhtml+xml",
    locations = { totalProgression = page / 100, fragments = { "s" .. page } } } end
local function phone(id, page) H.now = H.now + 60; server.marks[id] = { locator = at(page), timestamp = H.now * 1000 } end
local function pageAt(id) local mark = server.marks[id]; return mark and math.floor(mark.locator.locations.totalProgression * 100 + 0.5) end
local function count(what)
    local found = 0
    for _, request in ipairs(server.requests) do if request:find(what, 1, true) then found = found + 1 end end
    return found
end

package.path = T.use("build")("storyteller-sync") .. "/?.lua;" .. package.path
local Locator = require("LocatorHelper")
Locator.buildEpubSpine = noop
Locator.buildCurrentLocator = function(ui) return at(ui.document.page) end
Locator.createXPathFromLocator = noop
Locator.getPageFromLocator = function(locator) return math.floor(locator.locations.totalProgression * 100 + 0.5) end
local Plugin = require("main")

-- ── A book, from open to close ──────────────────────────────────────────
local function open(path, id)
    sidecars[path] = sidecars[path] or { storyteller_book_uuid = id, last_xpointer = "/p10", highlights = { "a note" } }
    H.files[path], H.links[path] = "EPUB", id
    local settings = require("docsettings"):open(path)
    local page = tonumber((settings:readSetting("last_xpointer") or "/p1"):match("%d+"))
    local ui = { menu = { registerToMainMenu = noop }, rolling = { xpointer = "/p" .. page }, doc_settings = settings }
    ui.document = { file = path, page = page, info = {}, getCurrentPage = function(self) return self.page end,
        getPageCount = function() return 100 end, isXPointerInDocument = noop, isXPointerInCurrentPage = noop,
        getProps = function() return { title = "Invented" } end }
    function ui.getCurrentPage() return ui.document.page end
    function ui.handleEvent(_, event) -- a jump to a page
        ui.document.page = tonumber(tostring(event.args[1]):match("%d+"))
        ui.rolling.xpointer = "/p" .. ui.document.page
    end
    local plugin = setmetatable({ ui = ui }, { __index = Plugin })
    plugin:init()
    H.notice = nil
    plugin:onReaderReady()
    H.run(0)
    local book = { plugin = plugin, ui = ui, asks = H.notice and H.notice.kobo_locator and H.notice }
    function book.read(to) ui.document.page, ui.rolling.xpointer = to, "/p" .. to; H.now = H.now + 100 end
    function book.save() -- KOReader saves the book's place and settings, also in the middle of a visit
        settings:saveSetting("last_xpointer", ui.rolling.xpointer)
        settings:saveSetting("percent_finished", ui.document.page / 100)
        settings:flush()
    end
    -- KOReader's order: CloseDocument, then that save.
    function book.close()
        H.now = H.now + 100
        if plugin.onCloseDocument then plugin:onCloseDocument() end
        book.save()
        plugin:onCloseWidget()
        return H.now * 1000
    end
    function book.press(text)
        for _, row in ipairs(book.asks.buttons) do
            for _, button in ipairs(row) do if button.text == text then return button.callback() end end
        end
    end
    return book
end
-- Opened with Wi-Fi on, at the place Storyteller has; then Wi-Fi goes, the reader reads on and closes.
local function readOffline(path, id, to)
    H.connected = true
    local book = open(path, id)
    assert(not book.asks, "both places match at the open")
    H.connected = false
    book.read(to)
    local closed = book.close()
    H.connected = true
    return closed
end

-- A whole visit without Wi-Fi, of the book as it was left.
local function visit(path, to)
    H.connected = false
    local book = open(path, sidecars[path] and sidecars[path].storyteller_book_uuid or uuid(1))
    book.read(to)
    book.close()
    H.connected = true
end

-- ── Home ────────────────────────────────────────────────────────────────
local function catalog()
    asked("catalog")
    if not reachable() then return nil, "Storyteller network request failed.", "offline" end
    local books = {}
    for n = 1, server.titles do
        books[n] = { uuid = uuid(n), title = "Book " .. n, readaloud = { fileSize = 100 + n, status = "ALIGNED" },
            position = copy(server.marks[uuid(n)]) }
    end
    return books
end
local view, Home, rebuilds, order
local A, B = "/Books/A.epub", "/Books/B.epub"
local function home()
    Home = H.start({ catalog = catalog })
    rebuilds, order = 0, nil
    view = Home.new({ path = "/Books", path_items = {}, ui = {} }, function() return true end, noop)
    function view.rebuild()
        rebuilds = rebuilds + 1
        local items = {}
        for n, path in ipairs({ A, B }) do
            if H.files[path] then items[#items + 1] = { text = path, path = path, is_file = true, attr = { size = n, access = 7 } } end
        end
        order = ""
        for _, item in ipairs(view:items(items)) do if item.path:match("^/Books/") then order = order .. item.path:match("(%w)%.epub$") end end
    end
end
-- A tap on Sync, until nothing is left to do. Returns the requests it made.
local function finish() while H.workers[#H.workers] and not H.workers[#H.workers].ended do H.finish() end end
local function sync()
    server.requests = {}
    H.now = H.now + 1000
    view:refresh(true)
    finish()
    return #server.requests
end
local function start(settings)
    server.marks, server.up, server.refuse, server.lose_answer, server.after_read, server.titles = {}, true, nil, nil, nil, 2
    sidecars, queue, H.files, H.links = {}, {}, H.files, H.links
    for path in pairs(H.files) do H.files[path] = nil end
    H.connected, H.now = true, H.now + 100000
    H.settings.storyteller_waiting = nil
    local account = { server_url = "https://fixture.invalid", auth_token = "secret-token", pages_before_update = 5,
        sync_forward = 1, sync_backward = 3, auto_sync_migrated = true, auto_sync = true }
    for key, value in pairs(settings or {}) do account[key] = value end
    H.settings.storyteller_sync = account
    server.marks[uuid(1)] = { locator = at(10), timestamp = H.now * 1000 }
    home()
    sync()
    server.requests, H.signs, H.notices = {}, {}, {}
end

-- ── What closing a book does by itself ──────────────────────────────────
start()
local book = open(A, uuid(1))
book.read(20)
server.requests = {}
book.close()
same(server.requests, { "read secret-token", "write" }, "online, the close saves the place with its two requests, as before")
eq(pageAt(uuid(1)), 20, "and Storyteller has it")
eq(H.settings.storyteller_waiting, nil, "nothing waits")
eq(sync(), 1, "so Sync asks for the catalog only")

-- ── A place that could not be saved ─────────────────────────────────────
start()
local closed = readOffline(A, uuid(1), 30)
eq(pageAt(uuid(1)), 10, "closed without Wi-Fi: Storyteller has the old place")
same(H.settings.storyteller_waiting, { [uuid(1)] = A }, "and the new one waits")
local before = copy(sidecars[A])
H.now = H.now + 1000
server.requests = {}
view:refresh(false)
finish()
same(server.requests, { "catalog" }, "a refresh nobody asked for sends no place")
eq(sync(), 3, "Sync makes three requests: the catalog, and two for the place")
same(server.marks[uuid(1)], { locator = at(30), timestamp = closed }, "Storyteller has the whole place, with the time the book closed")
eq(#H.signs, 1, "the status sign is the one of today")
check(H.signs[1].kind == "sync" and H.signs[1].detail == "The Storyteller catalog is up to date.", "with its words")
eq(view:catalogStatus(), "ready", "and so is the popup's status")
eq(#H.notices, 0, "no message")
local after = copy(sidecars[A])
eq(after.storyteller_last_place.time, nil, "the place no longer waits")
before.storyteller_last_place, after.storyteller_last_place = nil, nil
same(after, before, "nothing else in the book's settings changed: not its place, not its highlights")
eq(sync(), 1, "a second Sync has nothing to send")
book = open(A, uuid(1))
check(not book.asks and book.ui.document.page == 30, "the book opens where it was, without a question")
book.close()

-- Home's order takes the new time without another request.
start()
readOffline(A, uuid(1), 30)
phone(uuid(2), 5)
H.links[B], H.files[B], sidecars[B] = uuid(2), "EPUB", { storyteller_book_uuid = uuid(2) }
view.rebuild()
view:refresh(true)
finish()
eq(order, "BA", "the book read on the phone since is first")
start()
phone(uuid(2), 5)
H.links[B], H.files[B], sidecars[B] = uuid(2), "EPUB", { storyteller_book_uuid = uuid(2) }
readOffline(A, uuid(1), 30)
view.rebuild()
H.now = H.now + 1000
view:refresh(true)
H.finish()
eq(order, "BA", "as the catalog has it, the phone's book is first")
finish()
eq(order, "AB", "a place saved by Sync counts by the time it was read")

-- ── Read again without Wi-Fi ────────────────────────────────────────────
start()
readOffline(A, uuid(1), 30)
H.connected = false
book = open(A, uuid(1))
book.read(40)
book.close()
H.connected = true
eq(sync(), 3, "two visits without Wi-Fi are one place")
eq(pageAt(uuid(1)), 40, "the last one")
H.connected = false
book = open(A, uuid(1))
book.close()
H.connected = true
eq(sync(), 1, "opened and closed without reading: nothing to send")
H.connected = false
book = open(A, uuid(1))
book.read(35)
book.close()
H.connected = true
sync()
eq(pageAt(uuid(1)), 35, "a whole visit without Wi-Fi after a Sync is saved too, also when it went back")
H.connected = false
book = open(A, uuid(1))
book.read(45)
book.save()
book.read(50)
book.close()
H.connected = true
sync()
eq(pageAt(uuid(1)), 50, "also when KOReader saved the book's settings in the middle of it")

-- ── Both sides moved ────────────────────────────────────────────────────
start()
readOffline(A, uuid(1), 30)
phone(uuid(1), 50)
before = copy(sidecars[A])
eq(sync(), 2, "the bookmark is read")
eq(pageAt(uuid(1)), 50, "and the phone's place stays")
same(sidecars[A], before, "as does the Kobo's")
eq(sync(), 1, "Sync doesn't try again")
book = open(A, uuid(1))
check(book.asks and book.ui.document.page == 30, "the position sheet asks when the book opens")
book.press("Decide later")
H.connected = false
book.read(31)
book.close()
H.connected = true
eq(sync(), 1, "a choice put off is not made by Sync")
eq(pageAt(uuid(1)), 50, "the phone's place still stays")

start()
readOffline(A, uuid(1), 30)
server.after_read = function(id) server.after_read = nil; phone(id, 60) end
sync()
eq(count("write"), 1, "the phone moves between Sync's look and its write")
eq(pageAt(uuid(1)), 60, "Storyteller refuses the write")

-- Once the position sheet was shown the answer is the reader's, also if Fern crashes before the book closes.
for _, answer in ipairs({ "Use Storyteller", "Decide later", "none yet" }) do
    start()
    readOffline(A, uuid(1), 30)
    book = open(A, uuid(1))
    check(book.asks, "the place waits, and the position sheet asks")
    if answer ~= "none yet" then book.press(answer) end
    home()
    sync()
    check(count("write") == 0 and pageAt(uuid(1)) == 10, "a crash after the position sheet, answer " .. answer .. ": Sync sends nothing")
end

-- Two copies of one Storyteller book.
start()
readOffline(A, uuid(1), 30)
readOffline(B, uuid(1), 60)
visit(A, 30)
sync()
eq(pageAt(uuid(1)), 60, "the first copy opened without reading: the place read last is saved")
start()
readOffline(A, uuid(1), 30)
readOffline(B, uuid(1), 60)
visit(A, 35)
sync()
eq(pageAt(uuid(1)), 35, "the first copy read on: its place is the last one")

-- Keep Kobo is the reader's answer, and waits for its save like today.
start()
readOffline(A, uuid(1), 30)
phone(uuid(1), 50)
book = open(A, uuid(1))
H.connected = false
book.press("Keep Kobo")
book.close()
H.connected = true
check(sidecars[A].storyteller_kept_kobo, "Keep Kobo without Wi-Fi waits")
sync()
eq(pageAt(uuid(1)), 30, "Sync saves it over the bookmark the reader passed over")
eq(sidecars[A].storyteller_kept_kobo, nil, "and the choice is done")

-- ── Lost answers and a server that is away ──────────────────────────────
-- Sync found the place saved: nothing sent again, and no longer waiting. A place it gives up keeps its time.
local function known()
    return count("write") == 0 and not H.settings.storyteller_waiting and not sidecars[A].storyteller_last_place.time
end
start()
readOffline(A, uuid(1), 30)
server.lose_answer = true
sync()
check(H.settings.storyteller_waiting and pageAt(uuid(1)) == 30, "stored, but the answer is lost: it still waits")
server.lose_answer = nil
sync()
check(known(), "the next Sync knows its own write and sends no second one")

-- The close's own write, sent with the time of its look at the server; the place is noted later. Then opened again
-- without Wi-Fi, once without reading and once reading on.
local function lostAtClose()
    start()
    book = open(A, uuid(1))
    book.read(30)
    server.lose_answer, server.after_read = true, function() server.after_read = nil; H.now = H.now + 5 end
    book.close()
    server.lose_answer = nil
    check(sidecars[A].storyteller_last_place.time > server.marks[uuid(1)].timestamp, "control: the two times differ")
end
lostAtClose()
sync()
check(known() and pageAt(uuid(1)) == 30, "the same for the close's own write")
lostAtClose()
visit(A, 30)
sync()
check(known(), "also after another visit without Wi-Fi")
lostAtClose()
visit(A, 40)
sync()
eq(pageAt(uuid(1)), 40, "and a place read on from it is saved")

start()
readOffline(A, uuid(1), 30)
server.marks[uuid(2)] = { locator = at(10), timestamp = H.now * 1000 }
readOffline(B, uuid(2), 30)
H.now = H.now + 1000
server.requests = {}
view:refresh(true)
H.finish(nil) -- the catalog arrives; then the server is gone
server.up = false
H.finish()
eq(#server.requests, 2, "after one request without an answer no other is made")
same(H.settings.storyteller_waiting, { [uuid(1)] = A, [uuid(2)] = B }, "both places wait")
check(view:catalogStatus() == "ready" and #H.notices == 0, "no new message")
eq(sync(), 1, "no server at all: only the catalog is asked for")
eq(view:catalogStatus(), "unreachable", "with today's status")
server.up = true
sync()
check(pageAt(uuid(1)) == 30 and pageAt(uuid(2)) == 30, "the next Sync saves both")

for _, refusal in ipairs({ 401, 500 }) do
    start()
    readOffline(A, uuid(1), 30)
    server.refuse = refusal
    sync()
    check(H.settings.storyteller_waiting and sidecars[A].storyteller_last_place.time, "refused with " .. refusal .. ": it still waits")
end

-- ── The Kobo's clock is wrong ───────────────────────────────────────────
local DAY = 24 * 3600
local function sentAhead() return server.marks[uuid(1)].timestamp > H.now * 1000 end
local followed
local function closedAhead() -- the clock is a day ahead while the book is read and closed
    start()
    followed = server.marks[uuid(1)].timestamp
    H.now = H.now + DAY
    readOffline(A, uuid(1), 30)
end
closedAhead()
H.now = H.now - DAY
sync()
same(server.marks[uuid(1)], { locator = at(30), timestamp = followed + 1 },
    "closed with the clock a day ahead, then put right: sent just after the bookmark it followed, so no later place is shut out")
closedAhead()
H.now = H.now - DAY
server.lose_answer = true
sync()
server.lose_answer = nil
sync()
check(known(), "its answer is lost: the next Sync knows the write")
local function lostAhead() -- sent while the clock was ahead, and the answer lost
    closedAhead()
    server.lose_answer = true
    sync()
    server.lose_answer = nil
    H.now = H.now - DAY
    check(sentAhead(), "control: Storyteller has tomorrow's time")
end
lostAhead()
sync()
check(known(), "sent before the clock was put right: the next Sync knows it too")
lostAhead()
visit(A, 40)
local ahead = server.marks[uuid(1)].timestamp
server.lose_answer = true
sync()
server.lose_answer = nil
same(server.marks[uuid(1)], { locator = at(40), timestamp = ahead + 1 }, "and a place read on from it follows, just after it")
sync()
check(known(), "that one is known as well")
start()
ahead = (H.now + DAY) * 1000
server.marks[uuid(1)].timestamp = ahead
readOffline(A, uuid(1), 30)
sync()
same(server.marks[uuid(1)], { locator = at(30), timestamp = ahead + 1 }, "a slow clock: the place is sent just after the bookmark it followed")
start()
server.marks[uuid(1)].timestamp = (H.now + DAY) * 1000
H.now = H.now + 2 * DAY
readOffline(A, uuid(1), 30)
H.now, server.refuse = H.now - 2 * DAY, 500
sync()
local wrote = flushes
sync()
eq(flushes, wrote, "a bookmark that is ahead itself: the time is settled once, not at every Sync")
-- Storyteller has no bookmark, so there is no time to go by.
start()
server.marks = {}
H.now = H.now + DAY
readOffline(A, uuid(1), 12)
server.lose_answer = true
sync()
server.lose_answer = nil
local stored = server.marks
server.marks, H.now = {}, H.now - DAY
sync()
check(count("write") == 0 and not H.settings.storyteller_waiting, "closed with the clock ahead and no bookmark to follow: not sent")
visit(A, 12)
H.now = H.now + 2 * DAY
eq(sync(), 1, "nor later, opened without reading")
server.marks = stored
visit(A, 20)
sync()
eq(pageAt(uuid(1)), 20, "read on, its earlier write is still known")
-- Two copies, the first closed while the clock was ahead.
closedAhead()
H.now = H.now - DAY
readOffline(B, uuid(1), 20)
sync()
eq(pageAt(uuid(1)), 20, "of two copies, the one read last is saved, whatever time a wrong clock gave the other")

-- ── A book opened, or Fern closed, in the middle ────────────────────────
for name, stop in pairs({ stopCatalog = "a book opens", stopWorkers = "Fern closes" }) do
    start()
    readOffline(A, uuid(1), 30)
    H.now = H.now + 1000
    view:refresh(true)
    H.finish()
    local worker, kills, saved, wrote = H.workers[#H.workers], H.kills, copy(sidecars[A]), flushes
    check(not worker.ended, "the place is on its way")
    worker.task() -- the server stores it; Fern has not heard yet
    Home[name]()
    check(worker.ended and worker.reaped and H.kills == kills + 1, stop .. ": the process is gone")
    H.run()
    check(flushes == wrote and H.settings.storyteller_waiting, stop .. ": nothing is half written")
    same(sidecars[A], saved, stop .. ": the book's settings are whole")
    if name == "stopWorkers" then home() end
    sync()
    check(known(), stop .. ": the next Sync finds it saved")
end

-- Signed out on Home, or signed in as someone else, while places are on their way.
for name, token in pairs({ ["signed out"] = false, ["another sign-in"] = "other-token" }) do
    start()
    readOffline(A, uuid(1), 30)
    server.marks[uuid(2)] = { locator = at(10), timestamp = H.now * 1000 }
    readOffline(B, uuid(2), 30)
    H.now = H.now + 1000
    view:refresh(true)
    H.finish()
    local worker, kills = H.workers[#H.workers], H.kills
    check(not worker.ended, "the places are on their way")
    local account = H.settings.storyteller_sync
    H.settings.storyteller_sync = { server_url = account.server_url, auth_token = token or nil }
    server.requests = {}
    view:refresh(false)
    check(worker.ended and worker.reaped and H.kills == kills + 1, name .. ": the process is gone")
    finish()
    check(count("secret-token") == 0 and count("write") == 0, name .. ": nothing more is sent")
    H.settings.storyteller_sync = account
    sync()
    check(pageAt(uuid(1)) == 30 and pageAt(uuid(2)) == 30, name .. ": both places waited")
end

-- ── The reader's choices ────────────────────────────────────────────────
start()
readOffline(A, uuid(1), 30)
H.settings.storyteller_sync.sync_on_book_boundaries = false
eq(sync(), 1, "Sync on open and close off: nothing is sent")
H.settings.storyteller_sync.sync_on_book_boundaries = nil
H.settings.storyteller_sync.auto_sync_choice, H.settings.storyteller_sync.auto_sync = false, false
eq(sync(), 3, "Automatically sync off: the close still saves, so Sync does")

start()
readOffline(A, uuid(1), 30)
local account = H.settings.storyteller_sync
H.settings.storyteller_sync = { server_url = account.server_url }
eq(sync(), 0, "signed out: no request")
H.settings.storyteller_sync = account
sync()
eq(pageAt(uuid(1)), 30, "signed in again: saved")

-- A book Storyteller has no place of yet. Another account has none either: that is no proof.
start()
server.marks = {}
readOffline(A, uuid(1), 12)
account = H.settings.storyteller_sync
local other = copy(account)
other.auth_token = "other-token"
H.settings.storyteller_sync = other
sync()
eq(count("other-token"), 0, "another account gets nothing of it")
H.settings.storyteller_sync = account
sync()
eq(pageAt(uuid(1)), 12, "its own account gets the first place")

-- A close without Wi-Fi leaves the first bookmark waiting. Reopening the same
-- page before Sync must keep it waiting, including after a background comparison.
do
    local jobs = require("StorytellerBookmarkJob")
    local savedStart = jobs.start
    local temp, job_count = T.folder(), 0
    local job_os = { remove = os.remove, tmpname = function()
        job_count = job_count + 1
        return temp .. "/opening-worker-" .. job_count
    end }
    local job_file = assert(package.searchpath("StorytellerBookmarkJob", package.path))
    local realJob = setfenv(assert(loadfile(job_file)), setmetatable({
        os = job_os,
        require = function(name) return name == "ffi" and H.system or require(name) end,
    }, { __index = _G }))()
    jobs.start = realJob.start
    network.quietWifi = { connectFor = function() error("Wi-Fi is already connected") end }

    local function finishOpening(opened)
        assert(opened.plugin.book_sync.compare_job, "ReaderReady started the linked comparison worker")
        H.finish()
        H.run(0.25)
        assert(not opened.plugin.book_sync.compare_job and not opened.plugin.book_sync.dialog,
            "an empty Storyteller bookmark completed without a choice")
    end

    for _, reopen in ipairs({ false, true }) do
        start()
        server.marks = {}
        local opened = open(A, uuid(1))
        finishOpening(opened)
        H.connected = false
        opened.read(30)
        opened.close()
        H.connected = true
        assert(H.settings.storyteller_waiting[uuid(1)] == A, "the offline close registered a waiting bookmark")
        assert(sidecars[A].storyteller_last_place.time and pageAt(uuid(1)) == nil, "only the sidecar holds page 30")
        local pending_time = sidecars[A].storyteller_last_place.time

        if reopen then
            opened = open(A, uuid(1))
            finishOpening(opened)
            eq(opened.ui.document.page, 30, "reopening reads the locally saved page")
            opened.close()
            eq(sidecars[A].storyteller_last_place.time, pending_time, "reopening keeps the original close time")
        end
        eq(sync(), 3, "Sync reads the catalog and checks before writing")
        eq(pageAt(uuid(1)), 30, "Sync sends the first bookmark at page 30")
        eq(sidecars[A].last_xpointer, "/p30", "the local page survives Sync")
        eq(server.marks[uuid(1)] and server.marks[uuid(1)].timestamp, pending_time, "the first close sets Last read")
        sync()
        eq(count("write"), 0, "the next Sync sends nothing twice")
    end

    network.quietWifi = nil
    jobs.start = savedStart
end

-- One reader's place is never saved over another's bookmark, nor under another book link.
start()
readOffline(A, uuid(1), 30)
sync()
account = H.settings.storyteller_sync
H.settings.storyteller_sync = other
visit(A, 60)
H.settings.storyteller_sync = account
sync()
check(count("write") == 0 and pageAt(uuid(1)) == 30, "read on with another sign-in: the first one's bookmark stays")
book = open(A, uuid(1))
check(book.asks, "and the position sheet asks")
start()
readOffline(A, uuid(1), 30)
H.connected = false
book = open(A, uuid(1))
local token = H.settings.storyteller_sync.auth_token
H.settings.storyteller_sync.auth_token = nil
book.read(40)
book.close()
H.connected, H.settings.storyteller_sync.auth_token = true, token
sync()
check(count("write") == 0 and pageAt(uuid(1)) == 10, "signed out in the book: its place is left to the position sheet")
start()
readOffline(A, uuid(1), 30)
H.connected = false
book = open(A, uuid(1))
book.ui.doc_settings:saveSetting("storyteller_book_uuid", uuid(2))
book.read(40)
book.close()
H.connected = true
sync()
check(count("write") == 0 and pageAt(uuid(1)) == 10, "linked to another Storyteller book: the first one gets nothing")

start()
visit(A, 30)
eq(sync(), 1, "a book never compared with Storyteller is left to the position sheet")
start()
H.connected = false
book = open(A, nil)
book.read(30)
book.close()
H.connected = true
eq(sync(), 1, "a book without a link: nothing")

-- ── The book changed since it closed ────────────────────────────────────
start()
readOffline(A, uuid(1), 30)
sidecars[A].last_xpointer = nil -- Reset reading progress, on the Home book sheet
eq(sync(), 1, "its progress was reset: the old place is not sent")
H.connected = false
book = open(A, uuid(1))
book.read(3)
book.close()
H.connected = true
eq(sync(), 1, "nor the place read since: the position sheet asks")
start()
readOffline(A, uuid(1), 30)
sidecars[A] = nil
eq(sync(), 1, "deleted with its settings: nothing")
eq(H.settings.storyteller_waiting, nil, "and it no longer waits")
start()
readOffline(A, uuid(1), 30)
sidecars[B], sidecars[A], H.files[B], H.files[A] = sidecars[A], nil, "EPUB", nil
H.links[B] = uuid(1)
view.rebuild()
sync()
eq(pageAt(uuid(1)), 30, "moved to another folder that Home shows: found there")

-- ── Automatically sync alone: the sync engine's own queue ───────────────
local alone = { sync_on_book_boundaries = false }
start(alone)
readOffline(A, uuid(1), 30)
eq(#queue, 1, "the engine queues the place it could not send")
eq(sync(), 3, "Sync sends it, with the same two requests")
same(server.marks[uuid(1)].locator, at(30), "Storyteller has it")
eq(#queue, 0, "and the queue is empty")
start(alone)
readOffline(A, uuid(1), 30)
phone(uuid(1), 50)
server.marks[uuid(1)].timestamp = queue[1].timestamp - 1 -- the engine itself would overwrite this one
sync()
check(count("write") == 0 and pageAt(uuid(1)) == 50 and #queue == 1, "both sides moved: Sync leaves the queue as it is")
start(alone)
book = open(A, uuid(1))
book.read(20)
book.plugin.engine:pushProgress(false, true) -- as after some page turns
eq(pageAt(uuid(1)), 20, "a save at a page turn")
H.connected = false
book.read(30)
book.close()
H.connected = true
sync()
eq(pageAt(uuid(1)), 30, "Sync goes on from it")
start(alone)
book = open(A, uuid(1))
account = H.settings.storyteller_sync
account.auth_token = "other-token"
book.plugin:accountChanged()
H.connected = false
book.read(30)
book.close()
H.connected, account.auth_token = true, "secret-token"
sync()
check(count("write") == 0 and pageAt(uuid(1)) == 10, "another sign-in while the book was open: Sync doesn't send its place")
start(alone)
H.now = H.now + DAY
readOffline(A, uuid(1), 30)
H.now = H.now - DAY
sync()
check(count("write") == 0 and #queue == 1, "queued with the clock ahead: left to the engine")
start(alone)
visit(A, 30)
eq(#queue, 1, "a book opened without Wi-Fi is queued as before")
eq(sync(), 1, "and left to the engine: nothing tells whether both sides moved")
H.settings.storyteller_sync.auto_sync = false
queue[1].remote = copy(server.marks[uuid(1)])
eq(sync(), 1, "both switches off: nothing")

-- ── How many requests ───────────────────────────────────────────────────
for _, titles in ipairs({ 20, 300 }) do
    start()
    server.titles = titles
    eq(sync(), 1, titles .. " books, none waiting: one request")
    readOffline(A, uuid(1), 30)
    server.marks[uuid(2)] = { locator = at(10), timestamp = H.now * 1000 }
    readOffline(B, uuid(2), 30)
    eq(sync(), 5, titles .. " books, two waiting: five")
end

-- An offline close, then a move with the sidecar. Until Home lists the
-- new folder the open book cannot tell a move from a deletion.
start()
readOffline(A, uuid(1), 30)
sidecars[B], sidecars[A], H.files[B], H.files[A] = sidecars[A], nil, "EPUB", nil
H.links[B] = uuid(1)
view.local_books = nil
network.quietWifi = { connectFor = noop }
book = open("/Books/C.epub", uuid(2))
finish()
book.close()
network.quietWifi = nil
same(H.settings.storyteller_waiting, { [uuid(1)] = A }, "an unresolved path still waits for Home")
view.rebuild()
sync()
eq(pageAt(uuid(1)), 30, "Home finds and saves the moved book after another one opened")

-- Opening another linked book uses the same worker without refreshing the catalog.
for _, moved in ipairs({ false, true }) do
    start()
    readOffline(A, uuid(1), 30)
    server.marks[uuid(2)] = { locator = at(10), timestamp = H.now * 1000 }
    readOffline(B, uuid(2), 20)
    if moved then phone(uuid(1), 50) end
    server.requests = {}
    network.quietWifi = { connectFor = noop }
    book = open(B, uuid(2))
    finish()
    eq(pageAt(uuid(1)), moved and 50 or 30, "another book's waiting position respects a newer bookmark")
    eq(pageAt(uuid(2)), 10, "the open edition stays with its own position sheet")
    eq(count("catalog"), 0, "no catalog request on open")
    eq(count("write"), moved and 0 or 1, "only a safe waiting position goes out")
    book.close()
    network.quietWifi = nil
end

start()
readOffline(A, uuid(1), 30)
local released = {}
network.quietWifi = { connectFor = noop, releaseBookWifi = function(exit)
    released[#released + 1] = exit and "Exit" or "Sync"
end }
book = open(B, uuid(2))
local killed = H.kills
book.close()
check(H.kills == killed + 1 and pageAt(uuid(1)) == 10, "close stops the waiting save without settling it")
sync()
same(released, { "Sync" }, "the reader's Sync takes over the book connection")
Home.stopWorkers()
same(released, { "Sync", "Exit" }, "Exit asks the owner to end only its own connection")
network.quietWifi = nil

-- A failed identity check after renewal, then a download that proves the account
-- on the next connection. A manual Sync joins that connection's catalog request.
for _, scenario in ipairs{ "progress", "completion", "other account", "newer bookmark", "book opens",
        "scan fails", "unnamed account", "cancel", "cancel before catalog", "cancel after open" } do
    local renewed_account = scenario == "other account" and "reader-b" or "reader-a"
    start({ sync_on_book_boundaries = false })
    H.settings.storyteller_verified_accounts = nil
    if scenario ~= "unnamed account" then
        readOffline(A, uuid(1), 30)
        assert(#queue == 1, "the engine queued the close under the first sign-in")
    end
    local first_token, next_token = H.settings.storyteller_sync.auth_token, "fixture-renewed"
    local names = { [first_token] = "reader-a" }
    local identity_calls = {}
    local controller = H.start({
        catalog = catalog,
        identity = function(settings)
            identity_calls[#identity_calls + 1] = settings.auth_token
            return names[settings.auth_token]
        end,
        download = function(_, _, partial, progress, accepted)
            if scenario == "unnamed account" then coroutine.yield() end
            accepted()
            progress(50, 102)
            H.files[partial] = "EPUB"
            return true, "epub"
        end,
    })
    local home_view = controller.new({ path = "/Books", path_items = {}, ui = {}, refreshPath = noop },
        function() return true end, noop)
    H.run(0)
    home_view:refresh(false)
    finish()
    assert(home_view.state.identity == "reader-a", "the old sign-in is verified")
    local renewed = copy(H.settings.storyteller_sync)
    renewed.auth_token = next_token
    H.settings.storyteller_sync = renewed
    home_view:refresh(false)
    finish()
    assert(#identity_calls == 2 and not home_view.state.identity and not home_view.state.identity_job
        and #home_view.state.books == 2, "the catalog is cached but the renewed sign-in is unverified")

    if scenario == "unnamed account" then
        readOffline(A, uuid(1), 30)
        assert(#queue == 1, "the engine queued the close under the current sign-in")
    else
        names[next_token] = renewed_account
    end

    H.connected = false
    H.listener.onNetworkDisconnected({})
    H.run(0)
    H.connected = true
    H.listener.onNetworkConnecting({})
    H.listener.onNetworkConnected({})
    H.now = H.now + 10
    home_view:startDownload(uuid(2), home_view.state)
    local _, _, transfer = home_view:resolveBook(uuid(2), home_view.state)
    assert(transfer and transfer.asks_identity and not transfer.waiting, "the download owns the identity request")
    H.run(0)
    home_view:refresh(true)
    local requests_before = count("write")
    assert(home_view.state.catalog_job and H.workers[#H.workers].pid == home_view.state.catalog_job.pid)
    local function cancel()
        assert(home_view:cancelDownload(uuid(2), home_view.state, transfer))
        assert(H.workers[transfer.pid].ended)
    end
    if scenario == "cancel before catalog" then cancel() end
    H.finish()
    eq(count("write"), requests_before, "nothing is sent before verification")

    if scenario == "cancel" then
        cancel()
    elseif scenario == "cancel after open" then
        controller.stopCatalog()
        cancel()
    elseif scenario ~= "cancel before catalog" then
        assert(not home_view.state.identity_job and not home_view.state.identity, "the catalog finished before verification")
        if scenario == "newer bookmark" then phone(uuid(1), 50) end
        if scenario == "book opens" then controller.stopCatalog() end
        local worker = H.workers[transfer.pid]
        if scenario == "unnamed account" then
            local stalled = coroutine.create(worker.task)
            assert(coroutine.resume(stalled))
            assert(coroutine.status(stalled) == "suspended", "the download has sent no data")
            H.run(1)
            finish()
            eq(count("write") - requests_before, 1, "Sync saves before an unnamed download sends data")
            assert(not home_view.state.identity, "the account still has no name")
            assert(coroutine.resume(stalled))
            assert(coroutine.status(stalled) == "dead")
        else
            worker.task()
        end
        local Sync = require("StorytellerBookSync")
        local scan, scanned = Sync.waitingPlaces
        if scenario == "scan fails" then
            Sync.waitingPlaces = function()
                scanned = true
                check(home_view.state.downloads[uuid(2)], "the verified download is recorded before the scan")
                error("fixture settings failure")
            end
        elseif scenario ~= "completion" and scenario ~= "unnamed account" then
            H.run(1)
            assert(not worker.ended and home_view.state.identity == renewed_account, "progress published the account")
            finish() -- settle any save before completion can announce the same account again
            if scenario == "progress" then eq(count("write") - requests_before, 1, "Sync resumes during the download") end
        end
        worker.ended = true
        H.run(1)
        Sync.waitingPlaces = scan
        if scenario == "scan fails" then
            check(scanned, "the pending Sync attempted a scan")
            local record = home_view.state.downloads[uuid(2)]
            check(record and H.files[record.path] and sidecars[record.path].storyteller_book_uuid == uuid(2),
                "a failed scan leaves the downloaded book and its Book link in place")
        end
    end
    finish()
    local saved = scenario == "progress" or scenario == "completion" or scenario == "cancel"
        or scenario == "cancel before catalog" or scenario == "unnamed account"
    eq(#identity_calls, scenario == "cancel after open" and 2 or 3, scenario .. ": the renewal and reconnect each asked once")
    eq(count("write") - requests_before, saved and 1 or 0, scenario .. ": only the original Sync can save once")
    eq(#queue, saved and 0 or 1, scenario .. ": only a successful save clears the queue")
    eq(pageAt(uuid(1)), saved and 30 or scenario == "newer bookmark" and 50 or 10, scenario .. ": server place")
end

-- Without Storyteller Sync, or with one that lacks this, Sync is as before.
start()
readOffline(A, uuid(1), 30)
package.loaded.StorytellerBookSync = {}
eq(sync(), 1, "a plugin without this step")
eq(view:catalogStatus(), "ready", "Sync itself works")
T.finish()
