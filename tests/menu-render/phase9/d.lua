-- KOBO_RENDER_SCRIPT=phase9/d.lua. The stock dialogs in Fern's form, opened
-- through the stock classes as their callers open them, over a page of text.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ONLY -- a scratch copy may name the states to draw, as { question = true }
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
    step("rendered " .. name)
end

local PAGE = ("The tide had gone out further than anyone in the village could remember. Boats lay on their "
    .. "sides in the grey mud, and the gulls walked between them as if they owned the harbour now. Mara stood "
    .. "at the end of the pier with her hands in her pockets and counted the posts that had never been dry in "
    .. "her lifetime. Seventeen. Eighteen. The last one was green to the top.\n\n")
local function page()
    screen.bb:fill(BB.COLOR_WHITE)
    local text = TextBoxWidget:new{ text = PAGE:rep(4), face = Font:getFace("NotoSerif-Regular.ttf", 21),
        width = W - 160, height = H - 120, alignment = "justify" }
    text:paintTo(screen.bb, 80, 60)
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
local function field(more)
    local spec = { title = "Name this preset", input = "Evening", buttons = { {
        button("Cancel", { id = "close" }), button("Save", { is_enter_default = true }) } } }
    for k, v in pairs(more or {}) do spec[k] = v end
    return class("inputdialog"):new(spec)
end
local function options(form, texts)
    for i, text in ipairs(texts) do
        form:addWidget(class("checkbutton"):new{ text = text, checked = i == 1, parent = form, callback = noop })
    end
    return form
end
local LONG = PAGE:rep(9)

