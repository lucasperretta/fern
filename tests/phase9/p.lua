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

local P = T.patch("FernExtensions")
do
    local called, changed, saved = P.source, false, 0
    local entry = {}
    local native = package.loaded["ui/widget/sortwidget"]
    local dialog
    T.module("ui/widget/sortwidget", { new = function(_, spec) dialog = spec end })
    P.source = function(_, _, first) return first == 1123 end
    local open = P.dispatcherEditor(function()
        require("ui/widget/sortwidget"):new{ underscore_checked_item = true,
            item_table = { { checked_func = function() return changed end,
                callback = function() changed = not changed end } },
            callback = function() saved = saved + 1 end }
    end, function() return entry end)
    P.source = called
    open(panel)
    dialog.item_table[1].callback()
    check(dialog.item_table[1].checked_func() and not changed)
    open(panel)
    check(not dialog.item_table[1].checked_func(), "Cancel leaves separators unchanged")
    dialog.item_table[1].callback()
    dialog.callback()
    check(changed and saved == 1, "Save applies the separator with the order")
    package.loaded["ui/widget/sortwidget"] = native
end
eq(P.label("KOReader, (KOReader). /library/KOReader/ KOReader.notes docs.KOReader a@KOReader.example https://KOReader/path KOReader2"),
    "Fern, (Fern). /library/KOReader/ KOReader.notes docs.KOReader a@KOReader.example https://KOReader/path KOReader2",
    "only authored words change")
local stock = T.use("stock-plugin")
local loader = require("pluginloader")
loader.all_plugins = {
    { name = "readtimer", fullname = "Reading timer", description = "Reminds you to take a break.", enable = true },
    { name = "demo", fullname = "Extra", description = "Another plugin", enable = false },
}
loader.loaded_plugins = { readtimer = { settings_key = "timer" } }
loader.show_info = true
G_reader_settings:saveSetting("plugins_disabled", {demo = true})
local function plugins()
    return P.decorate("plugin_management", { sub_item_table = loader:genPluginManagerSubItem() }).sub_item_table
end
local groups = plugins()
eq(groups[1].kobo_icon, "puzzle")
eq(groups[2].kobo_icon, "account")
eq(groups[1].mandatory_func(), "1 / 1")
eq(groups[2].mandatory_func(), "0 / 1")
panel.item_table = groups[1].sub_item_table
local timer = panel.item_table[1]
timer.hold_callback(panel)
local sheet = top()
eq(sheet.spec.title, "Reading timer")
sheet:activate("plugin2")
top():onBack()
eq(top(), sheet)
check(timer.checked_func())
eq(restarts, 0)
sheet:activate("plugin1")
eq(top(), nil)
eq(restarts, 1)
check(not plugins()[1].sub_item_table[1].checked_func())
check(G_reader_settings:readSetting("plugins_disabled").demo)

-- Folder defaults carries the same label in the list and when held.
do
    local original = loader.all_plugins
    loader.all_plugins = { { name = "docsettingtweak", fullname = "Tweak document settings",
        description = "Settings for new books.", enable = false } }
    local rows = plugins()[1].sub_item_table
    panel.item_table = rows
    eq(rows[1].text, "Folder defaults")
    rows[1].hold_callback(panel)
    eq(top().spec.title, "Folder defaults")
    top():onBack()
    loader.all_plugins = original
end

-- Stale delete prompts cannot purge a directory. The failure path uses
-- no real plugin files.
local purged = 0
local util = require("ffi/util")
util.purgeDir = function() purged = purged+1 return false, "Denied" end
panel.item_table = groups[2].sub_item_table
local user = panel.item_table[1]
user.hold_callback(panel)
sheet = top()
sheet:activate("plugin2")
local prompt = top()
panel.item_table = {}
prompt:activate("primary")
eq(purged, 0)
sheet:onBack()
eq(top(), nil)
panel.item_table = groups[2].sub_item_table
user.hold_callback(panel)
sheet = top()
sheet:activate("plugin2")
top():activate("primary")
eq(purged, 1)
check(top().spec.body:find("Denied"))
top():onBack()
sheet:onBack()
eq(top(), nil)
G_reader_settings:saveSetting("plugins_disable_external", true)
user.hold_callback(panel)
eq(top(), nil)
G_reader_settings:delSetting("plugins_disable_external")
local class = require("ui/widget/confirmbox")
local before = class.new
check(not pcall(P.during, "confirmbox", function() end, function() error("failed callback") end))
eq(class.new, before)

