-- "Sync on open and close" and "Automatically sync" together, and each alone
-- (storyteller-auto-sync-default.patch). The plugin's own main.lua,
-- StorytellerBookSync.lua, StorytellerSuspendSync.lua and StorytellerSyncEngine.lua
-- run against a fake Storyteller server, clock, scheduler and background jobs.
-- Usage: luajit storyteller-sync-together.lua <plugin dir>
-- The plugin dir holds the plugin built from the pinned Storyteller Sync source
-- and the five Storyteller Sync patches, in order.
local plugin_dir = assert(arg[1], "usage: luajit storyteller-sync-together.lua <plugin dir>")
package.path = plugin_dir .. "/?.lua;" .. package.path

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        print("FAIL " .. tostring(message))
    end
end

local loaded = package.loaded
local function noop() end

-- Clock and scheduler: tasks run in time order when the clock moves on.
local clock = 1000
local tasks = {}
local shown = {}
local UIManager = {}
function UIManager:scheduleIn(delay, fn) tasks[#tasks + 1] = { at = clock + delay, fn = fn } end
function UIManager:nextTick(fn) tasks[#tasks + 1] = { at = clock, fn = fn } end
function UIManager:unschedule(fn)
    assert(fn ~= nil, "unschedule(nil)")
    for index = #tasks, 1, -1 do
        if tasks[index].fn == fn then table.remove(tasks, index) end
    end
end
function UIManager:show(widget) shown[#shown + 1] = widget end
function UIManager:close(widget) widget.closed = true end
function UIManager:getElapsedTimeSinceBoot() return clock end
local function advance(seconds)
    local target = clock + seconds
    while true do
        local next_index
        for index, task in ipairs(tasks) do
            if task.at <= target and (not next_index or task.at < tasks[next_index].at) then next_index = index end
        end
        if not next_index then break end
        local task = table.remove(tasks, next_index)
        if task.at > clock then clock = task.at end
        task.fn()
    end
    clock = target
end
loaded["ui/uimanager"] = UIManager
loaded["ui/time"] = {
    s = function(value) return value end,
    now = function() return clock end,
    to_s = function(value) return value end,
}
loaded["socket"] = { gettime = function() return clock end }

local net = { connected = true }
loaded["ui/network/manager"] = {
    isConnected = function() return net.connected end,
    isOnline = function() return net.connected end,
    isWifiOn = function() return net.connected end,
    -- Offline, the engine's sync waits for the network: the test calls net.rerun.
    willRerunWhenOnline = function(_, fn)
        if net.connected then return false end
        net.rerun = fn
        return true
    end,
}
local Device = {
    screen_saver_mode = false,
    hasWifiRestore = function() return false end,
    getPowerDevice = function() return { getCapacity = function() return 80 end } end,
    rescheduleSuspend = noop,
}
loaded["device"] = Device
loaded["logger"] = { dbg = noop, info = noop, warn = noop, err = noop }
loaded["gettext"] = function(text) return text end
loaded["ffi/util"] = { template = function(text, ...)
    local args = { ... }
    return (text:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end }
loaded["optmath"] = { round = function(value) return math.floor(value + 0.5) end }
loaded["ui/event"] = { new = function(_, name, arg) return { name = name, arg = arg } end }
local function widgetClass()
    return { new = function(_, o) return o or {} end }
end
loaded["ui/widget/infomessage"] = widgetClass()
loaded["ui/widget/inputdialog"] = widgetClass()
loaded["ui/widget/confirmbox"] = widgetClass()
loaded["ui/widget/buttondialog"] = widgetClass()
local WidgetContainer = {}
function WidgetContainer:extend(o) return setmetatable(o, { __index = self }) end
loaded["ui/widget/container/widgetcontainer"] = WidgetContainer
loaded["StorytellerAuth"] = {}
loaded["StorytellerQueue"] = { count = function() return 0 end, push = noop, drain = function() return 0 end }

-- Positions: page N of 100 is totalProgression N/100.
local function at(page) return { href = "text/part.xhtml", locations = { totalProgression = page / 100 } } end
local function pageOf(locator)
    local value = locator and locator.locations and locator.locations.totalProgression
    return value and math.floor(value * 100 + 0.5)
end
loaded["LocatorHelper"] = {
    buildEpubSpine = function() return nil end,
    buildCurrentLocator = function(ui) return ui.document and at(ui.document.page) end,
    locatorsEqual = function(a, b) return a ~= nil and b ~= nil and pageOf(a) == pageOf(b) end,
    createXPathFromLocator = function() return nil end,
    getPageFromLocator = function(locator) return pageOf(locator) end,
    getLastPercent = function(ui) return ui.document.page / 100 end,
    getPageCount = function() return 100 end,
}
loaded["StorytellerBookLink"] = { resolveBookUuid = function(plugin, callback)
    callback(plugin.ui.doc_settings:readSetting("storyteller_book_uuid"))
end }

-- The Storyteller server. Another device ("the phone") moves its bookmark.
local server = { up = true, bookmark = nil, reads = 0, writes = {} }
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
loaded["StorytellerApi"] = {
    getPosition = function(_, url, token, uuid)
        assert(url and token and uuid == "book-1")
        if not (net.connected and server.up) then return false, "network", nil end
        server.reads = server.reads + 1
        if not server.bookmark then return false, "not found", 404 end
        return true, copy(server.bookmark), 200
    end,
    updatePosition = function(_, url, token, uuid, locator, timestamp)
        assert(url and token and uuid == "book-1")
        if not (net.connected and server.up) then return false, "network", nil end
        server.writes[#server.writes + 1] = { page = pageOf(locator), at = clock }
        server.bookmark = { locator = copy(locator), timestamp = timestamp }
        return true, {}, 200
    end,
}
local stamp = 0
local function phoneMoves(page)
    stamp = stamp + 1
    server.bookmark = { locator = at(page), timestamp = 900000 + stamp }
end

-- Background jobs (BookmarkJob): start waits until the test runs them; run is
-- immediate (the sleep-screen write). Results go through a copy, as through JSON.
local jobs = {}
loaded["StorytellerBookmarkJob"] = {
    start = function(work, done)
        local job = { work = work, done = done }
        jobs[#jobs + 1] = job
        return function() job.cancelled = true end
    end,
    run = function(work) return copy(work()) end,
}
local function runJobs()
    local ran = 0
    while #jobs > 0 do
        local job = table.remove(jobs, 1)
        if not job.cancelled then
            ran = ran + 1
            if job.worked then job.done(job.result) else job.done(copy(job.work())) end
        end
    end
    return ran
end
-- Run only the newest job (it finishes before older ones).
local function runNewest()
    for index = #jobs, 1, -1 do
        local job = jobs[index]
        if not job.cancelled then
            table.remove(jobs, index)
            job.done(copy(job.work()))
            return true
        end
    end
end
-- The children do their work (requests reach the server); their results are not collected yet.
local function workOnly()
    for _, job in ipairs(jobs) do
        if not job.cancelled and not job.worked then job.worked, job.result = true, copy(job.work()) end
    end
end
local function pendingJobs()
    local count = 0
    for _, job in ipairs(jobs) do if not job.cancelled then count = count + 1 end end
    return count
end

local stored = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if stored[key] == nil and default ~= nil then stored[key] = default end
        return stored[key]
    end,
    isTrue = function() return false end,
}

local StorytellerSync = require("main")

local function newBook(page)
    local doc = { storyteller_book_uuid = "book-1" }
    local document = {
        file = "/books/book.epub", info = { has_pages = false }, page = page,
        getCurrentPage = function(self) return self.page end,
        getPageCount = function() return 100 end,
        isXPointerInDocument = function() return false end,
        isXPointerInCurrentPage = function() return false end,
        getProps = function() return {} end,
    }
    local ui = {
        document = document,
        menu = { registerToMainMenu = noop },
        doc_settings = {
            readSetting = function(_, key) return doc[key] end,
            saveSetting = function(_, key, value) doc[key] = value end,
        },
    }
    function ui:getCurrentPage() return document.page end
    function ui:handleEvent(event)
        if event.name == "GotoPage" then document.page = event.arg end
        if event.name == "GotoPercent" then document.page = math.floor(event.arg + 0.5) end
    end
    return ui
end

-- Event dispatch as KOReader does it: a handler only if the plugin has one.
local function send(plugin, name, ...)
    local handler = plugin[name]
    if handler then return handler(plugin, ...) end
end

local function reset(settings)
    clock, tasks, shown, jobs = clock + 10000, {}, {}, {}
    net.connected, net.rerun, server.up, Device.screen_saver_mode = true, nil, true, false
    server.bookmark, server.reads, server.writes = nil, 0, {}
    stored = { storyteller_sync = settings }
end

local function signedIn(extra)
    local settings = { server_url = "https://storyteller.invalid", auth_token = "token",
        pages_before_update = 5, sync_forward = 1, sync_backward = 3, auto_sync_migrated = true }
    for key, value in pairs(extra or {}) do settings[key] = value end
    return settings
end

-- Open a book at `page`: init, then ReaderReady. The open check runs on the next tick.
local function openBook(page, reloading)
    local ui = newBook(page)
    ui.reloading = reloading
    local plugin = setmetatable({ ui = ui }, { __index = StorytellerSync })
    plugin:init()
    plugin:onReaderReady()
    return plugin, ui
end

local function choice()
    for index = #shown, 1, -1 do
        local widget = shown[index]
        if widget.buttons and widget.kobo_locator and not widget.closed then return widget end
    end
end
local function press(dialog, text)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            if button.text == text then return button.callback() end
        end
    end
    error("no button " .. text)
end
local function turnPages(plugin, ui, count)
    for _ = 1, count do
        ui.document.page = ui.document.page + 1
        send(plugin, "onPageUpdate", ui.document.page)
    end
end
local function row(plugin, text)
    for _, item in ipairs(plugin:getSubMenuItems()) do
        if item.text == text or (item.text_func and item.text_func():find(text, 1, true)) then return item end
    end
    error("no row " .. text)
end

-- 1. Both on by default, neither greyed out.
reset(signedIn())
local plugin, ui = openBook(10)
check(plugin.book_sync.active and plugin.settings.auto_sync, "both on by default")
check(row(plugin, "Automatically sync").enabled_func == nil
    or row(plugin, "Automatically sync").enabled_func() == true, "Automatically sync is not greyed out")
check(row(plugin, "Automatically sync").checked_func() == true, "Automatically sync shows on")
check(row(plugin, "Sync on open and close").checked_func() == true, "Sync on open and close shows on")
check(row(plugin, "Sync every # pages").enabled_func() == true, "the page count row is usable")

-- 2. Both on: the open check first, then the choice, then automatic syncs.
reset(signedIn())
phoneMoves(40)
plugin, ui = openBook(10)
check(server.reads == 0 and #tasks == 1, "nothing is read before the open check's tick")
-- A wake and a Wi-Fi connection before the open check has run do nothing.
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
turnPages(plugin, ui, 1)
ui.document.page = 10
advance(0)
check(server.reads == 1, "the open check reads the server bookmark first")
local dialog = choice()
check(dialog ~= nil, "the open check offers Keep Kobo or Use Storyteller")
advance(5)
check(server.reads == 1 and #server.writes == 0 and pendingJobs() == 0,
    "a wake or Wi-Fi event queued before the open check ran no sync of its own")
-- While the choice is open: wake, Wi-Fi and page turns (narration) sync nothing.
send(plugin, "onResume")
advance(2)
send(plugin, "onNetworkConnected")
advance(2)
turnPages(plugin, ui, 6)
advance(30)
runJobs()
check(server.reads == 1 and #server.writes == 0, "no automatic read or write while the choice is open")
check(choice() == dialog and #shown == 1, "no second dialog while the choice is open")
ui.document.page = 10
press(dialog, "Use Storyteller")
check(ui.document.page == 40, "Use Storyteller moves to the server page")
check(#server.writes == 0, "Use Storyteller writes nothing")
-- After the choice: a save every few page turns.
turnPages(plugin, ui, 4)
advance(30)
check(pendingJobs() == 0, "no save before the page count")
turnPages(plugin, ui, 1)
advance(9)
check(pendingJobs() == 0, "the save waits 10 s after the last turn")
advance(2)
check(pendingJobs() == 1, "a page-turn save starts after the check")
runJobs()
check(#server.writes == 1 and server.writes[1].page == 45, "the page-turn save writes the Kobo page")
-- A wake after the phone moved on offers the choice again; nothing is overwritten.
phoneMoves(70)
advance(5)
send(plugin, "onResume")
advance(1)
check(pendingJobs() == 1, "a wake checks the server")
runJobs()
check(#server.writes == 1, "a moved server bookmark is not overwritten")
check(choice() ~= nil and choice() ~= dialog, "a wake offers the choice when the server moved")
press(choice(), "Decide later")
-- Wi-Fi connecting with the page moved and the server unchanged saves.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
check(choice() == nil and server.reads == 1, "same page on both: no choice")
ui.document.page = 23
send(plugin, "onNetworkConnected")
advance(1)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 23, "Wi-Fi connecting saves a moved page")
send(plugin, "onNetworkConnected")
advance(1)
check(pendingJobs() == 0, "Wi-Fi events within 3 s are merged")

-- 3. An open check still in flight (a reload checks in the background): nothing
-- automatic until it has finished.
reset(signedIn())
phoneMoves(30)
plugin, ui = openBook(30, true)
advance(0)
check(pendingJobs() == 1 and plugin.book_sync.compare_job ~= nil, "the reload's check runs in the background")
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
turnPages(plugin, ui, 5)
advance(15)
check(pendingJobs() == 1 and server.reads == 0, "no automatic sync while the open check is in flight")
-- (A page that moved during the check discards its result; back on the page it read.)
ui.document.page = 30
runJobs()
check(server.reads == 1 and #server.writes == 0, "only the open check ran")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 35, "page-turn saves start once the check has finished")

-- Keep Kobo: its own write, then automatic saves.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
advance(0)
press(choice(), "Keep Kobo")
check(pendingJobs() == 1, "Keep Kobo checks then writes in the background")
turnPages(plugin, ui, 5)
advance(11)
check(pendingJobs() == 1, "no page-turn save while the Keep Kobo save runs")
ui.document.page = 10
runJobs()
check(#server.writes == 1 and server.writes[1].page == 10, "Keep Kobo writes the Kobo page once")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 2 and server.writes[2].page == 15, "page-turn saves follow Keep Kobo")

-- "Decide later": nothing is written until a later check has compared them.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
advance(0)
press(choice(), "Decide later")
turnPages(plugin, ui, 10)
advance(20)
runJobs()
check(#server.writes == 0, "no page-turn save after Decide later")
send(plugin, "onResume")
advance(1)
check(choice() ~= nil and #server.writes == 0, "a wake asks again after Decide later")

-- 4. The open check fails (offline): no push until a later check compared them.
reset(signedIn())
phoneMoves(60)
net.connected = false
plugin, ui = openBook(10)
advance(0)
check(choice() == nil and plugin.book_sync.waiting_for_wifi, "offline: the open check failed")
turnPages(plugin, ui, 12)
advance(20)
send(plugin, "onResume")
advance(2)
runJobs()
check(#server.writes == 0 and server.reads == 0, "offline: no page-turn or wake push")
net.connected = true
send(plugin, "onNetworkConnected")
advance(0)
runJobs()
check(#server.writes == 0, "Wi-Fi back: the Kobo page is not pushed over the server's")
check(choice() ~= nil, "Wi-Fi back: the check runs again and offers the choice")
-- A check that fails on a connected network (server down) is no comparison either.
reset(signedIn())
phoneMoves(60)
server.up = false
plugin, ui = openBook(10)
advance(0)
check(choice() == nil and not plugin.book_sync.waiting_for_wifi, "server down: the open check failed")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 0, "server down: no page-turn save")
server.up = true
advance(5)
send(plugin, "onResume")
advance(1)
runJobs()
check(#server.writes == 0 and choice() ~= nil, "a wake compares first and offers the choice")
press(choice(), "Use Storyteller")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 65, "saves start after the later comparison")

-- 5. One push on close and on sleep, with both on.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
advance(11)
check(pendingJobs() == 1, "an automatic save is running")
turnPages(plugin, ui, 5)
send(plugin, "onCloseDocument")
advance(30)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 30, "close: one push, the running save dropped")
-- Sleep with Wi-Fi still on: the write before Wi-Fi powers off is the only push.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 6)
Device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
advance(60)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "sleep: one push")
Device.screen_saver_mode = false
net.connected = true
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
advance(2)
runJobs()
check(#server.writes == 1, "the wake after it finds nothing new to write")
send(plugin, "onCloseDocument")
check(#server.writes == 1, "close after the sleep write: nothing new to write")

-- 6. Each toggle alone behaves as before.
-- "Sync on open and close" alone: no automatic handlers, one push on close.
reset(signedIn({ auto_sync_choice = false }))
phoneMoves(20)
plugin, ui = openBook(20)
check(plugin.onPageUpdate == nil and plugin.onResume == plugin._onBookResume, "open/close alone: its own handlers")
advance(0)
turnPages(plugin, ui, 12)
advance(20)
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
advance(5)
runJobs()
check(server.reads == 1 and #server.writes == 0, "open/close alone: no automatic sync")
send(plugin, "onCloseDocument")
check(#server.writes == 1 and server.writes[1].page == 32, "open/close alone: one push on close")
-- "Automatically sync" alone: the engine, as before.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
check(plugin.onPageUpdate == plugin._onPageUpdate and plugin.onResume == plugin._onResume,
    "automatic alone: the engine's handlers")
advance(0)
check(server.reads == 1, "automatic alone: a full sync on open")
advance(5)
turnPages(plugin, ui, 5)
advance(11)
check(#server.writes == 1 and server.writes[1].page == 25, "automatic alone: a page-turn push")
turnPages(plugin, ui, 2)
send(plugin, "onCloseDocument")
check(#server.writes == 2 and server.writes[2].page == 27, "automatic alone: close pushes the page")
-- Switching it off drops a push already queued, and queued wake/Wi-Fi syncs.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
advance(5)
turnPages(plugin, ui, 5)
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
local reads = server.reads
row(plugin, "Automatically sync").callback()
check(plugin.settings.auto_sync == false and plugin.onPageUpdate == nil, "switched off")
advance(30)
check(#server.writes == 0 and server.reads == reads, "no write or sync after switching it off")
-- Both on, switched off: the queued page-turn save is dropped too.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
send(plugin, "onResume")
row(plugin, "Automatically sync").callback()
advance(30)
runJobs()
check(#server.writes == 0 and server.reads == 1, "both on, switched off: nothing queued runs")
check(plugin.onPageUpdate == nil and plugin.onResume == plugin._onBookResume, "back to open/close alone")
row(plugin, "Automatically sync").callback()
check(plugin.onPageUpdate == plugin._onBookPageUpdate, "switched back on mid-book")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 30, "on again: page-turn saves resume")

-- 7. Races found in review (R80 review 2).
-- A check started while an automatic save runs (Sync now) waits for that save,
-- then reads the server: its snapshot includes the save, and no choice opens
-- while the save is unresolved.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
advance(11)
check(pendingJobs() == 1, "race 1: an automatic save is running")
plugin.book_sync:compareAsync(function() return true end)
check(pendingJobs() == 1 and choice() == nil, "race 1: Sync now waits for the running automatic save")
runNewest()
check(#server.writes == 1 and server.writes[1].page == 25, "race 1: the save finishes first")
check(pendingJobs() == 1 and choice() == nil, "race 1: then the check starts")
runJobs()
check(choice() == nil and #server.writes == 1, "race 1: the check reads the saved page: in sync, no choice")

-- A failed reconnect check: a save queued before it does not use the earlier comparison.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
net.connected = false
plugin.book_sync:compareAsync(function() return true end)
check(plugin.book_sync.waiting_for_wifi == "manual", "race 2: Sync now offline waits for Wi-Fi")
net.connected, server.up = true, false
send(plugin, "onNetworkConnected")
advance(0)
runJobs()
check(server.reads == 1 and choice() == nil, "race 2: the reconnect check failed")
server.up = true
advance(15)
runJobs()
check(#server.writes == 0, "race 2: the save queued before the failed reconnect check writes nothing")
send(plugin, "onResume")
advance(1)
check(#server.writes == 0 and choice() ~= nil, "race 2: a wake compares again and offers the choice")

-- Lock after an automatic save reached the server but before its result came
-- back: the sleep write recognizes it and sends nothing more.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
advance(11)
workOnly()
check(#server.writes == 1 and server.writes[1].page == 25, "race 3: the automatic save reached the server")
Device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
advance(60)
runJobs()
check(#server.writes == 1, "race 3: the sleep write does not send the same page again")
Device.screen_saver_mode, net.connected = false, true
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
advance(2)
runJobs()
send(plugin, "onCloseDocument")
check(#server.writes == 1, "race 3: nothing more on wake or close")
-- The same, with the page moved on after the save: the newer page is written once.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
advance(11)
workOnly()
turnPages(plugin, ui, 1)
Device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
check(#server.writes == 2 and server.writes[2].page == 26, "race 3: a page moved on since is written once")

-- A sleep write that failed does not stop the wake from saving that page.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 6)
server.up = false
Device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
advance(60)
runJobs()
check(#server.writes == 0, "race 4: the sleep write failed (server down)")
server.up, net.connected, Device.screen_saver_mode = true, true, false
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
advance(2)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "race 4: the wake saves the page the sleep write tried")

-- "Automatically sync" alone: the open sync waiting for the network does nothing
-- once the setting is off.
reset(signedIn({ sync_on_book_boundaries = false }))
net.connected = false
plugin, ui = openBook(20)
advance(0)
check(net.rerun ~= nil, "race 5: offline, the open sync waits for the network")
turnPages(plugin, ui, 2)
row(plugin, "Automatically sync").callback()
net.connected = true
net.rerun()
advance(30)
check(server.reads == 0 and #server.writes == 0, "race 5: switched off, the waiting open sync does nothing")
-- A Wi-Fi sync queued before the book closed does nothing after it.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
advance(5)
send(plugin, "onNetworkConnected")
send(plugin, "onCloseDocument")
local writes_before = #server.writes
reads = server.reads
-- KOReader clears the document when closing and keeps doc_settings.
ui.document = nil
plugin:onCloseWidget()
advance(5)
check(server.reads == reads and #server.writes == writes_before, "race 5: no sync after the book closed")
-- A menu Sync still works with the setting off.
reset(signedIn({ sync_on_book_boundaries = false, auto_sync_choice = false }))
phoneMoves(20)
plugin, ui = openBook(20)
advance(5)
plugin.engine:syncFull(true, true)
check(server.reads == 1, "race 5: a menu sync still runs with automatic sync off")

-- 8. Races found in review (R80 review 3), from the verifier's fixture.
local api = loaded.StorytellerApi
local nativeUpdate, nativeGet = api.updatePosition, api.getPosition
-- The next POST reaches the server, which applies it only when the test says
-- (commitDelayed); the child meanwhile sees the connection drop.
local delayed
local function delayNextPost()
    delayed = nil
    api.updatePosition = function(self, ...)
        api.updatePosition = nativeUpdate
        delayed = { self, ... }
        return false, "connection interrupted", nil
    end
end
local function commitDelayed()
    assert(delayed, "a POST was dispatched")
    local request = delayed
    delayed = nil
    assert(nativeUpdate(unpack(request)))
end
-- Page 25 at Storyteller page 20: an automatic save has sent its POST, not yet applied.
local function startAutoAt25()
    reset(signedIn())
    phoneMoves(20)
    plugin, ui = openBook(20)
    advance(0)
    turnPages(plugin, ui, 5)
    advance(11)
    delayNextPost()
    workOnly()
    assert(delayed and pageOf(server.bookmark.locator) == 20)
end
-- The save whose POST was sent is still running (not stopped).
local function sentSaveRunning()
    for _, job in ipairs(jobs) do
        if job.worked and not job.cancelled then return true end
    end
end
-- Run the jobs that have sent nothing yet (a check), leaving the sent save unresolved.
local function runUnsent()
    for index = #jobs, 1, -1 do
        local job = jobs[index]
        if not job.cancelled and not job.worked then
            table.remove(jobs, index)
            job.done(copy(job.work()))
        end
    end
end

-- Finding 1: the check (panel Sync now, background) waits for the save's POST;
-- the server applies it meanwhile, so the check finds the two in sync.
startAutoAt25()
reads = server.reads
plugin.book_sync:compareAsync(function() return true end)
check(sentSaveRunning() and pendingJobs() == 1, "review 3: the check waits for the save already sent")
runUnsent()
check(choice() == nil and server.reads == reads, "review 3: no read and no choice while the save is unresolved")
commitDelayed()
runJobs()
check(choice() == nil and #server.writes == 1 and pageOf(server.bookmark.locator) == 25,
    "review 3: the check reads after the save: in sync, no choice, one write")
-- The same with the menu's Sync now (the check on the UI thread).
startAutoAt25()
reads = server.reads
plugin:sync()
check(choice() == nil and server.reads == reads, "review 3: menu Sync now waits for the save already sent")
commitDelayed()
runJobs()
check(choice() == nil and #server.writes == 1 and server.reads == reads + 1,
    "review 3: menu Sync now then reads once: in sync, no choice")
-- A save whose POST is lost: once it has failed, the check offers the choice,
-- and Keep Kobo writes once.
startAutoAt25()
plugin.book_sync:compareAsync(function() return true end)
check(choice() == nil, "review 3: no choice before the save has failed")
delayed = nil
runJobs()
check(choice() ~= nil and #server.writes == 0, "review 3: the save failed, then the check offers the choice")
press(choice(), "Keep Kobo")
runJobs()
check(#server.writes == 1 and server.writes[1].page == 25, "review 3: Keep Kobo then writes once")
-- A save that never finishes: the check gives up at its limit, offers no
-- choice, and no automatic save runs until a later check has compared.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
turnPages(plugin, ui, 5)
advance(11)
plugin.book_sync:compareAsync(function() return true end)
local settle = plugin.book_sync.AUTO_SETTLE or 25
advance(settle - 1)
check(jobs[1] and not jobs[1].cancelled and choice() == nil, "review 3: the check still waits within its limit")
advance(1)
check(pendingJobs() == 0 and choice() == nil and server.reads == 1,
    "review 3: at the limit the save is stopped and the check fails without a choice")
turnPages(plugin, ui, 5)
advance(11)
runJobs()
check(#server.writes == 0 and server.reads == 1, "review 3: no automatic save after the failed check")
send(plugin, "onResume")
advance(1)
check(choice() ~= nil and #server.writes == 0, "review 3: a wake compares again and offers the choice")

-- Finding 4: a wake within 3 s of an automatic check, after a failed sleep
-- write, still runs its recovery check once the window has passed.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
advance(0)
send(plugin, "onNetworkConnected")
advance(0.5)
runJobs()
check(plugin.book_sync.auto_checked_at ~= nil, "review 3: an automatic check ran")
turnPages(plugin, ui, 6)
server.up, Device.screen_saver_mode = false, true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
server.up, net.connected, Device.screen_saver_mode = true, true, false
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
advance(2)
runJobs()
check(#server.writes == 0, "review 3: the quick wake falls in the 3 s window")
advance(2)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "review 3: the recovery check then saves page 26 once")
advance(30)
runJobs()
check(#server.writes == 1, "review 3: one recovery check only")

-- Finding 5: work waiting for the network, or a queued push, is dropped when the
-- server URL or the account changes.
local InputDialog = loaded["ui/widget/inputdialog"]
local function setServerUrl(url)
    local new = InputDialog.new
    InputDialog.new = function(_, w)
        w.onShowKeyboard = noop
        w.getInputText = function() return url end
        return w
    end
    plugin:showServerUrlDialog()
    InputDialog.new = new
    press(shown[#shown], "OK")
end
local contacted = {}
api.getPosition = function(self, url, ...)
    contacted[#contacted + 1] = url
    return nativeGet(self, url, ...)
end
api.updatePosition = function(self, url, ...)
    contacted[#contacted + 1] = url
    return nativeUpdate(self, url, ...)
end
local function other()
    for _, url in ipairs(contacted) do
        if url ~= "https://storyteller.invalid" then return true end
    end
end
reset(signedIn({ sync_on_book_boundaries = false }))
phoneMoves(20)
net.connected = false
plugin, ui = openBook(20)
advance(0)
check(net.rerun ~= nil, "review 3: offline, the open sync waits for the network")
setServerUrl("https://other.invalid")
check(plugin.settings.server_url == "https://other.invalid", "review 3: the server URL changed")
net.connected = true
net.rerun()
advance(30)
check(#contacted == 0, "review 3: after a URL change the waiting open sync contacts no server")
-- Another account (new sign-in) while the open sync waits.
contacted = {}
reset(signedIn({ sync_on_book_boundaries = false }))
net.connected = false
plugin, ui = openBook(20)
advance(0)
plugin.settings.auth_token = "token-2"
net.connected = true
net.rerun()
advance(30)
check(#contacted == 0, "review 3: after an account change the waiting open sync does nothing")
-- A page-turn push queued before a URL change.
contacted = {}
reset(signedIn({ sync_on_book_boundaries = false }))
phoneMoves(20)
plugin, ui = openBook(20)
advance(1)
contacted = {}
turnPages(plugin, ui, 5)
setServerUrl("https://other.invalid")
advance(11)
check(#contacted == 0 and not other(), "review 3: the queued push reaches no server after a URL change")
api.getPosition, api.updatePosition = nativeGet, nativeUpdate

-- 9. The choice closed without a button (a page key: the sheet's close, i.e.
-- Decide later), then KOReader's own reloads (a background re-layout), as on
-- the Kobo at the final install. Nothing may write until a check has found the
-- two on the same page or the user has chosen. A reload is a new plugin
-- instance whose quiet check never asks.
do
    local function closeBook(p)
        send(p, "onCloseDocument")
        p:onCloseWidget()
    end
    local function pageKeyCloses()
        local sheet = choice()
        if not sheet then return false end
        sheet.tap_close_callback()
        sheet.closed = true
        return true
    end

    -- Different positions all along: no write at either reload's close.
    reset(signedIn())
    phoneMoves(43)
    local p1, u1 = openBook(79)
    advance(0)
    check(pageKeyCloses(), "Kobo: the open check offers the choice")
    check(choice() == nil and p1.book_sync.dialog == nil and p1.book_sync:comparedSession() == nil,
        "Kobo: a page key closes the choice as Decide later (nothing compared)")
    u1.document.page = 38 -- narration moved the page
    send(p1, "onPageUpdate", 38)
    advance(15)
    runJobs()
    closeBook(p1)
    check(#server.writes == 0, "Kobo: the first reload's close writes nothing")
    local p2, u2 = openBook(38, true)
    advance(0)
    check(p2.book_sync.compare_job ~= nil, "Kobo: the reload checks quietly in the background")
    runJobs()
    check(server.reads >= 1 and choice() == nil, "Kobo: the reload's quiet check read the server and asked nothing")
    check(p2.book_sync:comparedSession() == nil and not (p2.book_sync.session and p2.book_sync.session.remote),
        "Kobo: positions differ, so the quiet check leaves the session uncompared")
    -- The font change re-lays the page out: another Kobo position, no reading.
    u2.document.page = 37
    send(p2, "onPageUpdate", 37)
    turnPages(p2, u2, 6)
    u2.document.page = 37
    advance(15)
    runJobs()
    check(#server.writes == 0 and pendingJobs() == 0, "Kobo: no automatic save after the quiet check")
    closeBook(p2)
    check(#server.writes == 0, "Kobo: the second reload's close writes nothing")
    local p3 = openBook(37, true)
    advance(0)
    runJobs()
    check(#server.writes == 0 and choice() == nil, "Kobo: the third reload writes nothing and asks nothing")
    send(p3, "onResume")
    advance(1)
    runJobs()
    check(#server.writes == 0 and choice() ~= nil, "Kobo: the next wake shows the choice again")
    closeBook(p3)
    check(#server.writes == 0, "Kobo: closing with the choice open writes nothing")
    local p4 = openBook(37)
    advance(0)
    check(choice() ~= nil and #server.writes == 0, "Kobo: the next open shows the choice again")
    closeBook(p4)

    -- The same reload when the Kobo page shows Storyteller's bookmark: the two
    -- match, so the session is compared and the moved page is written once.
    reset(signedIn())
    phoneMoves(43)
    p1, u1 = openBook(79)
    advance(0)
    pageKeyCloses()
    u1.document.page = 43
    closeBook(p1)
    p2, u2 = openBook(43, true)
    advance(0)
    runJobs()
    check(p2.book_sync:comparedSession() ~= nil, "same page on both: the reload's quiet check compares them")
    u2.document.page = 44
    closeBook(p2)
    check(#server.writes == 1 and server.writes[1].page == 44, "same page on both: the close then writes once")

    -- In the same plugin instance after Decide later: the Wi-Fi reconnect
    -- check, Sync now with its panel closed, and a wake on the sleep screen.
    reset(signedIn())
    phoneMoves(43)
    p1, u1 = openBook(79)
    advance(0)
    pageKeyCloses()
    net.connected = false
    p1.book_sync:compareAsync(function() return true end) -- panel's Sync now, offline
    check(p1.book_sync.waiting_for_wifi == "manual", "offline Sync now waits for Wi-Fi")
    net.connected = true
    send(p1, "onNetworkConnected")
    advance(0)
    runJobs()
    check(choice() == nil and p1.book_sync:comparedSession() == nil,
        "Wi-Fi: the reconnect check is quiet and leaves the session uncompared")
    turnPages(p1, u1, 6)
    advance(11)
    runJobs()
    check(#server.writes == 0, "Wi-Fi: no save after the reconnect check")
    p1.book_sync:compareAsync(function() return false end) -- Sync now, panel closed meanwhile
    runJobs()
    check(choice() == nil and p1.book_sync:comparedSession() == nil and #server.writes == 0,
        "Sync now with the panel closed: no choice, nothing compared, no write")
    Device.screen_saver_mode = true
    send(p1, "onSuspend")
    send(p1, "onResume")
    advance(2)
    runJobs()
    check(choice() == nil and #server.writes == 0, "a wake still on the sleep screen asks nothing and writes nothing")
    Device.screen_saver_mode = false
    advance(5)
    send(p1, "onResume")
    advance(1)
    runJobs()
    check(choice() ~= nil and #server.writes == 0, "the wake after it shows the choice")
    pageKeyCloses()
    p1:sync() -- the menu's Sync now asks
    check(choice() ~= nil and #server.writes == 0, "the menu's Sync now shows the choice")
    pageKeyCloses()
    closeBook(p1)
    check(#server.writes == 0, "close after Decide later writes nothing")
end

if failures > 0 then
    print(string.format("%d of %d checks failed", failures, checks))
    os.exit(1)
end
print(string.format("Storyteller open/close check with automatic sync: %d checks passed (open check first, "
    .. "nothing during the choice or a running check, failed check never pushed, one push on close and sleep, "
    .. "each toggle alone, a check waits for a running save, failed reconnect check, lock after a save landed, "
    .. "failed sleep write then wake, queued engine syncs after switch-off and close, a save sent before "
    .. "a check, a quick wake after a failed sleep write, a server or account change, the choice closed "
    .. "by a page key then quiet reload, Wi-Fi and Sync now checks)", checks))
