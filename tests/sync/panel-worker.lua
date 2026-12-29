-- run-host:
-- covers: patches/2-fern-reading-sync.lua patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-suspend-sync.patch
-- covers: patches/storyteller-session-fixes.patch patches/storyteller-auto-sync-default.patch
-- covers: patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- The panel's Sync now row while Storyteller Sync works in a worker, with the plugin's own workers: Keep Kobo can be
-- cancelled during its check, and once the write has started the row says Saving… until the result is known.
-- Closing the panel loses neither the choice nor the accepted session. The plugin has the name KOReader gives it in a book.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, server = T.check, T.eq, W.server
local ReadingSync = T.patch("2-fern-reading-sync")
local register = T.use("registered")
local CANCEL, SAVING = "Checking… · Cancel", "Saving…"

local function panelRow(book)
    local row = { text = "Sync now", callback = function() book:compare(true) end }
    book.plugin.book_sync = book
    ReadingSync.answering(row, register(book.plugin.ui, { name = "storytellersync" }, book.plugin), "storytellersync")
    return row, { updateItems = function() end }
end
local function saved(book) return function() return book.keep_kobo_job == nil end end
local function written() return server.writes() == 1 end

-- In sync at page 10; the reader goes on to page 30 while another device saves page 20; Sync now offers the choice.
local function choose()
    W.page = 10
    server.forget()
    server.read_delay, server.write_delay = 0, 0
    server.put(10, 1000)
    local book = W.open()
    book:compare(false)
    assert(book.session and book.session.remote, "the initial session is accepted")
    W.page = 30
    server.put(20, 2000)
    local row, menu = panelRow(book)
    row.callback(menu)
    assert(book.compare_job, "Sync now uses the async comparison")
    W.wait(function() return book.dialog ~= nil end)
    assert(book.dialog.title:find("Choose a reading position", 1, true), "the choice is offered")
    return book, row, menu
end

-- Enough page turns for an automatic save, and the time it takes.
local function readOn(book)
    book.plugin.settings.auto_sync, book.plugin.settings.pages_before_update = true, 5
    for _ = 1, 5 do
        W.page = W.page + 1
        book:pageTurned(W.page)
    end
    W.pass(book.AUTO_SAVE_DELAY + 1)
    W.wait(W.idle)
end

