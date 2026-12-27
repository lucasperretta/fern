-- run-host:
-- covers: patches/*.lua patches/*.patch patches/kobo-menu-icons/** tests/phase9/support/account.lua
-- covers: tests/sync/support/registered.lua tests/sync/support/storyteller.lua
-- covers: patches/storyteller-home/StorytellerHome.lua tests/home/s*/controller.lua tests/home/s*/queue.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua tests/support/registry.lua
-- tier: everyday
-- Accounts › Storyteller: its page on Home and in a book, the windows for the server address, Sign in and Sign out,
-- and Link this book, over the real plugin with an invented server and clock. How they look is drawn by
-- tests/menu-render/phase9/st.lua. Not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local A = T.use("account")()
local check, eq, W, k = T.check, T.eq, A.W, A.k
local account, api = A.account, A.api
local SERVER, OTHER = "https://books.example", "https://other.example"
local function has(text, part, message) check(text:find(part, 1, true) ~= nil, message .. ": " .. part .. " in " .. text) end
local function hasnt(text, part, message) check(text:find(part, 1, true) == nil, message .. ": no " .. part .. " in " .. text) end
local changed = 0 -- how often the plugin was told of another account
local told = A.Class.accountChanged
function A.Class.accountChanged(...) changed = changed + 1; return told(...) end
local function fresh(settings, saved, title)
    if A.host and not A.host.closed then A.close() end
    A.settings, A.wifi.on, A.asked_wifi = settings, true, nil
    for _, key in ipairs({ "code", "poll", "delay" }) do api[key] = nil end
    api.asked, api.books, changed = {}, {}, 0
    A.open(saved, title)
end
local function out() return { server_url = SERVER, auto_sync_choice = false, auto_sync_migrated = true, pages_before_update = 5 } end
local function asked(name) return api.asked[name] or 0 end

-- A menu build alone adds Sync now. A visit to Account and a dismissed
-- Retry window must not keep the panel or book alive either.
do
    local sync = package.loaded.fern_reading_sync
    local function retry(row, panel)
        local called, callback = false, row.callback
        row.callback = function(owner) called = owner == panel end
        sync.notice(A.plugin, "failed", "Check again")
        local win = A.top()
        A.press("Retry")
        row.callback = callback
        check(called, "Retry runs this book's Sync now with its current panel, if any")
        -- Forget the test recorders' copies of the dismissed window.
        T.upvalue(A.says, "boxed")[win] = nil
        assert(table.remove(T.upvalue(W.messages, "shown")) == win)
        for _, paint in ipairs(k.ui.refreshes) do if paint.widget == win then paint.widget = nil end end
    end
    local function visit(which)
        local closed = setmetatable({}, { __mode = "k" })
        local row = account.pageItems(A.plugin, false).sync
        if which == "Account" then
            local panel = A.panel()
            closed[panel] = "panel"
            A.close()
        elseif which == "Retry" then
            retry(row)
        end
        closed[A.ui], closed[A.ui.document], closed[A.plugin] = "reader", "document", "plugin"
        A.loader:finalize()
        A.ui.document = nil
        A.plugin:onCloseWidget()
        A.host = nil
        A.open()
        return closed
    end
    for _, which in ipairs{ "menu", "Account", "Retry" } do
        local closed = visit(which)
        jit.flush() -- Compiled traces can hold callbacks that capture the closed book.
        collectgarbage("collect")
        collectgarbage("collect")
        check(not next(closed), which .. " released the closed book")
    end
    local fallback = setmetatable({ account.pageItems(A.plugin, false).sync }, { __mode = "v" })
    collectgarbage("collect")
    assert(fallback[1], "the open book still has its row")
    retry(fallback[1])
    for _ = 1, 2 do
        local panel = A.panel()
        account.pageItems(A.plugin, false) -- a later menu build must not displace the visible row
        retry(account.pageOf(A.plugin).items.sync, panel)
        A.close()
    end
end

-- ── The page ────────────────────────────────────────────────────────────
local panel = A.panel()
eq(A.rows(), "Server URL | " .. SERVER .. " | Sign out | Signed in | Sync on open and close | Automatically sync | "
    .. "Sync every # pages | Turn on Automatically sync first. | 5 | Sync now | Push progress now | Pull progress now | "
    .. "Linked edition | Paper Mountains", "the page of a linked book")
