-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/FernWindow.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua tests/home/s*/controller.lua tests/home/s*/queue.lua tests/support/registry.lua
-- covers: patches/FernBookLink.lua
-- tier: everyday
-- Home's windows for problems: "Download failed", "Choose another edition" and "Storyteller Sync", in Fern's real
-- shared window over the real controller, with an invented server, library and clock. How they look is drawn by
-- tests/menu-render/phase9/dl.lua. Not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Q = T.use("queue")
local H = T.use("controller")
local widgets = T.use("widgets")
local check, eq = T.check, T.eq
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local W = T.patch("FernWindow")
local books, view = Q.books, nil

-- The windows on screen, the last one on top.
local open = {}
function H.manager.show(_, window)
    open[#open + 1] = window
    H.notices[#H.notices + 1] = window.text or window
end
function H.manager.close(_, window)
    for i = #open, 1, -1 do if open[i] == window then table.remove(open, i) end end
    if window.onCloseWidget then window:onCloseWidget() end
end
local function top() return open[#open] end
-- What the window says, line by line: the bold ones between stars.
local boxed = {}
local frame = W.frame
function W.frame(spec)
    local build = spec.buildBody
    spec.buildBody = function(win, ...)
        local texts, box = {}, win.box
        win.box = function(self, text, size, width, opts)
            texts[#texts + 1] = opts and opts.bold and "*" .. text .. "*" or text
            return box(self, text, size, width, opts)
        end
        local used = build(win, ...)
        win.box = nil
        boxed[win] = texts
        return used
    end
    return frame(spec)
end
local function says(win) return table.concat(boxed[win or top()], " | ") end
local function buttons(win)
    local labels = {}
    for i, action in ipairs((win or top()).spec.actions) do labels[i] = (action.primary and "+" or "") .. action.label end
    return table.concat(labels, ", ")
end
local function has(win, id) return win:control(id) ~= nil end
local function fresh()
    while top() do H.manager:close(top()) end
    Q.freshFern()
    Q.view.refresh = nil
    Q.clearNotices()
    view = Q.view
end
local function closeAll() while top() do top():onBack() end end
-- Home is laid out again, by a rotation for example: another controller for the same account.
local function layOutAgain()
    local earlier = view
    earlier:dispose()
    earlier.visible = function() return false end
    Q.openHome()
    Q.view.refresh = nil
    view = Q.view
    check(view ~= earlier and view.state == earlier.state, "another Home, the same account")
end

-- ── A failed download: the cause, what to do next, the main button ──────
local AGAIN = "It left the download queue. Choose Retry to put it back."
local THEN = " Then download it again."
local RETRY, ALONE = "Close, +Retry", "Close"
for _, case in ipairs({
    { "Couldn’t download the book.", AGAIN, RETRY },
    { "The Storyteller download is incomplete. Tap the book to retry.", AGAIN, RETRY, "The Storyteller download is incomplete." },
    { "The Storyteller download failed its checksum.", AGAIN, RETRY },
    { "Storyteller returned an invalid response body.", AGAIN, RETRY },
    { "Storyteller returned an invalid file checksum.", "The problem is in Storyteller. Upload the book there again." .. THEN, ALONE },
    { "Storyteller returned an unsupported audiobook format.",
        "In Storyteller, replace the audio with an M4B, MP3, OGG, FLAC or WAV file." .. THEN, ALONE },
    { "Storyteller returned a multi-track audiobook archive.", "In Storyteller, replace it with a single audio file." .. THEN, ALONE },
    { "The downloaded file does not contain a readable EPUB.", "In Storyteller, replace the EPUB." .. THEN, ALONE },
    { "Storyteller did not return an EPUB.", "In Storyteller, add the EPUB of this book." .. THEN, ALONE },
    { "This Storyteller edition cannot be downloaded.",
        "The catalog on Home may be old. Choose Sync now, then tap the book again.", "Close, +Sync now" },
    { "Storyteller returned HTTP 404.",
        "The catalog on Home may be old. Choose Sync now, then tap the book again.", "Close, +Sync now" },
    { "This book is too large for the Kobo storage format.",
        "The limit is 4 GB per file. In Storyteller, replace it with a smaller one." .. THEN, ALONE },
    { "Storyteller returned HTTP 503.", "Wait a few minutes, then choose Retry.", RETRY },
    -- Without Storyteller Sync there is no Sign in button.
    { "Storyteller sign-in expired or this account lacks access.", "Sign in with an account that can open this book.",
        ALONE, "This account lacks permission to access this resource." },
}) do
    fresh()
    local message, step, choices, cause = unpack(case)
    Q.answers[books[1].uuid] = { message, "error" }
    Q.tap(1)
    Q.finish()
    eq(#open, 1, message .. ": one window")
    eq(top().spec.title, "Download failed", message)
    eq(says(), "Book 1 | *" .. (cause or message) .. "* | " .. step, message)
    eq(buttons(), choices, message)
    check(not has(top(), "close"), "Close takes the place of the ×")
    eq(Q.failure(1), cause or message, "the Home book sheet names the same cause")
    top():activate("cancel")
    eq(#open, 0, "Close closes it")
    eq(Q.saved(), "", "and the book stays out of the download queue")
end

-- Retry puts the book back, once, and only while this account's Home is on screen.
fresh()
Q.answers[books[1].uuid] = { "Couldn’t download the book.", "error" }
Q.tap(1); Q.finish()
Q.answers = {}
local old = top()
old:activate("retry")
check(#open == 0 and Q.running(1), "Retry closes the window and downloads the book")
local started = #H.workers
old:activate("retry")
eq(#H.workers, started, "a second tap on the closed window does nothing")
Q.finish()
check(Q.localPath(1), "the book is on the Kobo")
fresh()
Q.answers[books[1].uuid] = { "Couldn’t download the book.", "error" }
Q.tap(1); Q.finish()
Q.signIn("aaaaaaaaaaaa")
started = #H.workers
top():activate("retry")
eq(#H.workers, started, "another account: Retry downloads nothing")
Q.signIn(H.sign_in.auth_token)
fresh()
Q.answers[books[1].uuid] = { "This Storyteller edition cannot be downloaded.", "error" }
Q.tap(1); Q.finish()
Q.signIn("aaaaaaaaaaaa")
started = #H.workers
top():activate("sync")
eq(#H.workers, started, "nor does Sync now ask for its catalog")
Q.signIn(H.sign_in.auth_token)
fresh()
Q.answers[books[1].uuid] = { "This Storyteller edition cannot be downloaded.", "error" }
Q.tap(1); Q.finish()
started = #H.workers
top():activate("sync")
check(#H.workers == started + 1 and #open == 0 and view:catalogStatus() == "refreshing", "Sync now does, without a window")

-- Home laid out again under the open window: its button acts on the Home there is now.
fresh()
Q.answers[books[1].uuid] = { "Couldn’t download the book.", "error" }
Q.tap(1); Q.finish()
Q.answers = {}
layOutAgain()
top():activate("retry")
check(#open == 0 and Q.running(1), "Home laid out again: Retry downloads the book")
fresh()
Q.answers[books[1].uuid] = { "This Storyteller edition cannot be downloaded.", "error" }
Q.tap(1); Q.finish()
layOutAgain()
top():activate("sync")
eq(view:catalogStatus(), "refreshing", "and Sync now asks for the catalog")

-- Retry without Wi-Fi: the book waits in the queue, whether or not a connection comes of it.
fresh()
Q.answers[books[1].uuid] = { "Couldn’t download the book.", "error" }
Q.tap(1); Q.finish()
Q.answers, started = {}, #H.workers
H.connected = false
local requests = H.wifi_requests
top():activate("retry")
check(Q.waiting(1) and Q.saved() == "1" and Q.failure(1) == nil, "Retry without Wi-Fi: the book waits in the saved queue")
check(#H.workers == started and H.wifi_requests == requests + 1, "nothing starts, and the connection is asked for once")
Q.wifiConnects()
check(Q.running(1), "it goes on when Wi-Fi connects")

-- The queue goes on by itself: one window for the run, none over it for the next failures.
fresh()
for n = 1, 3 do Q.answers[books[n].uuid] = { "Couldn’t download the book.", "error" }; Q.tap(n) end
Q.finish(); Q.finish(); Q.finish()
eq(#H.notices, 1, "three failed books in one run: one window")

-- No free space: before anything is sent.
fresh()
H.free_space = 1
started = #H.workers
Q.tap(1)
eq(says(), "Book 1 | *There is not enough space to download this book.* | Delete a book you’ve finished: hold it and choose "
    .. "More actions › Files & folders › Delete local book. Then tap this one again.", "no space")
eq(buttons(), "Close", "nothing to retry")
check(Q.saved() == "" and #H.workers == started, "and nothing was queued")
H.free_space = 1e12

-- An unopened worker.
fresh()
local fork = require("ffi/util").runInSubProcess
require("ffi/util").runInSubProcess = function() return false end
Q.tap(1)
require("ffi/util").runInSubProcess = fork
eq(says(), "Book 1 | *Couldn’t start the download.* | " .. AGAIN, "it could not start")

-- A lost connection waits: nothing is shown.
fresh()
Q.tap(1)
Q.answers[books[1].uuid] = Q.cut(Q.MB)
Q.finish()
check(#H.notices == 0 and Q.waiting(1), "a lost connection is no failure")

-- ── Another copy in the catalog ─────────────────────────────────────────
local sheet
package.loaded.fern_storyteller_book_actions = { open = function(_, entry, controller)
    sheet = { entry = entry, controller = controller }
end }
local title, other = books[1].title, books[2]
local plain = { title = other.title, format = other.format, file_size = other.file_size }
books[1].author, books[1].file_size = "Ada Quill", 412 * 1000000
other.title, other.author, other.format, other.file_size = title:upper(), "Ada Quill", "ebook", 6 * 1000000
fresh()
Q.answers[books[1].uuid] = { "The downloaded file does not contain a readable EPUB.", "error" }
Q.tap(1); Q.finish()
eq(says(), "Book 1 | *The downloaded file does not contain a readable EPUB.* | Your catalog has another copy of this book.", "a copy")
eq(buttons(), "Close, +Choose another edition", "its button")
top():activate("edition")
eq(top().spec.title, "Choose another edition", "the list")
eq(says(), "*Book 1* | Ada Quill · With narration · 412 MB | *This one failed* | *BOOK 1* | Ada Quill · Text only · 6 MB", "both copies")
check(has(top(), "close") and not has(top(), "edition1") and not has(top(), "edition3"), "only the other copy can be chosen")
started = #H.workers
top():activate("edition2")
check(#open == 0 and sheet.entry.storyteller_uuid == other.uuid and sheet.controller == view, "it opens that book's Home book sheet")
eq(#H.workers, started, "and downloads nothing by itself")
-- Home laid out again under the window, and again under the list.
fresh()
Q.answers[books[1].uuid] = { "The downloaded file does not contain a readable EPUB.", "error" }
Q.tap(1); Q.finish()
sheet = nil
layOutAgain()
top():activate("edition")
check(top() and top().spec.title == "Choose another edition", "Home laid out again: the list opens")
layOutAgain()
top():activate("edition2")
check(sheet and sheet.controller == view, "and the Home book sheet, on the Home there is now")
-- The same title by someone else, or without an author, is another book.
for _, author in ipairs({ "Bo Fenn", "" }) do
    other.author = author
    fresh()
    Q.answers[books[1].uuid] = { "The downloaded file does not contain a readable EPUB.", "error" }
    Q.tap(1); Q.finish()
    eq(buttons(), "Close", "no other copy: " .. author)
end
other.title, other.author, other.format, other.file_size = plain.title, nil, plain.format, plain.file_size
books[1].author, books[1].file_size = nil, plain.file_size

-- ── The window of Sync ──────────────────────────────────────────────────
local READ_ON = "You can still read the books on your Kobo."
local ADDRESS = H.sign_in.server_url
local function failCatalog(message, kind, retried)
    fresh()
    Q.catalog_failure = { message, kind }
    view:refresh(true)
    H.finish()
    if retried then H.run(5); H.finish() end
    Q.catalog_failure = nil
    eq(#open, 0, "a failed Sync opens no window by itself")
    return view:showCatalog()
end
local ACCESS = "This account lacks permission to access this resource."
for _, case in ipairs({
    { "Storyteller network request failed.", "offline", "*Couldn’t reach Storyteller.* | No answer from this address: | " .. ADDRESS, RETRY },
    { "Storyteller network request failed.", "offline", "*Catalog sync failed.* | Storyteller didn’t answer. " .. READ_ON, RETRY, true },
    { "Storyteller returned HTTP 500.", "error", "*Catalog sync failed.* | Storyteller returned HTTP 500. " .. READ_ON, RETRY },
    { "Unexpected Storyteller catalog.", nil,
        "*Catalog sync failed.* | Couldn’t read the Storyteller catalog. Home keeps showing the last good one.", RETRY },
    { ACCESS, "error", "*Catalog sync failed.* | " .. ACCESS .. " Sign in with another one.", ALONE },
    { "Storyteller rejected the saved sign-in.", "login",
        "*Sign-in required.* | Storyteller rejected the saved sign-in.", "How to sign in" },
    { "Storyteller requires an HTTPS server address.", "setup",
        "*Couldn’t start catalog sync.* | Home can’t use this address. Sign-in and reading position work with it: | " .. ADDRESS, ALONE },
}) do
    local win = failCatalog(case[1], case[2], case[5])
    eq(says(win), case[3], case[1])
    eq(buttons(win), case[4], case[1])
    eq(win.spec.title, "Storyteller Sync", case[1])
    eq(view:showCatalog(), win, "a second tap opens no second window")
    eq(#open, 1, "one window")
    win:onBack()
    check(view.sync_popup == nil and #open == 0, "closed")
end
H.sign_in.server_url = "http://books.invalid"
eq(says(failCatalog("Storyteller requires an HTTPS server address.", "setup")), "*Couldn’t start catalog sync.* | "
    .. "Home needs an address with HTTPS. Sign-in and reading position work with this one: | http://books.invalid", "no HTTPS")
H.sign_in.server_url = ADDRESS

-- Retry: the window follows the Sync and closes by itself once it worked.
local win = failCatalog("Storyteller returned HTTP 500.", "error")
win:activate("sync")
eq(says(win), "*Refreshing the catalog…*", "the window stays while the Sync works")
check(buttons(win) == "" and has(win, "close"), "with a × only")
H.finish()
H.run(0)
eq(says(win), "*Your catalog is up to date.*", "it worked")
H.run(0.7)
check(win.closed and view.sync_popup == nil, "and the window closes by itself")
-- It fails again: the window stays, and says so.
win = failCatalog("Storyteller returned HTTP 500.", "error")
Q.catalog_failure = { "Storyteller returned HTTP 502.", "error" }
win:activate("sync")
H.finish()
H.run(0)
H.run(0.7)
eq(says(win), "*Catalog sync failed.* | Storyteller returned HTTP 502. " .. READ_ON, "a second failure")
check(not win.closed, "keeps the window")
Q.catalog_failure = nil
-- Closed while the Sync works: the Sync goes on, and nothing opens again.
win:activate("sync")
win:onBack()
H.finish()
H.run(0); H.run(0.7)
check(#open == 0 and view:catalogStatus() == "ready", "closing the window doesn't stop the Sync")
-- A Sync nobody asked for in the window leaves it open, up to date.
win = view:showCatalog()
eq(says(win) .. buttons(win), "*Your catalog is up to date.*+Sync again", "up to date")
H.now = H.now + 600
view:refresh(false)
H.finish()
H.run(0); H.run(0.7)
check(not win.closed, "an automatic refresh doesn't close it")
-- Nothing new to say: nothing is drawn again.
local drawn, refresh = 0, win.refresh
function win:refresh() drawn = drawn + 1; return refresh(self) end
win:refreshSoon(); win:refreshSoon()
H.run(0)
eq(drawn, 0, "the same state is not drawn twice")
view:dispose()
check(win.closed, "Home leaves: its window closes")

-- Wi-Fi off, signed out, not checked yet.
fresh()
win = view:showCatalog()
eq(says(win) .. buttons(win), "*The catalog hasn’t been checked yet.*+Sync now", "not checked yet")
H.connected = false
local on = require("ui/network/manager").isWifiOn
require("ui/network/manager").isWifiOn = function() return false end
Q.wifiDrops()
H.run(0)
local OFFLINE = READ_ON .. " Downloads continue when Wi-Fi is back."
eq(says(win) .. buttons(win), "*Wi-Fi is off.* | " .. OFFLINE .. "+Sync now", "the open window follows Wi-Fi")
require("ui/network/manager").isWifiOn = on
win:refreshSoon(); H.run(0)
eq(says(win), "*There is no Wi-Fi connection.* | " .. OFFLINE, "on, but not connected")
-- The footer's own Sync, when there is one, takes the button; its views share the window.
local asked, canceled = 0, 0
function view.start_sync(on_request)
    asked = asked + 1
    eq(on_request, win.follow, "it gets the request's follower")
    view:showCatalog{ view = "connecting", cancel = function() canceled = canceled + 1 end }
end
win:activate("sync")
eq(says(win), "*Connecting to Wi-Fi…* | The catalog refreshes when it connects. If you cancel, Wi-Fi stays off.", "connecting")
check(buttons(win) == "Cancel" and asked == 1 and #open == 1, "with Cancel")
win:activate("cancel")
check(canceled == 1 and #open == 0, "Cancel")
local first, second = 0, 0
win = view:showCatalog{ view = "connecting", cancel = function() first = first + 1 end }
view:showCatalog{ view = "connecting", cancel = function() second = second + 1 end }
win:activate("cancel")
check(first == 0 and second == 1, "the newest Cancel counts")
win = view:showCatalog{ view = "wifi_failed" }
eq(says(win) .. buttons(win), "*Couldn’t connect to Wi-Fi.* | " .. OFFLINE .. "Close, +Retry", "no connection")
win:activate("sync")
check(says(win):find("*Connecting to Wi-Fi…*", 1, true), "Retry connects again")
view:showCatalog{}
H.connected = true
view:refresh(true, false, win.follow)
H.run(0)
eq(says(win), "*Refreshing the catalog…*", "connected: the same window goes on")
H.finish()
H.run(0); H.run(0.7)
check(win.closed and canceled == 1, "and closes after a Sync that worked, without Cancel")
win = view:showCatalog{ view = "connecting", cancel = function() canceled = canceled + 1 end }
view:refresh(true)
view:showCatalog{}
win:onBack()
check(win.closed and canceled == 1 and view:catalogStatus() == "refreshing", "once connected, closing it doesn't stop the Sync")
H.finish()
Q.signIn(nil)
view:refresh(true)
win = view:showCatalog()
eq(says(win) .. buttons(win), "*Sign in to see your Storyteller books.*How to sign in", "signed out, without the plugin")
win:activate("how")
eq(says(win), "*Sign in from the panel.* | Open the panel and choose Accounts › Storyteller.", "how")
closeAll()

-- ── An expired sign-in during a download ────────────────────────────────
Q.signIn(H.sign_in.auth_token)
fresh()
Q.tap(1); Q.tap(2)
Q.expire()
Q.finish()
check(#open == 1 and top().spec.title == "Storyteller Sync", "no failed book: the sign-in is the problem")
eq(says(), "*Sign-in required.* | Storyteller rejected the saved sign-in.", "expired")
eq(Q.saved(), "1,2", "the queue is kept")
closeAll()
view:refresh(false)
eq(#open, 0, "it is said once")
H.finish()
-- The server accepts the sign-in again while the window is open, also on its help.
for _, page in ipairs({ "login", "how" }) do
    fresh()
    Q.tap(1); Q.tap(2)
    Q.expire()
    Q.finish()
    win = top()
    if page == "how" then win:activate("how") end
    win:refreshSoon(); H.run(0)
    check(says(win):find("ign", 1, true), page .. ": it stays while the refusal stands")
    Q.answers, H.now = {}, H.now + 600
    view:refresh(false)
    H.finish()
    H.run(0)
    eq(says(win), "*Your catalog is up to date.*", page .. ": then it follows the catalog")
    check(Q.running(1) and Q.saved() == "1,2", page .. ": and the queue goes on")
    closeAll()
end

-- ── Sign in and Server URL ──────────────────────────────────────────────
local dialogs = {}
local Class = { name = "storytellersync", getSubMenuItems = function() return {} end, default_settings = {} }
function Class.showServerUrlDialog(account) dialogs[#dialogs + 1] = { "server", account.settings } end
package.loaded.StorytellerAuth = { startLogin = function(account) dialogs[#dialogs + 1] = { "login", account.settings } end }
package.loaded.pluginloader.enabled_plugins = { Class }
T.patch("FernStorytellerAccount")
win = failCatalog("Storyteller network request failed.", "offline")
eq(boxed[win][#boxed[win]], "Server URL", "above the other two")
eq(buttons(win), "Close, +Retry", "which stay side by side")
win:activate("server")
check(win.closed and dialogs[1][1] == "server" and dialogs[1][2] == H.sign_in, "Server URL opens the plugin's dialog")
win = failCatalog("Storyteller rejected the saved sign-in.", "login")
eq(buttons(win), "How to sign in, +Sign in", "both ways to sign in")
win:activate("how")
eq(buttons(win), "+Sign in", "also after the help")
win:activate("signin")
check(win.closed and #open == 0 and dialogs[2][1] == "login", "Sign in starts the plugin's sign-in")
eq(buttons(failCatalog(ACCESS, "error")), "Close, +Sign in", "no access: another account")
closeAll()
fresh()
Q.answers[books[1].uuid] = { "Storyteller sign-in expired or this account lacks access.", "error" }
Q.tap(1); Q.finish()
eq(buttons(), "Close, +Sign in", "a book this account can't open")
top():activate("signin")
eq(#dialogs, 3, "starts the sign-in")
fresh()
Q.answers[books[1].uuid] = { "Storyteller sign-in expired or this account lacks access.", "error" }
Q.tap(1); Q.finish()
layOutAgain()
top():activate("signin")
eq(#dialogs, 4, "also when Home was laid out again")

-- How to sign in follows the catalog without a book in the queue too.
win = failCatalog("Storyteller rejected the saved sign-in.", "login")
win:activate("how")
local HELP = "*Sign in from the panel.* | Open the panel and choose Accounts › Storyteller."
Q.catalog_failure = { "Storyteller rejected the saved sign-in.", "login" }
view:refresh(true)
H.run(0)
eq(says(win), HELP, "it stays while the catalog is asked")
H.finish(); H.run(0)
eq(says(win), HELP, "and while the sign-in is still refused")
Q.catalog_failure = nil
view:refresh(true)
H.finish(); H.run(0)
eq(says(win), "*Your catalog is up to date.*", "a refresh that works ends it")
closeAll()
fresh()
Q.signIn(nil)
view:refresh(true)
win = view:showCatalog()
win:activate("how")
Q.signIn(H.sign_in.auth_token)
view:refresh(true)
H.finish(); H.run(0)
eq(says(win), "*Your catalog is up to date.*", "so does a sign-in from the panel")
closeAll()

-- ── A new sign-in from a window, with books in the queue ────────────────
-- Book 1 is refused (HTTP 403) and the next one downloads. Then the reader approves another sign-in.
local NEW = "aaaaaaaaaaaa"
local account -- the stand-in the sign-in runs on
package.loaded.StorytellerAuth.startLogin = function(stand_in) account = stand_in end
Q.chooser.ui.file_chooser = {}
local function forbidden(identities)
    H.settings.storyteller_sync = H.sign_in
    H.sign_in.auth_token, H.sign_in.server_url = "5ec2e7000000", ADDRESS
    Q.accounts, account = identities, nil
    fresh()
    Q.chooser.ui.file_chooser._storyteller_home = view
    Q.answers[books[1].uuid] = { "Storyteller sign-in expired or this account lacks access.", "error" }
    for n = 1, 4 do Q.tap(n) end
    Q.finish()
    check(Q.running(2) and Q.saved() == "2,3,4", "the next book downloads")
end
local OLD = "5ec2e7000000"
local function stored(token)
    local content = H.value("/data/cache/storyteller-home/" .. token .. "/queue.json")
    local list = {}
    for _, item in ipairs(content and content.books or {}) do list[#list + 1] = tonumber(item.uuid:sub(1, 8), 16) end
    return table.concat(list, ",")
end
local function approve(token)
    H.sign_in.auth_token = token
    account:accountChanged()
    view = Q.view
    Q.state = view.state
end
-- The running workers of the new sign-in end, each with its own answer.
local function settle()
    for _ = 1, 6 do
        for _, worker in ipairs(H.workers) do
            if not worker.ended then worker.task(); worker.ended = true end
        end
        H.run(1); H.run(0)
        if Q.saved() == "" and stored(NEW) == "" then break end
    end
end

forbidden({ [OLD] = "reader", [NEW] = "reader" })
Q.runTicks()
top():activate("signin")
check(account and Q.running(2) and Q.saved() == "2,3,4", "while the sign-in is open the queue goes on")
approve(NEW)
eq(stored(OLD), "2,3,4", "approved: the queue stays on storage")
check(H.value("/data/cache/storyteller-home/" .. OLD .. "/queue.json").refused, "kept as after an expired sign-in")
check(view.state.key == NEW and not Q.handle(2), "and nothing of it runs before the server names the account")
Q.served = {}
settle()
check(Q.localPath(2) and Q.localPath(3) and Q.localPath(4), "the same account goes on with all three books")
check(stored(OLD) == "" and #Q.served == 3, "each once")

forbidden({ [OLD] = "reader", [NEW] = "someone else" })
top():activate("signin")
approve(NEW)
Q.served = {}
settle()
check(#Q.served == 0 and stored(NEW) == "" and stored(OLD) == "", "another account doesn't inherit it")

forbidden({ [OLD] = "reader" })
top():activate("signin")
approve(NEW)
Q.served = {}
settle()
check(#Q.served == 0 and stored(NEW) == "" and stored(OLD) == "2,3,4", "an unknown account doesn't start it")

-- The name of the account in use is asked for before it goes, if it wasn't known.
forbidden({})
Q.accounts = { [OLD] = "reader", [NEW] = "reader" }
top():activate("signin")
local ask = H.workers[#H.workers]
check(not ask.ended, "the sign-in in use is asked for its account")
ask.task(); ask.ended = true
H.run(1)
approve(NEW)
settle()
check(Q.localPath(2) and Q.localPath(3) and Q.localPath(4), "so the same account can go on with the queue")

-- The sign-in is closed, or tried and refused: nothing changes, and Logout ends the queue as ever.
forbidden({ [OLD] = "reader", [NEW] = "reader" })
top():activate("signin")
account:accountChanged()
check(Q.running(2) and Q.saved() == "2,3,4" and not H.value(H.dir .. "queue.json").refused, "closing the sign-in changes nothing")
H.sign_in.auth_token = nil
account:accountChanged()
eq(stored(OLD), "", "Logout ends the queue of a sign-in that works")
-- Another server address isn't the same sign-in either.
forbidden({ [OLD] = "reader", [NEW] = "reader" })
top():activate("signin")
H.sign_in.server_url = "https://other.invalid"
approve(NEW)
eq(stored(OLD), "", "another server ends it too")

-- The name comes after the approval: it is kept with the queue, which it settles.
for _, who in ipairs({ "reader", "someone else" }) do
    forbidden({})
    Q.accounts = { [OLD] = "reader", [NEW] = who }
    top():activate("signin")
    ask = H.workers[#H.workers]
    approve(NEW)
    Q.served = {}
    check(H.value("/data/cache/storyteller-home/" .. OLD .. "/queue.json").account == nil, "approved before the server answered")
    ask.task(); ask.ended = true
    started = #H.workers
    H.run(1)
    eq(#H.workers, started + 1, who .. ": the new sign-in is asked for its name at once")
    eq((H.value("/data/cache/storyteller-home/" .. OLD .. "/queue.json") or {}).account, "reader", "the late name is saved")
    settle()
    eq(#Q.served, who == "reader" and 3 or 0, who .. ": the late name decides")
    eq(stored(OLD) .. stored(NEW), "", who .. ": and the kept queue is settled")
end

-- A corrected address: the queue waits for the same account at the same address.
local TYPO, TYPO_KEY = "https://boks.invalid", "bbbbbbbbbbbb"
local sha2 = require("ffi/sha2")
local byToken = sha2.sha256
function sha2.sha256(text) return text:sub(1, #TYPO + 1) == TYPO .. "\0" and TYPO_KEY or byToken(text) end
function Class.showServerUrlDialog(stand_in) account = stand_in end
local function serverURL(address)
    account = nil
    closeAll()
    Q.catalog_failure = { "Storyteller network request failed.", "offline" }
    H.now = H.now + 600
    view:refresh(true)
    for _, worker in ipairs(H.workers) do
        if not worker.ended and view.state.catalog_job and worker.output == view.state.catalog_job.output then
            worker.task(); worker.ended = true
        end
    end
    H.run(1)
    Q.catalog_failure = nil
    view:showCatalog():activate("server")
    H.sign_in.server_url = address
    account:accountChanged()
    view = Q.view
    Q.state = view.state
end
forbidden({ [OLD] = "reader" })
serverURL(ADDRESS)
check(Q.running(2) and not H.value(H.dir .. "queue.json").refused, "the same address changes nothing")
forbidden({ [OLD] = "reader" })
serverURL(TYPO)
check(view.state.key == TYPO_KEY and stored(OLD) == "2,3,4" and stored(TYPO_KEY) == "", "a wrong address: the queue stays on storage")
Q.served, Q.accounts = {}, {}
settle()
check(#Q.served == 0 and stored(OLD) == "2,3,4", "and nothing of it runs there")
serverURL(ADDRESS)
check(Q.running(2) and Q.saved() == "2,3,4", "corrected: it goes on at once")
settle()
check(#Q.served == 3 and Q.localPath(2) and Q.localPath(3) and Q.localPath(4), "to its end, each book once")

forbidden({ [OLD] = "reader" })
serverURL(TYPO)
H.sign_in.server_url = ADDRESS
Q.accounts = { [NEW] = "reader" }
approve(NEW)
Q.served = {}
settle()
check(#Q.served == 3 and stored(OLD) == "", "a new sign-in of the same account at the old address goes on too")

forbidden({ [OLD] = "reader" })
serverURL(TYPO)
Q.served, Q.accounts = {}, { [OLD] = "someone there" }
view:refresh(true)
settle()
check(#Q.served == 0 and stored(TYPO_KEY) == "" and stored(OLD) == "", "another server that names an account doesn't inherit it")

forbidden({ [OLD] = "reader" })
serverURL(nil)
eq(stored(OLD), "2,3,4", "an emptied address keeps it as well")
H.sign_in.server_url = ADDRESS
account:accountChanged()
view, Q.state = Q.view, Q.view.state
check(Q.running(2) and Q.saved() == "2,3,4", "until the address is back")
sha2.sha256 = byToken

-- The catalog's window for an account without access.
forbidden({ [OLD] = "reader", [NEW] = "reader" })
closeAll()
Q.catalog_failure = { ACCESS, "error" }
view:refresh(true)
H.finish()
Q.catalog_failure = nil
win = view:showCatalog()
eq(buttons(win), "Close, +Sign in", "the catalog refuses this account")
win:activate("signin")
approve(NEW)
eq(stored(OLD), "2,3,4", "its Sign in keeps the queue too")
H.sign_in.auth_token = OLD
Q.accounts = {}

-- ── Without Fern's window ───────────────────────────────────────────────
package.loaded.fern_window = nil
fresh()
Q.answers[books[1].uuid] = { "The Storyteller download is incomplete. Tap the book to retry.", "error" }
Q.tap(1); Q.finish()
eq(top().text, "The Storyteller download is incomplete.", "a plain message names the cause")
local syncs = 0
function view.start_sync() syncs = syncs + 1; view:showCatalog{ view = "wifi_failed" } end
view:showCatalog{ view = "wifi_failed" }
check(syncs == 0 and top().text:find("Couldn’t connect to Wi-Fi.", 1, true), "and starts no Sync by itself")
T.finish()
