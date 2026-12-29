-- run-host:
-- covers: patches/2-fern-reading-sync.lua patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-suspend-sync.patch
-- covers: patches/storyteller-session-fixes.patch patches/storyteller-auto-sync-default.patch
-- covers: patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- The rows that sync a reading position, in a book opened as KOReader opens it: its own plugin loader and
-- registration, Storyteller Sync's and Progress sync's own main modules and menu entries. KOReader renames each
-- instance when it registers it, and the rows must know their plugin all the same.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
local check, eq, k, server = T.check, T.eq, W.k, W.server
local CANCEL = "Checking… · Cancel"
local function noop() end

T.use("widgets").plain("ui/widget/inputdialog", "ui/widget/confirmbox", "ui/widget/notification", "ui/widget/multiinputdialog")
local network = require("ui/network/manager")
local connected, rerun = true, nil
network.isOnline = function() return connected end
network.willRerunWhenOnline = function(_, callback)
    if connected then return false end
    rerun = callback
    return true
end
network.getNetworkInterfaceName = noop
k.ui.manager.getElapsedTimeSinceBoot = k.now
T.module("dispatcher", { registerAction = noop })
T.module("StorytellerAuth", {})
T.module("StorytellerQueue", { push = noop, count = function() return 0 end })
local request, retry -- Progress sync's: the answer comes when the test calls it
T.module("KOSyncClient", {
    new = function(self, client) return setmetatable(client, { __index = self }) end,
    update_progress = function(...) request = select(10, ...) end,
    get_progress = function(...) request = select(5, ...) end,
})
T.module("KOSyncQueue", { push = function(_, item) retry = item end })

T.use("storyteller")()
local Storyteller = require("main")
local ProgressSync = dofile(T.stock() .. "/plugins/kosync.koplugin/main.lua")
ProgressSync.path = "/plugins/kosync.koplugin" -- as the loader sets it
local PluginLoader = require("pluginloader")
PluginLoader:finalize()
T.patch("2-fern-reading-sync")
local register = T.use("registered")
G_reader_settings:saveSetting("storyteller_sync", { server_url = "https://fixture.invalid", auth_token = "token" })

