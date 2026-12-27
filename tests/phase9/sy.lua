-- run-host:
-- covers: patches/*.lua patches/*.patch patches/storyteller-home/*.lua icons/lucide-fine/*.svg
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-mono-ledge.png
-- covers: assets/home-backgrounds/shelf-wood.jpg tests/phase9/support/account.lua tests/home/s*/bars.lua
-- covers: tests/sync/support/registered.lua tests/sync/support/storyteller.lua
-- covers: tests/support/grid.lua tests/support/registry.lua
-- tier: everyday
-- Sync now with Wi-Fi off, in a book and on Home: it turns Wi-Fi on at once, once, and only for the reader's own tap;
-- what the rows of the reading position answer, and when a window opens. First Fern's own Wi-Fi start over the real
-- quiet Wi-Fi and an invented radio, then the page and the footer over a stand-in for that start. How it looks is
-- drawn by tests/menu-render/phase9/st.lua. Not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local function has(text, part, message) check(text:find(part, 1, true) ~= nil, message .. ": " .. part .. " in " .. text) end
local function hasnt(text, part, message) check(text:find(part, 1, true) == nil, message .. ": no " .. part .. " in " .. text) end

-- ── Wi-Fi at once, over the quiet Wi-Fi ─────────────────────────────────
do
    local session = T.use("wifi-world")
    local W, connect, said
    local function kobo(enable)
        W = session{ settings = { wifi_enable_action = "prompt" } }
        W.radio.attempts = 0
        function W.enable()
            W.radio.attempts = W.radio.attempts + 1
            return enable()
        end
        said = {}
        local account = T.patch("FernStorytellerAccount")
        function connect()
            return account.connect(function() said[#said + 1] = "connected" end, function(reason) said[#said + 1] = reason end)
        end
    end
    local function joins() W.radio.on = true; W.sleep(3); W.radio.connected = true; return true end
    local function told() return table.concat(said, " ") end
    local function silent(message)
        for _, row in ipairs(W.rows) do if row:find("^show ") then return T.failed(message .. ": " .. row) end end
        check(true, message)
    end

    kobo(joins)
    check(connect(), "an attempt")
    eq(told(), "", "it doesn't hold up the reader")
    W.pass(20)
    eq(told(), "connected", "Wi-Fi is there: told once")
    eq(W.radio.attempts, 1, "after one start of the radio")
    silent("without a question or a notice, also when the reader's setting is to ask")
    W.pass(120)
    eq(told(), "connected", "and never again")

    -- Cancel: Wi-Fi is off, and nothing is told.
    kobo(joins)
    local attempt = connect()
    W.pass(1)
    attempt:cancel(true)
    W.pass(120)
    eq(told(), "", "canceled: nothing goes on")
    check(not W.radio.on, "and Wi-Fi is off")

    -- Disconnect leaves the radio powered without a connection. Cancel
    -- must also stop the worker before a failed join powers it down later.
    for _, home in ipairs({ false, true }) do
        kobo(joins)
        W.radio.on, W.radio.connected = true, false
        function W.network:getConfiguredNetworks() return { { flags = "" } } end
        attempt = connect()
        W.pass(1)
        check(W.quiet.connection and W.network.pending_connection, "still reconnecting after Disconnect")
        if home then attempt:cancel(true) else attempt:cancel() end
        W.pass(60)
        local label = home and "Sync on Home" or "Sync now"
        check(W.radio.on and W.count("turn off") == 0, label .. ": Cancel leaves Wi-Fi on after Disconnect")
        check(not W.quiet.connection and not W.network.pending_connection and not W.quiet.cleanup,
            label .. ": Cancel ends the reconnect")
        eq(told(), "", label .. ": no late answer")
    end

    -- Cancel from the second tap on Home must leave another caller's
    -- request running, whichever one joined first.
    for _, first in ipairs({ true, false }) do
        kobo(joins)
        local function other() W.quiet:request(function() W.note("joined") end) end
        if first then other() end
        attempt = connect()
        if not first then other() end
        W.pass(1)
        attempt:cancel(true)
        W.pass(60)
        check(W.radio.on and W.count("joined") == 1, "Cancel on Home keeps the other caller's connection")
        eq(told(), "", "the canceled Sync gets no late answer")
    end

    -- Two at once: one radio, and canceling the later leaves the earlier one's Wi-Fi.
    kobo(joins)
    connect()
    local second = connect()
    check(second, "a second one joins the first")
    second:cancel()
    W.pass(20)
    eq(told(), "connected", "the first goes on")
    eq(W.radio.attempts, 1, "with one start of the radio")

    kobo(function() W.sleep(1); return false end)
    connect()
    W.pass(120)
    eq(told(), "failed", "no network: told once")
    silent("by nobody else")

    -- Sleep ends it, and the wake starts no second one from here.
    kobo(joins)
    connect()
    W.pass(1)
    W.quiet.suspended = true
    W.pass(60)
    eq(told(), "stopped", "sleep ends it")
end

-- ── The rows in a book ──────────────────────────────────────────────────
local A = T.use("account")()
local W, k, server = A.W, A.k, A.server
local starts, connected, ended, canceled, forced = 0, nil, nil, 0, nil
function A.account.connect(on, off)
    starts, connected, ended = starts + 1, function() A.wifi.on = true; on() end, off
    local attempt = {}
    function attempt.cancel(_, force) canceled, forced = canceled + 1, force end
    return attempt
end
local function scene(fields)
    if A.host and not A.host.closed then A.close() end
    while A.windows() > 0 do k.ui.manager:close(A.top()) end
    W.pass(600)
    A.settings, A.wifi.on, A.asked_wifi = nil, true, nil
    server.put(10, 1000)
    server.read_delay, server.write_delay, server.refuse, server.answer = 0, 0, nil, nil
    starts, connected, ended, canceled, forced = 0, nil, nil, 0, nil
    A.open()
    for name, value in pairs(fields or {}) do A.settings[name] = value end
    server.forget()
    A.panel()
end
local function reads() return (server.requests()) end
local function idle(message)
    hasnt(A.rows(), "Checking", message .. ": the row rests")
    hasnt(A.rows(), "Waiting for Wi-Fi", message .. ": the row rests")
end

-- Only the reader's Sync now asks the status bar for a turn. The bar
-- owns the drawing. Each call must relinquish its own turn exactly once.
do
    local previous, turns = package.loaded.kobo_status_sign, {}
    package.loaded.kobo_status_sign = { turnBook = function(working)
        local turn = { working = working, stops = 0, connections = starts, workers = #W.workers }
        turns[#turns + 1] = turn
        check(working(), "the request is live before the first picture")
        return function()
            turn.stops = turn.stops + 1
            check(not working(), "the request has ended when the bar stops")
        end
    end }
    local function tap()
        local count, workers = #turns, #W.workers
        A.tap("sync")
        eq(#turns, count + 1, "the accepted tap starts one turn")
        local turn = turns[count + 1] or { working = function() return false end }
        eq(turn.workers, workers, "the sign precedes the worker")
        return turn
    end
    local function stopped(turn, why)
        eq(turn.stops, 1, why .. ": a single stop")
        check(not turn.working(), why .. ": finished")
    end
    scene()
    A.wifi.on = false
    local turn = tap()
    eq(turn.connections, 0, "the sign precedes the connection")
    A.close()
    check(turn.working(), "closing the panel keeps the turn during connection")
    server.read_delay = 1
    connected()
    W.pass(0.5)
    check(turn.working(), "still turning during the check")
    W.page = 15
    server.put(15, 2000)
    W.pass(1)
    check(reads() == 2 and turn.working(), "the next page is checked under the same sign")
    W.pass(2)
    stopped(turn, "success after another check")
    eq(#turns, 1, "no second turn for another page")
    eq(A.plugin.registerEvents, A.Class.registerEvents, "the plugin has its own event registration back")

    scene()
    A.wifi.on = false
    turn = tap()
    local late = ended
    A.tap("cancel:sync")
    stopped(turn, "Cancel during connection")
    local next_turn = tap()
    late("stopped")
    stopped(turn, "late end")
    check(next_turn.working() and next_turn.stops == 0, "the old end leaves its successor turning")
    ended("failed")
    stopped(next_turn, "connection failure")

    scene()
    server.read_delay = 3
    turn = tap()
    A.tap("cancel:sync")
    W.pass(4)
    stopped(turn, "Cancel during the check")
    scene()
    server.answer = function() return false, nil, 503 end
    turn = tap()
    W.pass(2)
    stopped(turn, "server failure")
    scene()
    local allocate = os.tmpname
    os.tmpname = function() return nil end
    turn = tap()
    os.tmpname = allocate
    stopped(turn, "worker could not start")
    scene()
    server.put(40, 2000)
    turn = tap()
    W.pass(2)
    stopped(turn, "the position sheet is the result")
    W.tap(A.top(), "Decide later")
    stopped(turn, "dismissing the sheet")
    for _, event in ipairs{ "onCloseDocument", "onCloseWidget", "onSuspend" } do
        scene()
        A.plugin:registerEvents()
        server.read_delay = 3
        turn = tap()
        if event == "onSuspend" then A.tap("auto") end -- the plugin registers its handlers again
        A.close()
        A.plugin[event](A.plugin)
        stopped(turn, event)
        W.pass(5)
        stopped(turn, event .. " after a late answer")
    end
    scene()
    A.wifi.on = false
    turn = tap()
    A.plugin:onCloseWidget()
    stopped(turn, "closing the book while connecting")
    connected()
    stopped(turn, "connection after closing the book")
    scene()
    local count = #turns
    A.plugin.book_sync:compareAsync(false)
    W.pass(2)
    A.tap("pull")
    W.pass(2)
    eq(#turns, count, "automatic checks and Pull leave the sign alone")
    package.loaded.kobo_status_sign = previous
end

scene()
A.wifi.on = false
A.tap("sync")
eq(starts, 1, "Sync now without Wi-Fi turns it on")
eq(A.asked_wifi, nil, "without KOReader's question")
eq(A.windows(), 0, "and without a window")
has(A.rows(), "Sync now | Waiting for Wi-Fi… | Cancel", "its row says what it waits for")
eq(reads(), 0, "the server is not asked yet")
connected()
has(A.rows(), "Sync now | Checking… | Cancel", "then it checks")
W.pass(2)
eq(reads(), 1, "with one request")
has(A.rows(), "Sync now | In sync", "and the row has the result")
eq(A.windows(), 0, "without a window")
has(A.icons(), "done", "with its mark")

-- A second tap on the row is its Cancel: Wi-Fi as it was, no request.
scene()
A.wifi.on = false
A.tap("sync")
A.tap("cancel:sync")
eq(canceled, 1, "Cancel ends the connection")
check(not forced, "which turns off only what it turned on itself")
idle("canceled")
connected()
W.pass(5)
eq(reads(), 0, "a connection that comes after it checks nothing")
-- Cancel during the check: no late result.
scene()
server.read_delay = 3
A.tap("sync")
W.pass(1)
A.tap("cancel:sync")
idle("canceled during the check")
W.page = 30
W.pass(10)
eq(A.windows(), 0, "no question comes later")
idle("and later")

-- No Wi-Fi: on the row, with Retry in its place.
scene()
A.wifi.on = false
A.tap("sync")
ended("failed")
has(A.rows(), "Sync now | Retry | Could not check Storyteller. Check Wi-Fi and the book link.", "no Wi-Fi: the row says it")
eq(A.windows(), 0, "without a window over the page")
A.tap("sync")
eq(starts, 2, "Retry starts once more")
ended("stopped")
idle("ended by sleep or Exit")
eq(A.windows(), 0, "silently")

-- The panel closes meanwhile. A check goes on for the question it may have; its good result needs no window.
scene()
A.wifi.on = false
A.tap("sync")
A.close()
eq(canceled, 0, "closing the panel leaves the Sync")
connected()
W.pass(3)
eq(reads(), 1, "it checks")
eq(A.windows(), 0, "in sync: nothing to say")
scene()
A.wifi.on = false
A.tap("sync")
A.close()
A.panel()
has(A.rows(), "Waiting for Wi-Fi… | Cancel", "a panel opened again shows the same wait")
A.tap("cancel:sync")
eq(canceled, 1, "and can cancel it")
eq(starts, 1, "with no second start")
scene()
A.wifi.on = false
A.tap("sync")
A.close()
ended("failed")
eq(A.title(), "Reading position", "no page to say a problem on: one window")
has(A.says(), "Could not check Storyteller.", "with the problem")
eq(A.buttons(), "Close, +Retry", "and what to do")
A.press("Close")
scene()
A.wifi.on = false
A.tap("sync")
A.close()
k.device.screen_saver_mode = true
ended("failed")
eq(A.windows(), 0, "nothing opens over the Sleep screen")
k.device.screen_saver_mode = false

-- Closing during an automatic write must not abandon the requested comparison.
for _, failure in ipairs{ false, true } do
    scene()
    A.plugin.book_sync.auto_job_writes = true
    A.tap("sync")
    A.close()
    W.pass(1)
    A.plugin.book_sync.auto_job_writes = nil
    if failure then server.answer = function() return false, nil, 503 end else server.put(40, 2000) end
    W.pass(3)
    eq(reads(), 1, "the deferred comparison still runs after panel close")
    has(tostring(A.title()), failure and "Reading position" or "Choose a reading position", "its result reaches the book")
end
for _, stop in ipairs{ "wifi", "closed", "cancel" } do
    scene()
    A.plugin.book_sync.auto_job_writes = true
    A.tap("sync")
    A.close()
    if stop == "wifi" then A.wifi.on = false
    elseif stop == "closed" then A.plugin.book_sync.closed = true
    else
        A.panel()
        A.tap("cancel:sync")
    end
    A.plugin.book_sync.auto_job_writes = nil
    W.pass(3)
    eq(reads(), 0, stop .. " still ends a deferred check")
    eq(A.windows(), 0, stop .. " no late window")
end
scene()
A.plugin.book_sync.active = false
A.plugin.engine.last_synced_locator = A.plugin.book_sync:localPosition()
A.wifi.on = false
A.tap("sync")
A.close()
eq(canceled, 0, "without boundary sync the request still owns its connection")
connected()
W.pass(3)
eq(reads(), 1, "the engine checks after the panel closed")

-- Different positions are the reader's decision: the position sheet, as ever, and the position stays until then.
scene()
server.put(40, 2000)
A.tap("sync")
W.pass(2)
has(tostring(A.title()), "Choose a reading position", "a decision opens its window")
eq(W.page, 10, "and moves nothing by itself")
eq(server.writes(), 0, "nor writes")
W.tap(A.top(), "Use Storyteller")
W.pass(2)
eq(W.page, 40, "Use Storyteller moves here")
has(A.rows(), "Sync now | Moved to p. 40", "and the row says where")
eq(A.windows(), 0, "without a window")

-- Problems of the account: on the row, never over it.
scene()
server.answer = function() return false, nil, 401 end
A.tap("sync")
W.pass(2)
has(A.rows(), "Sync now | Sign in | Storyteller denied access. The Kobo position was kept.", "refused")
eq(A.windows(), 0, "without a window")
eq(W.page, 10, "the position stays")
A.tap("sync")
eq(A.title(), "Sign in to Storyteller", "a tap on that row signs in")
local earlier
package.loaded.storyteller_home_replace_sign_in = function(settings) earlier = settings.auth_token end
A.api.poll = function() return true, { access_token = "new" } end
W.pass(8)
eq(A.settings.auth_token, "new", "signed in again")
eq(earlier, "token", "the earlier queue was kept before replacement")
package.loaded.storyteller_home_replace_sign_in = nil
hasnt(A.rows(), "denied", "and the row forgets what the earlier sign-in was told")
A.api.poll = nil

-- Push and Pull say their own result, and keep KOReader's question about Wi-Fi.
local Api = require("StorytellerApi")
local update, pushed, answer = Api.updatePosition, 0, nil
function Api.updatePosition(_, _, _, uuid) -- Push writes without a check before it, as the plugin has it
    eq(uuid, "book", "to the linked edition")
    pushed = pushed + 1
    if answer then return false, answer[1], answer[2] end
    return true
end
for _, case in ipairs({
    { nil, "Push progress now | Pushed" },
    { { "HTTP error", 401 }, "Push progress now | Sign in" },
    { { "HTTP error", 500 }, "Push progress now | Retry" },
}) do
    scene()
    W.page, pushed, answer = 20, 0, case[1]
    A.tap("push")
    W.pass(3)
    has(A.rows(), case[2], "Push answers on its row")
    eq(pushed, 1, "after one write")
    eq(A.windows(), 0, "without a window")
    has(A.rows(), "Sync now | Push", "and on no other row")
end
-- A choice made for one account cannot be replayed for another,
-- even if the two remote bookmarks have identical positions and dates.
scene()
local book = A.plugin.book_sync
local position = book:localPosition()
book:keep({ position = position, uuid = "book" }, server.get())
local choice = A.saved.storyteller_kept_kobo
for _, field in ipairs{ "account", "uuid", "legacy" } do
    local saved = { storyteller_book_uuid = field == "uuid" and "other" or "book", storyteller_kept_kobo = choice }
    if field == "legacy" then choice.account = nil end
    local other = W.open(nil, saved)
    other.plugin.settings.server_url = A.settings.server_url
    if field == "account" then other.plugin.settings.auth_token = "other" end
    other:recallKept()
    check(not other.kept, field .. ": the choice is not inherited")
end

-- A failed write stays with its original sign-in, including on Home.
scene()
A.queue:clear()
W.page, answer = 20, { "refused", 403 }
A.tap("push")
eq(A.queue:count(), 1, "refused Push is waiting")
local queued = A.queue:load()[1]
queued.remote, queued.timestamp = server.get(), 1000
A.queue:save{queued}
answer, pushed = nil, 0
local settings = A.settings
settings.sync_on_book_boundaries, settings.auto_sync = false, true
local BookSync = require("StorytellerBookSync")
local places = BookSync.waitingPlaces
local waiting = places(settings)
local matched = waiting[1].place
local before = reads()
BookSync.savePlaces({ server_url = settings.server_url, auth_token = "other" }, waiting)
eq(reads(), before, "a bookmark match cannot authorize a save under another sign-in")
matched.account = nil
BookSync.savePlaces(settings, waiting)
eq(reads(), before, "without an owner even a known bookmark is skipped")
eq(#places(settings), 1, "the right sign-in can retry on Home")
settings.auth_token = "other"
eq(#places(settings), 0, "another sign-in gets no waiting place")
A.plugin.engine:drainQueue()
eq(pushed, 0, "another account cannot send it")
settings.auth_token, settings.server_url = "token", "https://other.example"
A.plugin.engine:drainQueue()
eq(pushed, 0, "same token on another server cannot send it")
settings.server_url = "https://books.example"
A.plugin.engine:drainQueue()
eq(pushed, 1, "the original sign-in can send it")
queued.account = nil
A.queue:save{queued}
eq(#places(settings), 0, "ownerless place skipped on Home")
A.plugin.engine:drainQueue()
eq(pushed, 1, "ownerless place never sent")
-- Renew from the open book. No proof yet, then the same proof Home gets.
do
    scene()
    A.queue:clear()
    local old = BookSync.accountOf(A.settings)
    local kept = A.plugin.book_sync
    local position = kept:localPosition()
    kept:keep({ position = position, uuid = "book" }, server.get())
    local choice = A.saved.storyteller_kept_kobo
    A.queue:push{ account = old, book_uuid = "book", locator = position, timestamp = 1000 }
    A.account.signIn(A.plugin)
    A.api.poll = function() return true, { access_token = "new-token" } end
    W.pass(8)
    A.api.poll = nil
    eq(A.settings.auth_token, "new-token", "renewed while reading")
    eq(A.saved.storyteller_kept_kobo, choice, "renewal must not delete an unverified choice")
    local new = BookSync.accountOf(A.settings)
    pushed, answer = 0, nil
    A.plugin.engine:drainQueue()
    eq(pushed, 0, "no proof in the book yet")
    eq(A.queue:count(), 1, "the position waits")
    kept:recallKept()
    check(not kept.kept, "no proof for the old choice")
    eq(A.saved.storyteller_kept_kobo, choice, "no proof leaves the old choice untouched")
    G_reader_settings:saveSetting("storyteller_verified_accounts", { [old] = "same", [new] = "same" })
    eq(require("StorytellerBookLink").cached(A.plugin), "book", "the verified account keeps its offline link")
    kept:recallKept()
    check(kept.kept and kept.kept.uuid == "book", "its earlier choice can be recalled")
    A.plugin.book_sync.active = false
    A.plugin.engine.last_synced_locator = position
    A.tap("sync"); W.pass(3)
    eq(A.queue:count(), 0, "Sync now in a book delivers the earlier queue")
    eq(pushed, 1, "the renewed sign-in sent it once")
    G_reader_settings:saveSetting("storyteller_verified_accounts", nil)
    A.queue:clear()
end

-- The book opened offline at 20 before Home could confirm the renewed
-- sign-in. Reading goes on, and the reader's settings may be saved meanwhile.
for _, event in ipairs{ "close", "sleep", "Sync now", "other account", "reset" } do
    scene()
    local book = A.plugin.book_sync
    W.page = 20
    local previous = BookSync.accountOf(A.settings)
    local place = { account = previous, uuid = "book", position = book:localPosition(),
        remote = server.get(), xpointer = "/p20", time = 1000 }
    A.saved.storyteller_last_place = place
    A.saved.last_xpointer = event == "reset" and "/p1" or "/p20"
    A.ui.rolling.xpointer = A.saved.last_xpointer
    A.settings.auth_token = "renewal"
    A.plugin:accountChanged()
    A.wifi.on = false
    book:open(); W.pass(1)
    check(not book.place, event .. ": old owner still unknown on open")
    W.page, A.ui.rolling.xpointer = 30, "/p30"
    A.saved.last_xpointer = "/p30" -- the reader saved its own settings before the answer
    local current = BookSync.accountOf(A.settings)
    G_reader_settings:saveSetting("storyteller_verified_accounts", {
        [previous] = "account-a", [current] = event == "other account" and "account-b" or "account-a" })
    if event == "sleep" then
        A.plugin:_onBookSuspend()
    elseif event == "Sync now" then
        A.wifi.on = true
        server.answer = function() return false, "offline" end
        A.tap("sync"); W.pass(2)
    else
        book:close()
    end
    local waiting = A.saved.storyteller_last_place
    if event == "other account" or event == "reset" then
        eq(waiting, place, event .. ": no change to an unrelated entry")
    else
        eq(waiting and waiting.position.page, 30, event .. ": wait at the latest page")
        eq(waiting and waiting.xpointer, "/p30", event .. ": follows the reader's last save")
        eq(waiting and waiting.account, current, event .. ": belongs to the renewed sign-in")
    end
    eq(server.writes(), 0, event .. ": no unchecked write")
    G_reader_settings:saveSetting("storyteller_verified_accounts", nil)
    G_reader_settings:saveSetting("storyteller_waiting", nil)
end

-- Permission errors wait without blocking later books. A permanent
-- refusal still goes, and an expired entry is never sent.
do
    local queue, seen = A.queue, {}
    local owner = BookSync.accountOf(settings)
    local function attempt(item)
        seen[#seen + 1] = item.book_uuid
        return item.code == 200, item.code
    end
    local entries = {}
    for _, code in ipairs{ 401, 403, 404, 409, 200, 410 } do
        entries[#entries+1] = { account = owner, book_uuid = tostring(code), code = code, queued_at = os.time() }
    end
    entries[6].queued_at = os.time() - 28 * 86400
    queue:save(entries)
    queue:drain(attempt, owner)
    eq(table.concat(seen, ","), "401,403,404,409,200", "later books go through, expired entry skipped")
    eq(queue:count(), 2, "both refusals stay")
    for _, item in ipairs(queue:load()) do item.code = 200 end
    seen = {}
    queue:drain(attempt, "other")
    eq(#seen, 0, "no replay for another sign-in")
    queue:drain(attempt, owner)
    eq(table.concat(seen, ","), "401,403", "access restored, both positions sent")
    eq(queue:count(), 0, "both cleared once saved")
end
A.queue:clear()
for _, change in ipairs{ "account", "edition", "sign back in", "same" } do
    scene()
    W.page, pushed, A.wifi.on = 20, 0, false
    A.tap("push")
    if change == "edition" then
        A.wifi.on = true
        A.api.books = { { uuid = "another", title = "Second edition" } }
        A.tap("link")
        W.pass(1)
        A.press("edition:another")
        eq(A.saved.storyteller_book_uuid, "another", "the new edition is active")
    elseif change == "sign back in" then
        A.settings.auth_token = nil
        A.plugin:accountChanged()
        A.settings.auth_token = "token"
        A.plugin:accountChanged()
    elseif change == "account" then
        A.settings.auth_token = "other"
        A.plugin:accountChanged()
    end
    A.wifi.on = true
    A.asked_wifi()
    hasnt(A.rows(), "Checking…", "the waiting Push has ended")
    eq(pushed, change == "same" and 1 or 0, "a Push waiting for Wi-Fi: " .. change)
end
-- The plugin can also run this action without Fern's panel.
scene()
A.wifi.on, W.page, pushed = false, 20, 0
A.plugin.engine:pushProgress(true, false)
A.settings.auth_token = "other"
A.plugin:accountChanged()
A.wifi.on = true
A.asked_wifi()
eq(pushed, 0, "no previous Push from the native action either")
-- The engine flushes local changes directly on Sync now. It too has
-- to check an edition after a change of sign-in.
scene()
A.plugin.book_sync.active = false
A.settings.auth_token = "different"
A.plugin:accountChanged()
A.api.books = {}
pushed, W.page = 0, 30
A.plugin.engine:syncFull(true, false)
eq(pushed, 0, "no direct write to an edition absent in the new account")
eq(reads(), 0, "no pull of the old edition")
Api.updatePosition = update
for _, change in ipairs{ "server", "account", "edition", "book closed" } do
    scene()
    A.plugin.book_sync.active, A.settings.sync_forward = false, 1
    server.put(42, 2000)
    local done = 0
    A.plugin.engine:pullProgress(false, false, function() done = done + 1 end)
    local win = assert(A.top())
    local late = win.spec.actions[2].run
    if change == "edition" then
        A.api.books = { { uuid = "second", title = "Second" } }
        A.tap("link"); W.pass(1); A.press("edition:second")
    elseif change == "book closed" then A.plugin:onCloseWidget()
    else
        if change == "server" then A.settings.server_url = "https://elsewhere.example"
        else A.settings.auth_token = "changed" end
        A.plugin:accountChanged()
    end
    check(win.closed, change .. ": dismiss the old question")
    late()
    eq(W.page, 10, change .. ": ignore the old answer")
    eq(done, 1, change .. ": finish exactly once")
end
scene()
A.settings.sync_forward = 1
server.put(42, 2000)
local finished = 0
A.plugin.engine:pullProgress(false, false, function() finished = finished + 1 end)
eq(A.title(), "Reading position", "the engine question has a heading")
check(A.top() and A.top().spec and A.top().spec.icon:find("position-pull", 1, true), "and the Pull icon")
if A.top() and A.top().spec then
    A.press("Cancel")
    eq(finished, 1, "Cancel completes the comparison")
    eq(W.page, 10, "without moving")
    W.pass(4)
    A.plugin.engine:pullProgress(false, false, function() finished = finished + 1 end)
    A.press("Use Storyteller")
    eq(finished, 2, "accepting finishes once too")
    eq(W.page, 42, "Use Storyteller moves to the server position")
end
scene()
A.wifi.on = false
A.tap("push")
eq(starts, 0, "Push starts no Wi-Fi by itself")
check(A.asked_wifi, "KOReader asks for it, as before")

-- A page turn or background comparison does not start Wi-Fi.
scene{ auto_sync = true, pages_before_update = 1 }
A.close()
A.wifi.on = false
A.plugin:registerEvents()
for page = 11, 14 do
    W.page = page
    if A.plugin.onPageUpdate then A.plugin:onPageUpdate(page) end
    W.pass(30)
end
A.plugin.book_sync:compareAsync(false)
W.pass(60)
eq(starts, 0, "page turns and automatic checks start no Wi-Fi")
eq(A.windows(), 0, "and say nothing")
eq(A.asked_wifi, nil, "nor ask for it")

-- ── Sync in the Home footer ─────────────────────────────────────────────
T.koreader({ ui = "stock" })
local H = T.use("bars")
H.start()
starts, canceled = 0, 0
local wifi, fail, force, turned
package.loaded.fern_storyteller_account = { connect = function(on, off)
    starts, wifi, fail = starts + 1, on, off
    return { cancel = function(_, off_too) canceled, force = canceled + 1, off_too end }
end }
local status, opened, refreshes = "offline", {}, 0
local shelf = { attachSearch = function() end, serverBooksVisible = function() return true end, catalogStatus = function() return status end }
function shelf:refresh(manual, reconnect, started)
    check(self == shelf and manual == true, "for the reader's own tap")
    refreshes, turned = refreshes + 1, reconnect
    status = "refreshing"
    if type(started) == "function" then started({ n = refreshes }) end
    self.catalog_changed()
end
function shelf:showCatalog(options)
    opened[#opened + 1] = options and (options.view or "state") or "own"
    self.sync_popup, self.view = { follow = function() end }, options
end
local function close() shelf.sync_popup = nil end
H.storyteller(shelf)
H.home.manager.instance.dimen = H.home.manager.instance.dimen
T.k.ui.manager:setDirty(H.home.manager.instance, "ui")
H.home.paint()
local function sync() H.press("refresh-cw") end
local function windows() return table.concat(opened, " ") end
local sign = package.loaded.kobo_status_sign

sync()
eq(starts, 1, "Sync on Home without Wi-Fi turns it on at once")
eq(windows(), "", "without a window")
eq(refreshes, 0, "the server is not asked yet")
check(sign and sign.turning ~= false, "the sync sign stands for it")
sync()
eq(starts, 1, "a second tap starts nothing")
eq(windows(), "connecting", "it opens the small window")
shelf.view.cancel()
eq(canceled, 1, "Cancel in it ends the connection")
eq(force, true, "and leaves Wi-Fi off")
eq(windows(), "connecting", "with no window before it, none comes back")
close()
wifi()
eq(refreshes, 0, "a connection that comes after Cancel syncs nothing")

opened, starts = {}, 0
sync()
wifi()
eq(refreshes, 1, "connected: one Sync")
eq(turned, false, "that doesn't ask for Wi-Fi again")
eq(windows(), "", "and no window")

-- A programmatic close as the connection completes leaves the Sync running.
opened, starts, status, refreshes = {}, 0, "offline", 0
sync()
status = "unknown" -- the radio is connected, and the quiet Wi-Fi hasn't said so yet
sync()
eq(refreshes, 0, "a second tap in that moment starts no second Sync")
close()
wifi()
eq(refreshes, 1, "the Sync goes on without its window")
eq(windows(), "connecting", "which stays closed")

opened, starts, status, refreshes, canceled = {}, 0, "offline", 0, 0
sync()
fail("failed")
eq(windows(), "wifi_failed", "no Wi-Fi: the window with the problem")
shelf.start_sync()
eq(starts, 2, "its Retry starts once more")
eq(windows(), "wifi_failed connecting", "in the window")
shelf.view.cancel()
eq(windows(), "wifi_failed connecting wifi_failed", "Cancel goes back to the window it came from")
eq(canceled, 1, "with Wi-Fi off")
close()

opened, starts = {}, 0
sync()
T.k.device.screen_saver_mode = true
fail("failed")
eq(windows(), "", "nothing opens over the Sleep screen")
T.k.device.screen_saver_mode = false
sync()
eq(starts, 2, "and the next tap starts afresh")
T.finish()
