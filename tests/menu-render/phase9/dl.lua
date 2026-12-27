-- KOBO_RENDER_SCRIPT=.../phase9/dl.lua. Home's windows for problems with a download or the catalog, drawn by the real
-- controller and the shared window over an empty screen: every state, upright and landscape, in Light mode and Night mode.
-- The books and the server are invented.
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
dofile("/patches/FernWindow.lua")
step("window")
package.loaded["ui/network/manager"] = { isWifiOn = function() return true end, isConnected = function() return true end }
package.loaded["ui/network/networklistener"] = {}
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/tmp" end }
-- Storyteller Sync is there: Sign in and Server URL have their buttons.
package.loaded.pluginloader = { enabled_plugins = { { name = "storytellersync", getSubMenuItems = function() return {} end,
    showServerUrlDialog = function() end } }, getPluginInstance = function() end }
-- The Spanish of the drawing, to test the length.
local SPANISH = {
    ["Cancel"] = "Cancelar",
    ["Catalog sync failed."] = "No se pudo sincronizar el catálogo.",
    ["Choose another edition"] = "Elegir otra edición",
    ["Close"] = "Cerrar",
    ["Connecting to Wi-Fi…"] = "Conectando al Wi-Fi…",
    ["Couldn’t connect to Wi-Fi."] = "No se pudo conectar al Wi-Fi.",
    ["Couldn’t download the book."] = "No se pudo descargar el libro.",
    ["Couldn’t reach Storyteller."] = "No se pudo llegar a Storyteller.",
    ["Couldn’t read the Storyteller catalog. Home keeps showing the last good one."] = "No se pudo leer el catálogo de Storyteller. Home sigue mostrando el último que funcionó.",
    ["Couldn’t save the downloaded book."] = "No se pudo guardar el libro descargado.",
    ["Couldn’t start catalog sync."] = "No se pudo iniciar la sincronización del catálogo.",
    ["Couldn’t start the download."] = "No se pudo iniciar la descarga.",
    ["Delete a book you’ve finished: hold it and choose More actions › Files & folders › Delete local book. Then tap this one again."] = "Borra un libro que ya terminaste: mantenlo pulsado y elige Más acciones › Archivos y carpetas › Borrar el libro local. Después toca este otra vez.",
    ["Download failed"] = "No se pudo descargar",
    ["Home can’t use this address. Sign-in and reading position work with it:"] = "Home no puede usar esta dirección. El inicio de sesión y la posición de lectura funcionan con ella:",
    ["Home needs an address with HTTPS. Sign-in and reading position work with this one:"] = "Home necesita una dirección con HTTPS. El inicio de sesión y la posición de lectura funcionan con esta:",
    ["How to sign in"] = "Cómo iniciar sesión",
    ["In Storyteller, add the EPUB of this book. Then download it again."] = "En Storyteller, agrega el EPUB de este libro. Después descárgalo otra vez.",
    ["In Storyteller, replace it with a single audio file. Then download it again."] = "En Storyteller, reemplázalo por un solo archivo de audio. Después descárgalo otra vez.",
    ["In Storyteller, replace the EPUB. Then download it again."] = "En Storyteller, reemplaza el EPUB. Después descárgalo otra vez.",
    ["In Storyteller, replace the audio with an M4B, MP3, OGG, FLAC or WAV file. Then download it again."] = "En Storyteller, reemplaza el audio por un archivo M4B, MP3, OGG, FLAC o WAV. Después descárgalo otra vez.",
    ["It left the download queue. Choose Retry to put it back."] = "Salió de la cola. Con Volver a intentar entra otra vez.",
    ["No answer from this address:"] = "Esta dirección no respondió:",
    ["Open the panel and choose Accounts › Storyteller."] = "Abre el panel y elige Cuentas › Storyteller.",
    ["Refreshing the catalog…"] = "Actualizando el catálogo…",
    ["Retry"] = "Volver a intentar",
    ["Server URL"] = "Dirección del servidor",
    ["Sign in"] = "Iniciar sesión",
    ["Sign in from the panel."] = "Inicia sesión desde el panel.",
    ["Sign in to see your Storyteller books."] = "Inicia sesión para ver tus libros de Storyteller.",
    ["Sign in with an account that can open this book."] = "Inicia sesión con una cuenta que pueda abrir este libro.",
    ["Sign-in required."] = "Hay que iniciar sesión.",
    ["Storyteller did not return an EPUB."] = "Storyteller no mandó un EPUB.",
    ["Storyteller didn’t answer. You can still read the books on your Kobo."] = "Storyteller no respondió. Puedes seguir leyendo los libros que están en el Kobo.",
    ["Storyteller rejected the saved sign-in."] = "Storyteller rechazó la sesión guardada.",
    ["Storyteller returned a multi-track audiobook archive."] = "Storyteller mandó un audiolibro en varias pistas.",
    ["Storyteller returned an invalid file checksum."] = "Storyteller mandó un control del archivo que no es válido.",
    ["Storyteller returned an unsupported audiobook format."] = "Storyteller mandó un formato de audiolibro que no se puede usar.",
    ["Storyteller sign-in expired or this account lacks access."] = "La sesión de Storyteller venció o esta cuenta no tiene acceso.",
    ["Sync again"] = "Sincronizar otra vez",
    ["Sync now"] = "Sincronizar ahora",
    ["Text only"] = "Solo texto",
    ["The Storyteller download failed its checksum."] = "La descarga de Storyteller no pasó la verificación.",
    ["The Storyteller download is incomplete."] = "La descarga de Storyteller está incompleta.",
    ["The catalog hasn’t been checked yet."] = "El catálogo todavía no se consultó.",
    ["The catalog on Home may be old. Choose Sync now, then tap the book again."] = "El catálogo de Home puede estar viejo. Elige Sincronizar ahora y toca el libro otra vez.",
    ["The catalog refreshes when it connects. If you cancel, Wi-Fi stays off."] = "El catálogo se actualiza cuando conecta. Si cancelas, el Wi-Fi queda apagado.",
    ["The downloaded file does not contain a readable EPUB."] = "El archivo descargado no tiene un EPUB que se pueda leer.",
    ["The limit is 4 GB per file. In Storyteller, replace it with a smaller one. Then download it again."] = "El límite es 4 GB por archivo. En Storyteller, reemplázalo por uno más chico. Después descárgalo otra vez.",
    ["The problem is in Storyteller. Upload the book there again. Then download it again."] = "El problema está en Storyteller. Vuelve a subir el libro ahí. Después descárgalo otra vez.",
    ["There is no Wi-Fi connection."] = "No hay conexión Wi-Fi.",
    ["There is not enough space to download this book."] = "No hay lugar suficiente para descargar este libro.",
    ["This Storyteller edition cannot be downloaded."] = "Esta edición de Storyteller no se puede descargar.",
    ["This account lacks permission to access this resource. Sign in with another one."] = "Esta cuenta no tiene permiso para abrir este recurso. Inicia sesión con otra.",
    ["This book is too large for the Kobo storage format."] = "Este libro es demasiado grande para el formato de almacenamiento del Kobo.",
    ["This one failed"] = "Esta falló",
    ["Wait a few minutes, then choose Retry."] = "Espera unos minutos y elige Volver a intentar.",
    ["Wi-Fi is off."] = "El Wi-Fi está apagado.",
    ["With narration"] = "Con narración",
    ["You can still read the books on your Kobo. Downloads continue when Wi-Fi is back."] = "Puedes seguir leyendo los libros que están en el Kobo. Las descargas siguen cuando vuelva el Wi-Fi.",
    ["Your catalog has another copy of this book."] = "Tu catálogo tiene otra copia de este libro.",
    ["Your catalog is up to date."] = "El catálogo está al día.",
}
local gettext, words = require("gettext"), nil
package.loaded.gettext = setmetatable({}, { __index = gettext,
    __call = function(_, text) return words and words[text] or gettext(text) end })