-- A book at page 10, with the menu entries both plugins add to it.
local function open()
    local saved = { storyteller_book_uuid = "book", partial_md5_checksum = "sum" }
    local document = { file = "/books/book.epub", info = {}, getCurrentPage = function() return W.page end,
        getPageCount = function() return 100 end, isXPointerInCurrentPage = noop }
    local ui = { document = document, menu = {}, getCurrentPage = document.getCurrentPage,
        rolling = { getLastPercent = function() return W.page / 100 end, getLastProgress = function() return W.page end },
        doc_settings = { readSetting = function(_, key) return saved[key] end, flush = noop,
            saveSetting = function(_, key, value) saved[key] = value end },
        handleEvent = function(_, event) W.page = tonumber(event.args[1]) end }
    function ui.menu:registerToMainMenu(plugin) self[#self + 1] = plugin end
    W.page = 10
    for _, class in ipairs({ Storyteller, ProgressSync }) do
        local ok, instance = PluginLoader:createPluginInstance(class, { ui = ui, document = document, view = { document = document } })
        assert(ok, instance)
        register(ui, class, instance)
        check(instance.name ~= class.name, class.name .. ": KOReader gives the instance another name")
    end
    ui.kosync.settings.username, ui.kosync.settings.userkey = "reader", "key"
    local entries = {}
    for _, plugin in ipairs(ui.menu) do plugin:addToMainMenu(entries) end
    local menu = { repaints = 0, updateItems = function(self) self.repaints = self.repaints + 1 end }
    return ui, function(label)
        for _, entry in pairs(entries) do
            for _, item in ipairs(entry.sub_item_table) do
                if item.text == label then return item, function() item.callback(menu) end, function() return (item.mandatory_func()) end end
            end
        end
        error("no row " .. label)
    end, menu
end

-- ── Storyteller's Sync now ──────────────────────────────────────────────
server.put(10, 1000)
local ui, row, menu = open()
local book = ui.storytellersync.book_sync
book:compare(false)
server.read_delay = 1.5
local _, tap, value = row("Sync now")
local before = k.clock
tap()
check(k.clock == before and book.compare_job, "Sync now leaves the reader free while Storyteller is slow")
eq(value(), CANCEL, "the row says so")
W.wait(W.idle)
eq(value(), "In sync", "and has the result")
tap()
tap()
check(value() == nil and not book.compare_job, "a second tap cancels the check")
server.put(40, 2000)
tap()
W.wait(function() return book.dialog end)
W.tap(book.dialog, "Keep Kobo")
eq(value(), CANCEL, "Keep Kobo is checked from the same row")
W.wait(function() return not book.keep_kobo_job end)
eq(value(), "Pushed", "and its save ends on the row")
eq(server.get().locator.page, 10, "Storyteller has the page")
eq(server.writes(), 1, "sent once")
eq(W.messages(), 1, "the choice was the only window")

-- ── Sync now, whatever happens meanwhile ────────────────────────────────
network.isConnected = function() return connected end
server.read_delay, server.write_delay = 1.5, 0
local shown
local locked = false -- Audiobook Read-Along's listening lock screen, under the name its main.lua gives it
package.loaded["audiobook_lockscreen"] = { isLocked = function() return locked end }
-- The book in sync at page 10, then at page 20. Storyteller moves to place (none: it stays). Automatic saves are off
-- without auto.
local function visit(place, auto)
    server.answer = nil
    server.forget()
    server.put(10, 1000)
    ui, row, menu = open()
    book, shown = ui.storytellersync.book_sync, W.messages()
    ui.storytellersync.settings.auto_sync_choice = auto or false
    ui.storytellersync.settings.pages_before_update = 5
    ui.storytellersync:registerEvents()
    book:compare(false)
    assert(book.session and not book.dialog and ui.storytellersync.settings.auto_sync == (auto or false), "in sync")
    W.page = 20
    if place then server.put(place, 2000) end
    server.forget()
    _, tap, value = row("Sync now")
end
local function windows() return W.messages() - shown end
local function leave(writes, why)
    ui.storytellersync:_onCloseDocument()
    ui.storytellersync:onCloseWidget()
    W.pass(5)
    eq(server.writes(), writes, why)
end

-- Without Wi-Fi: the position sheet opens by itself once it is back.
for _, choice in ipairs({ "Keep Kobo", "Decide later" }) do
    visit(40)
    connected = false
    tap()
    check(value() ~= CANCEL and windows() == 1 and server.requests() == 0, "without Wi-Fi: Sync now says so at once")
    menu:onCloseWidget()
    connected = true
    ui.storytellersync:onNetworkConnected()
    W.wait(W.idle)
    check(book.dialog and windows() == 2, "Wi-Fi back: the position sheet opens by itself")
    W.tap(book.dialog, choice)
    W.wait(W.idle)
    leave(choice == "Keep Kobo" and 1 or 0, "Wi-Fi back, " .. choice .. ": the writes, closing included")
end

-- The page turns while Storyteller answers. turns: how many of the checks see one.
local function turning(turns)
    local reads = 0
    server.answer = function()
        reads = reads + 1
        if reads <= turns then W.page = W.page + 1 end
        return true, server.get(), 200
    end
end
for _, closed in ipairs({ false, true }) do
    local panel = closed and "the panel closed, " or "the panel open, "
    local function start(place, turns)
        visit(place)
        turning(turns)
        local clock = k.clock
        tap()
        check(k.clock == clock, panel .. "the reader stays free")
        if closed then menu:onCloseWidget() end
    end
    start(40, 2)
    W.wait(function() return server.requests() == 2 end)
    eq(value(), not closed and CANCEL or nil, panel .. "the row during the second check")
    W.wait(function() return book.dialog end)
    check(server.requests() == 3 and windows() == 1, panel .. "the third check asks, once")
    W.tap(book.dialog, "Keep Kobo")
    W.pass(8)
    eq(server.get().locator.page, 22, panel .. "the page the reader is on is saved")
    eq(value(), not closed and "Pushed" or nil, panel .. "the row after the save")
    leave(1, panel .. "a page turned: one write, closing included")

    start(21, 1)
    W.pass(8)
    check(windows() == 0 and server.requests() == 2, panel .. "a page turned, in sync then: no window")
    eq(value(), not closed and "In sync" or nil, panel .. "the row has the result for the new page")
    leave(0, panel .. "in sync: no write")

    start(40, 9)
    W.wait(function() return book.dialog end)
    eq(server.requests(), 4, panel .. "a page turned in all three checks: the plugin's own check answers")
    W.tap(book.dialog, "Decide later")
    W.pass(8)
    check(server.requests() == 4 and windows() == 1 and value() == nil, panel .. "and it is the last")
    leave(0, panel .. "put off: no write")

    -- What ends the checks that repeat.
    for how, happens in pairs({
        ["Cancel"] = function() tap(); if closed then tap() end end, -- in a new panel the first tap shows the check
        ["another book linked"] = function() ui.doc_settings:saveSetting("storyteller_book_uuid", "other") end,
        ["the book closed"] = function() W.page = 10; leave(0, panel .. "the book closed: no write") end,
        ["the Sleep screen"] = function() k.device.screen_saver_mode = true end,
        ["the listening lock screen"] = function() locked = true end,
    }) do
        start(40, 9)
        W.wait(function() return server.requests() == 2 end)
        happens()
        W.pass(8)
        check(server.requests() == 2 and windows() == 0 and not book.dialog, panel .. how .. " ends the checks")
        check(how == "the book closed" or value() ~= CANCEL, panel .. how .. ": the row is free")
        eq(server.writes(), 0, panel .. how .. ": no write")
        k.device.screen_saver_mode, locked = false, false
    end
end

visit(40)
turning(1)
local answer = server.answer
server.answer = function() answer(); return false, nil, 500 end
tap()
W.pass(8)
check(server.requests() == 1 and windows() == 1 and W.said():match("^Could not check Storyteller"), "a page turned, no answer: told at once")
check(value() ~= CANCEL, "and the row is free")
leave(0, "no answer: no write")

-- The panel is closed while Storyteller answers.
for _, choice in ipairs({ "Keep Kobo", "Decide later" }) do
    visit(40)
    tap()
    menu:onCloseWidget()
    W.wait(function() return not book.compare_job end)
    check(book.dialog and windows() == 1, "the panel closed: the position sheet opens over the book")
    W.tap(book.dialog, choice)
    W.pass(8)
    check(choice == "Keep Kobo" and windows() == 2 and W.said() == "Kobo position saved to Storyteller." or windows() == 1,
        "the panel closed, " .. choice .. ": only a save is told")
    leave(choice == "Keep Kobo" and 1 or 0, "the panel closed, " .. choice .. ": the writes, closing included")
end

-- What must not open anything: the panel closed, and then this.
local quiet = {
    ["no difference"] = function() server.put(20, 2000) end,
    ["the Sleep screen"] = function() k.device.screen_saver_mode = true end,
    ["the book closed"] = function() leave(0, "the book closed: no write") end,
    ["the listening lock screen"] = function() locked = true end,
    ["another book linked"] = function() ui.doc_settings:saveSetting("storyteller_book_uuid", "other") end,
}
for how, happens in pairs(quiet) do
    visit(40)
    tap()
    menu:onCloseWidget()
    happens()
    W.pass(5)
    check(windows() == 0 and not book.dialog, "the panel closed, " .. how .. ": nothing opens")
    eq(server.writes(), 0, how .. ": no write")
    k.device.screen_saver_mode, locked = false, false
end
visit(40)
tap()
tap()
menu:onCloseWidget()
W.pass(5)
check(windows() == 0 and not book.dialog, "cancelled, then the panel closed: nothing opens")
leave(0, "cancelled: no write")

-- The listening lock screen: nothing over it, and after the unlock all goes on.
for _, turns in ipairs({ 0, 1 }) do
    visit(40)
    turning(turns)
    local answer = server.answer
    server.answer = function() answer(); return false, nil, 500 end
    tap()
    menu:onCloseWidget()
    locked = true
    W.pass(5)
    eq(windows(), 0, "locked, no answer, " .. turns .. " page turns: no message")
    locked = false
    leave(0, "locked, no answer: no write")
end
visit(40)
tap()
menu:onCloseWidget()
locked = true
W.pass(5)
locked = false
tap()
W.wait(function() return book.dialog end)
eq(windows(), 1, "unlocked: the next Sync now asks")
W.tap(book.dialog, "Decide later")
leave(0, "unlocked, put off: no write")

-- ── Automatic saves around a check ──────────────────────────────────────
-- Five page turns; the save falls due ten seconds later.
local function turnPages()
    for _ = 1, 5 do
        W.page = W.page + 1
        ui.storytellersync:onPageUpdate(W.page)
    end
end
visit(nil, true)
server.answer = function() W.page = 21; return true, server.get(), 200 end
tap()
menu:onCloseWidget()
locked = true
W.pass(5)
locked, server.answer = false, nil
turnPages()
W.pass(20)
check(server.writes() == 1 and server.get().locator.page == 26 and windows() == 0, "unlocked: automatic saves go on")
leave(1, "unlocked: one write, closing included")

-- Sync now while an automatic save is being sent, alone or with a quiet check that waits for it.
for _, waiting in ipairs({ false, true }) do
    visit(nil, true)
    turnPages()
    W.wait(function() return book.auto_job_writes end, 20)
    if waiting then book:compareAsync(false); assert(book.settling, "the quiet check waits") end
    tap()
    check(windows() == 0, "a save being sent: Sync now waits on its row")
    W.pass(20)
    check(not book.settling and not book.dialog and server.writes() == 1, "then the check runs, after one write")
    leave(1, "a save being sent: one write, closing included")
end
server.read_delay = 0

-- ── Progress sync ───────────────────────────────────────────────────────
ui, row, menu = open()
shown = W.messages()
_, tap, value = row("Push progress from this device now")
tap()
eq(value(), CANCEL, "Push waits on its row")
request(true, 200, {})
eq(value(), "Pushed", "Push answers on its row")
tap()
tap()
eq(value(), nil, "Cancel stops the wait")
request(false)
check(retry and retry.progress == 10, "a sent Push that failed after Cancel is still kept for another try")
connected, request = false, nil
tap()
connected = true
rerun()
request(true, 200, {})
eq(value(), "Pushed", "also after Wi-Fi had to come up")

local function saved(page) return true, { percentage = page / 100, progress = tostring(page), device = "other", device_id = "other" } end
_, tap, value = row("Pull progress from other devices now")
tap()
eq(value(), CANCEL, "Pull waits on its row")
request(saved(40))
check(W.page == 40 and value() == "Moved to p. 40", "Pull says where it moved")
tap()
tap()
request(saved(50))
eq(W.page, 40, "a cancelled Pull never moves the reader")
tap()
ui.document = nil
request(saved(60))
eq(W.page, 40, "nor does one whose book is closed")
eq(W.messages(), shown, "no box for any of it")
check(menu.repaints > 0, "the panel shows each answer")

-- KOReader makes neither plugin on Home, so these rows exist in a book only.
check(Storyteller.is_doc_only and ProgressSync.is_doc_only, "both plugins are for an open book")
T.finish()
