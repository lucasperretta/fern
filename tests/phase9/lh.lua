-- covers: patches/FernLanguageTools.lua patches/KoboSettingsGlyphs.lua
-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/FernExtensions.lua patches/FernWindow.lua patches/FernNumber.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local eq, check, UI = T.eq, T.check, k.ui.manager
local function top() local stack = k.ui.windows() return stack[#stack] end
local panel = { updateItems = function() end, item_table_stack = {} }
local restarts = 0
function UI:askForRestart() restarts = restarts + 1 end
widgets.plain("ui/widget/infomessage", "ui/widget/confirmbox", "ui/widget/buttondialog", "ui/widget/spinwidget")

local plugins = T.use("stock-plugin")
local L = T.patch("FernLanguageTools")
local native = dofile(T.stock() .. "/frontend/ui/language.lua"):getLangMenuTable()
G_reader_settings:saveSetting("language", "uk")
local choices = L.decorate("language", native).sub_item_table
local focused = choices.open_on_menu_item_id_func and choices.open_on_menu_item_id_func()
check(focused, "open Language at Ukrainian")
for i, option in ipairs(choices) do
    if option.checked_func() then check(i > 30 and focused and option.menu_item_id == focused) end
end
eq(native.sub_item_table.open_on_menu_item_id_func, nil)
local list = {}
for i = 1, 30 do list[i] = { text = "Language " .. i, checked = i == 27 } end
local root = L.decorate("language_support", { sub_item_table = list, help_text = "KOReader language plugins" })
local rows = root.sub_item_table
check(rows.open_on_menu_item_id_func())
eq(rows.open_on_menu_item_id_func(), rows[27].menu_item_id)
eq(root.help_text, "Fern language plugins")
eq(list[27].menu_item_id, nil)
rows[27].checked = false
rows[19].checked_func = function() return true end
eq(rows.open_on_menu_item_id_func(), rows[19].menu_item_id)
root.hold_callback()
eq(top().spec.body, "Fern language plugins")
top():onBack()
eq(L.decorate("language_support", nil), nil)

-- The pinned Japanese provider creates its own controls and setter.
T.module("deinflector", { new = function() return {} end })
T.module("languagesupport", { registerPlugin = function() end })
T.module("apps/reader/modules/readerdictionary", {})
local Japanese = plugins.load("japanese")
local provider = plugins.new(Japanese, { dictionary = {} })
provider.deinflector = { genMenuItems = function() return {} end }
local jp = L.decorate("language_support", { sub_item_table = {provider:genMenuItem()} })
panel.item_table = jp.sub_item_table[1].sub_item_table
local scan = panel.item_table[1].kobo_widget(panel, 1000)
local function contains(text)
    for _, item in ipairs(scan.items) do
        if item.widget and item.widget.text == text then return true end
    end
end
check(contains("20 characters"), "scan unit")
check(scan.items[2].widget and scan.items[2].widget.file and scan.items[2].widget.file:find("/search.svg"), "scan glyph")
scan:activate("plus")
eq(provider.max_scan_length, 21)
eq(G_reader_settings:readSetting("language_japanese_text_scan_length"), 21)
scan:activate("value")
top():activate("4")
top():onBack()
eq(provider.max_scan_length, 21)
scan:activate("value")
top():activate("5")
panel.closed = true
top():activate("primary")
eq(provider.max_scan_length, 21)
if top() then top():onBack() end
panel.closed = nil
provider.max_scan_length = 1000
scan:refresh()
scan:activate("plus")
eq(provider.max_scan_length, 1000)
scan:free()

-- Use the real fallback menu with a synthetic font catalogue.
widgets.Font.additional_fallback_max_nb = 1
T.module("fontlist", { getFontList = function() return {"a","b"} end, fontinfo = {
    a = { { name = "Noto Sans Example A", path = "a" } },
    b = { { name = "Noto Sans Example B", path = "b" } },
} })
local fonts = L.decorate("font_ui_fallbacks", dofile(T.stock() .. "/frontend/ui/elements/font_ui_fallbacks.lua"))
local options = fonts.sub_item_table_func()
options[1].callback()
eq(top().spec.title, "About fallback fonts")
top():onBack()
options[#options-1].callback()
options[#options].callback()
eq(top().spec.title, "Too many fallback fonts")
eq(top().spec.body, "Turn one off to add this one.")
eq(restarts, 1)
top():onBack()
check(not options[#options].checked_func())

-- Native groups, assignment and restoration. Only action storage and
-- the dispatcher choice list are fixtures.
local device = require("device")
local attached = false
device.input.group.Alphabet = {"A", "B"}
device.hasScreenKB, device.hasSymKey, device.supportsGamepad = function() return false end,
    function() return false end, function() return false end
device.hasKeyboard = function() return attached end
T.module("device/sdl/gamepad", {})
T.module("dispatcher", { init = function() end, registerAction = function() end,
    menuTextFunc = function(_, actions) return actions[1] or "No action" end,
    addSubMenu = function(_, owner, menu, location, key)
        table.insert(menu, { text = "Nothing" })
        table.insert(menu, { text = "Book map", callback = function()
            location[key] = {"Book map"}
            owner.updated = true
        end })
        table.insert(menu, { text = "General", sub_item_table = {
            {text="Test", callback=function() location[key]={"Changed"} end,
                hold_callback=function() location[key]=nil end},
        } })
    end,
    removeActions = function(actions, remove)
        if actions and #actions > 1 then
            UI:show(require("ui/widget/confirmbox"):new{ text = "2 actions will be removed.", ok_callback = remove })
        else remove() end
    end,
})
eq(plugins.find("hotkeys"), nil, "no registered shortcuts without a keyboard")
eq(L.decorate("hotkeys", {}), nil)
attached = true
local Hotkeys = plugins.load("hotkeys")
local settings = require("luasettings")
Hotkeys.settings_data = settings:wrap{ hotkeys_fm = {}, hotkeys_reader = {} }
local hot = plugins.new(Hotkeys, { menu = { registerToMainMenu = function() end }, filesearcher = { key_events = {} } })
eq(hot.hotkey_mode, "hotkeys_fm")
hot.defaults = { modifier_plus_up = {"Chapters"} }
hot.hotkeys = { modifier_plus_up = {"Chapters", "Book map"} }
local function reload()
    local menu = {}
    hot:addToMainMenu(menu)
    return L.decorate("hotkeys", menu.hotkeys).sub_item_table
end
local groups = reload()
local glyphs = T.patch("KoboSettingsGlyphs")
check(pcall(glyphs.open, glyphs.roots.home, groups[1], groups[1].text), "shortcut groups can open under Settings")
eq(groups[1].kobo_icon, "scroll")
eq(groups[2].kobo_icon, "page-button")
eq(groups[3].kobo_icon, "keyboard")
eq(groups[4].kobo_icon, "type")
local keys = groups[1].sub_item_table
eq(keys[1].text_func(), "Shift + Up")
eq(keys[1].mandatory_func(), "Chapters")
check(not keys[2].enabled_func())
local commands = keys[1].sub_item_table_func()
panel.item_table = commands
commands[2].callback(panel)
top():onBack()
eq(#hot.hotkeys.modifier_plus_up, 2)
commands[2].callback(panel)
panel.item_table = {}
top():activate("primary")
eq(#hot.hotkeys.modifier_plus_up, 2)
eq(top(), nil, "late answer closes")
if top() then top():onBack() end
panel.item_table = commands
commands[2].callback(panel)
top():activate("primary")
eq(keys[1].mandatory_func(), "No action")
commands[3].callback(panel)
eq(reload()[1].sub_item_table[1].mandatory_func(), "Book map")
commands[1].callback(panel)
eq(reload()[1].sub_item_table[1].mandatory_func(), "Chapters")
attached = false
check(not keys[1].enabled_func())
eq(keys[1].sub_item_table_func(), nil)
eq(top(), nil)
-- Disconnect while a removal is being confirmed. Keep the binding.
attached = true
hot.hotkeys.modifier_plus_up = { "Book map", "Chapters" }
commands[2].callback(panel)
attached = false
top():activate("primary")
eq(#hot.hotkeys.modifier_plus_up, 2)
eq(top(), nil, "late answer closes")
if top() then top():onBack() end
attached = true
commands[2].callback(panel)
local replacement = {"Book map", "Chapters"} -- even the same caption must not match
hot.hotkeys.modifier_plus_up = replacement
top():activate("primary")
eq(hot.hotkeys.modifier_plus_up, replacement, "a different shortcut at the same key")
if top() then top():onBack() end
replacement = {"KOReader notes", "Chapters"}
hot.hotkeys.modifier_plus_up = replacement
eq(keys[1].mandatory_func(), "KOReader notes", "retain assigned value")
hot.hotkeys.modifier_plus_up = { "Restart KOReader", restart = true }
eq(keys[1].mandatory_func(), "Restart Fern", "the dispatcher owns this string")
hot.hotkeys.modifier_plus_up = replacement
local action = commands[4].sub_item_table[1]
attached = false
action.callback(panel)
eq(hot.hotkeys.modifier_plus_up, replacement, "General tap after detach")
action.hold_callback(panel)
eq(hot.hotkeys.modifier_plus_up, replacement, "General hold after detach")
attached = true
commands[2].callback(panel)
replacement[3] = "Another action"
top():activate("primary")
eq(hot.hotkeys.modifier_plus_up, replacement, "No action after an in-place addition")
eq(top(), nil)
if top() then top():onBack() end

-- Load just the pinned dispatcher menu builders, retaining their source
-- positions. No reader or event handlers are needed to edit these actions.
local path = T.stock().."/frontend/dispatcher.lua"
local source = assert(io.open(path))
local lines = {}
for i=1,1316 do
    local line = assert(source:read("*l"))
    lines[i] = i >= 824 and line or ""
end
source:close()
local dispatcher = require("dispatcher")
dispatcher.init, dispatcher._addToOrder = function() end, function() end
dispatcher.iter_func = pairs
dispatcher.getNameFromItem = function(_, name) return name end
local chunk = assert(loadstring(table.concat(lines, "\n"), "@"..path))
setfenv(chunk, setmetatable({Dispatcher=dispatcher, Device=device, UIManager=UI, util=require("util"),
    _=require("gettext"), dispatcher_menu_order={"set_frontlight","history"},
    settingsList={set_frontlight={category="absolutenumber", screen=true, min=0, max=100},
        history={category="none",general=true,title="History"}}}, {__index=_G}))
chunk()
local sort = require("ui/widget/sortwidget")
T.module("ui/widget/sortwidget", widgets.class{marked=0, onReturn=sort.onReturn, onClose=sort.onClose})
T.module("ui/widget/spinwidget", widgets.class{})
for _, change in ipairs{"replace", "edit", "detach", "keyboard", "remap", "remove", "save"} do
    for _, order in ipairs{false,true} do
        local old = {set_frontlight=25, history=true, settings={show_as_quickmenu=true}}
        hot.hotkeys.modifier_plus_up = old
        local list = keys[1].sub_item_table_func()
        panel.item_table = list
        device.input.event_map = { [10] = "Up" }
        local editor = order and list[10] or list[5].sub_item_table[1]
        editor.callback(panel)
        local win = top()
        local fresh = require("util").tableDeepCopy(old)
        local map = device.input.event_map
        if change == "replace" then hot.hotkeys.modifier_plus_up = fresh
        elseif change == "edit" then old.settings.notify = true
        elseif change == "detach" then attached = false
        elseif change == "keyboard" then device.input.event_map = { [10] = "Up" }
        elseif change == "remap" then device.input.event_map[10] = "Down"
        elseif change == "remove" then hot.hotkeys.modifier_plus_up = nil end
        hot.updated = false
        win.value = 80
        if order and change == "save" then win.item_table[1].callback() end
        if order then
            win:onReturn()
            eq(top(), nil, "Arrange actions closes")
        else
            win:callback()
            UI:close(win)
        end
        eq(hot.updated, change == "save", change.." save")
        eq(old.set_frontlight, not order and change == "save" and 80 or 25, change.." old value")
        eq(fresh.set_frontlight, 25, change.." new value")
        eq(old.settings.order ~= nil, order and change == "save", change.." old order")
        eq(fresh.settings.order, nil)
        if change == "remove" then eq(hot.hotkeys.modifier_plus_up, nil, "no recreation") end
        attached, device.input.event_map = true, map
    end
end
-- Use the pinned external keyboard notice paths with synthetic adapters.
-- No kernel interfaces, discovery, real input device or OTG change.
T.module("ui/widget/inputtext", { initInputEvents = function() end })
T.module("ffi/fbink_input_h", {})
T.module("ffi/posix_h", {})
device.isKindle = function() return true end
T.module("ui/widget/infomessage", widgets.class{})
local External = plugins.load("externalkeyboard")
External.findAndSetupKeyboards = function() end
local external = plugins.new(External, { menu = { registerToMainMenu = function(_, instance)
    eq(instance.name, "externalkeyboard")
    L.installKeyboard(instance)
end } })
external._broadcastConnected, external._broadcastDisconnected = function() end, function() end
device.input.fdopen = function() error("Unavailable") end
external:setupKeyboard{event_path = "example", name = "test"}
check(top().spec and top().spec.title == "Could not open keyboard", "keyboard notice before its page opens")
UI:close(top())
device.input.close = function() end
device.input.fdopen = function() return 1 end
local source = dofile
function _G.dofile(file)
    if file == "plugins/externalkeyboard.koplugin/event_map_keyboard.lua" then file = T.stock() .. "/" .. file end
    return source(file)
end
for _ = 1, 2 do
    external:setupKeyboard{event_path = "example", name = "test"}
    eq(top().spec.body, "Keyboard connected")
    k.ui.advance(1.1)
    eq(top(), nil)
    external:_onEvdevInputRemove("example")
    check(top().spec and top().spec.body == "Keyboard disconnected", "removal before the first opening")
    k.ui.advance(1.1)
    eq(top(), nil)
end
_G.dofile = source
local menu = {}
external:addToMainMenu(menu)
local page = L.decorate("external_keyboard", menu.external_keyboard, {external_keyboard = external})
page.sub_item_table[1].callback()
eq(top().spec.title, "External keyboard")
top():onBack()
T.finish()
