-- English keyboard with real fields. Run as KOBO_RENDER_SCRIPT.
-- No network, live books or credential captures.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end

local SHAPES = { "up-light", "up-night", "land-light", "land-night", "up-compact", "land-compact" }
local failures = 0
local function failed(why)
    failures = failures + 1
    print("KOBO_BAD " .. why)
end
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
local lfs = require("libs/libkoreader-lfs")
local Font = require("ui/font")
step("env")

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

local function noop() end
for _, name in ipairs({ "scheduleIn", "nextTick", "tickAfterNext", "unschedule", "forceRePaint", "setDirty",
    "broadcastEvent", "preventStandby", "allowStandby" }) do UIManager[name] = noop end

local queue = {}
function UIManager:nextTick(fn) queue[#queue + 1] = fn end
local function settle()
    for _ = 1, 10 do
        if #queue == 0 then return end
        local todo = queue
        queue = {}
        for _, fn in ipairs(todo) do fn() end
    end
    error("layout did not settle")
end

local Theme = dofile("/patches/KoboThemeLoad.lua") or package.loaded.kobo_theme
Theme = package.loaded.kobo_theme or Theme
for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-dialogs-lists", "2-fern-dialogs-shared",
    "2-fern-dialogs-quiet", "2-fern-consistency-press", "2-fern-keyboard" }) do
    local done, why = pcall(dofile, "/patches/" .. name .. ".lua")
    if not done then failed(name .. " " .. tostring(why)) end
end
pcall(dofile, "/patches/KoboUndo.lua")
-- The stock dialog opens when a hook fails, so a fallback counts as a fault.
local logger = require("logger")
local warn = logger.warn
logger.warn = function(...)
    local text = { ... }
    for i = 1, select("#", ...) do text[i] = tostring(text[i]) end
    text = table.concat(text, " ")
    if text:find("Fern dialogs", 1, true) then failed(text) end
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
local sample = ("Check the crossing before the last turn. "):rep(18)
local function fileSearch()
    local dialog = field{ title = "File search", input = sample,
        buttons = {{ button("Cancel"), button("Current folder"), button("Home folder", {is_enter_default = true}) }} }
    return show(options(dialog, {"Include subfolders", "Case sensitive", "Match book metadata"}), true)
end
local function webdav()
    -- The config dialog needs no API. Never open a connection or capture it.
    package.loaded["apps/cloudstorage/webdavapi"] = {}
    package.loaded["apps/reader/readerui"] = {}
    local web = require("apps/cloudstorage/webdav")
    web:config({ text = "Reading folder", address = sample, username = "", password = "", url = "" }, noop)
    local dialog = web.settings_dialog
    dialog:onSwitchFocus(dialog.input_fields[2])
    return dialog
end
local function style()
    local tweak = require("apps/reader/modules/readerstyletweak")
    tweak.onEditBookTweak{ book_style_tweak = ("p { text-indent: 0; }\n"):rep(20) }
    return UIManager:getNthTopWidget().inputbox.parent
end
local function note()
    local marks = dofile("/patches/FernMarks.lua")
    local edit = require("userpatch").getUpValue(marks.note, "editor")
    return edit{title = "Edit note", from = sample, text = sample, key = "example", hint = "Note", save = noop}
end
local function find()
    package.loaded.fern_reading_find = { sheet = function() return {} end }
    local find = dofile("/patches/FernFindInBook.lua")
    local state = {query = sample, large = true, layout = 0}
    local panel = {ui = {document = {}, search = { _fern_passages = state }}, top = 0, head_h = 90,
        show_parent = require("ui/widget/container/inputcontainer"):new{}}
    local row = find.widget(panel, W - 260)
    panel.show_parent[1] = row
    show(panel.show_parent)
    row:paintTo(screen.bb, 210, 90)
    state.view:edit()
    return {paintTo = function() row:paintTo(screen.bb, 210, 90) end}
end
for _, shape in ipairs(SHAPES) do
    local compact = shape:match("compact$") ~= nil
    local land, night = shape:match("^land") ~= nil, shape:match("night$") ~= nil
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    Theme.invalidate()
    for _, case in ipairs{{"file", fileSearch}, {"find", find}, {"note", note}, {"style", style}, {"webdav", webdav}} do
        local name = shape .. "-" .. case[1]
        local done, why = xpcall(function()
            UIManager._window_stack, queue = {}, {}
            G_reader_settings:saveSetting("keyboard_key_compact", compact)
            G_reader_settings:saveSetting("keyboard_key_font_size", compact and 16 or night and 30 or 22)
            G_reader_settings:saveSetting("keyboard_key_bold", night)
            screen.bb:setInverse(night and 1 or 0)
            screen.bb:fill(BB.COLOR_WHITE)
            local form = case[2]()
            settle()
            local board = UIManager:getNthTopWidget()
            assert(board._fern_grid, "English keyboard absent")
            -- Find in book measures its row before entering edit mode.
            -- Paint a clean final frame after that row changes height.
            screen.bb:fill(BB.COLOR_WHITE)
            form:paintTo(screen.bb, 0, 0)
            board:paintTo(screen.bb, 0, 0, true)
            local d, f = board.dimen, board.inputbox.dimen
            local box = form.dialog_frame and form.dialog_frame.dimen or form.dimen
            assert(f and f.y >= 0 and f.y + f.h <= d.y, "field overlaps keyboard")
            if case[1] == "note" then assert(form.inputs.note.input == board.inputbox, "stale note field") end
            if box then assert(box.y >= 0 and box.y + box.h <= d.y, "actions overlap keyboard") end
            step(name .. " field ends " .. (f.y+f.h) .. " form ends " .. (box and box.y+box.h or "-") .. " keyboard begins " .. d.y)
            screen.bb:setInverse(0)
            if not KEYBOARD_CHECK_ONLY and not compact and case[1] ~= "webdav" then emit(name) end
            if case[1] == "note" then
                local input = board.inputbox
                local before = input.charpos
                for _ = 1, 90 do input:leftChar() end
                assert(input.charpos == before - 90, "cursor did not cross wrapped lines")
                for _ = 1, 90 do input:rightChar() end
                assert(input.charpos == before, "cursor did not return")
            end
            if case[1] == "style" then
                form.button_table:getButtonById("css_suggestions_button_id").callback()
                local popup = UIManager:getNthTopWidget()
                assert(popup ~= board, "no CSS suggestions")
                popup:paintTo(screen.bb, 0, 0)
                local region = popup.dimen
                assert(region.y >= 0 and region.y + region.h <= H, "suggestions off screen")
                UIManager:close(popup)
            end
            board:hideKeyboard()
            board:free()
        end, debug.traceback)
        if not done then failed(name .. " " .. why) end
    end
end
assert(failures == 0, "keyboard render failed")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