-- ── Keep Kobo from the row ──────────────────────────────────────────────
local book, row, menu = choose()
server.read_delay = 1.5
W.tap(book.dialog, "Keep Kobo")
check(book.keep_kobo_job ~= nil, "Keep Kobo starts the check in a worker")
eq(row.mandatory_func(), CANCEL, "the row offers Cancel during the check")
row.callback(menu)
check(book.keep_kobo_job == nil and row.mandatory_func() == nil, "Cancel during the check stops it and clears the row")
check(W.collects(W.workers[#W.workers]), "its worker is collected")
W.pass(2)
check(server.writes() == 0 and server.get().locator.page == 20, "Cancel during the check writes nothing")
readOn(book)
check(server.writes() == 0 and server.get().locator.page == 20, "nor do the page turns after it")
menu:onCloseWidget()
book:close()
check(server.writes() == 0 and server.get().locator.page == 20, "nor does closing: Cancel takes the choice back")
book = W.reopen()
book:compare(false)
check(book.dialog ~= nil, "the next open asks")
book:dismiss()

-- The server has stored the write, but its answer takes a while.
book, row, menu = choose()
server.write_delay = 1.5
W.tap(book.dialog, "Keep Kobo")
W.wait(written)
check(book.keep_kobo_job ~= nil and server.get().locator.page == 30, "Storyteller accepted the write; Fern is still confirming it")
eq(row.mandatory_func(), SAVING, "the row says Saving… through the write")
local job, shown = book.keep_kobo_job, W.messages()
row.callback(menu)
check(book.keep_kobo_job == job and W.messages() == shown, "a tap during the save keeps the worker and opens no popup")
eq(row.mandatory_func(), SAVING, "the row still says Saving… after the tap")
W.wait(saved(book))
eq(row.mandatory_func(), "Pushed", "the row reports the save")
check(book.session.remote and book.session.remote.locator.page == 30, "the session holds the saved bookmark")
readOn(book)
check(server.writes() == 2 and server.get().locator.page == 35, "without Cancel, the same page turns save the page")
menu:onCloseWidget()

book, row, menu = choose()
server.write_delay = 1.5
W.tap(book.dialog, "Keep Kobo")
W.wait(written)
menu:onCloseWidget()
job = book.keep_kobo_job
check(job ~= nil, "closing the panel keeps the save running")
menu = { updateItems = function() end }
row.callback(menu) -- the first tap reveals the running save
eq(row.mandatory_func(), SAVING, "the reopened panel shows Saving…")
row.callback(menu)
eq(book.keep_kobo_job, job, "a tap in the reopened panel keeps the save running")
W.wait(saved(book))
eq(row.mandatory_func(), "Pushed", "the reopened row reports the save")
menu:onCloseWidget()

-- ── Sync now while Keep Kobo works ──────────────────────────────────────
W.page = 10
server.write_delay = 0
server.put(20, 1000)
book = W.open()
book:compare(false)
server.read_delay = 1.5
W.tap(book.dialog, "Keep Kobo")
assert(book.keep_kobo_job, "the check runs in a worker")
shown = W.messages()
book:compare(true) -- Sync now outside the panel
check(W.messages() == shown + 1 and W.said() == "Saving the Kobo position to Storyteller…", "Sync now during Keep Kobo shows a notice")
row, menu = panelRow(book)
job, shown = book.keep_kobo_job, W.messages()
row.callback(menu)
eq(row.mandatory_func(), SAVING, "the panel shows Saving… during the existing Keep Kobo worker")
row.callback(menu)
check(book.keep_kobo_job == job and W.messages() == shown, "a repeat tap keeps the existing job and opens no popup")
W.wait(saved(book))
W.wait(function() return row.mandatory_func() == nil end)
eq(W.said(), "Kobo position saved to Storyteller.", "Keep Kobo then reports its save")
menu:onCloseWidget()
server.read_delay = 0

-- ── The panel closes before the check has an answer ─────────────────────
for _, place in ipairs({ 20, 40 }) do
    W.page = 10
    server.forget()
    server.put(10, 1000)
    book = W.open()
    book:compare(false)
    local accepted = assert(book.session, "the initial session is accepted")
    W.page = 20
    row, menu = panelRow(book)
    server.put(place, 2000)
    row.callback(menu)
    assert(book.compare_job, "panel uses the async comparison")
    menu:onCloseWidget()
    shown = W.messages()
    W.wait(function() return book.compare_job == nil end)
    if place == 20 then
        check(not book.dialog and W.messages() == shown and book.session ~= accepted, "in sync: accepted without a word")
        W.page = 30
    else
        check(book.dialog and W.messages() == shown + 1, "another place: the choice opens over the book")
        eq(row.mandatory_func(), nil, "the row of the closed panel stays clear")
        W.tap(book.dialog, "Decide later")
    end
    book:close()
    eq(server.writes(), place == 20 and 1 or 0, "closing writes only over a bookmark the reader accepted")
end

-- ── Storyteller moves again after Keep Kobo, with the panel closed ──────
book, row, menu = choose()
server.read_delay = 1
W.tap(book.dialog, "Keep Kobo")
menu:onCloseWidget()
server.put(50, 3000)
W.wait(function() return not book.keep_kobo_job end)
local windows = W.k.ui.windows()
check(book.dialog and book.dialog == windows[#windows], "the new question opens over the book")
eq(server.writes(), 0, "nothing is written over the newer bookmark")
server.read_delay = 0
W.tap(book.dialog, "Keep Kobo")
W.wait(saved(book))
check(server.writes() == 1 and server.get().locator.page == 30, "and its Keep Kobo works without the panel")
book:close()

-- ── Sync now while an automatic save is being sent ──────────────────────
local function open()
    W.page = 10
    server.forget()
    server.read_delay, server.write_delay = 0, 0
    server.put(10, 1000)
    book = W.open()
    book:compare(false)
    row, menu = panelRow(book)
end
open()
book.plugin.settings.auto_sync, book.plugin.settings.pages_before_update = true, 1
server.write_delay = 2
W.page = 11
book:pageTurned(11)
W.pass(book.AUTO_SAVE_DELAY + 0.5)
assert(book.auto_job_writes, "the automatic save is on its way")
local said = W.messages()
row.callback(menu)
eq(row.mandatory_func(), "Checking… · Cancel", "Sync now waits for it on its row")
W.wait(W.idle)
eq(row.mandatory_func(), "In sync", "then the result")
eq(W.messages(), said, "without a window")
eq(server.writes(), 1, "the page is sent once")
book:close()

-- ── The Kobo sleeps during the check ────────────────────────────────────
for _, answers in ipairs({ true, false }) do
    open()
    local accepted = book.session
    server.read_delay = 1
    row.callback(menu)
    if answers then server.put(40, 2000) else server.answer = function() return false, "timeout" end end
    W.k.device.screen_saver_mode, shown = true, W.messages()
    W.wait(function() return not book.compare_job end)
    check(W.messages() == shown and not book.dialog and row.mandatory_func() == nil,
        (answers and "a choice" or "an error") .. " does not open over the Sleep screen")
    eq(book.session, accepted, "the accepted session stays")
    W.k.device.screen_saver_mode, server.answer = false, nil
    W.page = 12
    book:close()
    check(server.writes() == (answers and 0 or 1), "closing writes only over the bookmark the reader knows")
end
T.finish()