has(A.icons(), "sign-out", "Sign out has its own sign")
check(not A.can("minus") and not A.can("plus") and not A.can("period"), "the interval is gray while Automatically sync is off")
-- Every row the plugin has in a book is on the page: a new version's row would be missing here.
do
    local menu, kinds = {}, 0
    A.plugin:addToMainMenu(menu)
    for _ in pairs(account.pageItems(A.plugin, false)) do kinds = kinds + 1 end
    eq(kinds, #menu.storyteller_sync.sub_item_table, "the page has all of the plugin's rows")
end
A.tap("auto")
check(A.settings.auto_sync and A.can("minus") and A.can("plus"), "Automatically sync gives the interval back")
hasnt(A.rows(), "Turn on Automatically", "and its explanation goes")
A.tap("plus"); eq(A.settings.pages_before_update, 6, "+ saves at once")
A.tap("minus"); A.tap("minus"); eq(A.settings.pages_before_update, 4, "− saves at once")
eq(A.windows(), 0, "without a window")
for _ = 1, 4 do A.tap("minus") end
eq(A.settings.pages_before_update, nil, "at zero the interval is off, as the plugin stores it")
has(A.rows(), "0 · Off", "and the row says so")
check(not A.can("minus") and A.can("plus"), "nothing is below zero")
A.tap("plus"); eq(A.settings.pages_before_update, 1, "from zero back to 1")
A.settings.pages_before_update = 999
account.redraw()
check(not A.can("plus"), "nothing is above 999")
A.tap("period")
eq(A.windows(), 1, "a tap on the number opens its window")
has(A.says(), "Pages before sync", "the window of the number")
check(A.keyboard and A.top().field, "the number has the keyboard")
has(A.says(), "Page turns between saves. Set to 0 to turn this off.", "what zero means")
A.press("minus")
eq(A.top().field:getText(), "998", "minus changes the draft")
A.top():activate("minus", true)
eq(A.top().field:getText(), "988", "a hold steps by ten")
A.press("plus")
A.press("Cancel")
eq(A.settings.pages_before_update, 999, "Cancel saved nothing")
A.tap("period")
A.top().field:setText("1000")
A.press("Set")
eq(A.windows(), 1, "out of range")
A.top().field:setText("0")
A.press("Set")
eq(A.settings.pages_before_update, nil, "Set to 0 turns it off")
A.tap("period")
A.press("reset")
A.press("Set")
eq(A.settings.pages_before_update, 5, "reset to the default")
A.tap("period")
A.top().field:setText("42")
A.settings.pages_before_update = 12
A.press("Set")
eq(A.settings.pages_before_update, 12, "a stale draft cannot replace a changed value")
A.close()
eq(A.windows(), 0, "a window of the page closes with the panel")

-- Signed out: what needs the account is gray, never gone.
fresh(out())
panel = A.panel()
has(A.rows(), "Sign in | To sync or link this book", "Sign in says what for")
for _, id in ipairs({ "sync", "push", "pull", "link", "period" }) do check(not A.can(id), id .. " waits for an account") end
for _, id in ipairs({ "server", "auth", "auto", "boundary" }) do check(A.can(id), id .. " doesn't") end
fresh({ auto_sync_choice = false, auto_sync_migrated = true })
A.panel()
has(A.rows(), "Server URL | Not set", "no address yet")

-- On Home: the account's rows alone, over a stand-in without a book. Home hears of a change once.
fresh(out())
local refreshed = 0
A.home = { refresh = function(_, prompt) refreshed = refreshed + 1; eq(prompt, false, "Home refreshes without a question") end }
A.panel(true)
eq(A.rows(), "Server URL | " .. SERVER .. " | Sign in | To see your books and sync | Automatically sync | Sync every # pages | 5",
    "the page on Home")
api.poll = function() return true, { access_token = "home-token" } end
A.tap("auth")
W.pass(8)
eq(A.settings.auth_token, "home-token", "signed in from Home")
eq(refreshed, 1, "Home hears of it")
eq(A.windows(), 0, "and the window goes by itself")
has(A.rows(), "Sign out | Signed in", "the page shows it")
has(A.icons(), "done", "with its mark")
A.tap("auth")
A.press("Sign out")
eq(A.settings.auth_token, nil, "signed out from Home")
eq(refreshed, 2, "Home hears of that too")
has(A.rows(), "Sign in | Signed out", "and the page says how it went")
A.close()

-- Without the plugin, or without its account rows, Fern's page doesn't open: the panel keeps its own route.
A.loader.enabled_plugins = {}
eq(A.panel(true), false, "no plugin: no page")
A.loader.enabled_plugins = { A.Class }
local menu_of = A.Class.addToMainMenu
A.plugin.addToMainMenu = function(_, menu) menu.storyteller_sync = { text = "Storyteller", sub_item_table = {} } end
eq(A.panel(), false, "a plugin without the account's rows: no page")
A.plugin.addToMainMenu = nil
eq(A.Class.addToMainMenu, menu_of, "the class is as before")

-- ── The server address ──────────────────────────────────────────────────
for address, problem in pairs({
    [""] = false, ["https://"] = false, [SERVER] = false, [SERVER .. "/"] = false, ["  " .. SERVER .. "/storyteller//  "] = false,
    ["HTTPS://Books.Example:8443/a"] = false, ["books.example"] = "bad", ["https:/books"] = "bad", ["ftp://books.example"] = "bad",
    ["https:// books.example"] = "bad", [SERVER .. ":65535"] = false, [SERVER .. ":65536"] = "bad", [SERVER .. ":99999"] = "bad",
    ["https://books.example:port"] = "bad", ["https://books.example:123456"] = "bad",
    ["https://?x"] = "bad", [SERVER .. "/?a=b"] = "bad", [SERVER .. "/#top"] = "bad", ["http://books.example"] = "Home",
    ["https://reader:secret@books.example"] = "Home", ["https://[::1]:8001"] = "Home", [SERVER .. "/a;b"] = "Home",
}) do
    local found = account.addressProblem(address)
    eq(found and (found.bad and "bad" or "Home") or false, problem, "the address " .. address)
    if problem == "Home" then has(found.text, "Home can’t show your Storyteller books", "what it costs") end
end
fresh()
A.panel()
A.tap("server")
eq(A.top().field:getText(), SERVER, "the window opens with the saved address")
check(A.keyboard, "and the keyboard")
A.top().field:setText("books.example")
hasnt(A.says(), "isn’t valid", "no complaint while the reader types")
A.press("OK")
has(A.says(), "This address isn’t valid. Use the form https://books.example", "OK says what is wrong")
eq(A.settings.server_url, SERVER, "and saves nothing")
A.top().field:setText(SERVER .. "/?x")
has(A.says(), "Remove everything from the “?” on.", "a question mark")
A.top().field:setText("http://books.example")
has(A.says(), "without HTTPS", "an address Home can't use says so before OK")
A.top().field:setText(OTHER .. "/")
eq(A.says(), "*Storyteller server URL*", "a good one says nothing")
A.press("Cancel")
eq(A.settings.server_url, SERVER, "Cancel keeps the address")
check(not A.keyboard, "and closes the keyboard")
eq(changed, 0, "nobody is told")
local replaced = {}
package.loaded.storyteller_home_replace_sign_in = function(settings)
    replaced[#replaced + 1] = settings.server_url .. " " .. settings.auth_token
end
A.tap("server")
A.press("OK")
eq(A.settings.auth_token, "token", "saving the same server keeps its sign-in")
eq(#replaced, 0, "and leaves the queue alone")
eq(changed, 0, "the same address again is no change: a sign-in and the queue stay")
A.tap("server")
A.top().field:setText(" " .. OTHER .. "// ")
A.press("OK")
eq(A.settings.server_url, OTHER, "another address is saved without spaces and closing slashes")
eq(changed, 1, "the plugin is told once")
eq(A.settings.auth_token, nil, "no bearer token crosses servers")
eq(replaced[1], SERVER .. " token", "set aside the old queue before changing server")
check(not A.can("push"), "the new server needs its own sign-in")
package.loaded.storyteller_home_replace_sign_in = nil
has(A.rows(), OTHER, "the page shows it")
A.tap("server")
A.top().field:setText("https://")
A.press("OK")
eq(A.settings.server_url, nil, "an empty address removes it")
has(A.rows(), "Not set", "and the page says so")
-- A long address scrolls inside the field.
A.tap("server")
A.top().field:setText("https://" .. ("a"):rep(400) .. ".example/storyteller")
check(A.top():control("scrollUp") and A.top():control("scrollDown"), "a long address has arrows")
A.press("scrollDown")
eq(A.scrolled, "down", "that scroll it")
A.press("Cancel")

fresh()
A.settings.server_url = "https://reader:secret@books.example/path"
A.panel()
has(A.rows(), SERVER .. "/path", "the server stays readable")
hasnt(A.rows(), "reader:secret", "the page omits the credentials")
A.tap("auth")
has(A.says(), SERVER .. "/path", "Sign out omits the credentials")
A.press("Cancel")

-- Sign in without an address: the address first, then the sign-in goes on by itself.
fresh({ auto_sync_choice = false, auto_sync_migrated = true })
A.panel()
A.tap("auth")
has(A.says(), "Type the address first. Sign-in follows.", "Sign in asks for the address")
A.press("OK")
eq(A.windows(), 1, "OK without one waits")
eq(asked("code"), 0, "and asks no server")
A.top().field:setText(SERVER)
A.press("OK")
eq(A.title(), "Sign in to Storyteller", "the sign-in follows")
W.pass(1)
eq(asked("code"), 1, "with one request")
A.press("Cancel")

-- ── Sign in ─────────────────────────────────────────────────────────────
local function start(settings)
    fresh(settings or out())
    A.panel()
    A.tap("auth")
end
local function nothing(message)
    eq(A.settings.auth_token, nil, message .. ": still signed out")
    eq(A.windows(), 0, message .. ": no window")
    W.pass(120)
    eq(A.settings.auth_token, nil, message .. ": and it stays so")
    eq(A.windows(), 0, message .. ": nothing opens later")
    check(W.idle(), message .. ": nothing is left to do")
end
start()
has(A.says(), "Getting a code…", "first the code is asked for")
eq(A.buttons(), "Cancel", "with a way out")
W.pass(1)
eq(A.says(), "Go to: | *" .. SERVER .. "/device* | Enter code: | *FERN-2468* | " .. SERVER
    .. "/device?user_code=FERN-2468 | *Waiting for approval…*", "where to go, the code and its picture, at the reader's own address")
A.top():onSetDimensions()
check(A.plugin.device_auth_polling and A.windows() == 1, "a change of screen dimensions keeps the approval")
hasnt(A.says(), "You can close this window", "no promise the maintainer turned down")
-- KOReader inverts the screen in Night mode and keeps a picture's own colors. The white edge around the code has to stay with it.
for _, night in ipairs({ false, true }) do
    k.screen.night_mode = night
    A.top():refresh()
    local shade = A.top().colors.scan[1]
    eq(night and 255 - shade or shade, 255, "the code has a white edge, Night mode " .. tostring(night))
end
k.screen.night_mode = false
W.pass(12)
eq(asked("poll"), 2, "it asks every 5 seconds, as the server said")
api.poll = function(address, device) eq(address .. " " .. device, SERVER .. " device-1", "with its own code"); return true, { access_token = "new" } end
W.pass(5)
eq(A.settings.auth_token, "new", "approved: signed in")
eq(changed, 1, "the plugin is told once")
has(A.rows(), "Sign out | Signed in", "the page shows it")
check(A.can("sync") and A.can("link"), "and its rows work")
eq(A.windows(), 0, "no window stays")

-- Every way of closing the window ends the sign-in.
local ways = {
    Cancel = function() A.press("Cancel") end,
    ["a tap outside"] = function() A.top():onBack() end,
    ["another window of the device closes it"] = function() k.ui.manager:close(A.top()) end,
    ["the plugin stops with its book"] = function() A.account.stopSignIn(A.plugin) end,
}
for way, close in pairs(ways) do
    start()
    close()
    nothing(way .. " before the code")
    eq(asked("poll"), 0, way .. ": no question to the server")
    start()
    W.pass(1)
    check(A.plugin.device_auth_polling, "it waits")
    api.poll = function() return true, { access_token = "late" } end
    close()
    nothing(way .. " while waiting")
    eq(asked("poll"), 0, way .. ": the late approval is never fetched")
end
-- An approval that comes while the window closes is dropped.
start()
W.pass(1)
api.poll = function() A.press("Cancel"); return true, { access_token = "late" } end
W.pass(5)
nothing("closed during the answer")
-- The approval request takes eight seconds. The tap reaches Fern before the answer.
start()
api.poll = function() W.sleep(8); return true, { access_token = "late" } end
W.pass(7)
eq(asked("poll"), 1, "the server has the request")
check(A.top() and A.plugin.device_auth_polling, "the window is still responsive")
if A.top() then A.press("Cancel") end
nothing("canceled during a slow poll")
-- An approval for the server before is dropped.
start()
W.pass(1)
A.settings.server_url = OTHER
api.poll = function() return true, { access_token = "late" } end
W.pass(5)
nothing("another address meanwhile")

-- One at a time: a second sign-in ends the first and its code.
start()
W.pass(1)
account.signIn(A.plugin)
eq(A.windows(), 1, "one window")
W.pass(1)
eq(asked("code"), 2, "a new code")
api.poll = function(_, device) eq(device, "device-2", "only the new code is asked about"); return true, { access_token = "second" } end
W.pass(5)
eq(A.settings.auth_token, "second", "and signs in")
eq(changed, 1, "once")

-- What can go wrong.
for reason, case in pairs({
    access_denied = { "Sign-in was refused on the other device.", "Close, +Get a new code", "Get a new code" },
    expired_token = { "The code expired before it was approved.", "Close, +Get a new code", "Get a new code" },
    timeout = { "Couldn’t reach Storyteller.", "Close, Server URL, +Retry", "Retry" },
}) do
    start()
    W.pass(1)
    api.poll = function() return false, reason end
    W.pass(5)
    has(A.says(), case[1], reason)
    local names = A.buttons()
    if reason == "timeout" then
        eq(names, "Close, +Retry", "the two at the bottom")
        check(A.top():control("server"), "and Server URL above them")
    else eq(names, case[2], reason) end
    W.pass(30)
    eq(asked("poll"), 1, reason .. ": no more questions")
    api.poll = nil
    A.press(case[3])
    W.pass(1)
    has(A.says(), "FERN-2468", "again with a new code")
    eq(asked("code"), 2, "asked for once more")
    A.press("Cancel")
end
start()
W.pass(1)
W.pass(70)
has(A.says(), "The code expired", "without an answer it ends when the server said")
A.press("Close")
nothing("Close after a failure")
fresh(out())
api.code = function() return false, "no route" end
A.panel()
A.tap("auth")
W.pass(1)
has(A.says(), "No answer from this address: | " .. SERVER, "no code: the address is named")
A.press("server")
eq(A.top().field:getText(), SERVER, "Server URL opens the address")
api.code = nil
A.press("OK")
W.pass(1)
has(A.says(), "FERN-2468", "and the sign-in goes on from there")
A.press("Cancel")
fresh(out())
A.wifi.on = false
A.panel()
A.tap("auth")
has(A.says(), "There is no Wi-Fi connection.", "without Wi-Fi it says so")
eq(asked("code"), 0, "and asks nobody")
A.press("Close")

-- ── Sign out ────────────────────────────────────────────────────────────
fresh()
A.panel()
A.tap("auth")
eq(A.title(), "Sign out of Storyteller?", "it asks first")
has(A.says(), "The download queue will be emptied. Downloaded books stay on your Kobo.", "and says what goes")
A.press("Cancel")
eq(A.settings.auth_token, "token", "Cancel keeps the sign-in")
eq(changed, 0, "and tells nobody")
A.tap("auth")
A.press("Sign out")
eq(A.settings.auth_token, nil, "signed out")
eq(changed, 1, "the plugin is told once")
eq(A.settings.server_url, SERVER, "the address stays")
eq(A.saved.storyteller_book_uuid, "book", "and so does the book's link")
has(A.rows(), "Sign in | Signed out", "the page says it")
-- An expired sign-in: Home keeps its queue out of sight, and nothing claims it is emptied.
fresh()
package.loaded.storyteller_home_refused = function(token) return token == "token" end
A.panel()
A.tap("auth")
eq(A.windows(), 0, "no question about a queue nobody sees")
eq(A.settings.auth_token, nil, "signed out")
package.loaded.storyteller_home_refused = nil

-- ── Link this book ──────────────────────────────────────────────────────
local function book(uuid, title, author, size, more)
    local entry = { uuid = uuid, title = title, authors = { { name = author } }, ebook = { fileSize = size } }
    for key, value in pairs(more or {}) do entry[key] = value end
    return entry
end
local FILE = "/books/Paper Mountains.epub"
A.sizes[FILE] = 2000
local function library()
    return { book("z", "Zephyr Lane", "Nora Vale", 10), book("small", "Paper Mountains", "Ada Finch", 1000),
        book("mine", "Paper Mountains", "Ada Finch", 2000, { readaloud = { status = "ALIGNED", fileSize = 9000 },
            createdAt = "2025-03-12T08:00:00Z" }), book("a", "A Quiet Harbor", "Ivo Lund", 30) }
end
local function automatic(size, books, title)
    fresh(nil, {}, title)
    api.books, A.sizes[FILE] = books, size
    local found
    require("StorytellerBookLink").resolveBookUuid(A.plugin, function(uuid) found = uuid end)
    eq(A.saved.storyteller_book_uuid, found, "only the chosen edition is stored")
    return found
end
eq(automatic(2000, library()), "mine", "second of two editions matches the file")
eq(automatic(2000, library(), "Other title"), "mine", "the filename follows the same rule")
eq(automatic(12, library()), nil, "no known size matches the twins")
local twins = library()
twins[2].ebook.fileSize = 2000
eq(automatic(2000, twins), nil, "two identical sizes are ambiguous")
eq(automatic(2000, { twins[3] }), "mine", "one title still links")
do
    local logger, log = require("logger"), {}
    local warn = logger.warn
    logger.warn = function(...) for _, arg in ipairs{...} do log[#log+1] = tostring(arg) end end
    automatic(2000, 403)
    logger.warn = warn
    has(table.concat(log), "403", "the log gives the status")
    hasnt(table.concat(log), "HTTP error", "the log omits the body")
end
-- A cached UUID is valid only in the sign-in that supplied it, or
-- after the new account has listed that UUID. A matching title is not proof.
do
    local resolve = require("StorytellerBookLink").resolveBookUuid
    local function resolved()
        local result
        resolve(A.plugin, function(uuid) result = uuid end)
        return result
    end
    for _, change in ipairs{ "account", "server" } do
        fresh()
        local old = A.saved
        eq(resolved(), "book", "existing link works")
        eq(asked("books"), 0, "no list fetch in the original account")
        if change == "server" then A.settings.server_url = OTHER else A.settings.auth_token = "other" end
        A.plugin:accountChanged()
        A.panel()
        has(A.rows(), "Link this book", "earlier link is not advertised before verification")
        api.books = { book("new", "Paper Mountains", "Ada Finch", 2000) }
        A.tap("sync"); W.pass(2)
        has(A.rows(), "not linked", "the worker cannot use the old link")
        eq(resolved(), nil, "a different edition with the same title is not substituted")
        eq(asked("books"), 1, "one check for a missing edition")
        eq(old.storyteller_book_uuid, "book", "an absent edition does not erase the original")
        A.tap("link"); W.pass(1); A.press("edition:new")
        eq(resolved(), "new", "a manual choice in the new account")
        A.settings.server_url, A.settings.auth_token = SERVER, "token"
        A.plugin:accountChanged()
        eq(resolved(), "book", "the original account keeps its own edition")
    end
    fresh()
    local saved = A.saved
    eq(resolved(), "book", "linked before switching")
    fresh({ server_url = OTHER, auth_token = "other" }, saved)
    api.books = { book("book", "Paper Mountains", "Ada Finch", 2000) }
    A.wifi.on = false
    eq(resolved(), nil, "an unchecked edition waits offline")
    eq(asked("books"), 0, "opening offline asks no server")
    A.wifi.on = true
    eq(resolved(), "book", "the new list includes that edition")
    eq(resolved(), "book", "checked already")
    eq(asked("books"), 1, "one list across two resolutions")
    fresh()
    A.wifi.on = false
    eq(resolved(), "book", "the original account keeps the offline link")
    eq(asked("books"), 0, "no original account fetch")
    for _, action in ipairs{ "choose", "unlink" } do
        fresh()
        api.books = library()
        A.panel(); A.tap("link"); W.pass(1)
        if action == "unlink" then A.press("unlink") end
        A.settings.auth_token = "changed"
        A.plugin:accountChanged()
        if A.top() then A.press(action == "choose" and "edition:mine" or "Unlink") end
        eq(A.saved.storyteller_book_uuid, "book", action .. ": a stale list cannot write")
    end
end

-- Choosing an edition in another account must not cancel the first account's writes.
do
    fresh()
    local Sync = require("StorytellerBookSync")
    local old = Sync.accountOf(A.settings)
    local saved = A.saved
    local path = A.ui.document.file
    local place = { account = old, uuid = "book", remote = {}, time = 1000, position = {} }
    saved.storyteller_last_place = place
    G_reader_settings:saveSetting("storyteller_waiting", { book = path })
    A.queue:clear()
    A.queue:push{ account = old, book_uuid = "book", locator = {} }
    A.settings.auth_token = "reader-b"
    A.plugin:accountChanged()
    A.queue:push{ account = Sync.accountOf(A.settings), book_uuid = "book", locator = {} }
    api.books = { book("second", "Second", "Ada Finch", 2000) }
    A.panel(); A.tap("link"); W.pass(1); A.press("edition:second")
    eq(saved.storyteller_book_uuid, "second", "second account chose its own edition")
    eq(saved.storyteller_last_place, place, "keep the first account's waiting position")
    eq((G_reader_settings:readSetting("storyteller_waiting") or {}).book, path, "keep its path for Home")
    eq(A.queue:count(), 1, "only the departing account's old edition leaves the queue")
    eq(A.queue:load()[1].account, old, "the first account's entry stays")
    A.plugin.book_sync:leavePlace(nil)
    eq(saved.storyteller_last_place, place, "closing without a comparison preserves the earlier position")
    -- The second account leaves its own place in the same book. Sync from
    -- the first one must still read only the position it left behind.
    local other = Sync.accountOf(A.settings)
    local localBook = A.plugin.book_sync
    local position = localBook:localPosition()
    localBook:leavePlace({ uuid = "second", account = other, position = position, time = 1100, remote = {} }, position)
    local previous = package.loaded.docsettings
    T.module("docsettings", { hasSidecarFile = function() return true end, open = function() return A.ui.doc_settings end })
    local second = Sync.waitingPlaces(A.settings)
    eq(#second, 1, "only this account's position on Home")
    eq(second[1] and second[1].uuid, "second", "the new edition can save independently")
    localBook:forgetEdition()
    eq(#Sync.waitingPlaces(A.settings), 0, "leaving B's edition cancels only its own save")
    eq((G_reader_settings:readSetting("storyteller_waiting") or {}).book, path, "the first account stays listed")
    A.settings.auth_token = "renewed"
    A.plugin:accountChanged()
    G_reader_settings:saveSetting("storyteller_verified_accounts", { [old] = "server-a", [Sync.accountOf(A.settings)] = "server-a" })
    A.wifi.on = false
    eq(require("StorytellerBookLink").cached(A.plugin), "book", "verification during a visit restores the original edition")
    fresh(A.settings, saved)
    eq(saved.storyteller_book_uuid, "book", "a verified renewal restores the earlier edition offline")
    local first = Sync.waitingPlaces(A.settings)
    eq(#first, 1, "after renewal the earlier position is available on Home")
    eq(first[1] and first[1].place, place, "the earlier entry survived selection, closing and unlinking")
    Sync.placesSaved{ { uuid = "book", path = path, account = Sync.accountOf(A.settings), time = 1000, saved = 1001 } }
    eq(place.time, nil, "a confirmed save clears the renewed account's waiting position")
    eq(G_reader_settings:readSetting("storyteller_waiting"), nil, "both saves have been settled")
    package.loaded.docsettings = previous
    G_reader_settings:saveSetting("storyteller_verified_accounts", nil)
    G_reader_settings:saveSetting("storyteller_waiting", nil)
    A.queue:clear()
end

local uuids = {} -- of the book each position is sent to
local Api = require("StorytellerApi")
local update = Api.updatePosition
function Api.updatePosition(self, server, token, uuid, ...) uuids[#uuids + 1] = uuid; return update(self, server, token, uuid, ...) end

fresh(nil, {})
api.books = library()
A.panel()
has(A.rows(), "Link this book | To share its reading position", "a book without a link")
A.tap("link")
has(A.rows(), "Checking… | Cancel", "the row waits, not a window")
eq(A.windows(), 0, "nothing covers the page")
W.pass(1)
eq(A.title(), "Select the matching book", "the list")
local list = A.says()
check(list:find("A Quiet Harbor", 1, true) < list:find("Paper Mountains", 1, true)
    and list:find("Paper Mountains", 1, true) < list:find("Zephyr Lane", 1, true), "in the order of the titles")
has(list, "Ada Finch  ·  Text only", "a copy with the same title says what it is")
has(list, "Ada Finch  ·  With narration", "and so does the other")
has(list, "Added Mar 12, 2025", "with its day")
hasnt(list, "Ivo Lund  ·", "a single title needs only its author")
has(list, "Your file", "the copy of the open file is marked")
check(not A.top():control("unlink"), "nothing to unlink yet")
A.press("edition:mine")
eq(A.saved.storyteller_book_uuid .. " " .. A.saved.storyteller_book_title, "mine Paper Mountains", "the chosen copy is linked")
eq(A.windows(), 0, "without another window")
has(A.rows(), "Linked edition | Paper Mountains  ·  Ada Finch", "the row names the book and its author")
hasnt(A.rows(), "matches", "with no warning")
eq(#uuids, 0, "linking alone writes no position")

-- The other copy: a warning on the row and in the list.
A.tap("link"); W.pass(1)
A.press("edition:small")
has(A.rows(), "Another copy matches your file", "the wrong copy is said on the row")
A.tap("link"); W.pass(1)
has(A.says(), "Another copy matches the file on your Kobo.", "and in the list")
A.press("edition:z")
has(A.rows(), "Doesn’t match your book", "another book altogether")
A.tap("link"); W.pass(1)
has(A.says(), "The linked book isn’t the one you’re reading.", "also in the list")
A.top():onBack()
eq(A.saved.storyteller_book_uuid, "z", "closing the list keeps the link")

-- Unlink, in the same window, after a question.
A.tap("link"); W.pass(1)
A.press("unlink")
eq(A.title(), "Unlink this book?", "it asks first")
has(A.says(), "Only the link on this Kobo is removed. Both reading positions are kept.", "and says what stays")
A.press("Cancel")
eq(A.title(), "Select the matching book", "Cancel goes back to the list")
eq(A.saved.storyteller_book_uuid, "z", "with the link")
A.press("unlink")
A.saved.storyteller_last_place = { uuid = "z", time = 1000, account = require("StorytellerBookSync").accountOf(A.settings) }
G_reader_settings:saveSetting("storyteller_waiting", { z = FILE })
A.queue:push{ book_uuid = "z", locator = {}, account = require("ffi/sha2").sha256(SERVER .. "\0token") }
A.press("Unlink")
eq(A.queue:count(), 0, "Unlink retracts the waiting position")
eq(A.saved.storyteller_last_place, nil, "the book has no earlier place to restore")
eq(G_reader_settings:readSetting("storyteller_waiting"), nil, "nor does Home")
eq(A.windows(), 0, "both windows go")
eq(A.saved.storyteller_book_uuid, nil, "the link is gone")
has(A.rows(), "Link this book | To share", "and the row says so")
-- It stays gone: the plugin would link it again by its title.
A.plugin.book_sync:compare(false)
W.pass(3)
A.tap("push")
W.pass(3)
eq(A.saved.storyteller_book_uuid, nil, "an unlinked book isn't linked again by its title")
eq(#uuids, 0, "and no position is sent")
has(A.rows(), "not linked to a Storyteller book", "Push says why")
A.tap("link"); W.pass(1)
A.press("edition:mine")
eq(A.saved.storyteller_book_unlinked, nil, "choosing a book links it as ever")
hasnt(A.rows(), "not linked", "and what the rows said about the earlier link goes")

-- Another edition while a position waits to be sent: nothing meant for the earlier one reaches the new one.
W.server.put(10, 1000)
A.plugin.book_sync:compare(false)
W.pass(2)
W.server.read_delay = 3
for _, case in ipairs({ { 20, "mine" }, { 30, "small" } }) do
    local page, uuid = case[1], case[2]
    W.page, uuids = page, {}
    A.tap("sync")
    A.tap("link")
    W.pass(1)
    A.press("edition:" .. uuid)
    W.pass(10)
    if uuid == "mine" then
        has(tostring(A.title()), "Choose a reading position", "the same edition again: the running Sync goes on")
        W.tap(A.top(), "Keep Kobo")
        W.pass(10)
        eq(table.concat(uuids, " "), "mine", "and writes to it")
    else
        eq(A.windows(), 0, "another edition: the Sync that ran for the earlier one asks nothing")
        eq(#uuids, 0, "and writes nothing")
        hasnt(A.rows(), "Checking…", "its row rests")
    end
end
W.server.read_delay = 0

-- An answer that comes too late opens nothing.
for way, change in pairs({
    ["the row's Cancel"] = function() A.tap("cancel:link") end,
    ["another account"] = function() A.settings.auth_token = "other" end,
    ["the Sleep screen"] = function() k.device.screen_saver_mode = true end,
}) do
    fresh(nil, {})
    api.books, api.delay = library(), 3
    A.panel()
    A.tap("link")
    W.pass(1)
    change()
    W.pass(5)
    eq(A.windows(), 0, way .. ": no list")
    k.device.screen_saver_mode = false
    hasnt(A.rows(), "Checking…", way .. ": the row rests")
end

-- What can go wrong: the cause, Close and Retry.
for cause, books in pairs({ ["No books found on the server."] = {}, ["Storyteller denied access."] = 401, ["Couldn’t reach Storyteller."] = 500 }) do
    fresh(nil, {})
    api.books = books
    A.panel()
    A.tap("link"); W.pass(1)
    has(A.says(), cause, "the cause")
    eq(A.buttons(), "Close, +Retry", "and what to do")
    api.books = library()
    A.press("Retry"); W.pass(1)
    eq(A.title(), "Select the matching book", "Retry goes on from the row")
    A.top():onBack()
end
-- Two copies nothing can tell apart.
fresh(nil, {})
api.books = { book("one", "Paper Mountains", "Ada Finch", 2000), book("two", "Paper Mountains", "Ada Finch", 2000) }
A.panel()
A.tap("link"); W.pass(1)
has(A.says(), "These two copies look the same.", "the list says so")
hasnt(A.says(), "Your file", "and marks neither")
A.close()
-- Titles alike and not.
for pair, same in pairs({ ["Paper Mountains|paper mountains"] = true, ["Paper Mountains: A Novel|Paper Mountains"] = true,
    ["Paper Mountains 2|Paper Mountains"] = false, ["Paper|Paper Mountains"] = false }) do
    eq(A.link.sameTitle(pair:match("^(.*)|(.*)$")), same, pair)
end

-- The API itself also logs a failed book list. Neither an error label nor a
-- decoder's excerpt of the response belongs there.
do
    local logged, response = {}, { error = "private_value" }
    local modules = {
        logger = { warn = function(...) for _, v in ipairs{...} do logged[#logged + 1] = tostring(v) end end },
        ["socket.http"] = { request = function(request) request.sink("private_value"); return 1, 403, {} end },
        socket = { skip = function(_, ...) return select(2, ...) end },
        socketutil = { set_timeout = function() end, reset_timeout = function() end },
        ltn12 = { sink = { table = function(t) return function(body) table.insert(t, body) end end } },
        json = { decode = function(text) if response then return response end; error(text) end },
    }
    local client = setfenv(assert(loadfile(T.use("storyteller")() .. "/StorytellerApi.lua")),
        setmetatable({ require = function(name) return modules[name] or require(name) end }, { __index = _G }))()
    local resolve = require("StorytellerBookLink").resolveBookUuid
    local original = T.upvalue(resolve, "Api")
    T.upvalue(resolve, "Api", client)
    fresh(nil, {})
    resolve(A.plugin, function() end)
    response = nil
    resolve(A.plugin, function() end)
    T.upvalue(resolve, "Api", original)
    hasnt(table.concat(logged), "private_value", "neither error nor decoder excerpt logged")
    has(table.concat(logged), "403", "status logged")
end

-- Replacing a sign-in in a book, without a refusal on Home. One partial
-- and the next book wait until the server identifies the new sign-in.
local homeSync, homeApi = require("StorytellerBookSync"), require("StorytellerApi")
local Q = T.use("queue")
local H = T.use("controller")
for _, same in ipairs{ true, false } do
    Q.freshFern()
    local token = "a9a100000001"
    Q.accounts = { [H.sign_in.auth_token] = "reader-A", [token] = same and "reader-A" or "reader-B" }
    Q.tap(1); Q.tap(2)
    Q.answers[Q.books[1].uuid] = Q.cut(Q.MB)
    Q.finish()
    check(Q.partialFiles(1) == 2 and Q.saved() == "1,2", "two books and a checkpoint")
    package.loaded.storyteller_home_replace_sign_in(H.settings.storyteller_sync)
    Q.signIn(token)
    Q.answers = {}
    Q.showHome()
    check(not Q.badge(1) and not Q.badge(2), "nothing shown before verification")
    for _ = 1, 12 do
        local ran = false
        for pid, worker in ipairs(H.workers) do
            if not worker.ended then Q.finish(pid); ran = true end
        end
        if not ran then break end
    end
    eq(Q.localPath(1) ~= nil, same, "first book only for the same account")
    eq(Q.localPath(2) ~= nil, same, "second book only for the same account")
    if same then eq(Q.found[#Q.found - 1], Q.MB, "continued at the checkpoint") end
    if same then
        eq(H.sidecars[Q.localPath(1)].storyteller_book_owner, token, "download belongs to the sign-in that received it")
    end
end
-- A manual Sync whose catalog arrives before the existing identity check.
-- The old queue file is the only proof left across a restart.
do
    local Sync, client = homeSync, homeApi
    T.module("StorytellerBookSync", Sync)
    T.module("StorytellerQueue", A.queue)
    local read, write = client.getPosition, client.updatePosition
    local token = "b9b100000001"
    for _, case in ipairs{ "renewed", "different", "failed", "restart" } do
        Q.refusedQueue("account-a", 1)
        local old = Sync.accountOf(H.settings.storyteller_sync)
        A.queue:clear()
        A.queue:push{ account = old, book_uuid = Q.books[2].uuid, timestamp = 1234, remote = {},
            locator = { href = "a.xhtml", locations = { totalProgression = 0.2 } } }
        local sent = 0
        function client:getPosition() return false, "not found", 404 end
        function client:updatePosition(_, credential, id)
            eq(credential, token, "the new credential writes")
            eq(id, Q.books[2].uuid, "the waiting edition")
            sent = sent + 1
            return true, {}, 200
        end
        Q.signIn(token)
        H.settings.storyteller_sync.auto_sync = true
        H.settings.storyteller_sync.sync_on_book_boundaries = false
        if case ~= "failed" then Q.accounts[token] = case == "different" and "account-b" or "account-a" end
        if case == "restart" then
            H.settings.storyteller_verified_accounts = nil
            Q.startFern()
        end
        Q.openHome()
        Q.view.refresh = nil
        Q.view:refresh(true)
        eq(#Sync.waitingPlaces(H.settings.storyteller_sync), 0, case .. ": unverified")
        Q.finish(Q.state.catalog_job.pid)
        eq(sent, 0, case .. ": no save before proof")
        for _ = 1, 6 do
            for pid, worker in ipairs(H.workers) do if not worker.ended then Q.finish(pid) end end
        end
        local same = case == "renewed" or case == "restart"
        eq(sent, same and 1 or 0, case .. ": manual Sync uses the existing account check")
        eq(A.queue:count(), same and 0 or 1, case .. ": only a confirmed write clears the entry")
        eq(#Q.identity_asked, 2, case .. ": only one identity request per sign-in")
    end
    -- The account check is needed even when neither sign-in has downloads.
    Q.freshFern()
    Q.identity_asked, Q.accounts = {}, { [H.sign_in.auth_token] = "account-a" }
    local old = Sync.accountOf(H.settings.storyteller_sync)
    local function finishWorkers()
        for _ = 1, 8 do
            local ran = false
            for pid, worker in ipairs(H.workers) do
                if not worker.ended then Q.finish(pid); ran = true end
            end
            if not ran then return end
        end
        error("identity check did not settle")
    end
    local function refresh(manual)
        Q.view.refresh = nil
        Q.view:refresh(manual)
        finishWorkers()
    end
    refresh(false)
    eq(#Q.identity_asked, 1, "the first catalog identifies a sign-in even with nothing waiting")
    eq((H.settings.storyteller_verified_accounts or {})[old], "account-a", "Home stores the proof")
    Q.startFern(); Q.openHome()
    refresh(true)
    eq(#Q.identity_asked, 1, "a restart still knows this sign-in")
    A.queue:push{ account = old, book_uuid = Q.books[2].uuid, timestamp = 1234, remote = {},
        locator = { href = "a.xhtml", locations = { totalProgression = 0.3 } } }
    local writes = 0
    function client:updatePosition(_, credential)
        eq(credential, token, "only the verified sign-in saves")
        writes = writes + 1
        return true, {}, 200
    end
    Q.signIn(token)
    H.settings.storyteller_sync.sync_on_book_boundaries = false
    H.settings.storyteller_sync.auto_sync = true
    Q.openHome()
    Q.view.refresh = nil
    Q.view:refresh(true)
    Q.finish(Q.state.catalog_job.pid)
    -- A second catalog starts while the answer is pending. The failed
    -- answer belongs to both contacts, even if it finishes first.
    Q.view:refresh(true)
    finishWorkers()
    eq(#Q.identity_asked, 2, "an overlapping catalog shares the pending check")
    Q.runTicks(); Q.runTicks(); finishWorkers()
    eq(#Q.identity_asked, 2, "no retry before the next contact")
    eq(A.queue:count(), 1, "the position stays unverified")
    Q.accounts[token] = "account-a"
    refresh(true)
    eq(#Q.identity_asked, 3, "the next catalog tries once more")
    eq(writes, 1, "the same Sync saves after verification")
    eq(A.queue:count(), 0, "no remaining place")
    Q.startFern(); Q.openHome()
    refresh(true)
    eq(#Q.identity_asked, 3, "a restart after renewal asks for no proof")
    eq(writes, 1, "no second write")
    -- A running download already has the one request, even if its first
    -- progress report is still on the way when the catalog comes back.
    Q.freshFern()
    Q.identity_asked = {}
    Q.tap(1)
    Q.view.refresh = nil
    Q.view:refresh(true)
    Q.finish(Q.state.catalog_job.pid)
    finishWorkers()
    eq(#Q.identity_asked, 1, "the catalog counts the download's pending check")

    client.getPosition, client.updatePosition = read, write
    A.queue:clear()
end

-- The connection window uses the shared frame. A tap outside runs
-- the same callback as Cancel, before a connection has completed.
local theme = T.patch("KoboTheme")
theme.tintedIcon = function(file, size) return T.use("widgets").IconWidget:new{ file = file, width = size, height = size } end
T.patch("FernWindow")
function H.manager.show() end
function H.manager.close(_, window) window:onCloseWidget() end
local canceled = 0
local win = Q.view:showCatalog{ view = "connecting", cancel = function() canceled = canceled + 1 end }
win:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
eq(canceled, 1, "outside while connecting cancels")
T.finish()
