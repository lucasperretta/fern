-- run-host:
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch patches/storyteller-continuous-sync.patch
-- tier: everyday
-- "Sync on open and close" and "Automatically sync" together, and each alone: the plugin's own main module, check at
-- open and close, sleep write and sync engine, against a server in memory. The workers here run only when a case says
-- so, because most cases are about what happens while one is still busy.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check = T.check
local UIManager, device = k.ui.manager, k.device
local function noop() end

T.use("widgets").plain("ui/widget/infomessage", "ui/widget/inputdialog", "ui/widget/confirmbox", "ui/widget/buttondialog")
T.module("socket", { gettime = function() return k.now() / 1000000 end })
UIManager.getElapsedTimeSinceBoot = function() return k.now() end
local net = { connected = true }
T.module("ui/network/manager", {
    isConnected = function() return net.connected end,
    isOnline = function() return net.connected end,
    isWifiOn = function() return net.connected end,
    -- Offline, the engine's sync waits for the network: the test calls net.rerun.
    willRerunWhenOnline = function(_, fn)
        if net.connected then return false end
        net.rerun = fn
        return true
    end,
})
device.screen_saver_mode, device.rescheduleSuspend = false, noop
device.hasWifiRestore = function() return false end
device.getPowerDevice = function() return { getCapacity = function() return 80 end } end
T.module("StorytellerAuth", {})
T.module("StorytellerQueue", { count = function() return 0 end, push = noop, drain = function() return 0 end })

-- Positions: page N of 100 is totalProgression N/100.
local function at(page) return { href = "text/part.xhtml", locations = { totalProgression = page / 100 } } end
local function pageOf(locator)
    local value = locator and locator.locations and locator.locations.totalProgression
    return value and math.floor(value * 100 + 0.5)
end
T.module("LocatorHelper", {
    buildEpubSpine = function() return nil end,
    buildCurrentLocator = function(ui) return ui.document and at(ui.document.page) end,
    locatorsEqual = function(a, b) return a ~= nil and b ~= nil and a.href == b.href and pageOf(a) == pageOf(b) end,
    createXPathFromLocator = function() return nil end,
    -- A file that this EPUB lacks has no page.
    getPageFromLocator = function(locator) return locator.href ~= "missing.xhtml" and pageOf(locator) or nil end,
    getLastPercent = function(ui) return ui.document.page / 100 end,
    getPageCount = function() return 100 end,
})
T.module("StorytellerBookLink", { resolveBookUuid = function(plugin, callback)
    callback(plugin.ui.doc_settings:readSetting("storyteller_book_uuid"))
end })