local STATES = {
    { "message", function() show(class("infomessage"):new{ text =
        "Could not reach the Storyteller server. Your position was kept on this Kobo." }) end },
    { "message-long", function() show(class("infomessage"):new{ fern_title = "Hyphenation", text = LONG }) end },
    { "message-plain", function() show(class("infomessage"):new{ text = "Nothing found." }) end },
    { "message-mono", function() show(class("infomessage"):new{ monospace_font = true,
        text = "Address: 192.0.2.10\nPort:    2222" }) end },
    { "message-picture", function() -- as a book found by calibre search
        local logo = require("ui/renderimage"):renderSVGImageFile("/patches/kobo-menu-icons/fern.svg", 168, 168)
        show(class("infomessage"):new{ image = logo, image_width = 168, image_height = 168, alpha = true, text =
            "Title: The Tide Turns\nAuthor(s): Ada Example\nSeries: Harbor stories\n\n" .. PAGE:sub(1, 150) })
    end },
    { "message-picture-tall", function() -- stock builds it again with smaller text until it fits
        local logo = require("ui/renderimage"):renderSVGImageFile("/patches/kobo-menu-icons/fern.svg", 168, 168)
        show(class("infomessage"):new{ image = logo, image_width = 168, image_height = 168, alpha = true, text = PAGE:rep(4) })
    end },
    { "message-columns", function() show(class("infomessage"):new{ face = Font:getFace("scfont"), width = W * 0.9,
        text = "Information about the sun in (Low Harbor):\n\nSolar midnight:     0:52\n  Dawn\n"
        .. "    Astronomic:     5:31 (💡60%)\n    Nautical:       6:07 (💡45%)\n    Civil:          6:43 (💡20%)\n  Dawn\n"
        .. "Sunrise:            7:12 (💡0%)\n\nSolar noon:         12:52\n\nSunset:             18:33 (💡0%)\n  Dusk\n"
        .. "    Civil:          19:02 (💡20%)\n    Nautical:       19:38 (💡45%)\n    Astronomic:     20:14 (💡100% + ☾)\n"
        .. "  Dusk\nSolar midnight:     0:52" }) end },
    { "wait", function() show(class("infomessage"):new{ text = "Reading the book’s contents…" }) end },
    { "wait-cancel", function() show(class("infomessage"):new{ text = "Searching for Wi-Fi networks…",
        fern_wifi_scan = true, fern_cancel = noop }) end },
    { "warning", function() show(class("infomessage"):new{ icon = "notice-warning",
        text = "Not enough space. Delete a download and try again." }) end },
    { "question", function() show(class("confirmbox"):new{ text = "Delete file permanently?\n\nTide Tables.pdf",
        ok_text = "Delete" }) end },
    { "question-three", function() show(class("multiconfirmbox"):new{ text =
        "You are connected to Wi-Fi network Example network.", choice1_text = "Turn Wi-Fi off",
        choice2_text = "Connect" }) end },
    { "question-column", function() show(class("confirmbox"):new{
        text = "¿Quieres volver a la posición en la que estabas antes de buscar?",
        ok_text = "Volver", cancel_text = "Quedarme aquí", other_buttons = {
            { button("Volver al principio del capítulo"), button("Volver al resultado anterior") },
            { button("No volver a preguntar en este libro") } } }) end },
    { "question-equal", function() show(class("multiconfirmbox"):new{ text = "Do you want to open this file?\n\nTide Tables.epub",
        choice1_text = "Open", choice2_text = "Another" }) end },
    { "question-stack", function() show(class("multiconfirmbox"):new{ text =
        "Die Verbindung wurde unterbrochen.\nWie möchtest du fortfahren?", cancel_text = "Verbindungsabbruch",
        choice1_text = "Netzwerkeinstellungen öffnen", choice2_text = "Wiederverbinden" }) end },
    { "question-keys", function() -- chosen with the arrow keys
        local d = show(class("confirmbox"):new{ text = "Delete file permanently?\n\nTide Tables.pdf", ok_text = "Delete" })
        d._fern_table.buttons_layout[1][2]:onFocus()
    end },
    { "choices-keys", function()
        local d = show(class("buttondialog"):new{ title = "Tide Tables.pdf", buttons = {
            { button("Open"), button("Book information") }, { button("Copy"), button("Rename") } } })
        d._fern_table.buttons_layout[1][2]:onFocus()
    end },
    { "question-option", function()
        local question = class("confirmbox"):new{ text = "Remove the book?", ok_text = "Remove" }
        question:addWidget(class("checkbutton"):new{ text = "Keep the notes", checked = true, parent = question })
        show(question)
    end },
    { "question-long", function() show(class("confirmbox"):new{ text = "Reset these settings?\n\n" .. LONG,
        ok_text = "Reset" }) end },
    { "unsaved", function() show(class("multiconfirmbox"):new{ text = "You have unsaved changes.",
        cancel_text = "Cancel", choice1_text = "Discard", choice2_text = "Save" }) end },
    { "restart", function() show(class("confirmbox"):new{ text = "This will take effect on next restart.",
        ok_text = "Restart now", cancel_text = "Restart later" }) end },
    { "default", function() show(class("multiconfirmbox"):new{ text = "The default (★) for newly opened books is "
        .. "left-to-right (LTR) page turning.\n\nWould you like to change it?",
        choice1_text = "LTR (★)", choice2_text = "RTL" }) end },
    { "choices", function() show(class("buttondialog"):new{ title = "Tide Tables.pdf", buttons = {
        { button("Open"), button("Book information") }, { button("Copy"), button("Rename") },
        { button("Delete"), button("Show folder", { enabled = false }) } } }) end },
    { "choices-cancel", function() show(class("buttondialog"):new{ title = "Sort by", buttons = {
        { button("Title", { checked_func = function() return true end }) }, { button("Author") },
        { button("Last read") }, { button("Cancel"), button("Apply") } } }) end },
    { "choices-long", function()
        local rows = {}
        for i = 1, 19 do rows[i] = { button("Preset " .. i, { checked_func = function() return i == 3 end }) } end
        show(class("buttondialog"):new{ title = "Presets", buttons = rows })
    end },
    { "choices-steps", function() -- as Book map's menu
        local function steps(text)
            return { button(text, { align = "left" }), button("\u{2796}", { width = 126 }),
                button("\u{2795}", { width = 126, enabled = text ~= "10-page markers" }) }
        end
        local rows = {}
        for _, text in ipairs({ "About book map", "Available gestures", "Page browser on tap", "Alternative theme",
            "Switch current/initial view", "Switch grid/flat views" }) do
            rows[#rows + 1] = { button(text, { align = "left",
                checked_func = text == "Page browser on tap" and function() return true end or nil }) }
        end
        for _, text in ipairs({ "Chapter levels", "Page-slot width", "10-page markers" }) do rows[#rows + 1] = steps(text) end
        show(class("buttondialog"):new{ width = 1137, shrink_unneeded_width = true, buttons = rows,
            anchor = function() return Geom:new{ x = 20, y = 20, w = 80, h = 80 } end })
    end },
    { "choices-icons", function() show(class("buttondialog"):new{ buttons = { { button("↺"),
        { icon = "chevron.left", callback = noop, enabled = false }, button("1 / 20", { width = 316 }),
        { icon = "chevron.right", callback = noop }, { icon = "appbar.search", callback = noop } } } }) end },
    { "choices-tree", function() show(class("buttondialog"):new{ shrink_unneeded_width = true, buttons = {
        { button("/mnt/onboard") }, { button("└ Harbor") }, { button("    └ E. A. Poe Jr.") },
        { button("        └ Vol. 1. Tides") } },
        anchor = function() return Geom:new{ x = 20, y = 20, w = 80, h = 80 } end }) end },
    { "choices-name", function() show(class("buttondialog"):new{ title = "Mr. Fox. Vol. 2. The Tide Turns.epub",
        buttons = { { button("Open"), button("Rename") }, { button("Delete") } } }) end },
    { "preset", function() show(class("confirmbox"):new{ text = "What would you like to do with preset 'Evening'?",
        icon = "notice-question", ok_text = "Update", other_buttons_first = true,
        other_buttons = { { button("Delete"), button("Rename") } } }) end },
    { "searching", function() show(class("infomessage"):new{ text = "Searching… (tap to cancel)" }) end },
    { "screenshot", function() show(class("buttondialog"):new{ title =
        "Screenshot saved to:\n\n/mnt/onboard/screenshots/2026-12-04_214509.png\n", buttons = {
            { button("Delete"), button("Set as book cover") }, { button("View"), button("Set as wallpaper") } } }) end },
    { "field", function() show(field(), true) end },
    { "field-empty", function() show(field{ title = "New folder", input = "", input_hint = "Folder name" }, true) end },
    { "field-error", function()
        local d = show(field{ title = "New folder", input = "Sea stories" }, true)
        package.loaded.fern_fields.fail(d, "A folder with this name already exists.")
    end },
    { "field-note", function() show(field{ title = "Edit note", allow_newline = true,
        input = "Return to this passage when the tide turns, and compare it with the lighthouse log of the "
        .. "sixth chapter." }, true) end },
    { "field-long", function() show(field{ title =
        "Nombre de la carpeta nueva dentro de la biblioteca de este Kobo", description =
        "Las carpetas que empiezan con un punto quedan ocultas.", input = "Cuentos", buttons = { {
            button("Cancelar", { id = "close" }), button("Elegir otra carpeta"),
            button("Crear", { is_enter_default = true }) } } }, true) end },
    { "field-options", function() options(show(field{ title = "Search in files", input = "tide", buttons = { {
        button("Cancel", { id = "close" }), button("Search", { is_enter_default = true }) } } }, true),
        { "Case sensitive", "Include subfolders", "Regular expression" }) end },
    { "field-pages", function() show(field{ title = "Enter page number or percentage", input = "", input_type = "number",
        input_hint = "@12 (1 - 318)  3.77%", description = "x for an absolute page number\n[x] for a page number in the "
        .. "main (linear) flow\n[x]y for a page number in the non-linear fragment y", buttons = {
        { button("Pin current page"), button("Go to pinned page", { enabled = false }) },
        { button("Skim"), button("Go to %") },
        { button("Cancel", { id = "close" }), button("Go to page", { is_enter_default = true }) } } }, true) end },
    { "field-value", function() show(field{ title = "DSHOWOVERLAP", input = "true", buttons = { {
        button("Cancel", { id = "close" }), button("Default", { enabled = false }), button("true"), button("false") } } }, true) end },
    { "field-password", function() show(field{ title = "Password", input = "secret", text_type = "password" }, true) end },
    { "field-review", function() show(field{ title = "Review", input = PAGE:rep(2), allow_newline = true,
        use_available_height = true }, true) end },
    { "field-cloud", function() show(class("multiinputdialog"):new{ title = "WebDAV", fields = {
        { text = "Shelf", hint = "Server display name" }, { text = "https://files.example", hint = "WebDAV address" },
        { text = "ada", hint = "Username" }, { text = "secret", text_type = "password", hint = "Password" },
        { text = "/Books", hint = "Start folder" } }, buttons = { {
            button("Cancel", { id = "close" }), button("Info"), button("Add") } } }, true) end },
    { "field-dates", function() show(class("multiinputdialog"):new{ title = "Page range", fields = {
        { description = "First page", text = "12", input_type = "number" },
        { description = "Last page", text = "318", input_type = "number" } }, buttons = { {
            button("Cancel", { id = "close" }), button("Apply", { is_enter_default = true }) } } }, true) end },
    { "layouts", function()
        G_reader_settings:saveSetting("keyboard_layout", "en")
        G_reader_settings:saveSetting("keyboard_layouts", { "en", "es", "fr", "de" })
        for _, row in ipairs(show(field(), true)._input_widget.keyboard.layout) do -- a held globe key
            for _, key in ipairs(row) do if key._fern_globe then return key.hold_callback() end end
        end
        error("no globe key")
    end },
    { "layouts-more", function()
        local d = show(field(), true)
        local key = { keyboard = d._input_widget.keyboard }
        local list = show(class("keyboardlayoutdialog"):new{ parent = key, keyboard_state = {} })
        key.keyboard_layout_dialog = list
        local rows = list._fern_table.buttons_layout
        rows[#rows][1].callback()
    end },
    { "viewer", function() show(class("textviewer"):new{ title = "The Tide Turns", text = LONG }) end },
    { "viewer-menu", function()
        local viewer = class("textviewer"):new{ title = "The Tide Turns", text = LONG }
        viewer.justified = true
        show(viewer)
        viewer:onShowMenu()
    end },
    { "viewer-find", function()
        local viewer = class("textviewer"):new{ title = "The Tide Turns", text = LONG }
        show(viewer)
        viewer:findDialog()
    end },
    { "viewer-short", function() show(class("textviewer"):new{ title = "Style tweak", text = "p { margin: 0; }",
        buttons_table = { { button("Copy"), button("Close") } } }) end },
    { "viewer-title", function() show(class("textviewer"):new{ title =
        "The tide table of the whole harbor, its islands and the lighthouse beyond them", text = LONG }) end },
    { "viewer-title-lines", function() show(class("textviewer"):new{ title_multilines = true, title =
        "The tide table of the whole harbor, its islands and the lighthouse beyond them", text = LONG }) end },
    { "editor", function() show(field{ title = "Style tweak", input = "p { margin: 0; }", fullscreen = true,
        description = "Its rules", condensed = true, allow_newline = true }, true) end },
    { "spin", function() show(class("spinwidget"):new{ title_text = "Font size", value = 22, value_min = 12,
        value_max = 255, value_step = 0.5, precision = "%.1f", default_value = 22, ok_text = "Set" }) end },
    { "spin-info", function() show(class("spinwidget"):new{ title_text = "Word spacing",
        info_text = "The larger the value, the more room between words.", value = 95, value_min = 10,
        value_max = 500, unit = "%", ok_text = "Set", ok_always_enabled = true,
        extra_text = "Presets", extra_callback = noop }) end },
    { "double", function() show(class("doublespinwidget"):new{ title_text = "Page margins", left_text = "Left",
        right_text = "Right", left_value = 15, left_min = 0, left_max = 140, right_value = 15, right_min = 0,
        right_max = 140, left_default = 10, right_default = 10 }) end },
    { "time", function() show(class("datetimewidget"):new{ hour = 0, min = 30, ok_text = "Set",
        title_text = "Sleep timer" }) end },
    { "date", function() show(class("datetimewidget"):new{ year = 2026, month = 12, day = 11, ok_text = "Set",
        title_text = "Set date" }) end },
    { "radio", function() show(class("radiobuttonwidget"):new{ title_text = "Night mode changed",
        info_text = "Automatic warmth might change it again.", width_factor = 0.9, radio_buttons = {
            { { text = "Resume it at the next change", checked = true, provider = 1 } },
            { { text = "Stop it until the Kobo restarts", provider = 2 } }, { { text = "Turn it off", provider = 3 } } },
        callback = noop }) end },
    { "clipboard", function()
        local device, input = require("device"), show(field(), true)._input_widget
        rawset(device, "input", setmetatable({ getClipboardText = function() return PAGE end },
            { __index = device.input }))
        input.clipboard_settings = {}
        input:onHoldTextBox(nil, { pos = { x = 0, y = 0 } })
        rawset(device, "input", nil)
    end },
    { "selection", function()
        local input = show(field(), true)._input_widget
        input.selection_start_pos, input.charpos = 1, 5
        input:showSelectionDialog()
    end },
    { "fonts", function() show(class("fontchooser"):new{ title = "Item font",
        font_file = require("fontlist"):getFontList()[3], callback = noop }) end },
    { "toast", function() show(class("notification"):new{ text = "Page pinned" }) end },
    { "list", function()
        local items = { current = 3 }
        for i, t in ipairs({ "Prologue", "The Harbour", "Lanterns at Low Tide", "The Glass Orchard" }) do
            items[i] = { text = t, mandatory = tostring(i * 23 - 20) }
        end
        show(class("menu"):new{ title = "Contents", item_table = items, is_borderless = true, covers_fullscreen = true,
            single_line = true, align_baselines = true })
    end },
}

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
                page()
                for _, win in ipairs(UIManager._window_stack) do
                    win.widget:paintTo(screen.bb, win.x or 0, win.y or 0)
                end
                screen.bb:setInverse(0)
                emit(shape .. "-" .. state[1])
                drawn = drawn + 1
            end, function(e) return tostring(e) .. " " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 700) end)
            if not good then print("KOBO_BAD " .. shape .. "-" .. state[1] .. " " .. tostring(why)) end
        end
    end
end
step("drew " .. drawn)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
