-- run-host:
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- "Sync on open and close" of Storyteller Sync: the check when a book opens, each answer to the choice between the
-- two positions (Keep Kobo, Use Storyteller, Decide later), and the write when the book closes.
-- A Keep Kobo choice stands until it is saved: also when the save fails, or the book closes too soon or offline.
-- The rule behind every case: a write never replaces a bookmark that this session has not accepted, and a bookmark
-- the reader has accepted does not come back as a question.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, server = T.check, T.eq, W.server
local network = require("ui/network/manager")
local SAVED, OFFLINE = "Kobo position saved to Storyteller.", "Could not check Storyteller. Check Wi-Fi and the book link."

local function stored() local bookmark = server.get(); return bookmark and bookmark.locator.page end
-- The bookmark of another device, as old as the case says, then the book opened at a page of the Kobo.
local function open(page, remote_page, time, fields)
    W.page = page
    server.forget()
    server.put(remote_page, time or 1)
    local book = W.open(fields)
    book:open()
    W.wait(W.idle)
    return book
end
local function asks(book) return book.dialog ~= nil and book.dialog.title:find("Choose a reading position", 1, true) ~= nil end
local function saving(book) return function() return book.keep_kobo_job == nil end end
local function keepKobo(book) W.tap(book.dialog, "Keep Kobo"); W.wait(saving(book)) end
-- The time sent with the newest write, whether or not the server took it.
local function sent() local times = select(3, server.requests()); return times[#times] end
-- What a new visit to the book shows.
local function reopened()
    local before = W.messages()
    local book = W.reopen()
    book:open()
    W.wait(W.idle)
    local said = W.messages() > before and W.said() or "nothing"
    book:close()
    return said
end

-- ── Open and close ──────────────────────────────────────────────────────
local book = open(10, 10)
check(not book.dialog and server.requests() == 1 and server.writes() == 0, "same page on both: one read, no question")
W.page, server.read_delay = 12, 0.4
local began = W.k.clock / 1000
book:close()
server.read_delay = 0
eq(stored(), 12, "closing writes the page reached")
eq(server.writes(), 1, "once")
eq(sent(), began, "a write carries the time its read began, so the server can refuse it if a newer one came since")

book = open(10, nil)
W.page = 20
book.plugin.settings.auth_token = "changed account"
book:close()
eq(server.writes(), 0, "a new account cannot reuse the current session's baseline")

book = open(10, nil)
W.page = 11
W.pass(60) -- a while after the book opened
began = W.k.clock / 1000
book:close()
check(server.writes() == 1 and stored() == 11, "no bookmark yet: closing writes the first one")
eq(sent(), began, "with the time of the check at closing")

book = open(10, 10)
server.answer, W.page = function() return false, "error", 503 end, 13
book:close()
server.answer = nil
eq(server.writes(), 0, "a failed check at close writes nothing")

network.isConnected = function() return false end
book = open(10, 10)
network.isConnected = function() return true end
W.page = 13
book:close()
check(server.requests() == 0 and server.writes() == 0, "opened offline: closing neither reads nor writes")

W.page = 10
server.forget(); server.put(17, 1)
book = W.open()
book:open()
book:close()
W.wait(W.idle)
check(not book.dialog and server.requests() == 0 and server.writes() == 0, "closed before its check ran: nothing happens")

book = open(10, 12, 1, { settings = { server_url = "https://fixture.invalid", auth_token = "token", sync_on_book_boundaries = false } })
check(server.requests() == 0 and server.writes() == 0, "switched off: no check")

-- ── Use Storyteller ─────────────────────────────────────────────────────
book = open(10, 40)
check(book.dialog.title:find("10.0%", 1, true) and book.dialog.title:find("40.0%", 1, true), "the choice names both positions")
W.tap(book.dialog, "Use Storyteller")
check(W.page == 40 and server.writes() == 0, "Use Storyteller moves the reader and writes nothing")
book:close()
eq(server.writes(), 0, "adopting a bookmark is not a new local reading session")

-- A bookmark in a file this EPUB lacks resolves to no page: the jump falls back to the percentage, which
-- lands nearby.
local Locator = require("LocatorHelper")
local function unresolved(jump)
    local resolve = Locator.getPageFromLocator
    function Locator.getPageFromLocator(at) return at.href == "ch1" and at.page or nil end
    W.page = 10
    server.forget(); server.put(20, 1000, "missing")
    local opened = W.open({ engine = { syncToRemoteLocator = jump } })
    opened:compare(false)
    assert(asks(opened), "the choice is offered")
    return opened, function() Locator.getPageFromLocator = resolve end
end
local restore
book, restore = unresolved(function(_, at) W.page = math.floor(at.locations.totalProgression * 100) + 1 end)
W.tap(book.dialog, "Use Storyteller")
W.page = 30 -- the reader reads on from where the jump landed
book:close()
check(server.writes() == 1 and stored() == 30, "a jump that landed nearby: close saves page 30")
eq(reopened(), "nothing", "a jump that landed nearby: reopening shows no prompt")
restore()
-- A jump that doesn't move the reader accepts nothing, so reading on from the Kobo page doesn't overwrite the
-- bookmark the reader chose. The page before the jump counts, not the one from when the choice opened.
for _, case in ipairs({ { "a jump that didn't move the reader" }, { "a no-op jump after a page turn under the dialog", turned = 12 } }) do
    book, restore = unresolved(function() end)
    W.page = case.turned or W.page
    W.tap(book.dialog, "Use Storyteller")
    check(book.session.remote == nil, case[1] .. " accepts nothing")
    W.page = 30
    book:close()
    check(server.writes() == 0 and stored() == 20, case[1] .. ": close then keeps the chosen server page 20")
    restore()
end

-- ── Decide later ────────────────────────────────────────────────────────
book = open(10, 10)
W.page = 18
server.put(20, 2)
book:close()
check(server.writes() == 0 and not book.dialog, "another device moved on while reading: closing writes nothing and asks nothing")
book = open(18, 20, 2)
check(book.dialog and server.writes() == 0, "the next open asks")
W.tap(book.dialog, "Decide later")
W.page = 19
book:close()
eq(server.writes(), 0, "deferring a conflict must keep both bookmarks")

-- ── Keep Kobo ───────────────────────────────────────────────────────────
book = open(44, 32)
W.pass(60) -- the choice stays open for a while
began = W.k.clock / 1000
keepKobo(book)
eq(sent(), began, "Keep Kobo sends the time its check began")
check(W.page == 44 and server.writes() == 1 and stored() == 44, "Keep Kobo writes the Kobo page and stays on it")
W.page = 45
book:close()
check(server.writes() == 2 and stored() == 45, "closing then writes the page reached since")

book = open(10, 20)
local before = W.messages()
server.read_delay = 0.3
keepKobo(book)
server.read_delay = 0
check(stored() == 10 and W.said() == SAVED, "Keep Kobo without a page turn saves page 10")
check(book.session.remote and book.session.remote.locator.page == 10 and book.session.remote.checked_at ~= nil,
    "a successful readback is the session's bookmark")
eq(W.messages(), before + 1, "one notice")
book:close()
eq(server.writes(), 1, "closing on that page writes nothing more")

-- The write arrived, but the check after it failed: the server holds what was sent.
book = open(10, 20, 1000)
server.answer = function()
    if server.writes() > 0 then return false, nil, 503 end
    return true, server.get(), 200
end
keepKobo(book)
server.answer = nil
assert(stored() == 10, "the Keep Kobo write reached the server")
eq(W.said(), SAVED, "readback failed: the user was told the Kobo position was saved")
check(server.requests() == 3 and book.session.remote and book.session.remote.checked_at == nil
        and book.session.remote.timestamp == server.get().timestamp,
    "readback failed: the session's bookmark is what was sent, not what was read")
W.page = 30
book:close()
check(server.writes() == 2 and stored() == 30, "readback failed: close saves page 30")
eq(reopened(), "nothing", "readback failed: reopening shows no prompt")

-- The page turns, by hand or by narration, before the server has answered.
book = open(10, 20, 1000)
server.read_delay = 0.3
W.tap(book.dialog, "Keep Kobo")
assert(book.keep_kobo_job, "the check runs in a worker")
W.pass(0.1)
W.page = 11
W.wait(saving(book))
server.read_delay = 0
eq(server.writes(), 0, "page turned during the check: the old page is not written")
W.page = 40
book:close()
check(server.writes() == 1 and stored() == 40, "page turned during the check: close saves page 40")
eq(reopened(), "nothing", "page turned during the check: reopening shows no prompt")
book = open(10, 20, 2000)
W.page = 12
keepKobo(book)
check(book.session.remote and book.session.remote.locator.page == 20, "page moved under the dialog: the shown bookmark is accepted")
eq(server.writes(), 0, "page moved under the dialog: the old page is not written")
W.page = 40
book:close()
check(server.writes() == 1 and stored() == 40, "page moved under the dialog: close saves page 40")

-- Another device writes while the choice is open, or right after the Kobo's own write.
book = open(10, 15)
server.put(21, 2)
keepKobo(book)
check(server.writes() == 0 and book.dialog and book.dialog.title:find("21.0%", 1, true), "a stale choice is asked again with the new position")
server.refuse = 409
W.pass(60)
began = W.k.clock / 1000
keepKobo(book)
eq(sent(), began, "asked again, the write carries the time of the new check")
server.refuse = nil
check(server.writes() == 1 and stored() == 21 and W.page == 10, "a refused write changes neither position")
eq(W.said(), "Could not confirm the Storyteller save. The Kobo position was kept.", "and says so")
book:close()
check(server.writes() == 2 and stored() == 10, "a refused write: closing, the next save, tries again from the same page")
eq(reopened(), "nothing", "a refused write: reopening shows no prompt")
book = open(10, 15)
server.answer = function()
    if server.writes() == 1 then server.put(22, 28000) end
    return true, server.get(), 200
end
keepKobo(book)
server.answer, W.page = nil, 11
book:close()
check(server.writes() == 1 and stored() == 22, "do not adopt an intervening remote write")

-- ── Keep Kobo, and the save doesn't get through ─────────────────────────
-- The choice stands until the Kobo position is on Storyteller: each later save tries again, and only a newer
-- position there brings the question back.
local connected = true
network.isConnected = function() return connected end
local ASKS = "Choose a reading position"
local function asked(said) return said:find(ASKS, 1, true) ~= nil end
local function entry(at) return at.plugin.ui.doc_settings:readSetting("storyteller_kept_kobo") end
local function answer(ok, status) return function() return ok, ok and server.get() or nil, status end end

-- The book closes before the save is done.
book = open(10, 20)
server.read_delay = 1
W.tap(book.dialog, "Keep Kobo")
W.pass(0.1)
assert(book.keep_kobo_job and server.writes() == 0, "the check still runs")
before = W.messages()
book:close()
server.read_delay = 0
check(server.writes() == 1 and stored() == 10, "closed during the check: closing saves the Kobo page")
W.wait(W.idle)
check(server.writes() == 1 and W.messages() == before, "closed during the check: one write, and no notice")
check(W.collects(W.workers[#W.workers]), "closed during the check: its worker is collected")
eq(reopened(), "nothing", "closed during the check: reopening shows no prompt")

book = open(10, 20)
server.write_delay = 1
W.tap(book.dialog, "Keep Kobo")
W.wait(function() return server.writes() == 1 end)
book:close()
server.write_delay = 0
W.wait(W.idle)
check(server.writes() == 1 and stored() == 10, "closed while the write is confirmed: the same page is not sent twice")
eq(reopened(), "nothing", "closed while the write is confirmed: reopening shows no prompt")

book = open(10, 20)
server.read_delay = 1
W.tap(book.dialog, "Keep Kobo")
W.pass(0.1)
server.put(22, 2)
book:close()
server.read_delay = 0
check(server.writes() == 0 and stored() == 22, "another device saved during the check: closing keeps its position")
check(asked(reopened()), "another device saved during the check: reopening asks")

-- No network until after the book is closed: the choice waits in the book's settings.
local function keptOffline(page)
    book = open(10, 20)
    connected = false
    W.tap(book.dialog, "Keep Kobo")
    assert(W.said():find("The Kobo position was kept.", 1, true) and server.requests() == 1, "told that nothing was saved")
    W.page = page or W.page
    book:close()
    connected = true
    assert(server.writes() == 0 and stored() == 20, "nothing reaches the server")
end
for _, case in ipairs({ { 10, "on the same page" }, { 30, "after reading on" } }) do
    keptOffline(case[1])
    book = W.reopen()
    before = W.messages()
    book:open()
    W.wait(W.idle)
    check(not book.dialog and W.messages() == before and W.page == case[1], "kept offline, closed " .. case[2] .. ": reopening asks nothing")
    book:close()
    check(server.writes() == 1 and stored() == case[1], "kept offline, closed " .. case[2] .. ": the next visit saves that page")
    eq(entry(book), nil, "kept offline, closed " .. case[2] .. ": then nothing is left in the book's settings")
    book = W.reopen()
    book:open()
    W.wait(W.idle)
    book:close()
    eq(server.writes(), 1, "kept offline, closed " .. case[2] .. ": and only once")
end
keptOffline()
connected = false
book = W.reopen()
book:open()
W.wait(W.idle)
W.page = 14
book:close()
connected = true
eq(reopened(), "nothing", "a second visit without a network: the third shows no prompt")
eq(stored(), 14, "a second visit without a network: the third saves the page")
keptOffline()
server.put(25, 2)
check(asked(reopened()), "kept offline, then another device saved: reopening asks")
check(server.writes() == 0 and stored() == 25, "kept offline, then another device saved: its position stays")
keptOffline()
server.put(25, 2)
book = W.reopen()
book:open()
W.wait(W.idle)
check(asks(book) and book.session.remote == nil, "that question accepts nothing until it is answered")
book:close()
keptOffline()
W.page = 1
check(asked(reopened()), "kept offline, then the progress was reset: reopening asks, as the choice was about another page")
check(server.writes() == 0 and stored() == 20, "kept offline, then the progress was reset: nothing is saved over Storyteller")
keptOffline()
connected = false
book = W.reopen()
book:open()
W.wait(W.idle)
W.page, connected = 14, true
before = W.messages()
book:open() -- as when Wi-Fi connects
W.wait(W.idle)
eq(W.messages(), before, "kept offline, then Wi-Fi connects in the next visit: no prompt, also after reading on")
book:close()
eq(stored(), 14, "kept offline, then Wi-Fi connects in the next visit: closing saves the page")
keptOffline()
server.put(10, 2)
eq(reopened(), "nothing", "kept offline, and another device came to the same page: nothing to ask")
eq(server.writes(), 0, "kept offline, and another device came to the same page: nor to save")
keptOffline()
book = W.reopen()
book:open()
book:close()
book.plugin.ui.document = nil -- as KOReader closes it
W.wait(W.idle)
eq(reopened(), "nothing", "a visit closed before its check ran leaves the choice alone")
keptOffline()
book = W.reopen()
book:open()
W.wait(W.idle)
server.refuse = 500
book:close()
server.refuse = nil
check(stored() == 20 and entry(book) ~= nil, "kept offline, then closing can't save it either: the choice stays with the book")
eq(reopened(), "nothing", "kept offline, then closing can't save it either: the visit after that shows no prompt")
eq(stored(), 10, "kept offline, then closing can't save it either: and saves the page")

-- An entry that can't be a choice counts as none.
for _, damaged in ipairs({ true, false, 7, "text", {} }) do
    local name = "a damaged entry (" .. (type(damaged) == "table" and "empty table" or tostring(damaged)) .. "): "
    W.page = 10
    server.forget()
    server.put(20, 1)
    book = W.open(nil, { storyteller_book_uuid = "book", storyteller_kept_kobo = damaged })
    book:open()
    local ok, err = pcall(W.wait, W.idle)
    check(ok, name .. "the check at open ends without an error" .. (ok and "" or ": " .. tostring(err)))
    check(asks(book), name .. "and asks")
    eq(entry(book), nil, name .. "the entry is removed")
    book:close()
end

-- Another account or another book link takes an unsaved choice back, also when no save is running.
local function failedSave()
    book = open(10, 20)
    server.answer = answer(false, 503)
    keepKobo(book)
    server.answer = nil
    assert(stored() == 20 and not book.keep_kobo_job, "the save failed")
end
local function use(uuid, token) -- as Link this book, Login and Logout do
    book:cancelKeepKobo()
    book.plugin.ui.doc_settings:saveSetting("storyteller_book_uuid", uuid)
    book.plugin.settings.auth_token = token
end
failedSave()
use("other", "token")
eq(entry(book), nil, "another book link after a failed save: the choice is gone from the book's settings")
server.put(nil)
book:compare(false)
book:close()
eq(server.writes(), 0, "another book link after a failed save: closing writes no unchanged page to a book without a position")
failedSave()
use("other", "token")
use("book", "token")
W.page = 12
book:close()
check(server.writes() == 0 and stored() == 20, "linked to another book and back: closing writes nothing over Storyteller")
check(asked(reopened()), "linked to another book and back: reopening asks")
failedSave()
use("book", nil)
use("book", "new token")
book:compare(false)
check(asks(book), "Logout and Login after a failed save: the next check asks")
book:close()
check(server.writes() == 0 and stored() == 20, "Logout and Login after a failed save: nothing is saved without an answer")
keptOffline()
book = W.reopen()
use("other", "token") -- before the check at open has read the entry
book:open()
W.wait(W.idle)
check(asks(book), "another book link before the check at open: it asks")
book:close()
failedSave()
W.page = 14
check(asked(reopened()), "Fern ended without closing the book, after reading on from an unsaved choice: the next open asks")
check(server.writes() == 0 and stored() == 20, "and nothing is overwritten")
-- Logout and Login on Home can't reach the book's settings, so another account meets the stored choice.
local another = { settings = { server_url = "https://fixture.invalid", auth_token = "another account" } }
keptOffline()
server.put(20, 2)
book = W.reopen(another)
book:open()
W.wait(W.idle)
check(asks(book), "a stored choice, and another account's position on the same page: asks")
book:close()
check(server.writes() == 0 and stored() == 20, "a stored choice, and another account's position on the same page: it stays")
keptOffline()
server.put(nil)
book = W.reopen(another)
book:open()
W.wait(W.idle)
eq(entry(book), nil, "a stored choice, and Storyteller has no position: the choice no longer counts")
book:close()
eq(server.writes(), 0, "a stored choice, and Storyteller has no position: closing writes no unchanged page")

-- The save fails while the book stays open.
for _, case in ipairs({
    { "a failed check", function() server.answer = answer(false, 503) end },
    { "a refused write", function() server.refuse = 409 end },
    { "a server error on the write", function() server.refuse = 500 end },
}) do
    for _, page in ipairs({ 10, 30 }) do
        book = open(10, 20)
        case[2]()
        keepKobo(book)
        server.answer, server.refuse = nil, nil
        assert(stored() == 20 and W.said():find("The Kobo position was kept.", 1, true), "the save failed")
        W.page = page
        local tried = server.writes()
        book:close()
        check(server.writes() == tried + 1 and stored() == page, case[1] .. ": closing saves page " .. page)
        eq(entry(book), nil, case[1] .. ": then nothing is left in the book's settings")
        eq(reopened(), "nothing", case[1] .. ": reopening shows no prompt")
    end
    book = open(10, 20)
    case[2]()
    keepKobo(book)
    server.answer, server.refuse = nil, nil
    server.put(22, 2)
    local tried = server.writes()
    W.page = 30
    book:close()
    check(server.writes() == tried and stored() == 22, case[1] .. ", then another device saved: its position stays")
    check(asked(reopened()), case[1] .. ", then another device saved: reopening asks")
end
-- A slow server: the write arrived, its answer never did.
book = open(10, 20)
server.write_delay = 40
W.tap(book.dialog, "Keep Kobo")
W.wait(saving(book), 40)
server.write_delay = 0
assert(stored() == 10 and W.said():find("Could not confirm", 1, true), "the answer to the write was lost")
W.wait(W.idle, 40)
W.page = 30
book:close()
check(server.writes() == 2 and stored() == 30, "a lost answer: closing goes on from this Kobo's own write")
eq(reopened(), "nothing", "a lost answer: reopening shows no prompt")
book = open(10, 20)
server.write_delay = 40
W.tap(book.dialog, "Keep Kobo")
W.wait(saving(book), 40)
server.write_delay = 0
W.wait(W.idle, 40)
connected, W.page = false, 30
book:close()
connected = true
eq(reopened(), "nothing", "a lost answer, closed offline: reopening knows this Kobo's own write")
check(server.writes() == 2 and stored() == 30, "a lost answer, closed offline: the next visit saves the page")
-- Sync now is the reader's own request: it shows both positions, and the newest answer counts.
book = open(10, 20)
server.answer = answer(false, 503)
keepKobo(book)
server.answer = nil
book:compare(true)
check(asks(book), "Sync now after a failed save offers the choice")
W.tap(book.dialog, "Decide later")
book:close()
check(server.writes() == 0 and stored() == 20, "Decide later then takes the choice back")
check(asked(reopened()), "and reopening asks")

-- The page moves, then the reader goes back to the one the choice was made on.
for _, moved in ipairs({ "under the choice", "during the check" }) do
    book = open(10, 20)
    server.read_delay = 0.3
    if moved == "under the choice" then W.page = 12 end
    W.tap(book.dialog, "Keep Kobo")
    W.pass(0.1)
    W.page = 12
    W.wait(saving(book))
    server.read_delay = 0
    assert(server.writes() == 0, "the save was left to the next one")
    W.page = 10
    book:close()
    check(server.writes() == 1 and stored() == 10, "page moved " .. moved .. " and back: closing saves the first page")
    eq(reopened(), "nothing", "page moved " .. moved .. " and back: reopening shows no prompt")
end
network.isConnected = function() return true end

-- ── A bookmark with null or missing fields ──────────────────────────────
-- LuaJSON decodes null to a function, json.util.null. Such a bookmark arrived with HTTP 200, so it is a
-- server position and not a failed check.
local null = require("json.util").null
assert(type(null) == "function", "LuaJSON's null sentinel is a function")
for _, case in ipairs({
    { "fragments null", "20.0%", locations = { totalProgression = 0.2, fragments = null } },
    { "totalProgression null", "Unknown", locations = { totalProgression = null, fragments = { "#p1" } } },
    { "no locations", "Unknown" },
}) do
    W.page = 10
    server.answer = { locator = { href = "ch1", page = 20, locations = case.locations }, timestamp = 1000 }
    book = W.open()
    book:compare(true) -- "Sync now"
    check(book.session ~= nil and W.said() ~= OFFLINE, case[1] .. ": a 200 bookmark is read as a server position, not a Wi-Fi failure")
    check(asks(book) and book.dialog.title:find("Storyteller: " .. case[2], 1, true), case[1] .. ": and offered as one")
    local left = false
    for _, value in pairs(book.dialog.storyteller_locator.locations) do left = left or value == null end
    check(not left, case[1] .. ": no null is left in it")
    book:close()
end
-- A null in a field the plugin doesn't use stays in the bookmark, and never reaches the book's settings.
W.page = 10
server.answer = { locator = { href = "ch1", page = 20, locations = { totalProgression = 0.2 }, text = { after = null } }, timestamp = 1000 }
book = W.open()
book:compare(false)
network.isConnected = function() return false end
W.tap(book.dialog, "Keep Kobo")
book:close()
network.isConnected = function() return true end
eq(reopened(), "nothing", "a null elsewhere in the bookmark: the choice is read back from the book's settings")
server.answer = nil
T.finish()
