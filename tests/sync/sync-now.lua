-- run-host:
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Storyteller Sync's checks behind Sync now: its question once Wi-Fi is back, the check in a worker while the reader
-- stays usable, cancelling it, and the quiet check when KOReader reloads the open book by itself, also
-- without Wi-Fi.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, server, k = T.check, T.eq, W.server, W.k
local connected = true
require("ui/network/manager").isConnected = function() return connected end

local function windows() return k.ui.windows() end
local function closeNotice() k.ui.manager:close(windows()[1]) end
local function settled(book) return function() return W.idle() and not book.compare_job end end
-- What the plugin's main module does when Wi-Fi connects, for the open book.
local function reconnect(book)
    connected = true
    if book.waiting_for_wifi and not k.device.screen_saver_mode then book:open() end
end

server.put(10, 1)
local book = W.open()
book:open()
W.wait(W.idle)
server.forget()

-- ── Sync now without Wi-Fi: it asks once Wi-Fi is back ──────────────────
connected = false
book:compare(true) -- what the row runs then
check(not book.compare_job and #windows() == 1 and W.page == 10, "offline comparison reports the existing error without moving")
eq(W.said(), "Could not check Storyteller. Check Wi-Fi and the book link.", "the error says why")
closeNotice()
server.put(40, 2)
reconnect(book)
W.wait(settled(book))
eq(server.requests(), 1, "reconnecting after an offline manual check compares once")
check(#windows() == 1 and book.dialog == windows()[1] and W.page == 10, "and asks which position to keep")
W.tap(book.dialog, "Decide later")
reconnect(book)
W.wait(W.idle)
eq(server.requests(), 1, "duplicate network events do not repeat the comparison")

connected = false
book:compare(true)
closeNotice()
server.put(10, 3)
reconnect(book)
W.wait(settled(book))
check(server.requests() == 2 and #windows() == 0 and book.session.remote.timestamp == 3,
    "a matching bookmark is accepted without a success notice")

-- The reader can ask for a visible comparison while a silent one, after a reload, is slow.
server.put(40, 4)
server.hang(true)
book.plugin.ui.reloading = true
book:open()
W.wait(function() return server.requests() == 3 end)
book.plugin.ui.reloading = nil
local silent, worker = book.compare_job, W.workers[#W.workers]
book:compareAsync()
check(book.compare_job and book.compare_job ~= silent, "a new manual check replaces a slow silent one")
check(W.collects(worker), "the replaced check's worker is stopped and collected")
server.hang(false)
W.wait(function() return not book.compare_job end)
check(server.requests() == 4 and #windows() == 1 and book.dialog == windows()[1], "the new manual check offers the choice")
book:dismiss()

-- A failed manual check must also preserve a reconnect owed to an offline book open.
connected = false
book:open()
W.wait(W.idle)
check(book.waiting_for_wifi, "an offline book open still waits for Wi-Fi")
book:compare(true)
check(book.waiting_for_wifi, "a failed manual check preserves the book open's reconnect")
closeNotice()
server.put(10, 1)
reconnect(book)
W.wait(W.idle)
check(not book.waiting_for_wifi and #windows() == 0, "the book open comparison still runs on connect")

-- ── Sync now on a slow server ───────────────────────────────────────────
server.forget()
server.put(40, 2)
server.hang(true)
book:compareAsync()
worker = W.workers[#W.workers]
check(book.compare_job and #windows() == 0 and W.page == 10, "the reader returns while the server is slow")
W.wait(function() return server.requests() == 1 end)
book:cancelComparison()
check(W.collects(worker), "the cancelled check's worker is stopped and collected")
check(#windows() == 0 and W.page == 10 and not book.compare_job, "cancel leaves the page and shows no choice")
server.hang(false)
book:compareAsync()
W.wait(settled(book))
check(#windows() == 1 and windows()[1].buttons and W.page == 10, "the comparison asks before moving")
local chooser = windows()[1]
check(chooser.dismissable and chooser.tap_close_callback, "outside taps and native close keys can exit the chooser")
eq(chooser.buttons[2][1].id, "close", "Decide later is the chooser's visible close action")
chooser.tap_close_callback()
check(book.dialog == nil and W.page == 10, "native dismissal follows Decide later without moving")
eq(#windows(), 1, "the native close hook owns removal of the widget")
k.ui.manager:close(chooser)
book:compareAsync()
W.wait(settled(book))
W.tap(book.dialog, "Decide later")
check(book.dialog == nil and #windows() == 0 and W.page == 10, "visible Decide later closes the chooser without moving")

-- ── KOReader reloads the open book by itself ────────────────────────────
-- ReaderUI:reloadDocument after a background re-layout: no new visit, so it must not ask again.
local function openWith(reloading)
    local opened = W.open()
    opened.plugin.ui.reloading = reloading
    opened:open()
    W.wait(settled(opened))
    return opened
end
server.forget()
local reloaded = openWith(true)
check(server.requests() == 1 and #windows() == 0 and W.page == 10 and not reloaded.dialog,
    "a reload checks Storyteller but does not ask again")
reloaded:close()
server.forget()
connected = false
reloaded = openWith(true)
reloaded.plugin.ui.reloading = nil
check(server.requests() == 0 and #windows() == 0 and reloaded.waiting_for_wifi, "a reload without Wi-Fi waits for it without a word")
reconnect(reloaded)
W.wait(settled(reloaded))
check(server.requests() == 1 and #windows() == 0 and not reloaded.dialog and not reloaded.waiting_for_wifi,
    "and its check once Wi-Fi is back does not ask either")
reloaded:close()
local fresh = openWith(nil)
check(#windows() == 1 and fresh.dialog == windows()[1] and W.page == 10, "a new open still asks")
fresh:dismiss()
eq(#windows(), 0, "dismissing it closes the choice")
T.finish()
