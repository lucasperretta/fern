-- Use the same dummy framebuffer and PNG transport as render.lua.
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
local Geom
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canRestart = true, canUseWAL = true, isKobo = true, hasGSensor = true }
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
local fontPath = "../patches/fern-render-fonts/"
for _, key in ipairs{ "scfont", "hpkfont", "infont", "smallinfont" } do
    Font.fontmap[key] = fontPath .. "DroidSansMono.ttf"
end
for i, name in pairs(Font.fallbacks) do
    if name == "nerdfonts/symbols.ttf" or name:match("^freefont/") then
        Font.fallbacks[i] = fontPath .. name:match("[^/]+$")
    end
end
local UIManager = require("ui/uimanager")
-- Use the stock device event handler, on the dummy display. The one
-- permitted exit here is Restart later. Never broadcast Restart.
local Generic = require("device/generic/device")
local api = { UIManagerReady = function() end }
local events = setmetatable({ input = api, powerd = api, canRestart = function() return true end,
    canReboot = function() return false end, canPowerOff = function() return false end,
    setEventHandlers = function() end }, {__index = Generic})
events:_UIManagerReady(UIManager)
local broadcast = UIManager.broadcastEvent
function UIManager:broadcastEvent(event, ...)
    assert(event.handler ~= "onRestart")
    return broadcast(self, event, ...)
end
step("uimanager")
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

package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
local theme = package.loaded.kobo_theme
theme.set("palette", "oak")
theme.set("intensity", "vivid")
theme.set("bars", true)
-- Stage lh.lua, profiles.koplugin/main.lua and japanese.koplugin/main.lua under the render copy of
-- patches. Both packages share this real panel and status bar fixture.
-- Bind the same native rows the panel gets from its registrations.
local function registered(id, item, ui)
    if not item then return end
    item.id = id
    local extras = { tabs = function() return { {} } end }
    Kobo.build("reader", ui or {}, {{item}}, extras)
    return extras.native(id)