-- Storyteller. Another device ("the phone") moves its bookmark.
local server = { up = true, bookmark = nil, reads = 0, writes = {} }
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
local StorytellerApi = T.module("StorytellerApi", {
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
        server.writes[#server.writes + 1] = { page = pageOf(locator) }
        server.bookmark = { locator = copy(locator), timestamp = timestamp }
        return true, {}, 200
    end,
})
local stamp = 0
local function phoneMoves(page)
    stamp = stamp + 1
    server.bookmark = { locator = at(page), timestamp = 900000 + stamp }
end

-- Background jobs (BookmarkJob): start waits until the test runs them; run is
-- immediate (the sleep-screen write). Results go through a copy, as through JSON.
local jobs = {}
T.module("StorytellerBookmarkJob", {
    start = function(work, done)
        local job = { work = work, done = done }
        jobs[#jobs + 1] = job
        return function() job.cancelled = true end
    end,
    run = function(work) return copy(work()) end,
})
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

T.use("storyteller")()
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
        if event.handler == "onGotoPage" then document.page = event.args[1] end
        if event.handler == "onGotoPercent" then document.page = math.floor(event.args[1] + 0.5) end
    end
    return ui
end

-- Event dispatch as KOReader does it: a handler only if the plugin has one.
local function send(plugin, name, ...)
    local handler = plugin[name]
    if handler then return handler(plugin, ...) end
end

-- A new case, much later, with these plugin settings.
local function reset(settings)
    k.ui.reset()
    k.clock, jobs = k.clock + 10000 * 1000000, {}
    net.connected, net.rerun, server.up, device.screen_saver_mode = true, nil, true, false
    server.bookmark, server.reads, server.writes = nil, 0, {}
    k.settings.storyteller_sync = settings
end

local function signedIn(extra)
    local settings = { server_url = "https://storyteller.invalid", auth_token = "token",
        pages_before_update = 5, sync_forward = 1, sync_backward = 3, auto_sync_migrated = true }
    for key, value in pairs(extra or {}) do settings[key] = value end
    return settings
end

-- Open a book at `page`: init, then ReaderReady. The open check runs on the next tick.
local function openBook(page, reloading, view_mode)
    local ui = newBook(page)
    ui.reloading = reloading
    if view_mode then
        ui.rolling, ui.view = {}, { view_mode = view_mode }
    end
    local plugin = setmetatable({ ui = ui }, { __index = StorytellerSync })
    plugin:init()
    plugin:onReaderReady()
    return plugin, ui
end

local function choice()
    local windows = k.ui.windows()
    for index = #windows, 1, -1 do
        if windows[index].buttons and windows[index].kobo_locator then return windows[index] end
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
check(server.reads == 0 and #UIManager._task_queue == 1, "nothing is read before the open check's tick")
-- A wake and a Wi-Fi connection before the open check has run do nothing.
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
turnPages(plugin, ui, 1)
ui.document.page = 10
k.ui.advance(0)
check(server.reads == 1, "the open check reads the server bookmark first")
local dialog = choice()
check(dialog ~= nil, "the open check offers Keep Kobo or Use Storyteller")
k.ui.advance(5)
check(server.reads == 1 and #server.writes == 0 and pendingJobs() == 0,
    "a wake or Wi-Fi event queued before the open check ran no sync of its own")
-- While the choice is open: wake, Wi-Fi and page turns (narration) sync nothing.
send(plugin, "onResume")
k.ui.advance(2)
send(plugin, "onNetworkConnected")
k.ui.advance(2)
turnPages(plugin, ui, 6)
k.ui.advance(30)
runJobs()
check(server.reads == 1 and #server.writes == 0, "no automatic read or write while the choice is open")
check(choice() == dialog and #k.ui.windows() == 1, "no second dialog while the choice is open")
ui.document.page = 10
press(dialog, "Use Storyteller")
check(ui.document.page == 40, "Use Storyteller moves to the server page")
check(#server.writes == 0, "Use Storyteller writes nothing")
-- After the choice: a save every few page turns.
turnPages(plugin, ui, 4)
k.ui.advance(30)
check(pendingJobs() == 0, "no save before the page count")
turnPages(plugin, ui, 1)
k.ui.advance(9)
check(pendingJobs() == 0, "the save waits 10 s after the last turn")
k.ui.advance(2)
check(pendingJobs() == 1, "a page-turn save starts after the check")
runJobs()
check(#server.writes == 1 and server.writes[1].page == 45, "the page-turn save writes the Kobo page")
-- A wake after the phone moved on offers the choice again; nothing is overwritten.
phoneMoves(70)
k.ui.advance(5)
send(plugin, "onResume")
k.ui.advance(1)
check(pendingJobs() == 1, "a wake checks the server")
runJobs()
check(#server.writes == 1, "a moved server bookmark is not overwritten")
check(choice() ~= nil and choice() ~= dialog, "a wake offers the choice when the server moved")
press(choice(), "Decide later")
-- Wi-Fi connecting with the page moved and the server unchanged saves.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
check(choice() == nil and server.reads == 1, "same page on both: no choice")
ui.document.page = 23
send(plugin, "onNetworkConnected")
k.ui.advance(1)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 23, "Wi-Fi connecting saves a moved page")
send(plugin, "onNetworkConnected")
k.ui.advance(1)
check(pendingJobs() == 0, "Wi-Fi events within 3 s are merged")

-- Page Mode still takes its initial page from the existing PageUpdate path.
reset(signedIn())
local paged = openBook(20, false, "page")
check(paged.book_sync.auto_page == nil, "Page Mode keeps its original page accounting")

-- Continuous view emits PosUpdate via ReaderRolling. It shares the page
-- threshold and delay, even when a pan emits several updates on one page.
do
    local ffi = require("ffi")
    local memory = ffi.new("uint32_t[3]")
    -- Only the unrelated background rendering process uses this mapping.
    T.module("ffi", setmetatable({ C = {
        PROT_READ = 1, PROT_WRITE = 2, MAP_SHARED = 1, MAP_ANONYMOUS = 2,
        mmap = function() return memory end, getpid = function() return 1 end,
    } }, { __index = ffi }))
    local Rolling = require("apps/reader/modules/readerrolling")
    T.module("ffi", ffi)

    local function openContinuous(settings)
        reset(signedIn(settings))
        phoneMoves(20)
        local sync, reader = openBook(20, false, "scroll")
        k.ui.advance(0)
        local doc = reader.document
        doc.info.doc_height = 100000
        doc.gotoPos = function(self, pos) self.page = math.floor(pos / 1000) end
        doc.getXPointer = noop
        reader.dimen = { h = 1000 }
        reader.keyselection = { isActive = function() return false end }
        local rolling = setmetatable({
            ui = reader, current_page = 20, current_pos = 20000, updateBatteryState = noop,
            view = { view_mode = "scroll", footer = { getHeight = function() return 0 end },
                dim_area = { clear = noop } },
        }, { __index = Rolling })
        local nativeEvent = reader.handleEvent
        function reader:handleEvent(event)
            nativeEvent(self, event)
            send(rolling, event.handler, unpack(event.args))
            send(sync, event.handler, unpack(event.args))
        end
        return rolling
    end

    local function scrollToThreshold(rolling)
        rolling:onGotoViewRel(0.05) -- still on the opening page
        for _ = 1, 4 do rolling:onGotoViewRel(1) end
        for _ = 1, 8 do rolling:onGotoViewRel(0.05) end
        k.ui.advance(11)
        check(#server.writes == 0 and pendingJobs() == 0, "continuous: same-page pans do not reach the threshold")
        rolling:onGotoViewRel(1)
        k.ui.advance(9)
        check(#server.writes == 0 and pendingJobs() == 0, "continuous: the periodic save waits after movement")
    end

    local rolling = openContinuous()
    scrollToThreshold(rolling)
    rolling:onGotoViewRel(0.05)
    k.ui.advance(2)
    runJobs()
    check(#server.writes == 1 and server.writes[1].page == 25,
        "continuous: the fifth page saves once and a same-page pan does not postpone it")

    rolling = openContinuous()
    scrollToThreshold(rolling)
    net.connected = false
    k.ui.advance(2)
    runJobs()
    check(#server.writes == 0 and pendingJobs() == 0, "continuous: offline sends no save")

    rolling = openContinuous()
    scrollToThreshold(rolling)
    phoneMoves(70)
    k.ui.advance(2)
    runJobs()
    check(#server.writes == 0 and pageOf(server.bookmark.locator) == 70,
        "continuous: a competing position is preserved")

    rolling = openContinuous({ sync_on_book_boundaries = false })
    scrollToThreshold(rolling)
    phoneMoves(70)
    k.ui.advance(2)
    runJobs()
    check(#server.writes == 0 and pendingJobs() == 0 and pageOf(server.bookmark.locator) == 70,
        "continuous: Automatically sync alone leaves the newer server position in place")

    rolling = openContinuous({ auto_sync_choice = false })
    scrollToThreshold(rolling)
    k.ui.advance(2)
    runJobs()
    check(#server.writes == 0, "continuous: automatic saves stay off")
end

-- 3. An open check still in flight (a reload checks in the background): nothing
-- automatic until it has finished.
reset(signedIn())
phoneMoves(30)
plugin, ui = openBook(30, true)
k.ui.advance(0)
check(pendingJobs() == 1 and plugin.book_sync.compare_job ~= nil, "the reload's check runs in the background")
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
turnPages(plugin, ui, 5)
k.ui.advance(15)
check(pendingJobs() == 1 and server.reads == 0, "no automatic sync while the open check is in flight")
-- (A page that moved during the check discards its result; back on the page it read.)
ui.document.page = 30
runJobs()
check(server.reads == 1 and #server.writes == 0, "only the open check ran")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 35, "page-turn saves start once the check has finished")

-- Keep Kobo: its own write, then automatic saves.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
k.ui.advance(0)
press(choice(), "Keep Kobo")
check(pendingJobs() == 1, "Keep Kobo checks then writes in the background")
turnPages(plugin, ui, 5)
k.ui.advance(11)
check(pendingJobs() == 1, "no page-turn save while the Keep Kobo save runs")
ui.document.page = 10
runJobs()
check(#server.writes == 1 and server.writes[1].page == 10, "Keep Kobo writes the Kobo page once")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 2 and server.writes[2].page == 15, "page-turn saves follow Keep Kobo")

-- A Keep Kobo save that fails: the next automatic save makes it, and the choice doesn't come back, unless another
-- device has moved the bookmark.
for _, phone_moves in ipairs({ false, true }) do
    for _, event in ipairs({ "onResume", "onNetworkConnected", "page turns" }) do
        local name = "Keep Kobo failed, " .. event .. (phone_moves and ", phone moved: " or ": ")
        reset(signedIn())
        phoneMoves(60)
        plugin, ui = openBook(10)
        k.ui.advance(0)
        server.up = false
        press(choice(), "Keep Kobo")
        runJobs()
        assert(#server.writes == 0 and not plugin.book_sync.keep_kobo_job, "the save failed")
        server.up = true
        k.ui.advance(5)
        if phone_moves then phoneMoves(70) end
        if event == "page turns" then turnPages(plugin, ui, 5) else send(plugin, event) end
        k.ui.advance(11)
        runJobs()
        if phone_moves then
            check(choice() ~= nil and #server.writes == 0 and pageOf(server.bookmark.locator) == 70, name .. "the choice, and no write")
        else
            local page = event == "page turns" and 15 or 10
            check(choice() == nil and #server.writes == 1 and server.writes[1].page == page, name .. "saved, and no choice")
            send(plugin, "onNetworkConnected")
            k.ui.advance(11)
            runJobs()
            check(#server.writes == 1, name .. "once")
        end
    end
end
-- Wi-Fi was away and the check after it failed too: the next one reads the server and still doesn't ask.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
k.ui.advance(0)
net.connected = false
press(choice(), "Keep Kobo")
plugin:sync()
net.connected, server.up = true, false
send(plugin, "onNetworkConnected")
k.ui.advance(0)
runJobs()
server.up = true
k.ui.advance(5)
send(plugin, "onResume")
k.ui.advance(1)
runJobs()
check(choice() == nil and #server.writes == 0, "Keep Kobo offline, then a failed reconnect check: the next check doesn't ask")
send(plugin, "onCloseDocument")
check(#server.writes == 1 and server.writes[1].page == 10, "Keep Kobo offline, then a failed reconnect check: closing saves the page")

-- "Decide later": nothing is written until a later check has compared them.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
k.ui.advance(0)
press(choice(), "Decide later")
turnPages(plugin, ui, 10)
k.ui.advance(20)
runJobs()
check(#server.writes == 0, "no page-turn save after Decide later")
send(plugin, "onResume")
k.ui.advance(1)
check(choice() ~= nil and #server.writes == 0, "a wake asks again after Decide later")

-- 4. The open check fails (offline): no push until a later check compared them.
reset(signedIn())
phoneMoves(60)
net.connected = false
plugin, ui = openBook(10)
k.ui.advance(0)
check(choice() == nil and plugin.book_sync.waiting_for_wifi, "offline: the open check failed")
turnPages(plugin, ui, 12)
k.ui.advance(20)
send(plugin, "onResume")
k.ui.advance(2)
runJobs()
check(#server.writes == 0 and server.reads == 0, "offline: no page-turn or wake push")
net.connected = true
send(plugin, "onNetworkConnected")
k.ui.advance(0)
runJobs()
check(#server.writes == 0, "Wi-Fi back: the Kobo page is not pushed over the server's")
check(choice() ~= nil, "Wi-Fi back: the check runs again and offers the choice")
-- A check that fails on a connected network (server down) is no comparison either.
reset(signedIn())
phoneMoves(60)
server.up = false
plugin, ui = openBook(10)
k.ui.advance(0)
check(choice() == nil and not plugin.book_sync.waiting_for_wifi, "server down: the open check failed")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 0, "server down: no page-turn save")
server.up = true
k.ui.advance(5)
send(plugin, "onResume")
k.ui.advance(1)
runJobs()
check(#server.writes == 0 and choice() ~= nil, "a wake compares first and offers the choice")
press(choice(), "Use Storyteller")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 65, "saves start after the later comparison")

-- 5. One push on close and on sleep, with both on.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
k.ui.advance(11)
check(pendingJobs() == 1, "an automatic save is running")
turnPages(plugin, ui, 5)
send(plugin, "onCloseDocument")
k.ui.advance(30)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 30, "close: one push, the running save dropped")
-- Sleep with Wi-Fi still on: the write before Wi-Fi powers off is the only push.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 6)
device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
k.ui.advance(60)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "sleep: one push")
device.screen_saver_mode = false
net.connected = true
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
k.ui.advance(2)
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
k.ui.advance(0)
turnPages(plugin, ui, 12)
k.ui.advance(20)
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
k.ui.advance(5)
runJobs()
check(server.reads == 1 and #server.writes == 0, "open/close alone: no automatic sync")
send(plugin, "onCloseDocument")
check(#server.writes == 1 and server.writes[1].page == 32, "open/close alone: one push on close")
-- "Automatically sync" alone: the engine, as before.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
check(plugin.onPageUpdate == plugin._onPageUpdate and plugin.onResume == plugin._onResume,
    "automatic alone: the engine's handlers")
k.ui.advance(0)
check(server.reads == 1, "automatic alone: a full sync on open")
k.ui.advance(5)
turnPages(plugin, ui, 5)
k.ui.advance(11)
check(#server.writes == 1 and server.writes[1].page == 25, "automatic alone: a page-turn push")
turnPages(plugin, ui, 2)
send(plugin, "onCloseDocument")
check(#server.writes == 2 and server.writes[2].page == 27, "automatic alone: close pushes the page")
-- Switching it off drops a push already queued, and queued wake/Wi-Fi syncs.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
k.ui.advance(5)
turnPages(plugin, ui, 5)
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
local reads = server.reads
row(plugin, "Automatically sync").callback()
check(plugin.settings.auto_sync == false and plugin.onPageUpdate == nil, "switched off")
k.ui.advance(30)
check(#server.writes == 0 and server.reads == reads, "no write or sync after switching it off")
-- Both on, switched off: the queued page-turn save is dropped too.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
send(plugin, "onResume")
row(plugin, "Automatically sync").callback()
k.ui.advance(30)
runJobs()
check(#server.writes == 0 and server.reads == 1, "both on, switched off: nothing queued runs")
check(plugin.onPageUpdate == nil and plugin.onResume == plugin._onBookResume, "back to open/close alone")
row(plugin, "Automatically sync").callback()
check(plugin.onPageUpdate == plugin._onBookPageUpdate, "switched back on mid-book")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 30, "on again: page-turn saves resume")

-- 7. Automatic saves, checks, sleep and switches that overlap.
-- A check started while an automatic save runs (Sync now) waits for that save,
-- then reads the server: its snapshot includes the save, and no choice opens
-- while the save is unresolved.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
k.ui.advance(11)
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
k.ui.advance(0)
turnPages(plugin, ui, 5)
net.connected = false
plugin:sync()
check(plugin.book_sync.waiting_for_wifi, "race 2: Sync now offline waits for Wi-Fi")
net.connected, server.up = true, false
send(plugin, "onNetworkConnected")
k.ui.advance(0)
runJobs()
check(server.reads == 1 and choice() == nil, "race 2: the reconnect check failed")
server.up = true
k.ui.advance(15)
runJobs()
check(#server.writes == 0, "race 2: the save queued before the failed reconnect check writes nothing")
send(plugin, "onResume")
k.ui.advance(1)
check(#server.writes == 0 and choice() ~= nil, "race 2: a wake compares again and offers the choice")

-- Lock after an automatic save reached the server but before its result came
-- back: the sleep write recognizes it and sends nothing more.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
k.ui.advance(11)
workOnly()
check(#server.writes == 1 and server.writes[1].page == 25, "race 3: the automatic save reached the server")
device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
k.ui.advance(60)
runJobs()
check(#server.writes == 1, "race 3: the sleep write does not send the same page again")
device.screen_saver_mode, net.connected = false, true
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
k.ui.advance(2)
runJobs()
send(plugin, "onCloseDocument")
check(#server.writes == 1, "race 3: nothing more on wake or close")
-- The same, with the page moved on after the save: the newer page is written once.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
k.ui.advance(11)
workOnly()
turnPages(plugin, ui, 1)
device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
check(#server.writes == 2 and server.writes[2].page == 26, "race 3: a page moved on since is written once")

-- A sleep write that failed does not stop the wake from saving that page.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 6)
server.up = false
device.screen_saver_mode = true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
k.ui.advance(60)
runJobs()
check(#server.writes == 0, "race 4: the sleep write failed (server down)")
server.up, net.connected, device.screen_saver_mode = true, true, false
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
k.ui.advance(2)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "race 4: the wake saves the page the sleep write tried")

-- "Automatically sync" alone: the open sync waiting for the network does nothing
-- once the setting is off.
reset(signedIn({ sync_on_book_boundaries = false }))
net.connected = false
plugin, ui = openBook(20)
k.ui.advance(0)
check(net.rerun ~= nil, "race 5: offline, the open sync waits for the network")
turnPages(plugin, ui, 2)
row(plugin, "Automatically sync").callback()
net.connected = true
net.rerun()
k.ui.advance(30)
check(server.reads == 0 and #server.writes == 0, "race 5: switched off, the waiting open sync does nothing")
-- A Wi-Fi sync queued before the book closed does nothing after it.
reset(signedIn({ sync_on_book_boundaries = false }))
plugin, ui = openBook(20)
k.ui.advance(5)
send(plugin, "onNetworkConnected")
send(plugin, "onCloseDocument")
local writes_before = #server.writes
reads = server.reads
-- KOReader clears the document when closing and keeps doc_settings.
ui.document = nil
plugin:onCloseWidget()
k.ui.advance(5)
check(server.reads == reads and #server.writes == writes_before, "race 5: no sync after the book closed")
-- A menu Sync still works with the setting off.
reset(signedIn({ sync_on_book_boundaries = false, auto_sync_choice = false }))
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(5)
plugin.engine:syncFull(true, true)
check(server.reads == 1, "race 5: a menu sync still runs with automatic sync off")

-- 8. A save on its way to the server when something else begins.
local api = StorytellerApi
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
    k.ui.advance(0)
    turnPages(plugin, ui, 5)
    k.ui.advance(11)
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

-- The check (panel Sync now, background) waits for the save's POST;
-- the server applies it meanwhile, so the check finds the two in sync.
startAutoAt25()
reads = server.reads
plugin.book_sync:compareAsync(function() return true end)
check(sentSaveRunning() and pendingJobs() == 1, "sent save: the check waits for the save already sent")
runUnsent()
check(choice() == nil and server.reads == reads, "sent save: no read and no choice while the save is unresolved")
commitDelayed()
runJobs()
check(choice() == nil and #server.writes == 1 and pageOf(server.bookmark.locator) == 25,
    "sent save: the check reads after the save: in sync, no choice, one write")
-- The same with the menu's Sync now (the check on the UI thread).
startAutoAt25()
reads = server.reads
plugin:sync()
check(choice() == nil and server.reads == reads, "sent save: menu Sync now waits for the save already sent")
commitDelayed()
runJobs()
check(choice() == nil and #server.writes == 1 and server.reads == reads + 1,
    "sent save: menu Sync now then reads once: in sync, no choice")
-- A save whose POST is lost: once it has failed, the check offers the choice,
-- and Keep Kobo writes once.
startAutoAt25()
plugin.book_sync:compareAsync(function() return true end)
check(choice() == nil, "sent save: no choice before the save has failed")
delayed = nil
runJobs()
check(choice() ~= nil and #server.writes == 0, "sent save: the save failed, then the check offers the choice")
press(choice(), "Keep Kobo")
runJobs()
check(#server.writes == 1 and server.writes[1].page == 25, "sent save: Keep Kobo then writes once")
-- A save that never finishes: the check gives up at its limit, offers no
-- choice, and no automatic save runs until a later check has compared.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
turnPages(plugin, ui, 5)
k.ui.advance(11)
plugin.book_sync:compareAsync(function() return true end)
local settle = plugin.book_sync.AUTO_SETTLE or 25
k.ui.advance(settle - 1)
check(jobs[1] and not jobs[1].cancelled and choice() == nil, "sent save: the check still waits within its limit")
k.ui.advance(1)
check(pendingJobs() == 0 and choice() == nil and server.reads == 1,
    "sent save: at the limit the save is stopped and the check fails without a choice")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 0 and server.reads == 1, "sent save: no automatic save after the failed check")
send(plugin, "onResume")
k.ui.advance(1)
check(choice() ~= nil and #server.writes == 0, "sent save: a wake compares again and offers the choice")

-- A wake within 3 s of an automatic check, after a failed sleep
-- write, still runs its recovery check once the window has passed.
reset(signedIn())
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(0)
send(plugin, "onNetworkConnected")
k.ui.advance(0.5)
runJobs()
check(plugin.book_sync.auto_checked_at ~= nil, "quick wake: an automatic check ran")
turnPages(plugin, ui, 6)
server.up, device.screen_saver_mode = false, true
send(plugin, "onNetworkDisconnecting")
net.connected = false
send(plugin, "onSuspend")
server.up, net.connected, device.screen_saver_mode = true, true, false
send(plugin, "onResume")
send(plugin, "onNetworkConnected")
k.ui.advance(2)
runJobs()
check(#server.writes == 0, "quick wake: the quick wake falls in the 3 s window")
k.ui.advance(2)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 26, "quick wake: the recovery check then saves page 26 once")
k.ui.advance(30)
runJobs()
check(#server.writes == 1, "quick wake: one recovery check only")

-- Work waiting for the network, or a queued push, is dropped when the
-- server URL or the account changes.
local InputDialog = require("ui/widget/inputdialog")
local function setServerUrl(url)
    local new = InputDialog.new
    InputDialog.new = function(_, w)
        w.onShowKeyboard = noop
        w.getInputText = function() return url end
        return w
    end
    plugin:showServerUrlDialog()
    InputDialog.new = new
    press(k.ui.windows()[#k.ui.windows()], "OK")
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
reset(signedIn({ sync_on_book_boundaries = false }))
phoneMoves(20)
net.connected = false
plugin, ui = openBook(20)
k.ui.advance(0)
check(net.rerun ~= nil, "new server: offline, the open sync waits for the network")
setServerUrl("https://other.invalid")
check(plugin.settings.server_url == "https://other.invalid", "new server: the server URL changed")
net.connected = true
net.rerun()
k.ui.advance(30)
check(#contacted == 0, "new server: after a URL change the waiting open sync contacts no server")
-- Another account (new sign-in) while the open sync waits.
contacted = {}
reset(signedIn({ sync_on_book_boundaries = false }))
net.connected = false
plugin, ui = openBook(20)
k.ui.advance(0)
plugin.settings.auth_token = "token-2"
net.connected = true
net.rerun()
k.ui.advance(30)
check(#contacted == 0, "new server: after an account change the waiting open sync does nothing")
-- A page-turn push queued before a URL change.
contacted = {}
reset(signedIn({ sync_on_book_boundaries = false }))
phoneMoves(20)
plugin, ui = openBook(20)
k.ui.advance(1)
contacted = {}
turnPages(plugin, ui, 5)
setServerUrl("https://other.invalid")
k.ui.advance(11)
check(#contacted == 0, "new server: the queued push reaches no server after a URL change")
api.getPosition, api.updatePosition = nativeGet, nativeUpdate
-- A Keep Kobo choice whose save failed, then another server: it is taken back with no save running.
reset(signedIn())
phoneMoves(60)
plugin, ui = openBook(10)
k.ui.advance(0)
server.up = false
press(choice(), "Keep Kobo")
runJobs()
server.up = true
assert(#server.writes == 0 and not plugin.book_sync.keep_kobo_job, "the save failed")
setServerUrl("https://other.invalid")
check(not plugin:isLoggedIn() and not plugin.book_sync.kept, "new server: sign-in and failed Keep Kobo choice both end")
send(plugin, "onResume")
k.ui.advance(1)
runJobs()
check(choice() == nil and #server.writes == 0, "while signed out there is no comparison or write")
plugin.settings.auth_token = "secret-token"
plugin:accountChanged()
plugin:registerEvents()
k.ui.advance(5)
send(plugin, "onResume")
k.ui.advance(1)
runJobs()
check(choice() ~= nil and #server.writes == 0, "new server after a failed Keep Kobo: the next check asks, and nothing is written")

-- 9. The choice closed without a button (a page key: the sheet's close, i.e.
-- Decide later), then KOReader's own reloads (a background re-layout), as it
-- happens on the Kobo. Nothing may write until a check has found the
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
        UIManager:close(sheet)
        return true
    end

    -- Different positions all along: no write at either reload's close.
    reset(signedIn())
    phoneMoves(43)
    local p1, u1 = openBook(79)
    k.ui.advance(0)
    check(pageKeyCloses(), "Kobo: the open check offers the choice")
    check(choice() == nil and p1.book_sync.dialog == nil and p1.book_sync:comparedSession() == nil,
        "Kobo: a page key closes the choice as Decide later (nothing compared)")
    u1.document.page = 38 -- narration moved the page
    send(p1, "onPageUpdate", 38)
    k.ui.advance(15)
    runJobs()
    closeBook(p1)
    check(#server.writes == 0, "Kobo: the first reload's close writes nothing")
    local p2, u2 = openBook(38, true)
    k.ui.advance(0)
    local before = server.reads
    check(p2.book_sync.compare_job ~= nil, "Kobo: the reload checks quietly in the background")
    runJobs()
    check(server.reads == before + 1 and choice() == nil, "Kobo: the reload's quiet check read the server and asked nothing")
    check(p2.book_sync:comparedSession() == nil and not (p2.book_sync.session and p2.book_sync.session.remote),
        "Kobo: positions differ, so the quiet check leaves the session uncompared")
    -- The font change re-lays the page out: another Kobo position, no reading.
    u2.document.page = 37
    send(p2, "onPageUpdate", 37)
    turnPages(p2, u2, 6)
    u2.document.page = 37
    k.ui.advance(15)
    runJobs()
    check(#server.writes == 0 and pendingJobs() == 0, "Kobo: no automatic save after the quiet check")
    closeBook(p2)
    check(#server.writes == 0, "Kobo: the second reload's close writes nothing")
    local p3 = openBook(37, true)
    k.ui.advance(0)
    runJobs()
    check(#server.writes == 0 and choice() == nil, "Kobo: the third reload writes nothing and asks nothing")
    send(p3, "onResume")
    k.ui.advance(1)
    runJobs()
    check(#server.writes == 0 and choice() ~= nil, "Kobo: the next wake shows the choice again")
    closeBook(p3)
    check(#server.writes == 0, "Kobo: closing with the choice open writes nothing")
    local p4 = openBook(37)
    k.ui.advance(0)
    check(choice() ~= nil and #server.writes == 0, "Kobo: the next open shows the choice again")
    closeBook(p4)

    -- The same reload when the Kobo page shows Storyteller's bookmark: the two
    -- match, so the session is compared and the moved page is written once.
    reset(signedIn())
    phoneMoves(43)
    p1, u1 = openBook(79)
    k.ui.advance(0)
    pageKeyCloses()
    u1.document.page = 43
    closeBook(p1)
    p2, u2 = openBook(43, true)
    k.ui.advance(0)
    runJobs()
    check(p2.book_sync:comparedSession() ~= nil, "same page on both: the reload's quiet check compares them")
    u2.document.page = 44
    closeBook(p2)
    check(#server.writes == 1 and server.writes[1].page == 44, "same page on both: the close then writes once")

    -- In the same plugin instance after Decide later: the Wi-Fi reconnect
    -- check, Sync now on the way to sleep, and a wake on the sleep screen.
    reset(signedIn())
    phoneMoves(43)
    p1, u1 = openBook(79)
    k.ui.advance(0)
    pageKeyCloses()
    net.connected = false
    p1:sync() -- also what the panel's Sync now runs offline
    check(p1.book_sync.waiting_for_wifi, "offline Sync now waits for Wi-Fi")
    net.connected = true
    send(p1, "onNetworkConnected")
    k.ui.advance(0)
    runJobs()
    check(choice() ~= nil and #server.writes == 0, "Wi-Fi: the check after an offline Sync now asks")
    pageKeyCloses()
    check(p1.book_sync:comparedSession() == nil, "Wi-Fi: put off, it leaves the session uncompared")
    turnPages(p1, u1, 6)
    k.ui.advance(11)
    runJobs()
    check(#server.writes == 0, "Wi-Fi: no save after the reconnect check")
    p1.book_sync:compareAsync(function() return false end) -- Sync now, then sleep
    runJobs()
    check(choice() == nil and p1.book_sync:comparedSession() == nil and #server.writes == 0,
        "Sync now, then sleep: no choice, nothing compared, no write")
    device.screen_saver_mode = true
    send(p1, "onSuspend")
    send(p1, "onResume")
    k.ui.advance(2)
    runJobs()
    check(choice() == nil and #server.writes == 0, "a wake still on the sleep screen asks nothing and writes nothing")
    device.screen_saver_mode = false
    k.ui.advance(5)
    send(p1, "onResume")
    k.ui.advance(1)
    runJobs()
    check(choice() ~= nil and #server.writes == 0, "the wake after it shows the choice")
    pageKeyCloses()
    p1:sync() -- the menu's Sync now asks
    check(choice() ~= nil and #server.writes == 0, "the menu's Sync now shows the choice")
    pageKeyCloses()
    closeBook(p1)
    check(#server.writes == 0, "close after Decide later writes nothing")
end

-- 10. Use Storyteller on a bookmark in a file that this EPUB lacks: the engine jumps to its percentage, and the
-- place it lands on counts as Storyteller's.
reset(signedIn())
phoneMoves(40)
server.bookmark.locator.href = "missing.xhtml"
plugin, ui = openBook(10)
k.ui.advance(0)
press(choice(), "Use Storyteller")
check(ui.document.page == 40 and #server.writes == 0, "missing file: the engine jumps to the percentage")
check(plugin.book_sync:comparedSession() ~= nil, "missing file: the bookmark is accepted")
turnPages(plugin, ui, 5)
k.ui.advance(11)
runJobs()
check(#server.writes == 1 and server.writes[1].page == 45, "missing file: automatic saves go on from there")
T.finish()
