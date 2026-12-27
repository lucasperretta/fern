-- run-host:
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua patches/FernFileActions.lua
-- covers: patches/2-fern-services.lua patches/FernCatalogWindows.lua patches/2-fern-reading-sync.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
T.patch("KoboTheme").tintedIcon = function(file, size)
    return widgets.IconWidget:new{ file = file, width = size, height = size }
end
T.patch("FernWindow")
local C = T.patch("FernCatalogWindows")
local eq = T.eq
local ui = { document = {} }
local owner = { ui = ui, getLastProgress = function() return "here" end, settings = { username = "reader", userkey = "key" } }
local n = 0
local function jump() n = n + 1 end
local a = C.request(owner)
local b = C.request(owner)
a:accept(jump)
eq(n, 0)
b:accept(jump)
b:accept(jump)
eq(n, 1)
local c = C.request(owner)
ui.document = {}
c:accept(jump)
eq(n, 1)
local d = C.request(owner)
owner.settings.userkey = nil
d:accept(jump)
eq(n, 1)
local first, second = { file = "a" }, { file = "a" }
local list = { first, second }
eq(C.removeCompleted(list, { [first] = true }), 1)
eq(#list, 1)
eq(list[1], second)
local tap, hold = 0, 0
local view = C.view("opds")
local menu = { paths = {}, onMenuSelect = function() tap = tap+1 end, onMenuHold = function() hold = hold+1 end }
local row = view.row({ text = "Catalog", username = "a", password = "b" }, menu, 2)
eq(row.label, "Catalog")
eq(row.value, nil)
eq(row.sub, nil)
row.run()
row.hold()
eq(tap, 1)
eq(hold, 1)
-- Use the same field and acquisition callbacks as the browser. The small
-- file-window stand-in only records rows. Real widgets run in the ARM image.
local W = package.loaded.fern_window
T.module("fern_file_actions", {
    window = function(spec)
        local win = W.frame{title = spec.title, actions = spec.actions}
        win.rows = spec.blocks()
        return win
    end,
    page = function(spec) return spec end,
})
local plugins = T.use("stock-plugin")
local StockMenu = require("ui/widget/menu")
local filename = "Maps"
local function rename() filename = "Edited" end
local function noop() end
local options = {buttons = {
    {{text = "EPUB⬇", callback = function() tap = tap+1 end, hold_callback = function() hold = hold+1 end}},
    {{text = "Choose folder", callback = noop}, {text = "Change filename", callback = rename}},
    {{text = "Book information", callback = noop}},
}}
local browser = {getCurrentDownloadDir = function() return "/Books" end}
local function open()
    local w = C.book(options, browser, {title = "Maps"})
    k.ui.manager:show(w)
    eq(w.rows[1].row.value, filename)
    eq(w.rows[2].row.value, "/Books")
    return w
end
local book = open()
book:refresh()
book:activate("primary", true)
eq(hold, 2)
eq(tap, 1)
book:onBack()
book:activate("primary")
eq(tap, 1)
open():activate("primary")
eq(tap, 2)
local pos = C.position(42,51,jump)
k.ui.manager:show(pos)
eq(pos.rows[1].row.value, "42 %")
eq(pos.rows[2].row.value, "51 %")
pos:onBack()
eq(n, 1)
T.module("ui/widget/menu", {new = function(_, spec) return spec end})
local feed = C.feeds{title = "Edit Feed", kv_pairs = {
    {"URL", "https://reader:secret@example.invalid/feed?token=secret", callback = noop},
    {"Include images", false, callback = noop}, "---", {"HTTP auth password", "••••••", callback = noop} }}
eq(feed.item_table[1]._fern_sub, "https://example.invalid/feed")
eq(feed.item_table[2]._fern_sub, "No")
eq(#feed.item_table, 3)
-- The shipped Progress sync plugin decides whether a pull asks, jumps or
-- does nothing. Hold the HTTP reply until the test changes the open book.
local reply, question, news
local unsupported = [[Could not process some feeds.
Unsupported format in: %1. Please
review your feed configuration file.]]
local files = package.loaded.fern_file_actions
files.listing, files.opening, files.installRules = noop, noop, noop
function files.rule(kind, id, callback)
    if kind == "confirm" and id == unsupported then news = callback end
    if kind == "confirm" and id:find("latest location") then question = callback end
end
T.module("ui/widget/keyvaluepage", { new = noop })
T.module("ui/widget/multiinputdialog", { init = noop })
T.module("ui/widget/confirmbox", { new = function(self, spec) return question(spec) end })
T.module("ui/widget/inputdialog", {})
T.module("ui/widget/infomessage", widgets.class{})
T.module("ui/widget/notification", {})
T.module("dispatcher", { registerAction = noop })
T.module("ffi/sha2", {})
T.module("ui/network/manager", { willRerunWhenOnline = function() return false end })
T.patch("FernWait")
T.patch("FernCloudTransfer")
local loads, sends = 0, 0
package.preload.KOSyncClient = function()
    loads = loads + 1
    return {
        new = function(self) return self end,
        get_progress = function(self, user, key, digest, callback) sends, reply = sends + 1, callback end,
    }
end
T.patch("2-fern-reading-sync")
T.patch("2-fern-services")
local H = T.patch("FernPlugin")
local wrong = { onOpen = { f = noop } }
H.replace(wrong, "onOpen", jump)
eq(wrong.onOpen.f, noop, "a table with an f field alone is not a sandbox")
local Sync = plugins.load("kosync")
eq(Sync.is_doc_only, true, "Progress sync has no Home instance")
ui.menu, ui.view = { registerToMainMenu = noop }, ui
Sync.settings_obj = require("luasettings"):wrap{}
do
    local client, pull, title = package.loaded.KOSyncClient, Sync.getProgress, Sync.title
    T.module("KOSyncClient", true)
    eq(pcall(plugins.new, Sync, ui), true)
    eq(Sync.getProgress, pull)
    eq(Sync.title, title)
    T.module("KOSyncClient", client)
    local template = require("ffi/util").template
    local reason = " (Reason: Failed to download content)"
    local message = { text=template(unsupported, " https://user:secret@host.invalid/feed?key=secret" .. reason
        .. ",  https://name@other.invalid/rss" .. reason) }
    if news then news(message) end
    eq(message.text,template(unsupported," https://host.invalid/feed" .. reason .. ",  https://other.invalid/rss" .. reason))
end
local plugin = plugins.new(Sync, ui)
ui.getCurrentPage = function() return 1 end
plugin:onReaderReady()
eq(plugin.last_page, 1, "the book reached ReaderReady")
eq(loads, 0, "creating the first signed-out book does not load the client")
plugin:getProgress(true, false)
eq(loads, 0, "no client without an account")
local position = "here"
plugin.settings = { username = "reader", userkey = "key", sync_forward = 1, auto_sync = true }
plugin.getDocumentDigest = function() return "book" end
plugin.getLastProgress = function() return position end
plugin.getLastPercent = function() return 0.42 end
plugin.syncToProgress = function(self, where) position = where end
local ticks = 0
function k.ui.manager:getElapsedTimeSinceBoot()
    ticks = ticks + require("ui/time").s(30)
    return ticks
end
local function pull(interactive)
    reply = nil
    if interactive then plugin:onKOSyncPullProgress() else plugin:getProgress(false, false) end
    local callback = assert(reply)
    return function() callback(true, { percentage = 0.51, progress = "there", device = "other" }) end
end
plugin.settings.auto_sync = false
plugin:onReaderReady()
eq(loads, 0, "opening a book with automatic sync off does not load the client")
plugin.settings.auto_sync = true
local oldReply = pull()
eq(loads, 1, "first pull loads the client")
ui.document = {}
oldReply()
eq(position, "here")
local stale = pull()
local current = pull()
local stack = k.ui.manager._window_stack
local before = #stack
stale()
eq(#stack, before)
current()
eq(#stack, before + 1)
local choice = stack[#stack].widget
eq(choice.spec.title, "Another position")
position = "turned"
choice:activate("primary")
eq(position, "turned")
pull()()
stack[#stack].widget:activate("primary")
eq(position, "there")
position = "first"
for _, interactive in ipairs{true, false} do
    plugin.settings.sync_forward = 2
    pull(interactive)()
    eq(position, "there", "a current manual or silent pull can still move the reader")
    eq(stack[#stack].widget.text, "Progress has been synchronized.")
    k.ui.manager:close(stack[#stack].widget)
    position = "first"
end
local changedServer = pull(true)
plugin.settings.custom_server = "another"
changedServer()
eq(position, "first", "an old server cannot move the book")
local changedAccount = pull(true)
plugin.settings.userkey = "changed"
changedAccount()
eq(position, "first")
local afterTurn = pull(true)
position = "new page"
afterTurn()
eq(position, "new page", "a late manual reply cannot turn the page")
plugin.settings.sync_forward = 2
local delayed = pull()
position = "another page"
delayed()
eq(position, "another page", "an automatic jump also expires on a page turn")
position = "new page"
local afterClose = pull(true)
plugin:onCloseWidget()
afterClose()
eq(position, "new page", "closing the book invalidates a manual pull")
eq(plugin.periodic_push_task, nil, "the sandbox still runs native cleanup")
-- On reconnect, the automatic check can run half a second before
-- the network manager resumes the reader's manual pull.
do
    local network = require("ui/network/manager")
    local online, resume = false, nil
    network.getNetworkInterfaceName = noop
    function network:willRerunWhenOnline(fn)
        if online then return false end
        resume = fn
        return true
    end
    T.module("KOSyncQueue", { count = function() return 0 end })
    k.ui.manager.getElapsedTimeSinceBoot = k.now
    local tool = plugins.new(Sync, ui)
    tool.settings = { username = "reader", userkey = "key", auto_sync = true }
    tool.getDocumentDigest, tool.getLastProgress = plugin.getDocumentDigest, plugin.getLastProgress
    tool.getLastPercent, tool.syncToProgress = plugin.getLastPercent, plugin.syncToProgress
    tool:registerEvents()
    position = 1
    ui.getCurrentPage = function() return position end
    local entries, row = {}
    tool:addToMainMenu(entries)
    for _, item in ipairs(entries.progress_sync.sub_item_table) do
        if item.text == "Pull progress from other devices now" then row = item end
    end
    local count = sends
    row.callback({ updateItems = noop })
    eq(row.mandatory_func(), "Checking… · Cancel")
    eq(sends, count, "manual pull waits offline")
    online = true
    tool:handleEvent(require("ui/event"):new("NetworkConnected"))
    k.ui.advance(0.6)
    eq(sends, count + 1, "the automatic check ran first")
    reply(true, { percentage = 0.42, progress = 1, device = "other" })
    eq(row.mandatory_func(), "Checking… · Cancel", "the automatic reply belongs to no row")
    reply = nil
    assert(resume)()
    eq(sends, count + 2, "the manual pull still sends after the automatic check")
    if reply then reply(true, { percentage = 0.51, progress = 7, device = "other" }) end
    eq(position, 7, "the manual pull applies its own reply")
    eq(row.mandatory_func(), "Moved to p. 7", "the row finishes")
    eq(#stack, before)
end
-- Use the pinned OPDS browser and simulate the connection and worker.
local net, wait, transfer = package.loaded["ui/network/manager"], package.loaded.fern_wait, package.loaded.fern_cloud_transfer
local connect, started, worker, stopped, retry = nil, 0, nil, 0, nil
function net:runWhenConnected(callback) connect = callback end
local lastJob, show = nil, wait.show
function wait.show(job, state, action)
    lastJob = job
    if action then retry = action end
    return show(job, state, action)
end
function transfer.start(spec)
    started, worker = started + 1, spec
    return { cancel = function() stopped = stopped + 1 end }
end
for _, name in ipairs{"ui/widget/buttondialog","ui/widget/checkbutton","document/documentregistry","opdsparser","opdspse",
        "ui/widget/spinwidget","ui/widget/textviewer","ui/trapper","socket.http","ltn12","socket","socketutil","socket.url"} do
    T.module(name, {})
end
T.module("cache", { new = function() return {} end })
-- Real menu entry, browser initialization and Calibre navigation. Only
-- the list widget's layout is omitted here. ARM paints the same entries.
local Menu = widgets.class{ init = noop, switchItemTable = function(self, title, items) self.item_table = items end }
Menu.onSwipe, Menu.onNextPage, Menu.onGotoPage = StockMenu.onSwipe, StockMenu.onNextPage, StockMenu.onGotoPage
T.module("ui/widget/menu", Menu)
T.module("ui/widget/booklist", Menu)
T.module("metadata", {})
T.module("rapidjson", {})
T.module("apps/filemanager/filemanagerbookinfo", {})
T.module("extensions", {})
T.module("wireless", { init = noop })
T.module("persist", { new = function(_, spec) return spec end })
local F = T.patch("FernFileActions")
files.page, files.listing = F.page, F.listing
T.module("fern_file_actions", files)
local OPDS, Calibre = plugins.load("opds"), plugins.load("calibre")
for _, dependency in ipairs{ "epubdownloadbackend", "readhistory", "lib.dateparser", "mime" } do
    T.module(dependency, {})
end
local News = plugins.load("newsdownloader")
local trapper = require("ui/trapper")
trapper.info, trapper.clear = noop, noop
trapper.wrap = function(_, run) run() end
local feed = T.folder() .. "/feeds.lua"
local config = assert(io.open(feed, "w"))
config:write('return { { "https://example.invalid/feed" } }')
config:close()
local OPDSBrowser, search = require("opdsbrowser"), require("search")
search.libraries = { "/Books" }
search.books = { { title = "Maps", authors = { "Mara" }, rootpath = "/Books", lpath = "Maps.epub", size = 1024 } }
local init, browse
for _, host in ipairs{ { menu = ui.menu }, ui } do
    local news = plugins.new(News, host)
    news.feed_config_path, news.lazyInitialization = feed, noop
    local list = {}
    news:addToMainMenu(list)
    local open = list.news_downloader.sub_item_table_func()[3].callback
    for _ = 1, 2 do
        open()
        T.check(news.kv._fern_view, "the news feed list uses the service rows")
        news.kv.item_table[1].callback()
        eq(news.kv.title, "Edit Feed")
        news.kv:onBack()
        news.kv:onReturn()
        eq(#stack, before)
    end
    local opds, calibre = plugins.new(OPDS, host), plugins.new(Calibre, host)
    opds.settings, opds.servers, opds.downloads = {}, {}, {}
    local entries = {}
    opds:addToMainMenu(entries)
    eq(entries.opds ~= nil, not host.document)
    if init then
        eq(OPDSBrowser.init, init)
        eq(search.browse, browse)
    end
    init, browse = OPDSBrowser.init, search.browse
    for _ = 1, 2 do
        if entries.opds then entries.opds.callback() else opds:onShowOPDSCatalog() end
        local catalog = assert(opds.opds_browser)
        T.check(catalog._fern_view, "OPDS opens the Fern catalog")
        -- One server response adds one page and still advertises more.
        if not host.document then
            local fetches = 0
            local function chunk()
                for i = 1, 12 do table.insert(catalog.item_table, { title = "Map " .. i }) end
                catalog:_recalculateDimen()
                return true
            end
            catalog.paths, catalog.page, catalog.item_table = {}, 1, { hrefs = { next = "more" } }
            chunk()
            catalog:updateItems()
            catalog.appendCatalog = function() fetches = fetches + 1; return chunk() end
            catalog:onSwipe(nil, { direction = "west" })
            eq(fetches, 1, "one forward swipe fetches once")
            eq(catalog.page, 2)
            fetches = 0
            catalog:handleEvent(require("ui/event"):new("NextPage"))
            eq(fetches, 1, "one key press fetches once")
            eq(catalog.page, 3)
            fetches = 0
            catalog[1]:activate("next")
            eq(fetches, 1, "one pager tap fetches once")
            eq(catalog.page, 4)
            catalog[1]:activate("prev")
            eq(fetches, 1, "Back never fetches")
            eq(catalog.page, 3)
        end
        catalog.close_callback()
        eq(opds.opds_browser, nil)
        eq(calibre:onCalibreBrowseBy("title"), true)
        local results = search.search_menu
        T.check(results._fern_view, "Calibre opens the Fern results")
        eq(results._fern_title, "Browse by titles")
        results.item_table[1].callback()
        eq(results._fern_title, "Maps")
        eq(results.item_table[1].path, "/Books/Maps.epub")
        results:onReturn()
        eq(results._fern_title, "Browse by titles")
        k.ui.manager:close(results)
        eq(#stack, before)
    end
end
local manager, shown = k.ui.manager, {}
local visible = manager.isWidgetShown
manager.isWidgetShown = function(self, widget) return shown[widget] or visible(self, widget) end
local base = setmetatable({ _manager = {}, download_list = {}, downloads = { first, second } }, { __index = OPDSBrowser })
base._manager.opds_browser = base
shown[base], shown[base.download_list] = true, true
manager.preventStandby, manager.allowStandby, manager.forceRePaint = noop, noop, noop
base:confirmDownloadDownloadList()
stack[#stack].widget:onBack()
eq(connect, nil)
base:confirmDownloadDownloadList()
stack[#stack].widget:activate("primary")
base.download_list = {}
shown[base.download_list] = true
connect()
eq(started, 0)
base:confirmDownloadDownloadList()
stack[#stack].widget:activate("primary")
connect()
eq(started, 1)
lastJob.window:activate("cancel")
eq(stopped, 1)
worker.finish("canceled")
eq(#base.downloads, 2)
base.sync_server_list, base.pending_syncs = { current = true }, {
    { file = "held", catalog = "other" }, {file = "allowed", catalog = "current"} }
base:downloadPendingSyncs()
eq(worker.path, "allowed")
shown[base] = nil
eq(worker.valid(), false)
worker.finish("canceled")
eq(#base.pending_syncs, 2)
shown[base] = true
base.settings, base.servers = {sync_dir="/books"}, {{sync=true}}
base.fillPendingSyncs = function() error("offline") end
base:checkSyncDownload(2)
eq(base.sync, false)
retry("retry")
shown[base] = nil
connect()
eq(started, 2)
eq(pcall(plugins.changed, "opds"), true)
eq(pcall(plugins.changed, "calibre"), true)
local held
T.module("ui/widget/textviewer", {new=function(self,spec) held=spec; return W.frame{title=spec.title} end})
T.module("ui/widget/menu", {new = function(_, spec) return spec end})
local full = C.feeds{title="Edit Feed",kv_pairs={{"URL", "https://name:pass@example.invalid/"..string.rep("long",60)}}}
full:onMenuHold(full.item_table[1])
eq(held and held.text, "https://example.invalid/"..string.rep("long",60))
shown[base] = true
base.servers = { {url="one"}, {url="two"} }
base.pending_syncs = { {file="a",catalog="one"}, {file="b",catalog="two"} }
base.fillPendingSyncs = function(self,server)
    self.sync_server_list = self.sync_server_list or {}
    self.sync_server_list[server.url] = true
end
base:checkSyncDownload(2)
eq(worker.path,"a")
lastJob.window:activate("cancel")
worker.finish("canceled")
base:checkSyncDownload(3)
eq(worker.path,"b")
local stoppedBefore = stopped
lastJob.window:onSuspend()
eq(stopped, stoppedBefore+1)
eq(worker.valid(),false)
worker.finish("canceled")
eq(#base.pending_syncs,2)
base.sync_server_list=nil
local called = started
eq(pcall(base.checkSyncDownload, base),true)
eq(started,called)
base:downloadDownloadList()
lastJob.window:onSuspend()
eq(worker.valid(),false)
worker.finish("canceled")
eq(#base.downloads,2)
eq(lastJob.finished, true)
eq(C.publicText("From https://first:key@host.invalid/a to http://other:pass@host.invalid/b"),
    "From https://host.invalid/a to http://host.invalid/b")
local isolated = "https:\u{2069}//\u{2068}reader:secret@host.invalid/f"
T.check(not C.publicText(isolated):find("secret",1,true), "directional URL formatting hid credentials from the filter")
local later
manager.nextTick = function(self,fn) later=fn end
base.updateDownloadListItemTable=noop
base:downloadDownloadList()
worker.finish("complete")
later()
worker.finish("failed")
eq(#base.downloads,1)
eq(base.downloads[1],second)
eq(lastJob.failure, "Some books were not downloaded.")
eq(lastJob.help,"Check Wi-Fi, then tap Retry.")
base:checkDownloadFile("/Books/test.epub", "https://name:pass@example.invalid")
worker.finish("failed","redirect")
T.check(lastJob.failure:find("HTTPS",1,true) and not lastJob.help:find("name:pass",1,true),"insecure redirect warning")
for _, single in ipairs{false,true} do
    local canceled, count = stopped, #base.downloads
    if single then base:checkDownloadFile("/Books/new.epub","url") else base:downloadDownloadList() end
    manager:close(lastJob.window)
    eq(stopped, canceled+1)
    eq(worker.valid(),false)
    worker.finish("canceled")
    eq(#base.downloads,count)
    eq(lastJob.finished,true)
end
-- Close between two files, after the worker finished but before the next tick.
base.downloads = { first, second }
base:downloadDownloadList()
local prior = started
worker.finish("complete")
manager:close(lastJob.window)
later()
eq(started, prior)
eq(#base.downloads, 1)
eq(base.downloads[1], second)
local lfs = require("libs/libkoreader-lfs")
local version, initial = 1, started
lfs.attributes = function() return {ino=version, size=10, modification=1} end
base:checkDownloadFile("/Books/test.epub","url")
eq(stack[#stack].widget.spec.title, "Replace file?")
version = 2
stack[#stack].widget:activate("primary")
eq(started,initial)
T.check((stack[#stack].widget.spec.body or ""):find("changed",1,true), "explain the changed file")
stack[#stack].widget:close()
base:checkDownloadFile("/Books/test.epub","url")
stack[#stack].widget:activate("primary")
eq(started,initial+1)
eq(worker.canSave(),true)
version = 3
eq(worker.canSave(),false)
worker.finish("failed","changed")
T.check((stack[#stack].widget.spec.body or ""):find("changed",1,true), "explain a change during download")
T.finish()
