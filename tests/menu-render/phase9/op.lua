-- Stage the plugins listed below and use KOBO_RENDER_ICONS for the status bar.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ONLY = SERVICE_STATES
local SHAPES = { "up-light", "up-night", "land-light", "land-night" }
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { total_standby_time = 0, total_suspend_time = 0, display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.isColorEnabled = function() return true end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
local power = setmetatable({ getCapacity = function() return 72 end },
    { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true, hasClipboard = true, hasKeys = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {}, setClipboardText = function() end,
        getClipboardText = function() return "" end, hasClipboardText = function() return false end,
        inhibitInputUntil = function() end } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do -- the image holds Noto only
    Font.fontmap[key] = "NotoSans-Regular.ttf"
end
for i, name in pairs(Font.fallbacks) do
    if name == "nerdfonts/symbols.ttf" or name:match("^freefont/") then
        Font.fallbacks[i] = "../patches/" .. name:match("[^/]+$")
    end
end
local UIManager = require("ui/uimanager")
local TextBoxWidget = require("ui/widget/textboxwidget")
local function noop() end
for _, name in ipairs({ "scheduleIn", "nextTick", "tickAfterNext", "unschedule", "forceRePaint", "setDirty",
    "broadcastEvent", "preventStandby", "allowStandby" }) do UIManager[name] = noop end

local Theme = dofile("/patches/KoboThemeLoad.lua") or package.loaded.kobo_theme
Theme = package.loaded.kobo_theme or Theme
for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-dialogs-lists", "2-fern-dialogs-shared",
    "2-fern-dialogs-quiet" }) do
    local done, why = pcall(dofile, "/patches/" .. name .. ".lua")
    if not done then print("KOBO_BAD " .. name .. " " .. tostring(why)) end
end
pcall(dofile, "/patches/KoboUndo.lua")
-- The stock dialog opens when a hook fails, so a fallback counts as a fault.
local logger = require("logger")
local warn = logger.warn
logger.warn = function(...)
    local text = { ... }
    for i = 1, select("#", ...) do text[i] = tostring(text[i]) end
    text = table.concat(text, " ")
    if text:find("Fern dialogs", 1, true) then print("KOBO_BAD " .. text) end
    return warn(...)
end

local b64 = require("mime").b64
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end

local PAGE = ("The tide had gone out further than anyone in the village could remember. Boats lay on their "
    .. "sides in the grey mud, and the gulls walked between them as if they owned the harbour now. Mara stood "
    .. "at the end of the pier with her hands in her pockets and counted the posts that had never been dry in "
    .. "her lifetime. Seventeen. Eighteen. The last one was green to the top.\n\n")
local function page()
    screen.bb:fill(BB.COLOR_WHITE)
    local text = TextBoxWidget:new{ text = PAGE:sub(1,145), face = Font:getFace("NotoSerif-Regular.ttf", 21),
        width = W - 160, height = H - 120, alignment = "justify" }
    text:paintTo(screen.bb, 80, 120)
    text:free()
end

local function show(widget, keyboard)
    UIManager:show(widget)
    if keyboard then widget:onShowKeyboard() end
    return widget
end
local class = function(name) return require("ui/widget/" .. name) end
local function button(text, more)
    local b = { text = text, callback = noop }
    for k, v in pairs(more or {}) do b[k] = v end
    return b
