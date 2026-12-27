-- KOBO_RENDER_SCRIPT=.../phase9/st.lua. Accounts › Storyteller in the panel on Home and in a book, and its windows:
-- server address, Sign in, Sign out, Link this book and Reading position. The plugin, the server and the books are
-- invented. Stage stock DroidSansMono.ttf and symbols.ttf in fern-render-fonts/ under the copy of patches passed as
-- KOBO_PATCHES (the keyboard's fonts). Set ST_STATES in a scene wrapper to draw only some of the states.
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
for _, key in ipairs({ "infont", "smallinfont", "scfont", "hpkfont" }) do
    Font.fontmap[key] = "../patches/fern-render-fonts/DroidSansMono.ttf"
end
Font.fallbacks[6] = "../patches/fern-render-fonts/symbols.ttf"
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
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
local theme = package.loaded.kobo_theme
theme.set("palette", "oak")
theme.set("intensity", "vivid")
theme.set("bars", true)

-- The books of the approved drawing.
local MB = 1000000
local LONG = "The Cartographer’s Daughters and the Island That Would Not Hold Still, Not Even for the Census Takers of the Northern Harbors"
local ADDRESS, LONG_ADDRESS = "https://books.example",
    "https://storyteller.example.com/reading/room/for/two/people/and/their/very/patient/books"
local function book(uuid, title, author, mb, day, text_only)
    local file = { fileSize = mb * MB, status = "ALIGNED" }
    return { uuid = uuid, title = title, authors = { { name = author } }, createdAt = day .. "T10:00:00Z",
        readaloud = not text_only and file or nil, ebook = text_only and file or nil }
end
local LIBRARY = { book("1", "A Field Guide to Silence", "Ines Calder", 900, "2026-03-02"), book("2", "A Map of Tides", "Noor Vance", 700, "2026-03-04"),
    book("3", "Lanterns for Otters", "Tomas Reed", 1000, "2026-03-07"), book("4", "Letters to the Harbor", "Ada Finch", 900, "2026-04-01"),
    book("5", "Nine Quiet Kettles", "Ines Calder", 48, "2026-04-03"), book("6", "Paper Mountains", "Mara Vale", 1300, "2026-04-09"),
    book("7", "Postcards from an Attic Sea", "Noor Vance", 800, "2026-05-11"), book("8", "Salt and Moss", "Leo Arden", 600, "2026-05-12"),
    book("9", "Small Weather", "Tomas Reed", 1100, "2026-06-01") }
local TWIN = book("6b", "Paper Mountains", "Mara Vale", 12, "2025-11-20", true)
local function with(...)
    local out = {}
    for _, entry in ipairs(LIBRARY) do out[#out + 1] = entry end
    for _, entry in ipairs{ ... } do out[#out + 1] = entry end
    return out
end

-- The open book's file is the first Paper Mountains.
local lfs, file_size = require("libs/libkoreader-lfs"), nil
local attributes = lfs.attributes
lfs.attributes = function(path, field)
    if path == "/library/Paper Mountains.epub" then return field == "size" and file_size or { mode = "file", size = file_size } end
    return attributes(path, field)
end

-- Storyteller Sync, as far as the page and the windows use it: its rows, labels and calls.
local shared, answers, books = {}, nil, nil
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Class = WidgetContainer:extend{ name = "storytellersync", is_doc_only = true, default_settings = {} }
function Class:isLoggedIn() return self.settings.server_url and self.settings.auth_token end
function Class:applyAutoSync() self.settings.auto_sync = self.settings.auto_sync_choice ~= false and self:isLoggedIn() and true or false end
function Class:registerEvents() self:applyAutoSync() end
function Class:accountChanged() end
function Class:addToMainMenu(menu) menu.storyteller_sync = { sub_item_table = self:getSubMenuItems() } end
function Class:getSubMenuItems()
    local function noop() end
    local _ = require("gettext")
    return { { text = _("Server URL"), callback = function() package.loaded.fern_storyteller_account.serverAddress(self) end },
        { text_func = function() return self:isLoggedIn() and "Logout" or "Login" end, callback_func = function()
            local Account = package.loaded.fern_storyteller_account
            return function() Account[self:isLoggedIn() and "signOut" or "signIn"](self) end
        end },
        { text = _("Sync on open and close"), checked_func = function() return self.settings.sync_on_book_boundaries ~= false end, callback = noop },
        { text = _("Automatically sync"), checked_func = function() return self.settings.auto_sync_choice ~= false end, callback = noop },
        { text = _("Sync every # pages (disabled)"), callback = noop },
        { text = _("Sync now"), callback = noop, _fern_answer = answers.sync }, { text = _("Push progress now"), callback = noop, _fern_answer = answers.push },
        { text = _("Pull progress now"), callback = noop, _fern_answer = answers.pull },
        { text_func = function() return self.ui.doc_settings:readSetting("storyteller_book_uuid") and "Book Linked (6 Paper)" or _("Link this book") end,
            callback = function() package.loaded.fern_book_link.choose(self) end, _fern_answer = answers.link } }
end
package.loaded.pluginloader = { enabled_plugins = { Class } }

-- Storyteller's answers.
local connected, approval = true, nil
package.loaded["ui/network/manager"] = { isConnected = function() return connected end, isWifiOn = function() return connected end }
package.loaded.StorytellerApi = {
    startDeviceAuth = function(_, address)
        if approval == "unreachable" then return false end
        return true, { user_code = "WXYZ-2468", device_code = "invented", verification_uri = address .. "/device",
            verification_uri_complete = address .. "/device?user_code=WXYZ-2468", interval = 5, expires_in = approval == "expired" and 1 or 600 }
    end,
    pollDeviceToken = function()
        if approval == "denied" then return false, "access_denied" end
        return false, "authorization_pending"
    end,
}
package.loaded.StorytellerAuth = { fixUri = function(uri) return uri end, logout = function(plugin) plugin.settings.auth_token = nil end }
package.loaded.StorytellerBookmarkJob = { start = function(_, done)
    done(books)
    return function() end
end }
local FFIUtil, sent = require("ffi/util"), nil
FFIUtil.runInSubProcess = function(work)
    work(1, 1)
    return 1, 1
end
FFIUtil.writeToFD = function(_, text) sent = text end
FFIUtil.isSubProcessDone = function() return true end
FFIUtil.readAllFromFD = function() return sent end
FFIUtil.terminateSubProcess = function() end

-- The Spanish of the drawing, to test the length.
local SPANISH = {
    ["0 · Off"] = "0 · No",
    ["Add one there, then choose Retry."] = "Agrega uno ahí y elige Volver a intentar.",
    ["After you reopen the book"] = "Cuando vuelvas a abrir el libro",
    ["Already sent. It can’t be canceled."] = "Ya se envió. No se puede cancelar.",
    ["Another copy matches the file on your Kobo."] = "Otra copia coincide con el archivo de tu Kobo.",
    ["Another copy matches your file"] = "Hay otra copia que coincide con tu archivo",
    ["Automatically sync"] = "Sincronizar automáticamente",
    ["Cancel"] = "Cancelar",
    ["Checking…"] = "Consultando…",
    ["Close"] = "Cerrar",
    ["Could not check Storyteller. Check Wi-Fi and the book link."] = "No se pudo consultar a Storyteller. Revisa el Wi-Fi y el vínculo del libro.",
    ["Could not confirm the Storyteller save. The Kobo position was kept."] = "No se pudo confirmar el guardado en Storyteller. Se conservó la posición del Kobo.",
    ["Couldn’t reach Storyteller."] = "No se pudo llegar a Storyteller.",
    ["Doesn’t match your book"] = "No es el libro que tienes abierto",
    ["Enter code:"] = "Ingresa este código:",
    ["Failed to fetch books."] = "No se pudieron traer los libros.",
    ["Get a new code"] = "Pedir otro código",
    ["Getting a code…"] = "Pidiendo un código…",
    ["Go to:"] = "Abre esta dirección en otro dispositivo:",
    ["Home can’t show your Storyteller books with a password in the address."] = "Con una contraseña en la dirección, Home no puede mostrar tus libros de Storyteller.",
    ["Home can’t show your Storyteller books with this kind of address."] = "Con este tipo de dirección, Home no puede mostrar tus libros de Storyteller.",
    ["Home can’t show your Storyteller books without HTTPS."] = "Sin HTTPS, Home no puede mostrar tus libros de Storyteller.",
    ["In sync"] = "Sincronizado",
    ["Link this book"] = "Vincular este libro",
    ["Link this book to share its reading position."] = "Vincula este libro para compartir la posición de lectura.",
    ["Linked edition"] = "Edición vinculada",
    ["No answer from this address:"] = "Esta dirección no respondió:",
    ["No books found on the server."] = "No hay libros en el servidor.",
    ["None saved"] = "Sin posición guardada",
    ["Not set"] = "Sin configurar",
    ["Nothing changed on your Kobo."] = "Nada cambió en tu Kobo.",
    ["OK"] = "Aceptar",
    ["Only the link on this Kobo is removed. Both reading positions are kept."] = "Solo se quita el vínculo en este Kobo. Las dos posiciones de lectura se conservan.",
    ["Page turns between saves. Set to 0 to turn this off."] = "Cambios de página entre un guardado y otro. Con 0 se desactiva.",
    ["Use the reading position from Storyteller (42%)?"] = "¿Usar la posición de lectura de Storyteller (42%)?",
    ["Use Storyteller"] = "Usar Storyteller",
    ["Reset to %1"] = "Restablecer a %1",
    ["Pages before sync"] = "Páginas antes de sincronizar",
    ["Pull progress now"] = "Recibir el progreso ahora",
    ["Push progress now"] = "Enviar el progreso ahora",
    ["Pushed"] = "Enviado",
    ["Reading position"] = "Posición de lectura",
    ["Remove everything from the “%1” on. Fern adds its own path there."] = "Quita todo desde el “%1”. Fern agrega ahí su propio camino.",
    ["Retry"] = "Volver a intentar",
    ["Saving…"] = "Guardando…",
    ["Server URL"] = "Dirección del servidor",
    ["Set"] = "Guardar",
    ["Sign in"] = "Iniciar sesión",
    ["Sign in to Storyteller"] = "Iniciar sesión en Storyteller",
    ["Sign in to share your reading position."] = "Inicia sesión para compartir la posición de lectura.",
    ["Sign in with an account that can open this book."] = "Inicia sesión con una cuenta que pueda abrir este libro.",
    ["Sign out"] = "Cerrar sesión",
    ["Sign out of Storyteller?"] = "¿Cerrar la sesión de Storyteller?",
    ["Sign-in was refused on the other device."] = "Se rechazó el inicio de sesión en el otro dispositivo.",
    ["Signed in"] = "Sesión iniciada",
    ["Signed out"] = "Sin sesión",
    ["Storyteller denied access. The Kobo position was kept."] = "Storyteller negó el acceso. Se conservó la posición del Kobo.",
    ["Storyteller server URL"] = "Dirección del servidor de Storyteller",
    ["Sync every # pages"] = "Sincronizar cada # páginas",
    ["Sync now"] = "Sincronizar ahora",
    ["Sync on open and close"] = "Sincronizar al abrir y cerrar el libro",
    ["Text only"] = "Solo texto",
    ["The code expired before it was approved."] = "El código venció antes de que se aprobara.",
    ["The download queue will be emptied. Downloaded books stay on your Kobo."] = "La cola de descargas se vacía. Los libros descargados quedan en tu Kobo.",
    ["The linked book isn’t the one you’re reading."] = "El libro vinculado no es el que estás leyendo.",
    ["There is no Wi-Fi connection."] = "No hay conexión Wi-Fi.",
    ["These two copies look the same. If the pages don’t match later, come back and choose the other one."] = "Estas dos copias se ven iguales. Si después las páginas no coinciden, vuelve y elige la otra.",
    ["This address isn’t valid. Use the form https://books.example"] = "Esta dirección no es válida. Usa la forma https://books.example",
    ["This book is not linked to a Storyteller book. Link it in the last row."] = "Este libro no está vinculado con uno de Storyteller. Vincúlalo en la última fila.",
    ["To see your books and sync"] = "Para ver tus libros y sincronizar",
    ["To share its reading position"] = "Para compartir la posición de lectura",
    ["To sync or link this book"] = "Para sincronizar o vincular este libro",
    ["Turn on Automatically sync first."] = "Activa primero la sincronización automática.",
    ["Turn on Wi-Fi, then choose Retry."] = "Enciende el Wi-Fi y elige Volver a intentar.",
    ["Type the address first. Sign-in follows."] = "Escribe primero la dirección. Después sigue el inicio de sesión.",
    ["Unlink"] = "Quitar",
    ["Unlink this book"] = "Quitar el vínculo",
    ["Unlink this book?"] = "¿Quitar el vínculo con este libro?",
    ["Waiting for Wi-Fi…"] = "Esperando el Wi-Fi…",
    ["Waiting for approval…"] = "Esperando la aprobación…",
    ["With narration"] = "Con narración",
    ["Your file"] = "Tu archivo",
}
local gettext, words = require("gettext"), nil
package.loaded.gettext = setmetatable({}, { __index = gettext, __call = function(_, text) return words and words[text] or gettext(text) end })

local windows, later = {}, {}
UIManager.show = function(_, window) windows[#windows + 1] = window end
UIManager.setDirty = function() end
UIManager.close = function(_, window)
    for i, other in ipairs(windows) do if other == window then table.remove(windows, i) break end end
    window:handleEvent(require("ui/event"):new("CloseWidget"))
end
UIManager.scheduleIn = function(_, _, run) later[#later + 1] = run end
UIManager.unschedule = function(_, run)
    for i = #later, 1, -1 do if later[i] == run then table.remove(later, i) end end
end
local function pass() local run = table.remove(later, 1); if run then run() end end

local WAIT, CHECK = { kind = "wait", value = "Checking…" }, "Could not check Storyteller. Check Wi-Fi and the book link."
-- State: what differs from an open, linked book in a signed-in account. home: Home's page. open: what opens a window.
local STATES = {
    -- Accounts
    ["home-out"] = { home = true, out = true }, ["home-empty"] = { home = true, out = true, address = false },
    ["home-in"] = { home = true }, ["home-signed-in"] = { home = true, result = "in" }, ["home-signed-out"] = { home = true, out = true, result = "out" },
    ["home-long"] = { home = true, address = LONG_ADDRESS }, ["home-off"] = { home = true, manual = true },
    ["book-out"] = { out = true }, ["book-in"] = {}, ["book-rest"] = { rest = true }, ["book-signed-in"] = { result = "in" },
    ["book-not-linked"] = { link = false, rest = true }, ["book-fetching"] = { link = false, rest = true, answers = { link = WAIT } },
    ["book-wrong"] = { link = { "9", "Small Weather", "Tomas Reed" }, rest = true }, ["book-copy"] = { match = "other", rest = true },
    ["book-long"] = { link = { "x", LONG, "Wilhelmina Ashcombe-Fairweather" }, match = "file", rest = true, address = LONG_ADDRESS },
    -- The server address
    ["address"] = { open = "server" }, ["address-empty"] = { open = "server", address = false, out = true },
    ["address-first"] = { open = "auth", address = false, out = true }, ["address-invalid"] = { open = "server", type = "https://books example", ok = true },
    ["address-query"] = { open = "server", type = "https://books.example/?room=2", ok = true }, ["address-fragment"] = { open = "server", type = "https://books.example/#shelf", ok = true },
    ["address-http"] = { open = "server", type = "http://books.example" }, ["address-password"] = { open = "server", type = "https://reader:secret@books.example" },
    ["address-other"] = { open = "server", type = "https://books_at_home.example" }, ["address-long"] = { open = "server", address = LONG_ADDRESS .. LONG_ADDRESS:sub(9) .. LONG_ADDRESS:sub(9) },
    -- Sign in and Sign out
    ["home-request"] = { home = true, open = "auth", out = true },
    ["home-approval"] = { home = true, open = "auth", out = true, passes = 1 },
    ["request"] = { open = "auth", out = true }, ["request-long"] = { open = "auth", out = true, address = LONG_ADDRESS },
    ["approval"] = { open = "auth", out = true, passes = 1 }, ["approval-long"] = { open = "auth", out = true, passes = 1, address = LONG_ADDRESS },
    ["unreachable"] = { open = "auth", out = true, passes = 1, approval = "unreachable" }, ["offline"] = { open = "auth", out = true, offline = true },
    ["denied"] = { open = "auth", out = true, passes = 3, approval = "denied" }, ["expired"] = { open = "auth", out = true, passes = 2, approval = "expired" },
    ["sign-out"] = { open = "auth" }, ["sign-out-long"] = { open = "auth", address = LONG_ADDRESS },
    -- Link this book
    ["list"] = { open = "link", link = false }, ["list-linked"] = { open = "link" }, ["list-twins"] = { open = "link", books = with(TWIN) },
    ["list-alike"] = { open = "link", link = false, books = with(book("6c", "Paper Mountains", "Mara Vale", 1300, "2026-04-09")) },
    ["list-wrong"] = { open = "link", link = { "9", "Small Weather", "Tomas Reed" } }, ["list-copy"] = { open = "link", link = { "6b", "Paper Mountains", "Mara Vale" }, match = "other", books = with(TWIN) },
    ["list-long"] = { open = "link", books = with(book("x", LONG, "Wilhelmina Ashcombe-Fairweather, Bartholomew Quillfeather and Ines Calder", 1200, "2026-06-20"),
        book("y", LONG, "Wilhelmina Ashcombe-Fairweather, Bartholomew Quillfeather and Ines Calder", 14, "2026-06-21", true)), link = { "x", LONG }, size = 1200 },
    ["list-short"] = { open = "link", books = { LIBRARY[6], LIBRARY[9] } },
    ["unlink"] = { open = "link", tap = "unlink" }, ["unlink-long"] = { open = "link", link = { "x", LONG }, books = { book("x", LONG, "Wilhelmina Ashcombe-Fairweather", 1200, "2026-06-20") }, tap = "unlink" },
    ["list-failed"] = { open = "link", books = false }, ["list-denied"] = { open = "link", books = 401 },
    ["list-none"] = { open = "link", books = {} }, ["list-offline"] = { open = "link", offline = true },
    -- Sync now, Push and Pull
    ["sync-waiting"] = { rest = true, answers = { sync = { kind = "wait", value = "Waiting for Wi-Fi…" } } }, ["sync-checking"] = { rest = true, answers = { sync = WAIT } },
    ["sync-moved"] = { rest = true, answers = { sync = { kind = "done", value = "Moved to p. 214" } } },
    ["sync-same"] = { rest = true, answers = { sync = { kind = "done", value = "In sync" }, pull = { kind = "none", value = "None saved" } } },
    ["sync-saving"] = { rest = true, answers = { sync = { kind = "saving", value = "Saving…", text = "Already sent. It can’t be canceled." } } },
    ["sync-failed"] = { rest = true, answers = { sync = { kind = "failed", value = "Retry", text = CHECK } } },
    ["sync-denied"] = { rest = true, answers = { sync = { kind = "denied", value = "Sign in", text = "Storyteller denied access. The Kobo position was kept." } } },
    ["sync-not-linked"] = { rest = true, link = false, answers = { sync = { kind = "unlinked", text = "This book is not linked to a Storyteller book. Link it in the last row." } } },
    ["push-pushed"] = { rest = true, answers = { push = { kind = "done", value = "Pushed" }, pull = WAIT } },
    ["push-failed"] = { rest = true, answers = { push = { kind = "failed", value = "Retry", text = "Could not confirm the Storyteller save. The Kobo position was kept." } } },
    ["interval-off"] = { manual = true }, ["interval-zero"] = { every = 0 }, ["reopen"] = { active = false }, ["interval-set"] = { open = "period" },
    ["home-interval"] = { home = true, open = "period" },
    ["interval-draft"] = { open = "period", type = "0" },
    ["position-question"] = { question = true },
    -- Reading position, with the panel closed
    ["notice-failed"] = { notice = "failed", text = CHECK }, ["notice-denied"] = { notice = "denied", text = "Storyteller denied access. The Kobo position was kept." },
    ["notice-not-linked"] = { notice = "unlinked" }, ["notice-signed-out"] = { notice = "signed_out" },
}
local ORDER = { "home-out", "home-empty", "home-in", "home-signed-in", "home-signed-out", "home-long", "home-off", "book-out", "book-in", "book-rest",
    "book-signed-in", "book-not-linked", "book-fetching", "book-wrong", "book-copy", "book-long", "address", "address-empty", "address-first",
    "address-invalid", "address-query", "address-fragment", "address-http", "address-password", "address-other", "address-long", "request",
    "request-long", "approval", "approval-long", "unreachable", "offline", "denied", "expired", "sign-out", "sign-out-long", "list",
    "list-linked", "list-twins", "list-alike", "list-wrong", "list-copy", "list-long", "list-short", "unlink", "unlink-long", "list-failed",
    "list-denied", "list-none", "list-offline", "sync-waiting", "sync-checking", "sync-moved", "sync-same", "sync-saving", "sync-failed",
    "sync-denied", "sync-not-linked", "push-pushed", "push-failed", "interval-off", "interval-zero", "reopen", "interval-set", "home-interval", "interval-draft", "position-question", "notice-failed",
    "notice-denied", "notice-not-linked", "notice-signed-out" }
local SPANISH_TOO = { "home-out", "home-signed-in", "book-in", "book-rest", "book-wrong", "address-other", "approval", "approval-long", "unreachable",
    "sign-out", "list-twins", "unlink", "sync-waiting", "sync-failed", "push-failed", "notice-failed" }

-- With text at 480 DPI, two sizes above Large.
local LARGE_TOO = { "home-long", "book-in", "book-long", "book-wrong", "address-long", "approval-long", "unreachable", "sign-out-long",
    "list-twins", "list-long", "sync-waiting", "sync-failed" }

G_reader_settings:saveSetting("lastfile", "/cover.jpg")
package.loaded.bookinfomanager = { getBookInfo = function() return { title = "Paper Mountains", authors = "Mara Vale" } end }
local Sync = dofile("/patches/2-fern-reading-sync.lua")
local Configurable = require("configurable")
local function draw(state, wide, night, spanish, large)
    local o = STATES[state]
    W, H = wide and 1680 or 1264, wide and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    if large then screen:setDPI(480) else screen:clearDPI() end
    theme.invalidate()
    words = spanish and SPANISH or nil
    package.loaded.gettext.current_lang = spanish and "es" or nil
    package.loaded.fern_storyteller_account, package.loaded.fern_panel_pages, package.loaded.fern_book_link = nil, nil, nil
    local Account = dofile("/patches/FernStorytellerAccount.lua")
    windows, later, connected, approval, answers = {}, {}, not o.offline, o.approval, {}
    for row, said in pairs(o.answers or {}) do
        answers[row] = { kind = said.kind, value = said.value and (words and words[said.value] or said.value), text = said.text and (words and words[said.text] or said.text) }
    end
    file_size = (o.size or 1300) * MB
    local function editions(list)
        local out = {}
        for _, entry in ipairs(list) do out[#out + 1] = package.loaded.fern_book_link.edition(entry) end
        return out
    end
    books = o.books == false and {} or type(o.books) == "number" and { code = o.books } or { books = editions(o.books or LIBRARY) }
    local settings = { server_url = o.address ~= false and (o.address or ADDRESS) or nil, auth_token = not o.out and "invented" or nil,
        auto_sync_choice = not o.manual, pages_before_update = o.every ~= 0 and 5 or nil }
    settings.auto_sync = not o.manual and not o.out
    G_reader_settings:saveSetting("storyteller_sync", settings)
    local ui
    if o.home then
        ui = { file_chooser = {} }
    else
        local options = require("ui/data/creoptions")
        local c = Configurable:new()
        c:loadDefaults(options)
        local link = o.link ~= false and (o.link or { "6", "Paper Mountains", "Mara Vale" }) or {}
        local stored = { storyteller_book_uuid = link[1], storyteller_book_title = link[2], storyteller_book_author = link[3],
            storyteller_book_match = o.match }
        ui = { document = { configurable = c, file = "/library/Paper Mountains.epub", info = { has_pages = false },
                getProps = function() return { title = "Paper Mountains" } end },
            doc_settings = { readSetting = function(_, key) return stored[key] end, saveSetting = function(_, key, value) stored[key] = value end },
            config = { options = options }, font = { font_face = "Noto Serif" }, doc_props = { display_title = "Paper Mountains" },
            bookmark = { onToggleBookmark = function() end, isPageBookmarked = function() return false end },
            menu = { onShowCloudStorage = function() end },
            audiobook = { media_sync = { state = "stopped" }, path = "/patches/audiobook", getSetting = function(_, _, default) return default end } }
        ui.storytellersync = setmetatable({ ui = ui, settings = settings, book_sync = setmetatable({ active = o.active ~= false },
            { __index = function() return function() end end }) }, { __index = Class })
        ui.storytellersync.book_sync.closed = false
    end
    local host, panel = o.home and "home" or "reader", nil
    local function current() return panel end
    local items = {}
    for _, id in ipairs(o.home and { "history", "collections", "exit" } or { "toc", "bookmarks", "storyteller_sync", "exit" }) do
        items[#items + 1] = { id = id, text = labels[id] or id }
    end
    if o.question then
        Account.positionQuestion(require("gettext")("Use the reading position from Storyteller (42%)?"), function() end, function() end)
    elseif not o.notice then
        local tabs, exit = Kobo.build(host, ui, { items }, { tabs = Screens[host](ui, current), panel_ref = current })
        panel = Kobo.Panel:new{ host = host, ui = ui, top = StatusBar.height(), tab_item_table = tabs, exit_item = exit, not_shown = true }
        panel.not_shown, panel.visible = nil, true
        for number, tab in ipairs(tabs) do if tab.kobo_key == "accounts" then panel:switchMenuTab(number) end end
        local plugin, adopt = ui.storytellersync, Account.adopt
        Account.adopt = function(home, ...)
            plugin = home
            return adopt(home, ...)
        end
        assert(package.loaded.fern_panel_pages.storyteller.open(panel), "the page did not open")
        local function page() for _, w in ipairs(panel.widgets) do if w.controls and w.items then return w end end end
        if o.result then
            Account.pageOf(plugin).result = o.result
            Account.redraw()
        end
        if (o.rest or o.open == "link") and page():control("next") then page():activate("next") end
        if o.open then page():activate(o.open) end
        for _ = 1, o.passes or 0 do pass() end
        if o.type then
            local field = windows[1].field
            field:setText(o.type)
            field.edit_callback(true)
            if o.ok then windows[1]:activate("primary") end
        end
        if o.tap then windows[#windows]:activate(o.tap) end
        if state == "book-long" then
            local found
            for _, item in ipairs(page().items) do
                local box = item.widget
                if box and box.text == LONG then found = math.min(box:getVisLineCount(), box:getAllLineCount()) end
            end
            assert(found == 2, "the long linked title must use two lines: " .. tostring(found))
        end
    else
        assert(Sync.notice(ui.storytellersync, o.notice, words and words[o.text] or o.text))
    end
    screen.bb:setInverse(night and 1 or 0)
    screen.bb:fill(BB.COLOR_WHITE)
    local bar = StatusBar:new{ width = W, host = { handleEvent = function() end }, show_parent = panel, popups = radios,
        reader = host == "reader", back = function() end }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
    if panel then
        panel:paintTo(screen.bb, 0, 0)
        assert(panel.dimen.h + panel.top <= H, "the panel leaves the screen")
    end
    local name = (wide and "land-" or "up-") .. (large and "large-" or spanish and "spanish-" or night and "night-" or "light-") .. state
    for _, window in ipairs(windows) do
        window:paintTo(screen.bb, 0, 0)
        if state == "list" and not large then
            local heading = spanish and "Elige la edición" or "Select the matching book"
            local found
            for _, item in ipairs(window.items) do
                local box = item.widget
                if box and box.text == heading then
                    found = true
                    assert(box:getAllLineCount() == 1, "the edition heading wrapped")
                end
            end
            assert(found, "missing edition heading: " .. heading)
        end
        local d = window.dimen
        if window.control then
            print("KOBO_GEOM " .. name .. " " .. d.x .. " " .. d.y .. " " .. d.w .. " " .. d.h)
            assert(d.x >= 0 and d.y >= 0 and d.x + d.w <= W and d.y + d.h <= H, name .. ": a window leaves the screen")
            local keyboard = window.field and window.field:getKeyboardDimen().h or 0
            assert(d.y + d.h <= H - keyboard, name .. ": the keyboard covers the window")
        end
    end
    screen.bb:setInverse(0)
    emit(name)
    for i = #windows, 1, -1 do UIManager:close(windows[i]) end
    if panel then panel:freeWidgets() end
end
for _, wide in ipairs{ false, true } do
    for _, state in ipairs(ST_STATES or ORDER) do
        for _, night in ipairs(ST_LIGHT and { false } or { false, true }) do draw(state, wide, night) end
    end
    for _, state in ipairs(ST_SPANISH or SPANISH_TOO) do draw(state, wide, false, true) end
    for _, state in ipairs(ST_LARGE or LARGE_TOO) do draw(state, wide, false, false, true) end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
