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
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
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
local C = assert(dofile("/patches/2-fern-cloud.lua"))
local F = assert(package.loaded.fern_file_actions)
local Window = package.loaded.fern_window
local STATES = {}
local function scene(name, run) STATES[#STATES+1] = {name, run} end
local function form(title, fields)
    return show(class("multiinputdialog"):new{ title = title, fields = fields, buttons = { {
        button("Cancel", { id = "close" }), button("Info"), button("Save") } } }, true)
end
local name = "Tide tables.pdf"
local long = "Cuaderno de navegación por las costas y las islas del Atlántico sur, con todas las cartas revisadas.pdf"
G_reader_settings:saveSetting("lastdir", "/Books")
local book = { text = name, filesize = 116736, url = "/tables.pdf", is_file = true }
local function browser()
    local base = require("cloudstorage"):new{ title = "Cloud storage+", subtitle = "",
        servers = { { type = "webdav", name = "Charts", url = "/", sync_source_folder = "/Charts", sync_dest_folder = "/Books" },
            { type = "dropbox", name = "Letters" } },
        providers = { webdav = { name = "WebDAV", downloadFile = noop, uploadFile = noop, createFolder = noop },
            dropbox = { name = "Dropbox" } },
        settings = require("luasettings"):wrap{ default_server = 1 }, _manager = { ui = {} } }
    assert(base._fern_view)
    base:initServer(1)
    base.server_idx, base.provider.base = 1, base
    return base
end
local Cloud = plugins.load("cloudstorage", "/patches/plugins")
Cloud.providers = {}
local manager = plugins.new(Cloud, host)
scene("servers", function()
    local sample = browser()
    manager.providers, manager.servers = sample.providers, sample.servers
    manager.settings = require("luasettings"):wrap{}
    manager:onShowCloudStorageList()
    assert(UIManager._window_stack[1].widget._fern_view)
end)
scene("files", function()
    local base = browser()
    base.paths[1] = { url = "/" }
    base:switchItemTable("Charts", { { text = "Notes", is_folder = true }, book })
    show(base)
end)
scene("legacy", function()
    local legacy = require("apps/cloudstorage/cloudstorage")
    local saved = require("luasettings"):wrap{ cs_servers = { { name = "Charts", type = "ftp", url = "/" } } }
    local base = legacy:new{ readSettings = function() return saved end }
    assert(base._fern_view and base.item_table[1].text == "Charts")
    show(base)
end)
scene("download", function()
    browser():showFileDownloadDialog(book)
    assert(UIManager._window_stack[1].widget._fern_files)
end)
scene("actions", function()
    local base = browser()
    base.paths[1] = { url = "/" }
    base:showPlusCloudDialog()
end)
scene("arrange", function()
    local base = show(browser())
    base:showPlusRootDialog()
    local dlg = UIManager._window_stack[#UIManager._window_stack].widget
    dlg.buttons[#dlg.buttons][1].callback()
    local sort = UIManager._window_stack[#UIManager._window_stack].widget
    assert(sort._fern_canvas, "native arrangement still visible")
    sort:moveRow(1, 1)
    assert(sort.item_table[1].text == "Letters")
end)
scene("sort", function()
    local base = browser()
    base.paths[1] = {url="/"}
    show(base)
    base:showPlusCloudDialog()
    local dlg = UIManager._window_stack[#UIManager._window_stack].widget
    dlg:activate("row4")
    local sort = UIManager._window_stack[#UIManager._window_stack].widget
    assert(sort.spec.title == "Sort by" and sort:control("cancel"))
end)
scene("sync", function() browser():showSyncSettingsDialog{ server_idx = 1 } end)
scene("account", function()
    form("WebDAV server settings", { {text="Charts",hint="Name"}, {text="https://example.invalid",hint="Address"},
        {text="Morgan",hint="Username"}, {text="example",hint="Password",text_type="password"}, {text="/Books",hint="Start folder"} })
end)
scene("downloading", function() show(C.progress({ name = name, size = 116736, bytes = 51400 }, noop)) end)
scene("unknown", function() show(C.progress({ name = long, bytes = 51400 }, noop)) end)
scene("several", function() show(C.progress({ name = name, index = 2, total = 5 }, noop)) end)
for _, state in ipairs{ "complete", "canceled", "failed" } do
    scene(state, function() show(C.result(name, state, noop, noop)) end)
end
scene("empty", function() local base = browser(); base:switchItemTable("Cloud storage+", {}); show(base) end)
scene("offline", function() show(class("infomessage"):new{ text = "Could not fetch server's content.\nPlease check your configuration or network connection." }) end)
scene("paused", function() show(C.paused(noop, noop)) end)
scene("stopped", function() show(C.summary("Downloaded 2 files.", "stopped")) end)
scene("synced", function() show(C.summary("Downloaded 12 files.", "sync")) end)
scene("replace", function() Window.question{title="Replace file?",consequence=name,primary=Window.primary("Replace",noop)} end)
scene("remove", function() show(class("confirmbox"):new{ text="Remove this server?\n\nCharts",ok_text="Remove",ok_callback=noop }) end)
scene("dropbox", function()
    local d = form("Dropbox server settings", {{hint="Name"}, {text="example",hint="Token"}, {text="example",hint="App key and secret"}})
    assert(d.fields[2].text_type=="password" and d.fields[3].text_type=="password")
end)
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
