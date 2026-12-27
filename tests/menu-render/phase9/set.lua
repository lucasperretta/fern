-- ARM scene for Settings, staged with the shared dialogs and FernNavigation.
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
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
assert(dofile("/patches/FernNavigation.lua"))
local function forbidden() error("Opening a window ran a provider") end
local states = {}
local function add(name, open, book_only)
    states[#states+1] = { name, open, book_only }
end
assert(dofile("/patches/2-fern-setting-windows.lua"))
add("gestures", function(book)
    local rows = { { "Tap corner", " " }, { "Top left", "Toggle page flipping" },
        { "Top right", "Toggle bookmark" }, { "Bottom left", "Toggle frontlight", separator = true },
        { "One-finger swipe", " " }, { "Left edge down", "Decrease frontlight brightness" },
        { "Left edge up", "Increase frontlight brightness" },
        { "Right edge down", "Disminuir la temperatura de la luz de la pantalla" },
        { "Custom multiswipes", " " } }
    for i = 1, 7 do rows[#rows+1] = { "→ ↓ ←", "Show a list of actions", callback = forbidden } end
    local p = show(class("keyvaluepage"):new{ title = book and "Gestures in reader" or "Gestures in file browser",
        value_overflow_align = "right", kv_pairs = rows })
    assert(p.full and p:control("next"))
end)
add("night-question", function(book)
    local w = show(class("radiobuttonwidget"):new{ title_text = "Night mode changed", radio_buttons = {
        {{ text = "Show this warning again", provider = forbidden }},
        {{ text = "Hide the warning until the next book is opened", provider = forbidden }},
        {{ text = "Hide this warning permanently", provider = forbidden }},
        {{ text = "Disable AutoWarmth's nightmode control", provider = forbidden }} }, callback = forbidden })
    assert(w:control("answer4"))
    if book then w:activate("answer4") end
end)
add("recorder", function(book)
    local w = show(class("inputdialog"):new{ title = "Multiswipe recorder", input_hint = "Make a multiswipe gesture",
        buttons = {{ button("Cancel", { id = "close" }), button("Save", { is_enter_default = true }) }} })
    assert(w:control("primary"))
    if book then w:setInputText("➡ ⬇ ⬅") end
end)
add("keep", function()
    show(class("confirmbox"):new{ ok_text = "Stay alive", cancel_text = "Close",
        text = "Keep alive", ok_callback = forbidden, cancel_callback = forbidden })
end)
add("night-step", function()
    local w = show(class("confirmbox"):new{ text = "Night mode", ok_text = "Turn on", cancel_text = "Turn off",
        other_buttons = {{button("Cancel", { callback = false })}}, ok_callback = forbidden, cancel_callback = forbidden })
    assert(w:control("off"))
end)
add("keep-on", function()
    local share = require("pluginshare")
    share.keepalive = true
    local w = show(class("confirmbox"):new{ ok_text = "Stay alive", cancel_text = "Close",
        text = "Keep alive", ok_callback = forbidden, cancel_callback = forbidden })
    assert(w.spec.actions[2].label == "Turn off")
    share.keepalive = nil
end)
add("coordinates", function(book)
    local f = show(class("doublespinwidget"):new{ title_text = "Set location", left_text = "Latitude", right_text = "Longitude",
        left_value = 43.36, right_value = -8.41, left_min = -90, left_max = 90, right_min = -180, right_max = 180, callback = forbidden })
    assert(f.title == "Coordinates")
    local save = f.button_table:getButtonById("save")
    assert(save and not save.enabled)
    if book then
        f.input_fields[1]:setText("42.1")
        assert(save.enabled)
    end
end)
for _, item in ipairs{
    { "date", "Set date", { year = 2026, month = 3, day = 4 } },
    { "time", "Set time", { hour = 5, min = 2 } },
    { "schedule", "Set time", { hour = 20, min = 3, hour_min = -1, hour_max = 24, extra_text = "Invalidate", extra_callback = forbidden } },
    { "timeout", "Timeout for autosuspend", { hour = 0, min = 15, extra_text = "Disable", extra_callback = forbidden,
        default_value = "15 min", default_callback = forbidden } },
    { "long-time", "Tiempo de espera antes de apagar automáticamente el dispositivo", { day = 1, hour = 2, day_min = 0 } },
} do
    add(item[1], function()
        local o = { title_text = item[2], callback = forbidden, ok_text = item[2]:match("^Set") and item[2] or "Set timeout" }
        for k,v in pairs(item[3]) do o[k] = v end
        local w = show(class("datetimewidget"):new(o))
        assert(w.cancel_text == "Cancel")
    end)
end
for _, item in ipairs{
    { "dpi", "Set custom screen DPI", 300, 90, 900, 10 },
    { "cover", "Books per row (5)", 5, 2, 8, 1, 4 },
    { "stretch", "Set maximum stretch limit", 8, 0, 25, 1, 8, "%" },
    { "opacity", "Container opacity", 80, 0, 100, 5, 100, "%" },
    { "footer", "Item font size", 8, 8, 36, 1, 14 },
    { "interval", "Double tap interval", 300, 100, 2000, 100, 300, "ms" },
    { "dimmer", "Dim to percentage", 10, 0, 100, 1, 20, "%" },
    { "altitude", "Altitude", 20, -100, 15000, 10, 200, "m" },
    { "action", "Increase frontlight brightness", 5, 1, 100, 1 },
} do
    add(item[1], function()
        show(class("spinwidget"):new{ title_text = item[2], value = item[3], value_min = item[4], value_max = item[5],
            value_step = item[6], default_value = item[7], unit = item[8], ok_text = "Set",
            keep_shown_on_apply = item[1] == "footer", ok_always_enabled = item[1] == "action", callback = forbidden })
    end)
end
for _, item in ipairs{
    { "levels", "Battery level alert thresholds", "Low", "High", 15, 95, 1, 95, 15, 100 },
    { "list", "Portrait mosaic mode", "Columns", "Rows", 4, 3, 2, 8, 2, 8 },
    { "flashes", "Sleep screen flashes", "Redraws", "Delay (ms)", 2, 1000, 0, 4, 0, 2000 },
} do
    add(item[1], function()
        show(class("doublespinwidget"):new{ title_text = item[2], left_text = item[3], right_text = item[4],
            left_value = item[5], right_value = item[6], left_min = item[7], left_max = item[8],
            right_min = item[9], right_max = item[10], unit = item[1] == "levels" and "%" or nil,
            left_default = item[1] == "levels" and 20 or item[1] == "list" and 3 or 2,
            right_default = item[1] == "levels" and 100 or item[1] == "list" and 3 or 1000,
            keep_shown_on_apply = item[1] == "list", callback = forbidden })
    end)
end
for _, item in ipairs{
    { "place", "Location name", "Harbor", "OK" },
    { "sleep", "Sleep screen message", "Sleeping", "Set message" },
    { "exit", "'Exit sleep screen' message", "Tap to wake", "Set message" },
    { "name", "Enter action name", "Evening light", "Save" },
} do
    add(item[1], function()
        local keys = { button("Cancel", { id = "close" }) }
        if item[4] == "Set message" then keys[2] = button("Info") end
        if item[1] == "name" then table.insert(keys, 1, button("Default")) end
        keys[#keys+1] = button(item[4], { callback = forbidden })
        show(class("inputdialog"):new{ title = item[2], input = item[3], buttons = { keys } }, true)
    end)
end
add("footer-text", function()
    show(class("multiinputdialog"):new{ title = "Enter a custom text",
        fields = {{text = "~"}, {text = "1", input_type = "number"}},
        buttons = {{ button("Cancel", { id = "close" }), button("Info"), button("Set") }} }, true)
end)
-- The bottom menu is available only in a book. Open every native tab
-- with defaults, including options specific to fixed-layout documents.
for _, kind in ipairs{ "cre", "kopt" } do
    for index = 1, kind == "cre" and 6 or 7 do
        add("bottom-" .. kind .. "-" .. index, function()
            local options = require("ui/data/" .. kind .. "options")
            local c = require("configurable"):new()
            c:loadDefaults(options)
            local doc = { configurable = c, is_pdf = kind == "kopt", info = { has_pages = kind == "kopt" },
                getEmbeddedFontList = function() return {} end }
            local d = class("configdialog"):new{ covers_footer = true, config_options = options,
                configurable = c, document = doc, ui = { document = doc } }
            d:onShowConfigPanel(index)
            assert(d.panel_index == index and #d.config_menubar.menu_items == #options)
            assert(rawget(d.config_menubar[1], "paintTo"))
            show(d)
        end, true)
    end
end
for _, shape in ipairs(SHAPES) do
    local land, night = shape:match("^land") ~= nil, shape:match("night$") ~= nil
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    Theme.invalidate()
    for _, book in ipairs{ false, true } do
        for index, state in ipairs(states) do
            if book or not state[3] then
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
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