UIManager.nextTick = function() end
UIManager.setDirty = function() end
local shown
UIManager.show = function(_, window) shown = window end

local function book(n, title, author, format, size)
    return { uuid = ("%08x-0000-0000-0000-000000000000"):format(n), title = title, author = author, format = format, file_size = size }
end
local KETTLES = book(1, "Nine Quiet Kettles", "Ivo Marrash", "readaloud", 412000000)
local TEXT_ONLY = book(2, "Nine Quiet Kettles", "Ivo Marrash", "ebook", 6000000)
local LONG = "Una cartografía de las islas que desaparecen cada vez que cambia el curso del río del sur"
local ISLANDS = book(3, LONG, "Mara Hallow", "readaloud", 800000000)
local ENDLESS = book(4, (LONG .. ", "):rep(12) .. "fin", "Mara Hallow", "readaloud", 800000000)
local ISLANDS_TEXT = book(5, LONG, "Mara Hallow", "ebook", 9000000)

local function controller(server)
    G_reader_settings:saveSetting("storyteller_sync", { server_url = server or "https://books.example", auth_token = "invented" })
    -- Loaded again for each language: the texts of the failures are read at the start.
    local Home = assert(loadfile("/patches/storyteller-home/StorytellerHome.lua"))("/patches/storyteller-home")
    local view = Home.new({ ui = {}, path_items = {}, path = "/tmp", refreshPath = function() end }, function() return true end,
        function() end)
    view.state.books = { KETTLES, TEXT_ONLY, ISLANDS, ISLANDS_TEXT, ENDLESS }
    return view