end
-- Include the pinned cloudstorage.koplugin and opds.koplugin directories in
-- /patches/plugins when using the small ARM image (it excludes plugins).
package.path = "/patches/plugins/cloudstorage.koplugin/?.lua;/patches/plugins/opds.koplugin/?.lua;" .. package.path
package.loaded["ui/network/manager"] = { willRerunWhenOnline = noop, willRerunWhenConnected = noop }
package.loaded["ui/widget/networksetting"] = {}
package.loaded["apps/reader/readerui"] = {}
package.loaded["apps/filemanager/filemanager"] = {}
require("document/documentregistry").hasProvider = function() return true end
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
local plugins = dofile("/patches/stock-plugin.lua")()
package.loaded.dispatcher = { registerAction = noop }
local host = { menu = { registerToMainMenu = noop }, folder_shortcuts = { registerShortcut = noop } }
dofile("/patches/2-fern-hardcover-stock.lua")
local C = assert(dofile("/patches/2-fern-services.lua"))
local F = assert(package.loaded.fern_file_actions)
local Window, Wait = package.loaded.fern_window, package.loaded.fern_wait
local STATES = {}
local function scene(name, run) STATES[#STATES+1] = {name, run} end
G_reader_settings:saveSetting("lastdir", "/Books")
local OPDS = plugins.load("opds", "/patches/plugins")
local function catalog()
    local manager = plugins.new(OPDS, host)
    manager.settings, manager.opds_settings, manager.pending_syncs = {}, {}, {}
    manager.servers = {
        {title = "Harbor Library", url = "https://example.invalid/opds"},
        {title = "Biblioteca de cartas de navegación del Atlántico sur con notas de lectores y editores"} }
    manager.downloads = { {file="/Books/Maps.epub",catalog="Harbor Library"} }
    local menu = {}
    manager:addToMainMenu(menu)
    menu.opds.callback()
    local base = assert(manager.opds_browser)
    assert(base._fern_view)
    return base
end
local item = { title = "The lanterns", text = "The lanterns", author = "Alex Moss", content = "Description",
    acquisitions = { { href = "https://example.invalid/books/lanterns.epub" } } }
scene("catalog", function() catalog() end)
scene("books", function()
    local b = catalog()
    b.paths[1] = { url = "/" }
    b.catalog_title = "Harbor Library"
    local books = {}
    for i = 1, 20 do books[i] = { title = "Volume " .. i, author = item.author, acquisitions = item.acquisitions } end
    b:switchItemTable(b.catalog_title, books)
    assert(b.page_num > 1)
end)
scene("choices", function()
    local b = catalog()
    b:showDownloads(item)
    assert(b.download_dialog:control("primary").hold)
end)
scene("downloads", function() catalog():showDownloadList() end)
scene("filters", function()
    catalog():showFacetLinkList("Language", {
        { title = "English", ["thr:count"] = "10", ["opds:activeFacet"] = "true" },
        { title = "Spanish", ["thr:count"] = "12" },
    })
    assert(UIManager._window_stack[2].widget._fern_view)
end)
scene("account", function() catalog():addEditCatalog() end)
scene("search", function() local b = catalog(); b:searchCatalog("") end)
scene("question", function() catalog():confirmDownloadDownloadList() end)
scene("menu", function() catalog():showOPDSMenu() end)
scene("sync-lists", function() Wait.show({ kind="opdslists", title="Synchronizing lists…" }, "running") end)
scene("list-error", function()
    local b = catalog()
    b.settings = { sync_dir = "/Books" }
    b.fillPendingSyncs = function() error("offline") end
    b:checkSyncDownload(2)
end)
scene("duplicates", function()
    local b = catalog()
    b.pending_syncs, b.sync_server_list = {{ file="/cover.jpg", catalog="test" }}, { test=true }
    b:downloadPendingSyncs()
end)
scene("single", function() Wait.show({ kind = "opdsdown", title = "Downloading…", detail = item.title }, "running") end)
scene("multiple", function() Wait.show({ kind = "opdssync", title = "Downloading…", current = 2, total = 6 }, "running", noop) end)
scene("failed", function() Wait.show(C.failure(true, "/Books/Maps.epub"), "failed", noop) end)
scene("partial", function() Wait.show(C.failure(false, "/Books/Maps.epub"), "failed", noop) end)
scene("redirect", function() Wait.show(C.failure(true, "/Books/Maps.epub", true), "failed", noop) end)
scene("full-value", function()
    local page = show(C.feeds{title="Edit Feed", callback_return=noop,
        kv_pairs={{"URL","https://example.invalid/library/news/editions/this-week/international/special-features/local-history/new-releases",callback=noop}}})
    page:onMenuHold(page.item_table[1])
end)
package.loaded.KOSyncClient = {
    new = function(self) return self end,
    get_progress = function(_, _, _, _, callback)
        callback(true, { percentage = 0.51, progress = "there", device = "other" })
    end,
}
local Sync = plugins.load("kosync", "/patches/plugins")
scene("position", function()
    local book = { menu = host.menu, document = { file = "Maps.epub" } }
    book.view = book
    local sync = plugins.new(Sync, book)
    sync.settings = { username = "reader", userkey = "sample", sync_forward = 1 }
    sync.getDocumentDigest = function() return "book" end
    sync.getLastPercent = function() return 0.42 end
    sync.getLastProgress = function() return "here" end
    sync.pull_timestamp = -require("ui/time").s(60)
    sync:getProgress(false, false)
    assert(UIManager._window_stack[1].widget.spec.title == "Another position")
end)
scene("register", function()
    local book = { menu = host.menu, document = { file = "Maps.epub" } }
    book.view = book
    local sync = plugins.new(Sync, book)
    sync:login()
    assert(UIManager._window_stack[1].widget.title == "Progress sync")
end)
scene("wallabag", function()
    local form = show(class("multiinputdialog"):new{title = "Wallabag settings",
        fields = { {hint="Server URL"}, {hint="Client ID"}, {hint="Client secret",text="sample"},
            {hint="Username"}, {hint="Password",text_type="password"} },
        buttons={ {button("Cancel",{id="close"}),button("Info"),button("Apply")} } }, true)
    assert(form.fields[3].text_type == "password")
end)
package.loaded.wireless = { init = noop }
package.loaded.extensions, package.loaded.metadata = {}, {}
local Calibre = plugins.load("calibre", "/patches/plugins")
local function results()
    local manager = plugins.new(Calibre, host)
    local search = require("search")
    search.libraries = { "/Books" }
    search.books = { { title = "Maps and letters", authors = { "Mara" }, tags = {}, rootpath = "/Books", lpath = "Maps.epub", size = 1024 } }
    assert(manager:onCalibreBrowseBy("title"))
    assert(search.search_menu._fern_view)
    search.search_menu.item_table[1].callback()
    assert(search.search_menu.item_table[1].path)
    return search.search_menu
end
scene("calibre", results)
scene("calibre-hold", function()
    local menu = results()
    local info = require("apps/filemanager/filemanagerbookinfo")
    local get = info.getCoverImage
    info.getCoverImage = function()
        local cover = BB.new(300, 450, BB.TYPE_BBRGB32)
        cover:fill(BB.ColorRGB32(226, 217, 183, 255))
        local title = TextBoxWidget:new{ text = "Maps and letters", width = 240,
            face = Font:getFace("NotoSerif-Regular.ttf", 18), alignment = "center" }
        title:paintTo(cover, 30, 100)
        title:free()
        return cover
    end
    menu:onMenuHold(menu.item_table[1])
    info.getCoverImage = get
    assert(UIManager._window_stack[2])
end)
scene("feeds", function() show(C.feeds{title="RSS/Atom feeds",
    kv_pairs={{"https://example.invalid/feed", "",callback=noop},"---",{"Add new feed","",callback=noop}}}) end)
scene("edit", function() show(C.feeds{title="Edit Feed",callback_return=noop,
    kv_pairs={{"URL","https://example.invalid/feed",callback=noop},{"Maximum age","30 days",callback=noop},
        {"HTTP auth password","••••••",callback=noop}}}) end)
scene("empty", function() show(class("menu"):new(F.page({title="Downloads", item_table={}}, C.view("downloads")))) end)
scene("offline", function() show(class("infomessage"):new{ text = "Cannot get catalog. Server response status: offline." }) end)
local drawn = 0
for _, shape in ipairs(SHAPES) do
    local land, night = shape:match("^land") ~= nil, shape:match("night$") ~= nil
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    Theme.set("palette", "oak")
    Theme.invalidate()
    for _, state in ipairs(STATES) do
        if not ONLY or ONLY[state[1]] then
            UIManager._window_stack = {}
            screen.bb:setInverse(night and 1 or 0)
            local good, why = xpcall(function()
                state[2]()
                assert(#UIManager._window_stack > 0, "nothing was shown")
                if night then page() else screen.bb:fill(BB.COLOR_WHITE) end
                local bar = StatusBar:new{ width = W, host = { handleEvent = noop }, reader = night, back = noop, popups = radios }
                bar:paintTo(screen.bb, 0, 0)
                bar:free()
                for _, win in ipairs(UIManager._window_stack) do
                    win.widget:paintTo(screen.bb, win.x or 0, win.y or 0)
                end
                screen.bb:setInverse(0)
                emit(shape .. "-" .. state[1])
                drawn = drawn + 1
            end, function(e) return tostring(e) .. " " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 700) end)
            if not good then print("KOBO_ERROR " .. shape .. "-" .. state[1] .. " " .. tostring(why)) end
        end
    end
end
step("drew " .. drawn)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