-- Native patch discovery and rename operate in an isolated directory.
local base = T.folder()
require("datastorage").getPatchesDir = function() return base end
local filenames = { "1-first.lua", "2-first.lua", "2-later.lua.disabled", "20-after.lua", "Other.lua" }
for _, name in ipairs(filenames) do assert(io.open(base.."/"..name, "w")):close() end
local lfs = require("libs/libkoreader-lfs")
function lfs.attributes(path) return path == base and "directory" or "file" end
function lfs.dir()
    local i = 0
    return function()
        i = i+1
        local file = filenames[i]
        local f = file and io.open(base.."/"..file)
        if f then f:close() return file end
        return file and file:gsub("%.disabled$", "") or nil
    end
end
local userpatch = require("userpatch")
T.module("userpatch", { early_once="0", early="1", late="2", before_exit="8", on_exit="9",
    execution_status = { ["1-first.lua"] = true, ["2-first.lua"] = false },
    arePatchesDisabled = function() return false end })
local loadFile = dofile
function _G.dofile(path)
    if path == "frontend/ui/elements/patch_management.lua" then path = T.stock().."/"..path end
    return loadFile(path)
end
local function patches()
    return P.decorate("patch_management", dofile(T.stock().."/frontend/ui/elements/patch_management.lua"))
