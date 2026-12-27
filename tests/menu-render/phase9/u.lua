-- KOBO_RENDER_SCRIPT=.../phase9/u.lua. The Storage page in the panel, over an invented library.
-- Use the same dummy framebuffer and PNG transport as render.lua. Set STORAGE_STATES in a scene
-- wrapper to draw only some of the states.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", screen_saver_mode = false }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local Geom
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
step("uimanager")
local labels = dofile("/labels.lua")
local Kobo = dofile("/patches/KoboMenuPanel.lua")
Kobo.plan = dofile("/patches/kobo-menu-plan.lua")
step("panel module")

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end

local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
local theme = package.loaded.kobo_theme
theme.set("palette", "oak")
theme.set("intensity", "vivid")
theme.set("bars", true)

-- The storage: path → bytes, with every folder above a file.
local MB, HOME = 1000000, "/library"
local files, readable, total, free
local lfs = require("libs/libkoreader-lfs")
local attributes, dir = lfs.attributes, lfs.dir
local function invented(path) return path:sub(1, #HOME) == HOME or path:sub(1, 8) == "/plugins" end
local function found(path)
    if files[path] then return { mode = "file", size = files[path] } end
    for file in pairs(files) do if file:sub(1, #path + 1) == path .. "/" then return { mode = "directory", size = 0 } end end
    return path == HOME and { mode = "directory", size = 0 } or nil
end
lfs.attributes = function(path, field)
    if not invented(path) then return attributes(path, field) end
    local entry = readable and found(path)
    if type(field) == "string" then return entry and entry[field] or nil end
    return entry or nil
end
local links = lfs.symlinkattributes
lfs.symlinkattributes = function(path, field)
    if invented(path) then return lfs.attributes(path, field) end
    return links(path, field)
end
lfs.dir = function(path)
    if not invented(path) then return dir(path) end
    local names, seen = {}, {}
    for file in pairs(files) do
        local name = file:sub(1, #path + 1) == path .. "/" and file:sub(#path + 2):match("^[^/]+")
        if name and not seen[name] then seen[name], names[#names + 1] = true, name end
    end
    local i = 0
    return function() i = i + 1; return names[i] end
end
require("ffi/util").df = function() return total, free end
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return HOME end }
package.loaded["document/documentregistry"] = { hasProvider = function() return true end,
    isImageFile = function(_, name) return name:match("%.epub$") == nil end }
package.loaded.docsettings = { hasSidecarFile = function() return false end }
package.loaded.pluginloader = { getPluginInstance = function(_, name)
    return name == "audiobook" and { path = "/plugins/audiobook",
        _overlayCacheModule = function() return { _simpleHash = function(_, path) return (path:gsub("%W", "")) end } end,
        _removeOverlayCacheFor = function(_, path)
            for file in pairs(files) do if file:find("/overlays/" .. path:gsub("%W", ""), 1, true) then files[file] = nil end end
        end } or nil
end }

-- The books of the approved drawing: title, MB, from Storyteller, MB of prepared narration.
local LONG = "The Cartographer’s Daughters and the Island That Would Not Hold Still, Not Even for the Census Takers of the Northern Harbors"
local LIBRARY = { { "Paper Mountains", 1300, true, 1200 }, { "Small Weather", 1100, true }, { "Lanterns for Otters", 1000, true },
    { "A Field Guide to Silence", 900, false, 800 }, { "Letters to the Harbor", 900, true }, { "Postcards from an Attic Sea", 800, true },
    { "A Map of Tides", 700, true }, { "Salt and Moss", 600, true }, { "The Mapmaking Moth’s Aunt", 124 },
    { "Nine Quiet Kettles", 48 }, { "Hours of Glass", 22 }, { "A Hollow Sky", 6 } }
local MANY = { { "Nineteen Ways to Fold a Cloud", 2100 }, { "The Orchard Behind the Clock", 1900 }, { "Eleven Doors to Tuesday", 1800 },
    { "The Beekeeper’s Second Atlas", 1700 }, { "A Harbor of Paper Herons", 1600 }, { "The Winter Cartographer’s Hat", 1500 },
    { "An Almanac of Borrowed Echoes", 1400 }, { "Where the Ferries Nap", 1300 }, { "Small Fires for Long Geese", 1200 },
    { "The Tin Astronomer’s Umbrella", 1100 }, { "Moss, Thunder, Marmalade", 900 }, { "The Lamplighter’s Day Off", 800 },
    { "A Grammar of Puddles", 700 } }
local home
local function pathOf(title) return HOME .. "/" .. title:gsub("[^%w ]", "") .. ".epub" end
local function library(state)
    files, readable, total, free = {}, true, 29000 * MB, 29000 * MB - 2000 * MB
    home = { state = { books = {}, downloads = {} }, eligible = {}, busy = {} }
    function home:downloadedBook(path) return files[path] and self.eligible[path] or nil end
    function home:removalBlocked(path) return self.busy[path] end
    function home:rebuild() end
    function home:takeDownload(path)
        if state == "failed" then return nil, "failed" end
        free, files[path] = free + files[path] + 1200 * MB, nil
        return true
    end
    local function add(title, mb, storyteller, copy)
        local path = pathOf(title)
        files[path], free = mb * MB, free - mb * MB
        local book = { uuid = title, title = title, format = "readaloud" }
        if storyteller then
            table.insert(home.state.books, book)
            home.state.downloads[title], home.eligible[path] = { path = path, book = book }, book
        end
        if copy and state ~= "full" then
            files["/plugins/audiobook/cache/overlays/" .. path:gsub("%W", "") .. "/1.mp4"] = copy * MB
            free = free - copy * MB
        end
    end
    files["/plugins/audiobook/cache/overlays/other/1.mp4"] = 100 * MB
    for _, book in ipairs(state == "empty" and {} or LIBRARY) do
        if state ~= "none" or not book[3] then
            local long = (state == "long" or state == "ask-long") and book[1] == "Small Weather"
            add(long and LONG or book[1], book[2], book[3], book[4])
        end
    end
    if state == "full" then
        for _, book in ipairs(MANY) do add(book[1], book[2], true) end
        add("The Amber House", 900, true)
    end
    if state ~= "none" and state ~= "empty" and state ~= "full" then
        files["/library/.part"], free = 400 * MB, free - 400 * MB
        home.state["download:amber"] = { book = { uuid = "amber", title = "The Amber House" }, partial = "/library/.part",
            expected_size = 900 * MB }
    end
    readable = state ~= "unreadable"
end

-- The Spanish of the drawing, to test the length.
local SPANISH = { ["Storage"] = "Almacenamiento", ["%1 available"] = "%1 disponibles", ["available"] = "disponibles",
    ["%1 of %2 used"] = "%1 de %2 en uso", ["Storyteller books"] = "Libros de Storyteller", ["Other books"] = "Otros libros",
    ["Temporary copies"] = "Copias temporales", ["Everything else"] = "Todo lo demás",
    ["About %1 can be freed by removing Storyteller downloads."] = "Se pueden liberar unos %1 al quitar descargas de Storyteller.",
    ["Almost full. When it starts, Fern clears prepared narration, except the open book’s."] =
        "Casi lleno. Al arrancar, Fern borra la narración preparada, salvo la del libro abierto.",
    ["Books, largest first"] = "Libros, de mayor a menor", ["Storyteller, with narration"] = "De Storyteller, con narración",
    ["Not from Storyteller"] = "No es de Storyteller", ["Storyteller, %1 of %2"] = "De Storyteller, %1 de %2",
    ["Open"] = "Abierto", ["Playing"] = "Reproduciendo", ["Downloading"] = "Descargando", ["Remove"] = "Quitar", ["Cancel"] = "Cancelar",
    ["Remove the download of “%1”?"] = "¿Quitar la descarga de «%1»?",
    ["%1 Your reading progress, notes, highlights and collections stay. The book stays in Storyteller. Download it again over Wi-Fi (%2)."] =
        "%1 Tu progreso de lectura, las notas, los subrayados y las colecciones se quedan. El libro sigue en Storyteller. Se vuelve a descargar por Wi-Fi (%2).",
    ["This frees about %1: the book (%2) and its temporary copies (%3)."] = "Se liberan unos %1: el libro (%2) y sus copias temporales (%3)." }
local gettext, words = require("gettext"), nil
package.loaded.gettext = setmetatable({}, { __index = gettext, __call = function(_, text) return words and words[text] or gettext(text) end })

local windows = {}
local later = {}
UIManager.show = function(_, window) windows[#windows + 1] = window end
UIManager.setDirty = function() end
UIManager.close = function(_, window)
    for i, other in ipairs(windows) do if other == window then table.remove(windows, i) break end end
    window:handleEvent(require("ui/event"):new("CloseWidget"))
end
UIManager.scheduleIn = function(_, _, run) later[#later + 1] = run end
UIManager.unschedule = function() end

local function draw(state, wide, night)
    W, H = wide and 1680 or 1264, wide and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    theme.invalidate()
    words = state:find("^spanish") and SPANISH or nil
    local kind = state:gsub("^spanish%-?", "")
    library(kind)
    package.loaded.fern_storage, package.loaded.fern_panel_pages = nil, nil
    local Storage = dofile("/patches/FernStorage.lua")
    windows, later = {}, {}
    local ui, panel = { file_chooser = { path = HOME, _storyteller_home = home } }, nil
    local items = {}
    for _, id in ipairs{ "history", "collections", "library_grid_layout", "library_reading_progress", "exit" } do
        items[#items + 1] = { id = id, text = labels[id] or id }
    end
    local function current() return panel end
    local tabs, exit = Kobo.build("home", ui, { items }, { tabs = Screens.home(ui, current), panel_ref = current })
    panel = Kobo.Panel:new{ host = "home", ui = ui, top = StatusBar.height(), tab_item_table = tabs, exit_item = exit, not_shown = true }
    panel.not_shown, panel.visible = nil, true
    panel:updateItems(1)
    local function page() for _, w in ipairs(panel.widgets) do if w.controls and w.items then return w end end end
    local function finish()
        local guard = 0
        while #later > 0 and guard < 5000 do table.remove(later, 1)(); guard = guard + 1 end
    end
    if kind ~= "row" then
        assert(Storage.open(panel))
        if kind ~= "measuring" then finish() end
    end
    if kind == "busy" then
        home.busy[pathOf("Paper Mountains")], home.busy[pathOf("Small Weather")] = "playing", "open"
        home.busy[pathOf("Lanterns for Otters")] = "downloading"
        panel:updateItems(1)
    elseif kind == "ask" or kind == "failed" or kind == "removed" or kind == "open" then
        if kind == "open" then home.busy[pathOf("Paper Mountains")] = "open" end
        page():activate("remove:" .. pathOf("Paper Mountains"))
        if kind == "failed" or kind == "removed" then windows[#windows]:activate("primary") end
    elseif kind == "ask-long" then
        page():activate("remove:" .. pathOf(LONG))
    elseif kind == "last" then
        while page():control("next") and page():control("next").enabled do page():activate("next") end
    end
    screen.bb:setInverse(night and 1 or 0)
    screen.bb:fill(BB.COLOR_WHITE)
    local bar = StatusBar:new{ width = W, host = { handleEvent = function() end }, show_parent = panel, popups = radios }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
    panel:paintTo(screen.bb, 0, 0)
    for _, window in ipairs(windows) do window:paintTo(screen.bb, 0, 0) end
    screen.bb:setInverse(0)
    assert(panel.dimen.h + panel.top <= H)
    local name = (wide and "land-" or "up-") .. (night and "night-" or "light-") .. (state == "" and "spanish" or state)
    print("KOBO_GEOM " .. name .. " " .. panel.dimen.h)
    emit(name)
    panel:freeWidgets()
end
for _, state in ipairs(STORAGE_STATES or { "row", "usual", "last", "full", "measuring", "unreadable", "empty", "none", "long", "ask",
        "ask-long", "busy", "open", "failed", "removed", "spanish-row", "spanish-usual", "spanish-full", "spanish-busy", "spanish-ask" }) do
    for _, wide in ipairs{ false, true } do
        for _, night in ipairs{ false, true } do draw(state, wide, night) end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
