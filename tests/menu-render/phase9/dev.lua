-- ARM scene for maintenance. Stage terminal.koplugin/terminputtext.lua and
-- DroidSansMono.ttf under KOBO_PATCHES, without loading the terminal plugin.
-- Only the native input widget runs. Every command callback is a test trap.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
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
for i, name in pairs(Font.fallbacks) do
    local font = name:match("/([^/]+)$")
    if font and require("libs/libkoreader-lfs").attributes("/patches/"..font, "mode") then
        Font.fallbacks[i] = "../patches/"..font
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
    if text:match("^Fern ") then print("KOBO_BAD " .. text) end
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
    local text = TextBoxWidget:new{ text = PAGE:sub(1, 68), face = Font:getFace("NotoSerif-Regular.ttf", 21),
        width = W - 160, height = H - 120, alignment = "justify" }
    text:paintTo(screen.bb, 80, 162)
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
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
assert(dofile("/patches/FernNavigation.lua"))
local function forbidden() error("Opening a window ran a provider") end
local states = {}
local function add(name, open)
    states[#states+1] = { name, open }
end
assert(dofile("/patches/2-fern-maintenance.lua"))
add("statistics", function()
    local items = { { "KOReader started at", "3:20 PM" }, { "Time spent awake", "36 s · 100 %" },
        { "Time in suspend", "0 s" }, { "Counters", "" }, { "  wake-ups", 0 }, { "  charge cycles", 0 },
        { "Process", "" }, { "Processor usage %", "16.2" }, { "Threads", "1" }, { "Virtual memory", "121 MB" },
        { "Storage information", "" }, { "Available", "1 GB" }, { "Total", "2 GB" },
        { "System information", "" }, { "  Available memory (MB)", "312" } }
    local w = show(class("keyvaluepage"):new{ title = "System statistics", kv_pairs = items })
    assert(w.full and w:control("next"))
end)
add("empty", function()
    show(class("keyvaluepage"):new{ title = "System statistics", kv_pairs = {} })
end)
add("aliases", function()
    local w = show(class("keyvaluepage"):new{ title = "Aliases (Shortcuts)", kv_pairs = {
        { "Create a new alias", "", callback = forbidden }, "---",
        { "note", "A saved shortcut with a long description in English", callback = forbidden },
        { "texto", "Un comando guardado en la lista de accesos directos de la terminal", callback = forbidden },
    }, close_callback = noop })
    assert(w:control("entry3"))
end)
add("alias", function()
    show(class("multiinputdialog"):new{ title = "Edit alias", fields = {
        { description = "Alias name:", text = "note" }, { description = "Alias command:", text = "Example" } },
        buttons = {{ button("Cancel"), button("Delete", { callback = forbidden }),
            button("Save", { callback = forbidden }), button("Execute", { callback = forbidden }) }} }, true)
end)
add("report", function(book)
    local w = show(class("confirmbox"):new{ no_ok_button = true, other_buttons_first = true, text = "Report a bug",
        other_buttons = {{ button(book and "Disable verbose logging" or "Enable verbose logging", { callback = forbidden }) }} })
    assert(w:control("primary"))
end)
add("ssh", function()
    show(class("infomessage"):new{ text = "Couldn’t start local SSH.", fern_close = true })
end)
add("address", function()
    show(class("infomessage"):new{ text = "No Wi-Fi address. Stop SSH, then start it.", timeout = 4 })
end)
add("restart", function()
    show(class("confirmbox"):new{ text = "KOReader needs to be restarted to apply the new default settings.",
        ok_text = "Save and restart", cancel_text = "Discard changes", dismissable = false,
        ok_callback = forbidden, cancel_callback = forbidden })
end)
add("shell", function()
    show(class("inputdialog"):new{ title = "Shell to use", input = "",
        buttons = {{ button("Cancel"), button("Default"), button("Save", { enabled = false, callback = forbidden }) }} }, true)
end)
add("invalid", function()
    show(class("infomessage"):new{ text = "Shell is not executable" })
end)
add("terminal", function()
    local keys = {}
    for _, k in ipairs{ "↹", "/", "Esc", "Ctrl", "Ctrl-C", "⇧", "⇩", "☰", "✕" } do
        keys[#keys+1] = button(k, { callback = forbidden })
    end
    local term = dofile("/patches/terminputtext.lua")
    local f = show(class("inputdialog"):new{ title = "Terminal emulator", fullscreen = true,
        input = "$ uptime\n 15:20:41 up 2 days, load average: 0.16\n$ ",
        input_face = Font:getFace("../patches/DroidSansMono.ttf", 18),
        inputtext_class = term, cursor_at_end = true, allow_newline = false, strike_callback = forbidden, buttons = {keys} }, true)
    assert(f.title_bar.close_callback)
end)
local short_height
add("editor", function(book)
    local name = book and ("A very long filename for a draft "):rep(7) .. ".txt" or "Notes.txt"
    local f = show(class("inputdialog"):new{ title = name, input = PAGE:rep(4), fullscreen = true,
        condensed = true, cursor_at_end = false, scroll_by_pan = true, allow_newline = true, add_nav_bar = true, save_callback = forbidden,
        title_bar_left_icon = "appbar.menu", title_bar_left_icon_tap_callback = forbidden,
        view_pos_callback = noop, buttons = {{ button("QR") }} }, true)
    if not book then short_height = f.text_height end
    assert(f.title_bar.title == name and f.text_height > 0 and f.text_height == short_height)
    step("Editor " .. f.title_bar:getHeight() .. " text " .. f.text_height)
end)
add("qr", function()
    show(class("qrmessage"):new{ text = "Example", width = W, height = H })
end)
add("defaults", function()
    local rows = { { text = "DPI = 300", bold = true, callback = forbidden },
        { text = "DRENDER_BOOKMARKS = true", callback = forbidden } }
    show(class("menu"):new{ title = "Defaults", item_table = rows, show_parent = { menu_entries = rows } })
end)
for _, shape in ipairs(SHAPES) do
    local land, night = shape:match("^land") ~= nil, shape:match("night$") ~= nil
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    Theme.invalidate()
    for _, book in ipairs{ false, true } do
        for index, state in ipairs(states) do
            local name = shape .. (book and "-book-" or "-home-") .. state[1]
            UIManager._window_stack = {}
            -- The device loop normally releases old glyphs and buffers.
            -- This scene draws hundreds of windows without an event loop.
            if index % 4 == 1 then collectgarbage("collect") end
            local good, why = xpcall(function()
                screen.bb:setInverse(night and 1 or 0)
                if book then page() else screen.bb:fill(BB.COLOR_WHITE) end
                local bar = StatusBar:new{ width = W, host = { handleEvent = noop }, reader = book,
                    popups = radios, back = noop }
                bar:paintTo(screen.bb, 0, 0)
                bar:free()
                state[2](book)
                assert(#UIManager._window_stack > 0)
                for _, win in ipairs(UIManager._window_stack) do
                    win.widget:paintTo(screen.bb, win.x or 0, win.y or 0)
                end
                screen.bb:setInverse(0)
                emit(name)
            end, debug.traceback)
            if not good then print("KOBO_BAD " .. name .. " " .. why) end
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
