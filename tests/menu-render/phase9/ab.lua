-- KOBO_RENDER_SCRIPT=phase9/ab.lua. Audiobookshelf's lists, windows and waits, with an invented server.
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
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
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
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local UIManager = require("ui/uimanager")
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
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
UIManager.setDirty = function() end
-- The render image omits l10n. These stand in for a longer language.
local spanish, words = nil, { ["Libraries"] = "Bibliotecas de audiolibros", ["Search"] = "Buscar", ["Refresh list"] = "Actualizar la lista",
    ["Not connected"] = "Sin conexión con el servidor", ["Log in to Audiobookshelf first."] = "Primero inicia sesión en Audiobookshelf para ver las bibliotecas de tu servidor.",
    ["Log in"] = "Iniciar sesión", ["No results."] = "No se encontró nada.", ["Search again"] = "Buscar otra vez",
    ["Downloaded items"] = "Audiolibros descargados", ["No downloaded items"] = "No hay audiolibros descargados",
    ["Choose an item in a library to save it."] = "Elige un audiolibro en una biblioteca para guardarlo en el Kobo.",
    ["Close"] = "Cerrar", ["Download"] = "Descargar", ["Delete"] = "Eliminar", ["Play"] = "Reproducir", ["Cancel"] = "Cancelar",
    ["Audio file missing"] = "Falta el archivo de audio", ["Download it again."] = "Descárgalo otra vez.",
    ["Delete “%1”?"] = "¿Eliminar «%1»?", ["This removes the downloaded audio files from the Kobo."] = "Se eliminarán del Kobo los archivos de audio descargados.",
    ["Loading items…"] = "Cargando los audiolibros…", ["Searching for “%1”…"] = "Buscando «%1»…", ["Downloading…"] = "Descargando…",
    ["Syncing progress…"] = "Sincronizando el progreso…", ["Download failed for file %1."] = "No se pudo descargar el archivo %1.",
    ["No response from the server. Check Wi-Fi, then tap Retry."] = "El servidor no responde. Comprueba el wifi y toca Reintentar.",
    ["There is not enough space on the Kobo. Free some, then download it again."] = "No hay espacio suficiente en el Kobo. Libera un poco y descárgalo otra vez.",
    ["Retry"] = "Reintentar", ["Hide"] = "Ocultar", ["It goes on if you hide this."] = "Continúa aunque ocultes esta ventana.",
    ["Can’t be stopped."] = "No se puede detener.", ["Downloaded"] = "Descargado", ["Username"] = "Nombre de usuario", ["Password"] = "Contraseña",
    ["Item deleted."] = "Audiolibro eliminado.", ["Login failed: wrong name or password."] = "No se pudo iniciar sesión: el nombre o la contraseña no son correctos.",
    ["Server URL"] = "Dirección del servidor", ["Save"] = "Guardar" }
