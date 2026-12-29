-- run-host:
-- covers: patches/*.lua patches/*.patch tests/phase9/support/account.lua tests/phase9/support/sync-input-probe.lua
-- covers: tests/sync/support/registered.lua tests/sync/support/storyteller.lua
-- tier: everyday
-- Only Sync on open and close moves the first comparison to a worker.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local A = T.use("account")()
local W, server = A.W, A.server
local measure, process = T.use("sync-input-probe"), T.use("process")
local api = require("StorytellerApi")
local title = "Invented local EPUB"
local match = { { uuid = "book", title = title, authors = {} } }
local requests, inline, delay, response
require("LocatorHelper").buildEpubSpine = function() return {} end
require("ui/network/manager").quietWifi = {
    connectFor = function() error("an unknown edition cannot start Wi-Fi") end,
}
function api.getBooks()
    local reply = response
    requests = requests + 1
    if coroutine.running() then
        W.sleep(delay)
    else
        inline = inline + 1
        if delay == 0.25 then process.usleep(delay * 1000000) end
    end
    if reply == 503 then return false, "HTTP error", 503 end
    return true, reply, 200
end
local function open(auto, boundary, reply, seconds, saved)
    A.settings.auto_sync_choice, A.settings.sync_on_book_boundaries = auto, boundary
    requests, inline, delay, response = 0, 0, seconds, reply
    server.forget()
    server.put(10, 1)
    A.open(saved or {}, title)
    return A.plugin.book_sync
end
local function close()
    if A.plugin.onCloseDocument then A.plugin:onCloseDocument() end
    A.plugin:onCloseWidget()
end
for _, mode in ipairs({
    { true, false, "automatic alone" }, { false, true, "boundaries alone" },
    { true, true, "both on" }, { false, false, "both off" },
}) do
    local auto, boundary, name = unpack(mode)
    for sample = 1, 5 do
        open(auto, boundary, {}, 0.25)
        local ms = measure(function() A.plugin:onReaderReady() end, name, sample)
        T.check(boundary and ms < 200 or not boundary and ms >= 250, name .. " first input timing")
        W.pass(3)
        local expected = boundary and 1 or auto and 2 or 1
        T.eq(requests, expected, name .. " catalog attempts on a miss")
        T.eq(inline, boundary and 0 or expected, name .. " inline attempts")
        T.eq(A.saved.storyteller_book_uuid, nil, name .. " leaves a miss unlinked")
        T.eq(server.requests(), 0, name .. " reads no position for a miss")
        close()
    end
    if not boundary then
        open(auto, boundary, match, 1)
        A.plugin:onReaderReady()
        W.pass(0.1)
        T.eq(inline, 1, name .. " links in the original opening call")
        T.eq(A.saved.storyteller_book_uuid, "book", name .. " keeps the original link")
        T.eq(server.requests(), auto and 1 or 0, name .. " reads only with Automatically sync")
        close()
    else
        for _, event in ipairs({ "answer", "error", "timeout", "closed", "account", "link", "unlink", "asleep", "offline" }) do
            local label = name .. " " .. event
            A.wifi.on = event ~= "offline"
            local book = open(auto, boundary, event == "error" and 503 or match, event == "timeout" and 28 or 1)
            A.plugin:onReaderReady()
            W.pass(0.1)
            T.eq(A.saved.storyteller_book_uuid, nil, label .. " waits for the worker")
            if event == "closed" then close()
            elseif event == "account" then A.plugin:accountChanged()
            elseif event == "link" then A.saved.storyteller_book_uuid = "manual"
            elseif event == "unlink" then A.saved.storyteller_book_unlinked = true
            elseif event == "asleep" then
                A.k.device.screen_saver_mode = true
                if A.plugin.onSuspend then A.plugin:onSuspend() end
            end
            W.pass(30)
            T.eq(requests, event == "offline" and 0 or 1, label .. " request count")
            T.eq(inline, 0, label .. " worker only")
            T.eq(A.saved.storyteller_book_uuid, event == "answer" and "book" or event == "link" and "manual" or nil,
                label .. " keeps only the current match")
            T.eq(server.requests(), event == "answer" and (auto or boundary) and 1 or 0, label .. " bookmark reads")
            T.check(not book.compare_job and not book.dialog, label .. " leaves no pending job or choice")
            A.k.device.screen_saver_mode = false
            if event ~= "closed" then close() end
            T.eq(server.writes(), 0, label .. " no position change")
            A.wifi.on = true
        end
    end
end
-- An opening that becomes linked uses the starting page just as a prompt answer would.
for _, auto in ipairs({ true, false }) do
    local book = open(auto, true, match, 1)
    server.answer = server.get()
    server.answer.locator.locations.totalProgression = 0.101
    A.plugin:onReaderReady()
    W.pass(0.1)
    W.page = 11
    A.ui.rolling.xpointer = "/p11"
    if A.plugin.onPageUpdate then A.plugin:onPageUpdate(11) end
    W.pass(3)
    T.eq(requests, 1, "turning during the lookup needs only one catalog")
    T.eq(server.writes(), 0, "finishing the lookup cannot push a turn")
    T.check(book:comparedSession() and not book.dialog, "the bookmark still falls on the opening page")
    close()
    T.eq(server.get().locator.page, 11, "the usual close saves the turn")
    server.answer = nil
end
-- Page 10 meant a different place before the text was laid out again.
for _, change in ipairs({ "page count", "same count", "same number" }) do
    local book = open(true, true, match, 1)
    local locator = require("LocatorHelper")
    local resolve = locator.getPageFromLocator
    local pages, hash, landing = 100, 1, 19
    function A.ui.document:getPageCount() return pages end
    function A.ui.document:getDocumentRenderingHash(extended) return extended and hash end
    function locator.getPageFromLocator() return landing end
    server.put(19, 1)
    server.read_delay = 1
    A.plugin:onReaderReady()
    W.pass(change == "page count" and 0.1 or 1.5)
    if change == "page count" then pages = 50 else hash = 2 end
    W.page, landing = change == "same number" and 10 or 5, 10
    W.pass(3)
    T.check(book.dialog and book.dialog.kobo_locator.page == W.page, change .. " asks about the live position")
    if book.dialog then
        T.eq(select(2, book.dialog.where()), 10, "the sheet resolves the new landing")
        hash, landing = 3, 12
        T.eq(select(2, book.dialog.where()), 12, "a second layout with the same page count updates the sheet")
        W.tap(book.dialog, "Decide later")
    end
    close()
    T.eq(server.writes(), 0, change .. " sends nothing on close")
    T.eq(server.get().locator.page, 19, change .. " preserves Storyteller")
    server.read_delay, locator.getPageFromLocator = 0, resolve
end
-- The reader can replace a silent lookup from the panel. Even delivery
-- of the old callback must leave the new job in charge.
local jobs = require("StorytellerBookmarkJob")
local start, reply, answer = jobs.start
function jobs.start(work, done, ...)
    reply = done
    return start(work, function(result)
        answer = result
        done(result)
    end, ...)
end
local book = open(true, true, match, 1)
A.plugin:onReaderReady()
W.pass(0.1)
local stale = reply
response = {}
A.panel()
A.tap("sync")
W.pass(0.1)
local replacement = book.compare_job
stale({ uuid = "book", link = { storyteller_book_uuid = "book" } })
T.check(replacement and replacement == book.compare_job, "the old callback leaves Sync now running")
W.pass(3)
T.eq(A.saved.storyteller_book_uuid, nil, "the new request found no match")
T.eq(server.requests(), 0, "the stale result cannot start a bookmark read")
A.close()
close()

for _, auto in ipairs({ true, false }) do
    book = open(auto, true, match, 1)
    A.plugin:onReaderReady()
    W.pass(0.1)
    stale = reply
    A.plugin:onNetworkDisconnecting()
    A.wifi.on = false
    W.pass(2)
    T.eq(A.saved.storyteller_book_uuid, nil, "a disconnected request cannot link")
    A.wifi.on = true
    A.plugin:onNetworkConnected()
    W.pass(0.1)
    replacement = book.compare_job
    stale({ uuid = "stale" })
    T.check(replacement and replacement == book.compare_job, "the old callback cannot stop a reconnect")
    server.put(40, 100)
    W.page = 11
    W.pass(3)
    T.eq(requests, 2, "one worker per connected attempt")
    T.eq(inline, 0, "the retry also runs in a worker")
    T.check(book.dialog and book.dialog.kobo_locator.page == 11 and book.session.position.page == 11, "a competing bookmark asks against the live page")
    if book.dialog then W.tap(book.dialog, "Decide later") end
    close()
    T.eq(server.writes(), 0, "Decide later keeps the other reading position")
end
local file = A.ui.document.file
local editions = {
    { uuid = "original", title = title, authors = {}, ebook = { fileSize = 100 } },
    { uuid = "replacement", title = title, authors = {}, ebook = { fileSize = 200 } },
}
for _, auto in ipairs({ true, false }) do
    A.sizes[file] = 100
    book = open(auto, true, editions, 1)
    A.plugin:onReaderReady()
    W.pass(0.1)
    A.sizes[file] = 200
    answer = nil
    W.pass(3)
    T.eq(answer and answer.uuid, "original", "the worker matches the size captured with the title")
    T.eq(A.saved.storyteller_book_uuid, nil, "a replacement at the same path invalidates the match")
    T.check(not book.session and not book.dialog, "the replacement never supplies the reading position")
    T.eq(server.requests(), 0, "no bookmark request for a replaced file")
    close()
    A.sizes[file] = 100
    book = open(auto, true, editions, 1)
    server.read_delay = 2.5
    A.plugin:onReaderReady()
    W.pass(1.5)
    T.check(book.compare_job and server.requests() == 1, "the first bookmark read runs in the worker")
    T.eq(A.saved.storyteller_book_uuid, "original", "a stable file selects the edition of its size")
    W.page = 11
    if A.plugin.onPageUpdate then A.plugin:onPageUpdate(11) end
    W.pass(3)
    server.read_delay = 0
    T.check(book:comparedSession() and not book.dialog, "the starting page still matches after a turn")
    close()
    T.eq(server.get().locator.page, 11, "close saves a turn during the first bookmark read")
end

local manager = A.k.ui.manager
for _, auto in ipairs({ true, false }) do
    A.sizes[file] = 100
    book = open(auto, true, editions, 1)
    server.read_delay = 2.5
    A.plugin:onReaderReady()
    W.pass(1.5)
    T.eq(server.requests(), 1, "the second worker has started")
    A.sizes[file], W.page = 200, 11
    W.pass(3)
    server.read_delay = 0
    T.check(not book:comparedSession() and not book.dialog, "a replacement during the bookmark read rejects the reply")
    close()
    T.eq(server.writes(), 0, "close cannot save under the replaced file's link")

    for _, busy in ipairs({ "panel", "hold", "close" }) do
        book = open(auto, true, match, 1)
        server.put(40, 2)
        A.plugin:onReaderReady()
        W.pass(0.1)
        local panel = {}
        local gesture = { contact_count = busy == "hold" and 1 or 0 }
        A.k.device.input.gesture_detector = gesture
        manager:show(A.ui)
        if busy ~= "hold" then manager:show(panel) end
        W.pass(2)
        T.check(not book.dialog, "a late choice waits during " .. busy)
        if busy == "close" then close() end
        if busy ~= "hold" then manager:close(panel) end
        gesture.contact_count, W.page = 0, 12
        W.pass(1)
        if busy == "close" then
            T.check(not book.dialog and not book.compare_job, "closing cancels the waiting choice")
        else
            T.check(book.dialog and book.dialog.kobo_locator.page == 12, "the choice uses the visible page after " .. busy)
            if book.dialog then W.tap(book.dialog, "Decide later") end
            close()
        end
        manager:close(A.ui)
        T.eq(server.requests(), 1, "waiting never repeats the bookmark read")
        T.eq(server.writes(), 0, "waiting never sends a position")
    end
end
-- The playback bar remains in the window stack even with No player.
for _, form in ipairs({ "bottom player", "minified player", "No player", "text-to-speech", "dialog", "long panel" }) do
    book = open(true, true, match, 1)
    server.put(40, 1)
    local places, page_reads = 0, 0
    local localPosition = book.localPosition
    function book:localPosition()
        places = places + 1
        return localPosition(self)
    end
    local currentPage = A.ui.document.getCurrentPage
    function A.ui.document:getCurrentPage()
        page_reads = page_reads + 1
        return currentPage(self)
    end
    A.plugin:onReaderReady()
    W.pass(0.1)
    local player = { visible = true, _none = form == "No player", _tiny = form == "minified player" }
    local owner = form == "text-to-speech" and "sync_controller" or "media_sync"
    A.ui.audiobook = { [owner] = { playback_bar = player } }
    local long_visit = form == "long panel"
    local other = (form == "dialog" or long_visit) and {} or nil
    manager:show(A.ui)
    if other then manager:show(other) end
    manager:show(player)
    if not long_visit then W.page = 12 end
    W.pass(2)
    if other then
        T.check(not book.dialog, form .. " under the player still takes priority")
        if long_visit then
            T.eq(server.requests(), 1, "the bookmark arrived during the panel visit")
            places, page_reads = 0, 0
            W.pass(24)
            T.check(book.compare_job and not book.dialog, "the answer is still waiting after 26 seconds")
            T.eq(places, 0, "waiting builds no positions")
            T.eq(page_reads, 0, "waiting reads no pages")
            W.page = 12
        end
        manager:close(other)
        W.pass(1)
    end
    T.check(not book.compare_job, form .. " leaves no retry running")
    T.eq(server.requests(), 1, form .. " uses one bookmark read")
    T.eq(server.writes(), 0, form .. " never chooses for the reader")
    T.check(book.dialog and book.dialog.kobo_locator.page == 12, form .. " offers a choice on the visible page")
    if book.dialog then
        W.tap(book.dialog, "Keep Kobo")
        W.pass(2)
        if long_visit then
            T.eq(server.writes(), 1, "Keep Kobo makes the first save after the wait")
            T.eq(server.get().locator.page, 12, "the first save uses the page shown in the position sheet")
        end
        for page = 13, 17 do W.page = page; A.plugin:onPageUpdate(page) end
        W.pass(12)
        T.eq(server.get().locator.page, 17, form .. " allows automatic saves after the choice")
    end
    close()
    manager:close(player)
    manager:close(A.ui)
end
T.finish()