end
local patchMenu = patches()
local stages = patchMenu.sub_item_table_func()
eq(#stages, 7)
local stage = stages[5]
eq(stages[4].kobo_icon, "time")
eq(stage.kobo_icon, "time")
eq(stage.mandatory_func(), "2 / 3")
eq(stage.sub_item_table[1].text, "2-first ⚠")
eq(stage.sub_item_table[3].text, "20-after")
stages[1].callback()
eq(top().spec.title, "About patch management")
top():onBack()
stages[2].callback()
eq(top().spec.body, "1-first")
top():onBack()
stage.sub_item_table[2].callback()
local enabledFile = io.open(base .. "/2-later.lua")
check(enabledFile)
if enabledFile then enabledFile:close() end
eq(stage.mandatory_func(), "3 / 3")
eq(patches().sub_item_table_func()[5].mandatory_func(), "3 / 3")
eq(patchMenu.sub_item_table_func()[5].mandatory_func(), "3 / 3")
eq(restarts, 2)

-- The stock plugin owns order, delete, automatic triggers and assignment.
widgets.plain("ui/widget/datetimewidget")
T.module("ui/widget/inputdialog", widgets.class{
    onShowKeyboard = function() end,
    getAddedWidgetAvailableWidth = function() return 900 end,
    addWidget = function(self, widget) self.inline = widget end,
    getInputText = function(self) return self.input end,
})
T.module("userpatch", userpatch)
local executed = 0
T.module("dispatcher", { init = function() end, execute = function() executed = executed + 1 end,
    menuTextFunc = function(_, entry) return entry.first and "2 actions" or "Nothing" end,
    addSubMenu = function(_, owner, list, data, name)
        -- Dispatcher:addSubMenu replaces the entry when Nothing is confirmed.
        list[1] = {text = "Nothing", radio = true, callback = function(panel)
            UI:show(require("ui/widget/confirmbox"):new{
                text = "2 actions will be removed.",
                ok_callback = function()
                    data[name] = { settings = {name = name} }
                    owner.updated = true
                    panel:updateItems()
                end,
            })
        end}
    end })
T.module("ui/widget/confirmbox", widgets.class{})
local Profiles = stock.load("profiles")
Profiles.settings = require("luasettings"):wrap{}
local profiles = stock.new(Profiles, { menu = { registerToMainMenu = function(_, instance) P.installProfiles(instance) end } })
profiles.data = { Winter = { settings = {} }, Evening = { settings = { auto_exec_ask = true } } }
profiles.autoexec, profiles.external_autoexec_triggers = { Start = { Evening = true } }, {}
-- A trigger can fire as soon as the plugin registers, before its menu exists.
local build = profiles.getSubMenuItems
P.installProfiles(profiles)
local once = profiles.executeAutoExec
P.installProfiles(profiles)
eq(profiles.executeAutoExec, once)
eq(profiles.getSubMenuItems, build)
local early = profiles.data.Evening
early.settings.auto_exec_promptly = true
profiles:executeAutoExec("Evening", "Start")
local prompt = top()
profiles.data.Evening = { settings = {} }
prompt:activate("primary")
eq(executed, 0, "a replaced automatic profile must not run before the first panel opening")
if top() == prompt then UI:close(prompt) end
profiles.data.Evening = early
early.settings.auto_exec_promptly = nil
local menu = {}
profiles:addToMainMenu(menu)
local root = P.decorate("profiles", menu.profiles, { profiles = profiles })
local home = root.sub_item_table_func()
eq(home[2].text, "Auto-executing", "no book-only row on Home")
profiles.document = {}
local saved = root.sub_item_table_func()
eq(saved[4].name, "Evening")
eq(saved[5].name, "Winter")
eq(saved[2].enabled, true)
eq(saved[3].mandatory_func and saved[3].mandatory_func(), "1", "distinct automatic profiles")
profiles.data.Evening.settings.show_as_quickmenu = true
eq(saved[4].mandatory_func(), "QuickMenu")
profiles.data.Evening.settings.show_as_quickmenu = nil
profiles.data.Evening.settings.execute_one_by_one = 1
eq(saved[4].mandatory_func(), "Execute one by one")
profiles.data.Evening.settings.execute_one_by_one = nil
eq(saved[4].mandatory_func(), nil)
local actions = saved[4].sub_item_table
eq(actions[6].sub_item_table_func()[1].text, "Nothing")
for i, label in ipairs{"Rename…", "Duplicate…", "Delete…"} do eq(actions[6+i].text, label) end
local function emptyActions(rows)
    for i=1,2 do
        check(rows[i].enabled_func and not rows[i].enabled_func(), "no actions")
        rows[i].callback({onClose=function() check(false, "disabled command closed the panel") end})
    end
    eq(executed, 0, "empty profile does not execute")
end
emptyActions(actions)
profiles.ui = { folder_shortcuts = { expandPath = function(_, path) return path end } }
local path = "/library/KOReader/"
profiles.autoexec.PathChanged = { Evening = { has = path } }
eq(actions[3].mandatory_func and actions[3].mandatory_func(), "2", "two trigger events")
eq(saved[3].mandatory_func and saved[3].mandatory_func(), "1")
local auto = actions[3].sub_item_table_func()
eq(auto[4].text, "on Fern start")
local folder = auto[8].sub_item_table_func()[1]
eq(folder.text_func(), "if folder path contains: "..path, "folder name is data")
folder.callback(panel)
local field = top()
field.buttons[2][2].callback()
eq(top().spec.body, path, "Show leaves path alone")
top():onBack()
field.buttons[3][1].callback()
profiles.autoexec.PathChanged = nil
profiles:executeAutoExec("Evening", "Start")
top():onBack()
eq(executed, 0)
panel.item_table = auto[2].sub_item_table_func()
panel.item_table[3].callback(panel)
top():onBack()
eq(profiles.data.Evening.settings.auto_exec_delay, nil)
panel.item_table[3].callback(panel)
top():activate("primary")
eq(profiles.data.Evening.settings.auto_exec_delay, 3)
local old = profiles.data.Evening
for _, change in ipairs{"replace", "edit", "remove"} do
    panel.item_table[3].callback(panel)
    local delay = top()
    delay.spec.body[1]:activate("plus")
    local fresh = require("util").tableDeepCopy(old)
    if change == "replace" then profiles.data.Evening = fresh
    elseif change == "edit" then old.settings.notify = true
    else profiles.data.Evening = nil end
    delay:activate("primary")
    eq(top(), nil, "stale delay closes")
    eq(old.settings.auto_exec_delay, 3, "old delay "..change)
    eq(fresh.settings.auto_exec_delay, 3, "new delay "..change)
    profiles.data.Evening = old
    old.settings.auto_exec_delay, old.settings.notify = 3, nil
    if top() then top():onBack() end
end
panel.item_table = auto[3].sub_item_table_func()
panel.item_table[1].callback(panel)
top():onBack()
eq(profiles.data.Evening.settings.auto_exec_time_interval, nil)
profiles.data.Evening.settings.auto_exec_time_interval = {"10:10", "10:10"}
panel.item_table[1].callback(panel)
local clock = top()
clock.spec.body[1]:activate("value")
top():activate("7")
top():activate("primary")
clock.spec.body[2]:activate("value")
top():activate("5")
top():activate("primary")
clock:activate("primary")
eq(profiles.data.Evening.settings.auto_exec_time_interval[1], "07:05")
eq(profiles.data.Evening.settings.auto_exec_time_interval[2], "10:10")
auto[3].hold_callback(panel)
eq(profiles.data.Evening.settings.auto_exec_time_interval, nil)
panel.item_table = saved
saved[1].callback(panel)
local input = top()
eq(input.title, "Enter profile name")
input.input = "Winter"
input.buttons[1][2].callback()
eq(top(), input, "inline error leaves keyboard open")
eq(input.inline and input.inline.text, "Profile already exists: Winter")
if top() ~= input then top():onBack() end
eq(top(), input, "conflicting name leaves field open")
eq(input.input, "Winter")
eq(#saved, 5)
input.input = "Autumn"
input.buttons[1][2].callback()
eq(panel.item_table[4].kobo_panel_label, "Autumn")
panel.item_table_stack = { panel.item_table }
panel.item_table = panel.item_table[4].sub_item_table
local autumn = profiles.data.Autumn
autumn.first, autumn.second = true, true
for i=1,2 do check(panel.item_table[i].enabled_func and panel.item_table[i].enabled_func(), "actions available") end
local edit = panel.item_table[6]
check((edit.mandatory_func or edit.text_func)():find("2 actions", 1, true))
local clear = edit.sub_item_table_func()[1]
clear.callback(panel)
local replacement = { settings = {name = "Autumn"}, first = true, second = true }
profiles.data.Autumn = replacement
top():activate("primary")
eq(profiles.data.Autumn, replacement, "Nothing needs a fresh answer for a replacement")
if top() then top():onBack() end
clear.callback(panel)
top():activate("primary")
check(replacement ~= profiles.data.Autumn)
check((edit.mandatory_func or edit.text_func)():find("Nothing", 1, true), "live action count")
emptyActions(panel.item_table)
panel.item_table[4].callback(panel)
eq(profiles.data.Autumn.settings.notify, true, "change saved entry after Nothing")
panel.item_table[7].callback(panel)
input = top()
eq(input.title, "Rename profile")
eq(input.buttons[1][2].text, "Rename")
input.input = "Winter"
input.buttons[1][2].callback()
eq(top(), input, "inline error leaves keyboard open")
eq(input.inline and input.inline.text, "Profile already exists: Winter")
if top() ~= input then top():onBack() end
eq(top(), input)
eq(input.input, "Winter")
input.input = "Spring"
input.buttons[1][2].callback()
eq(profiles.data.Autumn, nil)
eq(profiles.data.Spring.settings.name, "Spring")
eq(profiles.data.Spring.first, nil, "Rename does not restore cleared actions")
panel.item_table_stack = { panel.item_table }
panel.item_table = panel.item_table[5].sub_item_table
panel.item_table[8].callback(panel)
input = top()
eq(input.title, "Duplicate profile")
eq(input.input, "Spring copy")
input.input = "Winter"
input.buttons[1][2].callback()
eq(top(), input, "inline error leaves keyboard open")
eq(input.inline and input.inline.text, "Profile already exists: Winter")
if top() ~= input then top():onBack() end
eq(top(), input)
eq(input.input, "Winter")
input.input = "Summer"
panel.closed = true
input.buttons[1][2].callback()
eq(profiles.data.Summer, nil)
input.buttons[1][1].callback()
panel.closed = nil
input.buttons[1][2].callback()
eq(profiles.data.Summer, nil)
panel.item_table[8].callback(panel)
input = top()
input.input = "Summer"
input.buttons[1][2].callback()
eq(profiles.data.Summer.settings.name, "Summer")
check(profiles.data.Summer ~= profiles.data.Spring)
panel.item_table = actions
panel.item_table_stack = { saved }
actions[9].callback(panel)
eq(top().spec.title, "Delete this profile?")
eq(top().spec.body, "‘Evening’ and its list of actions are lost. What the actions already changed stays.")
top():onBack()
check(profiles.data.Evening)
actions[9].callback(panel)
top():activate("primary")
eq(profiles.data.Evening, nil)
eq(profiles.autoexec.Start, nil)
eq(panel.item_table[4].name, "Spring")
eq(panel.item_table[4].kobo_panel_label, "Spring")
eq(top(), nil)
local replacement = { settings = {name="Spring"} }
panel.item_table = panel.item_table[4].sub_item_table
panel.item_table[9].callback(panel)
profiles.data.Spring = replacement
top():activate("primary")
eq(profiles.data.Spring, replacement, "stale delete")
if top() then top():onBack() end
profiles.data["KOReader notes"] = { settings = { name="KOReader notes" } }
local named = root.sub_item_table_func()[4]
eq(named.kobo_panel_label, "KOReader notes")
eq(named.sub_item_table[7].text, "Rename…")
T.finish()
