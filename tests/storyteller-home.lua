local directory = assert(arg[1])
local loaded = package.loaded
loaded["ffi/utf8proc"] = { lowercase = string.lower }
local actual_dofile = dofile
loaded["util"] = { fixUtf8 = function(value) return value end }
local Model = actual_dofile(directory .. "/StorytellerHomeModel.lua")
local function uuid(n) return string.format("00000000-0000-0000-0000-%012d", n) end
local function asset(size, status, filepath)
    return { fileSize = size, status = status, filepath = filepath, missing = false }
end
local books = Model.normalize({
    { uuid = uuid(1), title = "The Same Title", authors = {{name = "Alice"}}, readaloud = asset(20, "ALIGNED"),
        ebook = asset(10), series = {{name = "Epic", position = 2}}, createdAt = "2026-02-01" },
    { uuid = uuid(2), title = "The Same Title", authors = {{name = "Bob"}}, ebook = asset(15) },
    { uuid = uuid(3), title = "Other", authors = {{name = "Zed"}}, readaloud = asset(30, "FAILED"),
        ebook = asset(17), series = {{name = "Epic", position = 1}}, createdAt = "2026-01-01" },
    { uuid = uuid(4), title = "Audible", audiobook = asset(22, nil, "Audio.m4b") },
    { uuid = uuid(5), title = "Archive", audiobook = asset(25, nil, "tracks/") },
}, true)
assert(#books == 4 and books[1].format == "audiobook" and books[2].format == "ebook")
assert(books[3].format == "readaloud" and books[3].readaloud_size == 20 and books[3].ebook_size == 10)
assert(books[3].series_index == 2 and Model.matchText("tit ali", books[3].title, books[3].author))
assert(Model.filename(" A / B? ") == "A B")

local files = {}
local function localFile(name, bytes, access, created)
    return { text = name .. ".epub", path = "/Books/" .. name .. ".epub", is_file = true,
        attr = { size = bytes, access = access, change = created } }
end
local same = localFile("The Same Title", 10, 9, 101)
local independent = localFile("Unrelated", 13, 8, 202)
files = { same, independent }
local matches = Model.matchLocal(files, books, function() end)
assert(matches[uuid(1)] == same.path and not matches[uuid(2)])
local wrongly_sized = localFile("The Same Title", 990, 1, 1)
assert(not next(Model.matchLocal({wrongly_sized}, books, function() end)))

local stored, flushes, dialogs = {}, 0, {}
G_reader_settings = {
    readSetting = function(_, key, default) local value = stored[key]; if value == nil then return default end; return value end,
    saveSetting = function(_, key, value) stored[key] = value end,
    nilOrTrue = function(_, key) return stored[key] ~= false end,
    flipNilOrTrue = function(_, key) stored[key] = stored[key] == false end,
    flush = function() flushes = flushes + 1 end,
}
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["datastorage"] = { getDataDir = function() return "/private/test" end }
loaded["docsettings"] = { hasSidecarFile = function() return false end }
loaded["ffi/util"], loaded["ui/network/manager"], loaded["logger"], loaded["util"], loaded["json"] = {}, {}, {}, {}, {}
local logged = {}
local function capture(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end
loaded["logger"].warn, loaded["logger"].info = capture, capture
-- The worker's transport: Home only calls these from the background job.
local fake_transport = {
    redact = function(text) return (tostring(text):gsub("%a+://%S+", "<url>")) end,
}
loaded["ui/uimanager"] = { show = function(_, dialog) dialogs[#dialogs + 1] = dialog end, close = function() end }
loaded["libs/libkoreader-lfs"] = { attributes = function(path, field) if path == "/Books/Audible.m4b" then return field == "mode" and "file" or 7 end end }
loaded["ffi/sha2"] = {}
-- Home wraps the stock listener's network and suspend handlers at load.
loaded["ui/network/networklistener"] = {}
loaded["gettext"] = function(text) return text end
local removed = {}
local env = setmetatable({
    os = setmetatable({
        tmpname = function() return "/tmp/storyteller-job-fixture" end,
        remove = function(path) removed[path] = true end,
    }, {__index = os}),
    dofile = function(path)
        if path:match("HomeModel.lua$") then return Model end
        if path:match("HomeTransport.lua$") then return fake_transport end
        return {}
    end,
}, {__index = _G})
local Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local state = {
    dir = "/private/test/",
    books = books,
    downloads = {[uuid(4)] = {path = "/Books/Audible.m4b", book = books[1], added_at = 99}},
}
local function newView()
    local view = Home.new(chooser, function() return true end, function() end)
    view.state = state
    return view
end
-- Home's disposal closes the Home sheets it owns: Folder actions (plus_dialog) and
-- the footer More sheet, through kobo_home_sheets.closeAll or directly without it.
do
    local manager, closed_for = {}, nil
    local more = { close = function(self) self.closed = true end }
    local disposing = Home.new({ ui = manager }, function() return true end, function() end)
    local previous = package.loaded.kobo_home_sheets
    package.loaded.kobo_home_sheets = { closeAll = function(m) closed_for = m end }
    disposing:dispose()
    assert(closed_for == manager, "Home:dispose closes the Home sheets of its FileManager")
    package.loaded.kobo_home_sheets = nil
    manager._kobo_more_sheet = more
    Home.new({ ui = manager }, function() return true end, function() end):dispose()
    assert(more.closed, "without the sheets patch the fallback More popup still closes")
    package.loaded.kobo_home_sheets = previous
end
local view = newView()
local selected = view:items(files)
assert(#selected == 5 and selected[1] == same and selected[2] == independent and selected[3].storyteller_local
    and selected[4].storyteller_uuid == uuid(3) and selected[5].storyteller_uuid == uuid(2))
-- The same cover stays attached when a remote tile becomes a real file entry.
local linked = localFile(books[4].title, books[4].file_size, 15, 102)
local book_id = books[4].uuid
local remote
for _, item in ipairs(selected) do
    if item.storyteller_uuid == book_id then remote = item; break end
end
assert(remote and remote.storyteller_book == books[4])
state.downloads[book_id] = {path = linked.path, book = remote.storyteller_book}
local linked_items = view:items({ linked, same })
assert(linked_items[1] == linked and linked.storyteller_cover_book == remote.storyteller_book)
assert(not linked.storyteller_book and not same.storyteller_cover_book,
    "local input actions and unlinked file covers must keep their original routes")
assert(#linked_items == 4, "a linked download must suppress the remote duplicate")

local function widget(_, spec)
    spec.getSize = function(self) return {w = self.width, h = self.height} end
    return spec
end
for _, name in ipairs{"ui/widget/container/centercontainer", "ui/widget/container/framecontainer", "ui/geometry",
        "ui/widget/imagewidget", "ui/widget/iconwidget", "ui/widget/textwidget"} do
    loaded[name] = {new = widget}
end
loaded["ffi/blitbuffer"], loaded["ui/font"], loaded["device"] = {}, {}, {screen = {}}
local file, invalid = "/cache/catalog.webp", false
loaded["ui/widget/imagewidget"].new = function(_, spec)
    spec.getCurrentWidth = function() return 40 end
    spec.getCurrentHeight = function() return 60 end
    spec._render = function() if invalid then error("bad cover") end end
    spec.free = function() end
    return widget(nil, spec)
end
local Tile = actual_dofile(directory .. "/StorytellerHomeTile.lua")
local tile = {entry = linked, width = 50, height = 60, menu = {}, _underline_container = {}}
local cover_controller = {watchCover = function(_, book)
    assert(book == remote.storyteller_book)
    return file
end}
assert(Tile.update(tile, cover_controller))
assert(tile._storyteller_frame[1].file == file)
tile._storyteller_frame.dimen = {x = 0, y = 0, w = 40, h = 60}
Tile.paintBadge(tile, cover_controller, {}) -- Local catalog art must never get a download badge.
tile._underline_container = {}
invalid = true
assert(not Tile.update(tile, cover_controller) and not tile._underline_container[1])
invalid, file = false, nil
assert(not Tile.update(tile, cover_controller) and not tile._underline_container[1])
local cached_local = {storyteller_book = remote.storyteller_book, storyteller_local = true}
tile.entry = cached_local
assert(not Tile.update(tile, cover_controller) and not tile._underline_container[1])
state.downloads[book_id] = nil

view:showSortMenu()
assert(dialogs[1].buttons[1][1].text == "✓  Last read")
dialogs[1].buttons[6][1].callback()
assert(flushes == 1 and newView():sortMode() == "recently_added")
selected = view:items(files)
assert(selected[1] == independent and selected[2] == same and selected[3].storyteller_local
    and selected[4].storyteller_uuid == uuid(3))
for _, mode in ipairs({"title_asc", "title_desc", "author", "series"}) do
    stored.storyteller_home_sort = mode
    selected = view:items(files)
    assert(#selected == 5 and not selected[4].storyteller_local and not selected[5].storyteller_local)
end
view.query = "title bob"
selected = view:items(files)
assert(#selected == 1 and selected[1].storyteller_uuid == uuid(2))
view.query = ""
view:toggleServerBooks()
assert(flushes == 2 and not newView():serverBooksVisible())
selected = view:items(files)
assert(#selected == 3 and (selected[1].storyteller_local or selected[2].storyteller_local or selected[3].storyteller_local))
local manager, ui = loaded["ui/network/manager"], loaded["ui/uimanager"]
manager.isConnected = function() return true end
manager.isWifiOn = function() return true end
ui.setDirty = function() end
ui.scheduleIn = function() end
ui.unschedule = function() end
local ffi = require("ffi")
local parent_checks = 0
local fake_pid, kills = 17001, 0
-- Use the controller's real dispatch, but never start or kill a real worker.
env.require = function(name)
    if name == "ffi" then
        return { os = "Linux", cast = ffi.cast, cdef = function() end, C = {
            getpid = function() return 1 end,
            getppid = function() return 1 end,
            prctl = function(option, signal, a, b, c)
                assert(option == 1 and signal == 9 and a == 0 and b == 0 and c == 0)
                parent_checks = parent_checks + 1
                return 0
            end,
            kill = function(pid, signal) assert(pid == fake_pid and signal == 9); kills = kills + 1 end,
        }}
    end
    return require(name)
end
local jobs = loaded["ffi/util"]
local free = 1024 * 1024 * 1024
jobs.df = function() return free, free end
jobs.runInSubProcess = function() return fake_pid end
jobs.isSubProcessDone = function(pid, wait) assert(pid == fake_pid); return wait end
loaded["ffi/sha2"].sha256 = function() return string.rep("a", 64) end
loaded["util"].makePath = function() return true end
stored.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "fixture" }
local actual_home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
local active = actual_home.new(chooser, function() return true end, function() end)
-- A table Home created gets the plugin's missing defaults, but never auto_sync: the
-- plugin reads a stored auto_sync as the user's choice (R80).
assert(stored.storyteller_sync.sync_forward == 1 and stored.storyteller_sync.pages_before_update == 5)
assert(stored.storyteller_sync.auto_sync == nil, "Home stores no auto_sync")
-- A tile tap starts a transfer; the book popup's Cancel stops the running job.
-- Drive both through the controller's current account-scoped entry points.
-- Both resolve the book from the account's cached catalog.
active.state.books = books
function active:download(item)
    local uuid, account = item.storyteller_book.uuid, self.state
    local _, _, job = self:resolveBook(uuid, account)
    if job then return self:cancelDownload(uuid, account, job) end
    return self:startDownload(uuid, account)
end
local one = { storyteller_book = books[2] }
local two = { storyteller_book = books[3] }
active:download(one)
assert(active:downloadBadge(books[2].uuid))
active:download(two)
assert(active:downloadBadge(books[3].uuid) and kills == 0)
local three = { storyteller_book = books[4] }
active:download(three)
assert(dialogs[#dialogs].text == "Two Storyteller downloads are already running." and kills == 0)
assert(dialogs[#dialogs].timeout == nil, "a download error stays until it is tapped")
active:download(one)
assert(not active:downloadBadge(books[2].uuid) and active:downloadBadge(books[3].uuid) and kills == 1)
active:download(three)
assert(active:downloadBadge(books[4].uuid))
active:download(three)
assert(not active:downloadBadge(books[4].uuid) and active:downloadBadge(books[3].uuid) and kills == 2)
local partial = "/Books/.storyteller-" .. books[2].uuid .. "-aaaaaaaaaaaa.part"
assert(removed[partial] and removed[partial .. ".resume"] and removed[partial .. ".resume.tmp"])
free = 10
active:download(one)
assert(dialogs[#dialogs].text == "There is not enough space to download this book.")
assert(dialogs[#dialogs].timeout == nil, "a space error stays until it is tapped")
-- Publish the background result through the real poll callback without a child process.
local next_poll, rebuilds, catalog_writes
local function sameFields(a, b)
    for key, value in pairs(a) do if b[key] ~= value then return false end end
    return true
end
loaded["util"].tableEquals = function(a, b)
    if #a ~= #b then return false end
    for index, book in ipairs(a) do
        if not sameFields(book, b[index]) or not sameFields(b[index], book) then return false end
    end
    return true
end
local returned_books = {}
for index, book in ipairs(books) do
    returned_books[index] = {}
    for key, value in pairs(book) do returned_books[index][key] = value end
end
env.io = {open = function(path, mode)
    if mode == "rb" then
        assert(path == "/tmp/storyteller-job-fixture")
        return {read = function() return "worker-result" end, close = function() return true end}
    end
    assert(path == active.state.dir .. "catalog.json.new")
    catalog_writes = catalog_writes + 1
end}
loaded["json"].decode = function() return { books = returned_books } end
loaded["json"].encode = function() return "catalog" end
ui.scheduleIn = function(_, _, poll) next_poll = poll end
jobs.isSubProcessDone = function() return true end
active.state.books = books
active.rebuild = function() rebuilds = rebuilds + 1 end
rebuilds, catalog_writes = 0, 0
local signs = {}
loaded.kobo_status_sign = { show = function(sign) signs[#signs + 1] = sign end }
-- The completion callback reports a failed download without identifying the book.
do
    local decode = loaded["json"].decode
    local was_free = free
    free = 1024 * 1024 * 1024
    loaded["json"].decode = function() return { error = "Couldn’t download the book." } end
    active:download(one)
    assert(next_poll)()
    local line = logged[#logged]
    assert(line:find("Storyteller Home: download failed", 1, true))
    assert(not line:find(books[2].uuid, 1, true), "download log identified the book")
    assert(dialogs[#dialogs].text == "Couldn’t download the book.")
    assert(#signs == 0, "a failed transfer never shows the download completion sign")
    loaded["json"].decode, free, next_poll = decode, was_free, nil
end
active:refresh(true)
assert(next_poll)()
assert(rebuilds == 0 and catalog_writes == 0 and active.state.books == books,
    "an unchanged catalog must keep the current grid")
assert(#signs == 1 and signs[1].kind == "sync" and signs[1].detail:find("catalog", 1, true),
    "a requested catalog refresh reports success and identifies the catalog")
returned_books[1].title = "New title"
next_poll = nil
active:refresh(true)
assert(next_poll)()
assert(rebuilds == 1 and catalog_writes == 1 and active.state.books == returned_books,
    "a changed catalog must update the cache and grid")
assert(#signs == 2 and signs[2].kind == "sync")
-- A failed catalog request logs its cause. A network failure leaves one pending
-- retry with no badge ("unreachable"): 5 s later on connected Wi-Fi, or the next
-- refresh, whichever comes first, uses it; a failure there is an "error" (R80).
-- Home never waits on the quiet Wi-Fi DNS check or starts a connection for it.
local clock = 5000
env.os.time = function() return clock end
ui.nextTick = function() end
local listener = loaded["ui/network/networklistener"]
local retries = {}
ui.scheduleIn = function(_, delay, fn)
    if delay == 5 then retries[#retries + 1] = fn else next_poll = fn end
end
manager.quietWifi = { whenOnline = function() error("Home must not wait on the quiet Wi-Fi check") end }
manager.pending_connection = nil
local outcome = { error = "Storyteller network request failed.", failure = "offline" }
loaded["json"].decode = function() return outcome end
local spawned = 0
jobs.runInSubProcess = function() spawned = spawned + 1; return fake_pid end
local function runCatalog()
    next_poll = nil
    active.state.last_access = nil
    active:refresh(false)
    assert(next_poll, "catalog job started")()
end
local function loggedLine(text)
    for _, line in ipairs(logged) do if line:find(text, 1, true) then return line end end
end
listener.onResume({})
clock = clock + 20
runCatalog()
assert(spawned == 1 and #retries == 1, "one pending retry after a network failure")
assert(active:catalogStatus() == "unreachable", "a first network failure is not an error")
assert(#signs == 2, "a first network failure keeps the quiet retry")
assert(loggedLine("catalog refresh failed: offline Storyteller network request failed."))
assert(loggedLine("retrying once"))
clock = clock + 5
retries[1]()
assert(spawned == 2, "the retry runs 5 s later on connected Wi-Fi")
assert(next_poll)()
assert(#retries == 1, "a failed retry is not retried again")
assert(active:catalogStatus() == "error", "a network failure that outlasts the retry is an error")
assert(#signs == 3 and signs[3].kind == "sync-failed" and signs[3].detail == outcome.error,
    "a terminal failure provides its existing error detail")
-- The timed retry opens a 3 s merge window like any automatic refresh: a Wi-Fi or
-- wake refresh 1 s after it sends nothing.
clock = clock + 1
next_poll = nil
active:refresh(false)
assert(spawned == 2 and next_poll == nil, "a refresh within 3 s of the timed retry is merged")
-- Away from a wake, a network failure is retried the same way.
clock = clock + 600
runCatalog()
assert(spawned == 3 and #retries == 2 and active:catalogStatus() == "unreachable")
-- A refresh before the timer (Wi-Fi connecting with Home on screen) is the retry:
-- it isn't merged away, its failure is the second one, and the timer then does nothing.
clock = clock + 1
next_poll = nil
active:refresh(false)
assert(spawned == 4, "the pending retry is never merged away")
assert(next_poll)()
assert(#retries == 2 and active:catalogStatus() == "error", "the event refresh used up the retry")
assert(#signs == 3, "a repeated automatic failure shows no new sign")
retries[2]()
assert(spawned == 4, "the timer of a used retry sends nothing")
-- Success ends the pending retry.
clock = clock + 600
runCatalog()
assert(spawned == 5 and #retries == 3)
outcome = { books = returned_books }
clock = clock + 1
next_poll = nil
active:refresh(false)
assert(next_poll)()
assert(active:catalogStatus() == "ready")
assert(#signs == 3, "an automatic catalog refresh finishes quietly")
retries[3]()
assert(spawned == 6, "no retry after a success")
-- The timer on a disconnected network leaves the retry for the connection.
outcome = { error = "Storyteller network request failed.", failure = "offline" }
clock = clock + 600
runCatalog()
assert(spawned == 7 and #retries == 4)
manager.isConnected = function() return false end
retries[4]()
assert(spawned == 7, "no retry request while disconnected")
manager.isConnected = function() return true end
clock = clock + 1
next_poll = nil
active:refresh(false)
assert(spawned == 8, "the connection's refresh is the retry")
assert(next_poll)()
assert(active:catalogStatus() == "error")
-- No retry for a non-network failure, or while Wi-Fi is off.
outcome = { error = "Storyteller rejected the saved sign-in.", failure = "login" }
listener.onResume({})
clock = clock + 600
runCatalog()
assert(#retries == 4 and active:catalogStatus() == "login", "a sign-in failure is reported at once")
outcome = { error = "Storyteller network request failed.", failure = "offline" }
manager.isConnected = function() return false end
listener.onResume({})
active:refresh(false)
assert(#retries == 4 and spawned == 9, "no request and no retry while disconnected")
manager.isConnected = function() return true end
-- A requested refresh remains requested when the automatic retry takes over.
local count = #signs
active:refresh(true)
assert(next_poll)()
assert(active:catalogStatus() == "unreachable" and #signs == count)
outcome = { books = returned_books }
clock = clock + 5
retries[#retries]()
assert(next_poll)()
assert(active:catalogStatus() == "ready" and #signs == count + 1 and signs[#signs].kind == "sync")
ui.scheduleIn = function(_, _, poll) next_poll = poll end
-- A worker that ends without a result (killed, crashed) is logged as that, not as
-- a network error.
logged = {}
outcome = nil
clock = clock + 600
runCatalog()
assert(loggedLine("catalog_job worker ended without a result"), logged[1])
assert(not loggedLine("network request failed"))
-- A worker's own error is logged without the server address.
jobs.runInSubProcess = function(task) task(); return fake_pid end
fake_transport.catalog = function() error("socket failure for https://fixture.invalid/api", 0) end
env.io.open = function() return nil end
logged = {}
runCatalog()
assert(parent_checks == 1, "the simulated Linux worker checked its parent before the request")
assert(loggedLine("catalog_job worker error: socket failure for <url>"), logged[1])
for _, line in ipairs(logged) do assert(not line:find("fixture.invalid", 1, true), line) end
-- Wi-Fi connecting and a wake refresh the catalog while Home is on screen (R80).
-- A fresh copy of Home on its own listener, so the copies above don't answer too.
loaded["ui/network/networklistener"] = {}
local events_home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
local events = loaded["ui/network/networklistener"]
local home_shown = true
-- Home's FileManager window, and full-screen windows (History) above it.
local home_window = {}
local window_stack = { home_window }
ui.topdown_widgets_iter = function()
    local index = 0
    return function()
        index = index + 1
        return window_stack[index]
    end
end
local events_chooser = { path = "/Books", path_items = {}, refreshPath = function() end, ui = home_window }
local events_view = events_home.new(events_chooser, function() return home_shown end, function() end)
local ticks, finished = {}, false
ui.nextTick = function(_, fn) ticks[#ticks + 1] = fn end
local function runTicks()
    local list = ticks
    ticks = {}
    for _, fn in ipairs(list) do fn() end
end
jobs.runInSubProcess = function() spawned = spawned + 1; return fake_pid end
jobs.isSubProcessDone = function(_, wait) return finished or wait end
local function finishCatalog()
    finished = true
    assert(next_poll, "a catalog job is running")()
    finished, next_poll = false, nil
end
assert(events_view.state, "signed in")
clock = clock + 600
spawned = 0
events.onNetworkConnected({})
runTicks()
assert(spawned == 1, "Wi-Fi connecting refreshes the catalog while Home shows")
assert(events_view:catalogStatus() == "refreshing")
events.onResume({})
runTicks()
assert(spawned == 1, "no second request while one runs")
finishCatalog()
clock = clock + 1
events.onResume({})
runTicks()
assert(spawned == 1, "a wake less than 3 s after the last refresh is merged")
clock = clock + 5
events.onResume({})
runTicks()
assert(spawned == 2, "a wake refreshes the catalog while Home shows")
finishCatalog()
clock = clock + 5
events.onResume({})
events.onNetworkConnected({})
events.onNetworkConnected({})
runTicks()
assert(spawned == 3, "events in the same moment make one request")
finishCatalog()
clock = clock + 5
home_shown = false
events.onNetworkConnected({})
events.onResume({})
runTicks()
assert(spawned == 3, "no refresh while Home isn't on screen")
-- A wake before Wi-Fi is back waits for the connection, then refreshes once.
home_shown = true
manager.isConnected = function() return false end
events.onResume({})
runTicks()
assert(spawned == 3, "no request before Wi-Fi is connected")
manager.isConnected = function() return true end
events.onNetworkConnected({})
runTicks()
assert(spawned == 4, "the connection after a wake refreshes the catalog")
finishCatalog()
-- Home under full-screen History is not on screen: no refresh beneath it.
clock = clock + 5
window_stack = { { covers_fullscreen = true }, home_window }
events.onNetworkConnected({})
runTicks()
assert(spawned == 4, "no refresh while History covers Home")
window_stack = { { toast = true }, home_window }
events.onNetworkConnected({})
runTicks()
assert(spawned == 5, "a small window over Home doesn't stop the refresh")
-- Opening a book (FileManager closes) stops a catalog request still running and
-- its pending retry; nothing is published for it.
local kills_before = kills
assert(events_view:catalogStatus() == "refreshing")
events_home.stopCatalog()
assert(kills == kills_before + 1 and events_view:catalogStatus() ~= "refreshing",
    "the catalog request stops when a book opens")
finished = true
next_poll()
finished, next_poll = false, nil
assert(events_view:catalogStatus() ~= "error", "a stopped request publishes nothing")
-- A disposed Home answers no event.
events_view:dispose()
clock = clock + 5
events.onNetworkConnected({})
runTicks()
assert(spawned == 5, "no refresh after Home is gone")
print("Storyteller Home tested: formats, deduplication, live metadata search, sort popup, downloaded-first grouping, cloud and sort persistence, Home sheet disposal, catalog refresh on Wi-Fi and wake (not under History), one shared network retry, catalog stopped on book open.")
