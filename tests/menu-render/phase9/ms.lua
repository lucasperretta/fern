-- KOBO_RENDER_SCRIPT=.../phase9/ms.lua. Menu search over the panel, with KOReader's own keyboard and synthetic
-- menu registrations. Set MENU_SEARCH_STATES in a scene wrapper to draw only some of the states.
-- It uses the same dummy framebuffer and PNG transport as render.lua.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = xpcall(function()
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
local lfs = require("libs/libkoreader-lfs")
-- Fonts: the stock monospace (keyboard keys, list page numbers) and symbol
-- fonts, when staged; otherwise Noto Sans stands in.
do
    local dir = "/patches/fern-render-fonts/"
    if lfs.attributes(dir .. "DroidSansMono.ttf", "mode") == "file" then
        local rel = "../patches/fern-render-fonts/"
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = rel .. "DroidSansMono.ttf"
        end
        for i, name in pairs(Font.fallbacks) do
            if name == "nerdfonts/symbols.ttf" and lfs.attributes(dir .. "symbols.ttf", "mode") == "file" then
                Font.fallbacks[i] = rel .. "symbols.ttf"
            elseif name:match("^freefont/") and lfs.attributes(dir .. name:sub(10), "mode") == "file" then
                Font.fallbacks[i] = rel .. name:sub(10)
            end
        end
        step("fonts: stock monospace and symbol fonts staged")
    else
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = "NotoSans-Regular.ttf"
        end
        step("fonts: DroidSansMono not staged, Noto Sans stands in for monospace text")
    end
end
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
step("uimanager")
local labels = dofile("/labels.lua")
local Kobo = dofile("/patches/KoboMenuPanel.lua")
Kobo.plan = dofile("/patches/kobo-menu-plan.lua")
step("panel module")
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")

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
local Configurable = require("configurable")
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
local theme = package.loaded.kobo_theme
theme.set("palette", "oak")
theme.set("intensity", "vivid")
theme.set("bars", true)

-- Rows of plugins, with the longest names in English and Spanish, one that is off and one name in two places.
local EXTRA = {
    { text = "Configure additional reading tools for all documents and collections on this device and its memory card",
        rows = { { text = "Choose what happens to additional reading tools when a document closes or the device goes to sleep",
            rows = { { text = "Reading tools for documents with a fixed layout, right-to-left text or several columns" } } } } },
    { text = "Configuración de las herramientas de lectura adicionales para todos los documentos y colecciones",
        rows = { { text = "Comportamiento de las herramientas al cerrar un documento o cuando el dispositivo se suspende",
            rows = { { text = "Herramientas para documentos con diseño fijo, texto de derecha a izquierda o varias columnas" } } } } },
    { text = "Dictation notes", enabled_func = function() return false end },
    { text = "Lamp timer", rows = { { text = "Start with the book" }, { text = "Notes" } } },
    { text = "Page turner", rows = { { text = "Start with the book" }, { text = "Notes" } } },
}
local function plugins(list)
    local items = {}
    for i, row in ipairs(list) do
        items[i] = { text = row.text, enabled_func = row.enabled_func, sorting_hint = "more_tools",
            sub_item_table = row.rows and plugins(row.rows), callback = function() error("a row ran: " .. row.text) end }
    end
    return items
end

-- The Spanish of the window, to test the length.
local SPANISH = { ["Menu search"] = "Buscar en el menú", ["Search settings on Home"] = "Buscar ajustes en Inicio",
    ["Search settings in this book"] = "Buscar ajustes en este libro",
    ["No matches."] = "No hay resultados.",
    ["No matches on Home. Settings of a book are found from an open book."] =
        "No hay resultados en Inicio. Los ajustes de un libro se encuentran con un libro abierto.",
    ["%1 more. Keep typing to narrow the list."] = "%1 más. Sigue escribiendo para acortar la lista." }
local gettext, words = require("gettext"), nil
package.loaded.gettext = setmetatable({}, { __index = gettext, __call = function(_, text) return words and words[text] or gettext(text) end })
dofile("/patches/FernMenuSearch.lua")
local Search = package.loaded.fern_panel_pages.search
step("menu search")

local windows, later = {}, {}
UIManager.show = function(_, window)
    windows[#windows + 1] = window
    window:handleEvent(Event:new("Show"))
end
UIManager.close = function(_, window)
    for i, other in ipairs(windows) do if other == window then table.remove(windows, i) break end end
    window:handleEvent(Event:new("CloseWidget"))
end
UIManager.setDirty = function() end
UIManager.scheduleIn = function(_, _, run) later[#later + 1] = run end
UIManager.unschedule = function(_, run)
    for i = #later, 1, -1 do if later[i] == run then table.remove(later, i) end end
end
local function finish()
    local guard = 0
    while #later > 0 and guard < 100 do table.remove(later, 1)() guard = guard + 1 end
end

local function open(kind)
    local ui, name = { menu = { onShowCloudStorage = function() end } }, "home"
    if kind ~= "home" then
        name = "reader"
        local options = require(kind == "epub" and "ui/data/creoptions" or "ui/data/koptoptions")
        local c = Configurable:new()
        c:loadDefaults(options)
        ui.document = { configurable = c, file = "/cover.jpg", koptinterface = kind == "pdf" and {} or nil,
            info = { has_pages = kind == "pdf" } }
        ui.config = { options = options }
        ui.font = { font_face = "Noto Serif" }
        ui.bookmark = { onToggleBookmark = function() end, isPageBookmarked = function() return false end }
        ui.doc_props = { display_title = "The Quiet Coast" }
        ui.audiobook = { path = "/patches/audiobook", media_sync = { state = "stopped" },
            getSetting = function(_, _, default) return default end, setSetting = function() end,
            getSleepTimerRemaining = function() return 0 end }
    end
    local items, seen = {}, { find_book_in_calibre_catalog = true, exit_menu = true, audiobook = true }
    for _, group in pairs(Kobo.plan[name].groups) do
        for _, key in ipairs(group) do
            if type(key) == "string" and labels[key] and not seen[key] then
                seen[key] = true
                items[#items + 1] = { id = key, text = labels[key], callback = function() error("a row ran: " .. key) end }
            end
        end
    end
    for i, item in ipairs(plugins(EXTRA)) do
        item.id = "extra" .. i
        items[#items + 1] = item
    end
    items[#items + 1] = { id = "exit", text = "Exit" }
    local panel
    local function current() return panel end
    local tabs, exit = Kobo.build(name, ui, { items }, { tabs = Screens[name](ui, current), panel_ref = current })
    panel = Kobo.Panel:new{ host = name, ui = ui, top = StatusBar.height(), tab_item_table = tabs, exit_item = exit, not_shown = true }
    panel.not_shown, panel.visible = nil, true
    panel:updateItems(1)
    return panel
end
local function underlay(kind)
    screen.bb:fill(BB.COLOR_WHITE)
    if kind == "home" then
        local shelf = ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
        shelf:paintTo(screen.bb, 0, 0)
        shelf:free()
        return
    end
    local line = TextWidget:new{ text = "It was the narrator who spoke first, low and even.",
        face = Font:getFace("NotoSerif-Regular.ttf", 22) }
    for row = 0, math.floor(H / 64) do line:paintTo(screen.bb, 90, 200 + row * 64) end
    line:free()
end

-- What is typed, and whether the keyboard is put away.
-- first: the window before it knows the rows.
local STATES = { first = { "", first = true }, joined = { "wifi" }, drawn = { "brightness" }, blank = { "" },
    letter = { "m" }, bluetooth = { "bluetooth" }, margin = { "margin" }, none = { "zeppelin" },
    duplicate = { "start with" }, off = { "dictation" }, long = { "reading tools" }, ["long-es"] = { "herramientas", spanish = true },
    ["none-es"] = { "zeppelin", spanish = true }, ["letter-es"] = { "m", spanish = true, down = true },
    all = { "", down = true }, hidden = { "m", down = true }, target = { "bluetooth", tap = true } }
local function draw(kind, state, wide, night)
    local spec = STATES[state]
    W, H = wide and 1680 or 1264, wide and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    theme.invalidate()
    words = spec.spanish and SPANISH or nil
    windows, later = {}, {}
    local panel = open(kind)
    assert(Search.open(panel), "Menu search did not open")
    local win = windows[1]
    local field = assert(windows[2], "no keyboard").inputbox
    if spec[1] ~= "" then field:addChars(spec[1]) end
    if not spec.first then finish() end
    if spec.down then win:onBack() end
    if spec.tap then
        win:activate("result1")
        assert(#windows == 0, "a window stayed")
    end
    screen.bb:setInverse(night and 1 or 0)
    underlay(kind)
    local bar = StatusBar:new{ width = W, host = { handleEvent = function() end }, show_parent = panel, popups = radios,
        reader = kind ~= "home", back = function() end }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
    panel:paintTo(screen.bb, 0, 0)
    for _, window in ipairs(windows) do window:paintTo(screen.bb, 0, 0) end
    screen.bb:setInverse(0)
    local name = kind .. "-" .. (wide and "land-" or "up-") .. (night and "night-" or "light-") .. state
    print("KOBO_GEOM " .. name .. " window=" .. win.dimen.x .. "," .. win.dimen.y .. "," .. win.dimen.w .. "," .. win.dimen.h
        .. " keyboard=" .. tostring(windows[2] and windows[2].dimen.h))
    assert(win.dimen.y >= 0 and win.dimen.y + win.dimen.h <= H - (windows[2] and windows[2].dimen.h or 0), "the window does not fit")
    emit(name)
    win:close()
    panel:freeWidgets()
end
for _, name in ipairs(MENU_SEARCH_STATES or { "home first", "home joined", "home drawn", "home blank", "home letter",
        "home bluetooth", "home none", "home duplicate", "home off",
        "home long", "home long-es", "home none-es", "home letter-es", "home all", "home hidden", "home target",
        "epub blank", "epub letter", "epub margin", "epub none", "epub all", "pdf margin" }) do
    local kind, state = name:match("^(%S+) (%S+)$")
    for _, wide in ipairs{ false, true } do
        for _, night in ipairs{ false, true } do draw(kind, state, wide, night) end
    end
end
end, debug.traceback)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