local gettext = require("gettext")
local function say(text) return spanish and words[text] or text end
package.loaded.audiobook_gettext = say
getmetatable(gettext).__call = function(_, text) return say(text) end
local pending = {}
UIManager.scheduleIn = function(_, _, run) pending[#pending + 1] = run end
UIManager.unschedule = function() end
UIManager.forceRePaint = function() end
local function go(times) for _ = 1, times or 1 do table.remove(pending, 1)() end end
for key, file in pairs(require("ui/font").fontmap) do -- the image leaves these out
    if file:find("DroidSansMono", 1, true) then require("ui/font").fontmap[key] = "NotoSans-Regular.ttf" end
end
dofile("/patches/FernWindow.lua")
dofile("/patches/FernWait.lua")
-- With the dialogs package beside these patches its frame is drawn, and otherwise the stock one.
local forms = io.open("/patches/FernFields.lua")
if forms then
    forms:close()
    for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-dialogs-lists", "2-fern-dialogs-shared" }) do
        local loaded, why = pcall(dofile, "/patches/" .. name .. ".lua")
        if not loaded then print("KOBO_BAD " .. name .. " " .. tostring(why)) end
    end
end

-- The plugin's folder: its screens above a server, an index and a sync that answer from here.
local lfs = require("libs/libkoreader-lfs")
require("libs/libkoreader-lfs").mkdir("/tmp/abs")
local function write(name, text) local f = assert(io.open("/tmp/abs/" .. name .. ".lua", "w")); f:write(text); f:close() end
write("absclient", "return { new = function() return KOBO_CLIENT end }")
write("abscache", "return { new = function() return KOBO_CACHE end }")
write("abssync", "return { new = function() return { syncAllLocalItems = function() return KOBO_SYNC end } end }")
local LONG = "The Keeper of the Ninth Marker Counts Every Boat That Never Came Back to the Harbor"
local saved, titles, count, broken = {}, nil, 3, nil
local case_number = 0
local function cacheDirectory(id)
    local folder = KOBO_CACHE.cache_dir .. "/" .. case_number .. "-" .. id
    if lfs.attributes(folder, "mode") ~= "directory" then
        assert(lfs.mkdir(folder))
        assert(lfs.mkdir(folder .. "/audio"))
        -- The render machine has no shell to make the download staging directory.
        assert(lfs.mkdir(folder .. "/download"))
    end
    return folder
end
local function item(i)
    local long = spanish and i == 2
    local t = titles[(i - 1) % 3 + 1]
    return { id = tostring(i), size = 212 * 1048576, media = { duration = t[3], metadata = {
        title = long and LONG or t[1], authorName = long and "Ivo Marrash, Pell Arrowin and the Harbor Reading Circle, with notes by Sasha Wren" or t[2] } } }
end
titles = { { "A Hollow Sky", "Sasha Wren", 29520 }, { "Nine Quiet Kettles", "Ivo Marrash", 24000 }, { "Lanterns for Otters", "Pell Arrowin", 39900 } }
KOBO_CLIENT = { server_url = "https://audio.example",
    getLibraries = function() return { { id = "1", name = "Audiobooks" }, { id = "2", name = "Podcasts" } } end,
    getLibraryItems = function(_, _, size, page)
        local list = {}
        for i = page * size + 1, math.min(count, (page + 1) * size) do list[#list + 1] = item(i) end
        return { results = list, total = count }
    end,
    getAllLibraryItems = function(_, _) return { results = { item(1), item(2), item(3) }, total = 3 } end,
    getItemDetails = function(_, id) return { media = { metadata = item(tonumber(id)).media.metadata, audioFiles = {
        { ino = 1 }, { ino = 2 }, { ino = 3 } } } } end,
    getCoverUrl = function() return "cover" end,
    login = function() return nil, nil, "Authentication failed. Please log in again." end,
    downloadFile = function(_, url, path)
        if broken and url:find("/file/2/", 1, true) then return false, "Network error: " .. broken end
        local from, to = assert(io.open("/cover.jpg", "rb")), assert(io.open(path, "wb"))
        to:write(from:read("*a")); from:close(); to:close()
        return true
    end }
KOBO_CACHE = { cache_dir = "/tmp/abs", _loadIndex = function() end, count = function() return 1 end,
    isDownloaded = function(_, id) return saved[id] end, getCoverPath = function() return "/cover.jpg" end,
    getItem = function(_, id) local t = item(tonumber(id)); return { title = t.media.metadata.title, author = "", audio_files = {} } end,
    getFirstAudioPath = function() return "/tmp/abs/none.mp3" end, addItem = function() return true end,
    getAudioPaths = function(self, id) return saved[id] and { self:getFirstAudioPath(id) } or nil end,
    getItemCacheDir = function(_, id) return cacheDirectory(id) end,
    getItemAudioDir = function(_, id) return cacheDirectory(id) .. "/audio" end,
    listCachedItems = function()
        local list = {}
        for i = 1, 3 do if saved[tostring(i)] then
            local m = item(i).media
            list[#list + 1] = { id = tostring(i), title = m.metadata.title, author = m.metadata.authorName, duration = m.duration }
        end end
        return list
    end }
local Browse = dofile("/patches/audiobook/absbrowse.lua")
local store, plugin
local function top() return UIManager._window_stack[#UIManager._window_stack].widget end
local function tap(id) assert(top():control(id), "no " .. id); top():activate(id) end
local function fresh()
    case_number = case_number + 1
    saved, count, broken, pending, store = { ["1"] = true }, 3, nil, {}, { abs_server_url = "https://audio.example", abs_api_token = "t" }
    KOBO_SYNC = true
    package.loaded.fern_abs = nil
    plugin = { path = "/tmp/abs", _init_ok = true, media_sync = {}, getSetting = function(_, key, default) return store[key] or default end,
        setSetting = function() end }
    Browse = dofile("/patches/audiobook/absbrowse.lua")
end
local function libraries() Browse._browseLibraries(plugin, KOBO_CACHE); go() end
local function items() libraries(); tap("row:1"); go() end
local function detail(n) items(); tap("row:" .. n) end
local function search(words_) items(); Browse._runSearch(plugin, KOBO_CLIENT, KOBO_CACHE, "1", words_) end
local function form() -- its keyboard is above it
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.input_fields then return w end
    end
end
local STATES = {
    { "libraries", function() items(); top():onBack() end },
    { "not-connected", function() store.abs_api_token = nil; Browse._browseLibraries(plugin, KOBO_CACHE) end },
    { "items", items },
    { "items-many", function() count = 230; items(); tap("next") end },
    { "items-empty", function() count = 0; items() end },
    { "search", function() items(); tap("search") end },
    { "results", function() search(spanish and "keeper" or "kettles"); go() end },
    { "results-empty", function() search("kettel"); go() end },
    { "detail", function() detail(2) end },
    { "detail-saved", function() saved["2"] = true; detail(2) end },
    { "local", function() saved["2"] = true; Browse._showDownloadedItems(plugin, KOBO_CACHE) end },
    { "local-empty", function() saved = {}; Browse._showDownloadedItems(plugin, KOBO_CACHE) end },
    { "missing", function() Browse._showDownloadedItems(plugin, KOBO_CACHE); tap("row:1") end },
    { "delete", function() saved["2"] = true; Browse._showDownloadedItems(plugin, KOBO_CACHE); top():activate("row:2", true) end },
    { "login", function() store.abs_api_token = nil; Browse._showLoginDialog(plugin) end },
    { "login-failed", function()
        store.abs_api_token = nil
        Browse._showLoginDialog(plugin)
        form().input_fields[1]:setText("reader")
        form().input_fields[2]:setText("wrong")
        for _, b in ipairs(form().buttons[1]) do if b.is_enter_default then b.callback() end end
        go()
    end },
    { "address", function() Browse._showServerSettings(plugin) end },
    { "wait-items", function() libraries(); tap("row:1") end },
    { "wait-search", function() search("kettles") end },
    { "wait-download", function() detail(2); tap("primary"); go(2) end },
    { "wait-sync", function() Browse._manualSync(plugin) end },
    { "failed-download", function() broken = "timeout"; detail(2); tap("primary"); go(3) end },
    { "failed-space", function() broken = "No space left on device"; detail(2); tap("primary"); go(3) end },
    { "failed-items", function()
        libraries()
        local ask = KOBO_CLIENT.getLibraryItems
        KOBO_CLIENT.getLibraryItems = function() return nil, "Network error: timeout" end
        tap("row:1"); go()
        KOBO_CLIENT.getLibraryItems = ask
    end },
    { "downloaded", function() detail(2); tap("primary"); go(5) end },
    { "synced", function() Browse._manualSync(plugin); go() end },
    { "deleted", function()
        Browse._showDownloadedItems(plugin, KOBO_CACHE); KOBO_CACHE.deleteItem = function() saved = {} end
        top():activate("row:1", true); tap("primary")
    end },
}
local Font = require("ui/font")
local TextBox = require("ui/widget/textboxwidget")
local page = ("The harbor woke slowly. A single lamp burned at the end of the pier, and the water held its light without a ripple. "):rep(40)
local prefix
local function clear()
    while #UIManager._window_stack > 0 do UIManager:close(UIManager._window_stack[#UIManager._window_stack].widget) end
end
local function shoot(name)
    screen.bb:fill(BB.COLOR_WHITE)
    local text = TextBox:new{ text = page, face = Font:getFace("NotoSerif-Regular.ttf", 17), width = W - 80, height = H - 80 }
    text:paintTo(screen.bb, 40, 40)
    text:free()
    for _i, window in ipairs(UIManager._window_stack) do
        local d = window.widget.dimen
        assert(not d or d.x + d.w <= W and d.y + d.h <= H, name .. " exceeds screen")
        window.widget:paintTo(screen.bb, window.x, window.y)
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    clear()
end
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "sage")
        Theme.invalidate()
        prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        for _, long in ipairs({ false, true }) do
            if not (night and long) then
                spanish = long
                for _, state in ipairs(STATES) do
                    fresh()
                    state[2]()
                    shoot(state[1] .. (long and "-long" or ""))
                end
            end
        end
    end
end
end)
if not ok then print("KOBO_ERROR " .. tostring(err)) end
print("KOBO_TEST_EXIT=" .. (ok and 0 or 1))