end
local P = { decorate = registered }
local L = P
dofile("/patches/2-fern-dialogs-shared.lua")
dofile("/patches/2-fern-dialogs-quiet.lua")
local language = dofile("/patches/lh.lua")
local loader = require("pluginloader")
local nativeRestart = UIManager.askForRestart
local function showPluginPages(panel, draw, open, top)
    loader.all_plugins = {
        { name = "readtimer", fullname = "Reading timer", description = "Reminds you to take a break.", enable = true },
        { name = "sample", fullname = "Herramientas para configurar las colecciones y las anotaciones de lectura",
            description = "Adds tools for reviewing highlights, reading notes and searches in a collection.", enable = false },
    }
    loader.loaded_plugins = { readtimer = { settings_key = "timer" } }
    loader.show_info = true
    G_reader_settings:saveSetting("plugins_disabled", {sample = true})
    local groups = P.decorate("plugin_management", { sub_item_table = loader:genPluginManagerSubItem() }).sub_item_table
    open("Manage plugins", groups)
    draw("plugins")
    open("User plugins", groups[2].sub_item_table)
    draw("user")
    open("Built-in plugins", groups[1].sub_item_table)
    draw("builtin")
    panel.item_table[1].hold_callback(panel)
    local dialog = top()
    draw("actions")
    dialog:activate("plugin2")
    draw("delete")
    top():onBack()
    assert(top() == dialog)
    dialog:onBack()
    assert(not top())
    assert(UIManager.askForRestart == nativeRestart, "the scene replaced the native restart question")
    panel.item_table[1].callback(panel)
    UIManager:_checkTasks()
    panel:updateItems()
    local restart = assert(top(), "no restart question")
    assert(restart.text == "This will take effect on next restart.")
    assert(restart.cancel_text == "Restart later" and restart.ok_text == "Restart now")
    draw("restart")
    restart:onClose()
    draw("changed")
    local patches = P.decorate("patch_management", { sub_item_table = {
        { text = "About patch management", callback = function() end },
        { text = "Patches executed: 2", callback = function() end },
        { text = "On startup", sub_item_table = {}, enabled = false },
        { text = "After setup", sub_item_table = {
            { text = "2-fern-reading-footer", checked_func = function() return true end },
            { text = "2-fern-settings-save", checked_func = function() return true end },
            { text = "2-example ⚠", checked_func = function() return false end },
        } },
    } }).sub_item_table
    open("Manage patches", patches)
    draw("stages")
    open("After setup", patches[4].sub_item_table)
    draw("invalid")
    package.loaded.dispatcher = { menuTextFunc = function(_, entry)
        return entry.first and "2 actions" or "Nothing"
    end }
    local profiles = dofile("/patches/profiles.koplugin/main.lua")
    profiles.document = panel.host == "reader" and {} or nil
    profiles.data, profiles.autoexec, profiles.external_autoexec_triggers = {}, {}, {}
    local menu = {}
    profiles:addToMainMenu(menu)
    local root = P.decorate("profiles", menu.profiles, {profiles = profiles})
    open("Profiles", root.sub_item_table_func())
    draw("empty")
    profiles.data.Evening = { settings = {name = "Evening"}, first = true, second = true }
    profiles.data["Large print"] = { settings = {name = "Large print"} }
    profiles.autoexec.Resume = { Evening = true }
    local saved = root.sub_item_table_func()
    open("Profiles", saved)
    draw("profiles")
    local new = saved[1]
    new.callback(panel)
    local input = UIManager._window_stack[1].widget
    input:setInputText("Evening")
    input.buttons[1][2].callback()
    assert(input._added_widgets[1][1].text == "Profile already exists: Evening")
    assert(input.dialog_frame:getSize().h <= input[1].dimen.h, "name error overlaps keyboard")
    draw("conflict")
    assert(UIManager:isWidgetShown(input) and input:getInputText() == "Evening")
    input.buttons[1][1].callback()
    open("Large print", saved[#saved].sub_item_table)
    draw("no-actions")
    local one = saved[#saved-1].sub_item_table
    open("Evening", one)
    draw("profile")
    for i, tag in ipairs{"rename", "duplicate"} do
        one[i+6].callback(panel)
        input = UIManager._window_stack[1].widget
        draw(tag)
        input.buttons[1][1].callback()
    end
    one[9].callback(panel)
    draw("remove")
    top():onBack()
end

-- EXTRA_ONLY runs just the additional nested states against the pinned
-- Profiles plugin. No settings file is opened by this fixture.
local function nested(panel, draw, open, top)
    package.loaded.dispatcher = { execute = function() error("unexpected execution") end }
    local profiles = dofile("/patches/profiles.koplugin/main.lua")
    local name = "Evening reading with extra space between the lines"
    profiles.data = { [name] = { settings = { auto_exec_ask = true } } }
    profiles.autoexec, profiles.external_autoexec_triggers = { Start = { [name] = true } }, {}
    local menu = {}
    profiles:addToMainMenu(menu)
    local root = P.decorate("profiles", menu.profiles, {profiles = profiles})
    local saved = root.sub_item_table_func()
    local actions = saved[#saved].sub_item_table
    local auto = actions[3].sub_item_table_func()
    open("Auto-execute", auto)
    draw("triggers")
    profiles:executeAutoExec(name, "Start")
    draw("ask")
    top():onBack()
    local delays = auto[2].sub_item_table_func()
    open("Executing delay", delays)
    delays[3].callback(panel)
    top().spec.body[1]:activate("plus")
    draw("delay")
    top():onBack()
    assert(not profiles.data[name].settings.auto_exec_delay)
    local hours = auto[3].sub_item_table_func()
    open("Only within time interval", hours)
    hours[1].callback(panel)
    draw("hours")
    top():onBack()
    assert(not profiles.data[name].settings.auto_exec_time_interval)
end

local function scene(host, wide, night)
    W, H = wide and 1680 or 1264, wide and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = night
    theme.invalidate()
    local prefix = host .. (wide and "-wide-" or "-portrait-") .. (night and "night-" or "light-")
    local tabs = {}
    for _, key in ipairs(host == "home" and {"home", "accounts", "settings", "more"}
            or {"book", "layout", "audio", "accounts", "settings", "more"}) do
        tabs[#tabs+1] = { kobo_key = key, kobo_caption = key:gsub("^%l", string.upper),
            kobo_icon = ({home="grid",book="book",layout="type",audio="headphones",accounts="account",
                settings="gear",more="ellipsis"})[key] }
    end
    local panel = Kobo.Panel:new{ host = host, ui = {}, top = StatusBar.height(), not_shown = true,
        tab_item_table = tabs, exit_item = { text = "Exit" } }
    panel.not_shown, panel.visible = nil, true
    local function open(title, rows)
        rows.kobo_title = title
        panel.item_table_stack, panel.item_table = { tabs[panel.cur_tab] }, rows
        panel:updateItems(1, rows.open_on_menu_item_id_func and rows.open_on_menu_item_id_func())
    end
    local function draw(tag)
        if LAST_ONLY and not ({conflict=true, profile=true, ["no-actions"]=true,
            rename=true, duplicate=true, remove=true})[tag] then return end
        if REPAIR_ONLY and not ({ plugins=true, stages=true, restart=true, profiles=true,
            empty=true, profile=true, remove=true, conflict=true, rename=true, duplicate=true,
            ["lh-language"]=true, ["lh-japanese"]=true, ["lh-groups"]=true })[tag] then return end
        screen.bb:setInverse(night and 1 or 0)
        screen.bb:fill(BB.COLOR_WHITE)
        local bar = StatusBar:new{ width = W, host = { handleEvent = function() end },
            show_parent = panel, popups = radios, reader = host == "reader", back = function() end }
        bar:paintTo(screen.bb, 0, 0)
        bar:free()
        panel:paintTo(screen.bb, 0, 0)
        for _, layer in ipairs(UIManager._window_stack) do
            local win = layer.widget
            win:paintTo(screen.bb, 0, 0)
            local size = win.dimen or win:getSize()
            assert(size.w <= W and size.h <= H, tag)
            step(tag .. " " .. size.w .. "x" .. size.h)
        end
        screen.bb:setInverse(0)
        assert(panel.dimen.h + panel.top <= H)
        emit(prefix .. tag)
    end
    local function top()
        local stack = UIManager._window_stack
        return stack[#stack] and stack[#stack].widget
    end
    panel:switchMenuTab(#tabs)
    if not EXTRA_ONLY then showPluginPages(panel, draw, open, top) end
    if not REPAIR_ONLY and not LAST_ONLY then nested(panel, draw, open, top) end
    panel:switchMenuTab(#tabs-1)
    if not LAST_ONLY then language(L, panel, function(tag) draw("lh-" .. tag) end, open, top) end
    assert(not top())
    panel:freeWidgets()
end
for _, host in ipairs(RENDER_HOST and {RENDER_HOST} or {"home", "reader"}) do
    for _, wide in ipairs(RENDER_WIDE ~= nil and {RENDER_WIDE} or {false, true}) do
        for _, night in ipairs{false, true} do scene(host, wide, night) end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