end
local function finish(name)
    local window = assert(shown, name)
    shown = nil
    local d = window.dimen
    assert(d.w <= W and d.h <= H and d.x >= 0 and d.y >= 0, name .. " exceeds the screen")
    screen.bb:fill(BB.COLOR_WHITE)
    window:paintTo(screen.bb, 0, 0)
    step(name .. " " .. d.x .. " " .. d.y .. " " .. d.w .. " " .. d.h)
    screen.bb:setInverse(0)
    emit(name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    window:free()
end
local NOTICES = {
    { "not-downloaded", "Couldn’t download the book." },
    { "no-space", "There is not enough space to download this book." },
    { "not-saved", "Couldn’t save the downloaded book." },
    { "not-started", "Couldn’t start the download." },
    { "incomplete", "The Storyteller download is incomplete. Tap the book to retry." },
    { "checksum-failed", "The Storyteller download failed its checksum." },
    { "checksum-invalid", "Storyteller returned an invalid file checksum." },
    { "unsupported-format", "Storyteller returned an unsupported audiobook format." },
    { "multi-track", "Storyteller returned a multi-track audiobook archive." },
    { "no-epub", "Storyteller did not return an EPUB." },
    { "edition-unavailable", "This Storyteller edition cannot be downloaded." },
    { "too-large", "This book is too large for the Kobo storage format." },
    { "server-refused", "Storyteller sign-in expired or this account lacks access." },
    { "http", "Storyteller returned HTTP 503." },
    { "another-copy", "The downloaded file does not contain a readable EPUB." },
}
local ACCESS = "This account lacks permission to access this resource."
local CATALOG = {
    { "sync-failed", "error", "Storyteller network request failed." },
    { "bad-data", "error", "Couldn’t read the Storyteller catalog." },
    { "access", "error", ACCESS },
    { "unreachable", "unreachable" },
    { "could-not-start", "setup", "Storyteller requires an HTTPS server address.", "http://books.example" },
    { "signed-out", "signed_out" },
    { "sign-in-required", "login" },
    { "how-to-sign-in", "how" },
    { "offline", "offline", "Wi-Fi is off." },
    { "connecting", "connecting" },
    { "wifi-failed", "wifi_failed" },
    { "syncing", "refreshing" },
    { "idle", "ready" },
    { "status-unknown", "unknown" },
}
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        for _, spanish in ipairs(night and { false } or { false, true }) do
            words = spanish and SPANISH or nil
            local prefix = (land and "land-" or "up-") .. (night and "night-" or spanish and "spanish-" or "light-")
            local view = controller()
            local subject = spanish and ISLANDS or KETTLES
            for _, case in ipairs(NOTICES) do
                view:noticeDownload(subject, spanish and SPANISH[case[2]] and case[1] == "no-space" and SPANISH[case[2]] or case[2])
                finish(prefix .. case[1])
            end
            view:showEditions(subject)
            finish(prefix .. "alternative")
            for _, case in ipairs(CATALOG) do
                view = controller(case[4])
                function view:catalogStatus() -- luacheck: ignore
                    return case[2], case[1] == "offline" and require("gettext")(case[3]) or case[3]
                end
                view:showCatalog{ view = (case[2] == "connecting" or case[2] == "wifi_failed" or case[2] == "how") and case[2] or nil }
                finish(prefix .. case[1])
            end
        end
        words = nil
        if not night then
            local view = controller()
            view:noticeDownload(ENDLESS, "This Storyteller edition cannot be downloaded.")
            finish((land and "land-" or "up-") .. "light-endless-title")
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
