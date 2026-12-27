-- run-host:
-- covers: tests/support/stock-plugin.lua patches/2-kobo-menu-panel.lua
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboMenuPanel.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua settings/filemanager_menu_order.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Every item KOReader registers by itself is in the panel, with its native table. The menus come from stock's own
-- FileManagerMenu and ReaderMenu, with one plugin Fern has never heard of, and are listed before the panel opens
-- over them: what stock registers is read from stock and not from Fern's menu orders. The items of stock's plugins
-- and book modules are not here; coverage.lua checks a place for each one the menu orders name.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local H, k = env.hosts(), env.k
local check = T.check
-- Named by stock's settings pages, and used only once a row is tapped.
env.inert("apps/filemanager/filemanagerbookinfo", "ui/language", "ui/network/manager", "ui/otamanager", "ui/screensaver",
    "ui/widget/textviewer", "userpatch")
local BookList = require("ui/widget/booklist")
function BookList.getBookStatusString(status) return status end
rawset(k.device, "setDateTime", function() end)
rawset(k.screen, "fb_bpp", 32) -- Menu search checks the stock dithering row.
rawset(k.device.powerd, "hasHallSensor", function() return true end)
-- Stock reads its pages of menu items from the folder KOReader runs in.
local dofile_here = dofile
function _G.dofile(path) return dofile_here(path:match("^frontend/") and T.stock() .. "/" .. path or path) end

package.loaded.pluginloader, package.loaded.userpatch = nil, nil
local plugins = T.use("stock-plugin")
T.module("ffi/fbink_input_h", {})
T.module("ffi/posix_h", {})
T.module("ui/widget/inputtext", {})
k.device.isKindle = function() return true end
env.UI.debounce = function(_, _, _, fn) return fn end
local keyboard = plugins.load("externalkeyboard")
k.device.isKindle = function() return false end
keyboard.findAndSetupKeyboards = function(self)
    check(self.setupKeyboard ~= keyboard.setupKeyboard, "the keyboard notice is installed before the first scan")
end
T.patch("2-kobo-menu-panel")
local Plan = T.patch("kobo-menu-plan")

local plugin_item = { text = "Unfamiliar plugin action", callback = function() end }
local plugin = { addToMainMenu = function(_, items) items.unfamiliar_plugin = plugin_item end }

for _, kind in ipairs{ "home", "cre", "kopt" } do
    local home = kind == "home"
    local host = home and H.home_window() or H.reader(kind)
    if home then
        H.FileManager.instance = host
        host.file_chooser.collates = {}
    else
        H.ReaderUI.instance = host
        host.view = { inverse_reading_order = false, getOverlapStyles = function() return {} end }
        host.menu.view = host.view
    end
    -- The two event handlers must be ready before the native menu builds.
    local external = plugins.new(keyboard, host)
    check(external.name == "externalkeyboard" and rawget(external, "setupKeyboard"), "keyboard messages installed at registration")
    table.remove(host.menu.registered_widgets) -- keep the inventory below limited to stock and the unknown plugin
    local tools = package.loaded.fern_extensions
    local installed, previous = false, tools.installProfiles
    tools.installProfiles = function() installed = true end
    host.menu:registerToMainMenu{ name = "profiles", addToMainMenu = function() end }
    tools.installProfiles = previous
    check(installed, "registration installs profile events")
    host.menu:registerToMainMenu(plugin)
    host.menu:setUpdateItemTable()

    -- What stock registered: every item with a name of its own, wherever its menu order puts it.
    local registered, count = {}, 0
    local function list(items)
        for _, item in ipairs(items) do
            if type(item) == "table" then
                if item.id and (item.text or item.text_func) and not registered[item.id] then
                    registered[item.id], count = item, count + 1
                end
                if item.sub_item_table then list(item.sub_item_table) end
            end
        end
    end
    for _, tab in ipairs(host.menu.tab_item_table) do list(tab) end

    local built, restore = 0, {}
    for _, module in ipairs{package.loaded.fern_extensions, package.loaded.fern_language_tools} do
        local decorate = module.decorate
        restore[module] = decorate
        module.decorate = function(...)
            built = built + 1
            return decorate(...)
        end
    end
    env.gesture(host, "swipe", 632, home and 20 or 1650, home and "south" or "north")
    local panel = host._kobo_panel
    check(panel, kind .. ": a swipe opens the panel over stock's menu")
    T.eq(built, 0, "opening the panel does not build extension or language pages")
    do
        local original = package.loaded["ui/widget/sortwidget"]
        local spec
        package.loaded["ui/widget/sortwidget"] = {new = function(_, options) spec = options end}
        local location = { tap = { settings = {show_as_quickmenu=true}, next_page=true, prev_page=true } }
        local lines = {}
        for line in io.lines(T.stock() .. "/frontend/dispatcher.lua") do lines[#lines+1] = line end
        local function make()
            local function arrange(actions)
                local items = {}
                for _, key in ipairs{"next_page", "prev_page"} do
                    items[#items+1] = { checked_func=function() return actions.settings[key] end,
                        callback=function() actions.settings[key] = not actions.settings[key] end }
                end
                require("ui/widget/sortwidget"):new{ underscore_checked_item=true, item_table=items, callback=function() end }
            end
            -- Keep the actual callback, its source and its upvalues.
            local chunk = ("\n"):rep(1121) .. "local Dispatcher, caller, location, settings = ...; return {\n"
                .. table.concat(lines, "\n", 1123, 1125) .. "}"
            return assert(loadstring(chunk, "@frontend/dispatcher.lua"))(
                {_sortActions=function(_, actions) arrange(actions) end}, {}, location, "tap").callback
        end
        local row = {text="Arrange actions and QuickMenu separators", keep_menu_open=true, callback=make()}
        panel:onMenuSelect(row)
        spec.item_table[1].callback()
        check(not location.tap.settings.next_page, "Cancel leaves the gesture separator unchanged")
        panel:onMenuSelect(row)
        check(not spec.item_table[1].checked_func())
        spec.item_table[1].callback()
        spec.callback()
        check(location.tap.settings.next_page, "Save updates the gesture separator")
        package.loaded["ui/widget/sortwidget"] = original
    end
    local rows = {}
    -- A submenu stock makes when it opens holds choices without names, so it is not followed.
    local function walk(items)
        for _, item in ipairs(items) do
            local native = env.native(item)
            if native then rows[native.id] = rows[native.id] or native end
            local made = not (native and native.sub_item_table_func) and item.sub_item_table_func
            local below = made and made() or item.sub_item_table
            if below then walk(below) end
        end
    end
    for _, tab in ipairs(panel.tab_item_table) do walk(tab) end
    check(built > 0, "entering their pages builds them")
    built = 0
    panel:search("language")
    check(built > 0, "Menu search builds these pages too")
    for module, decorate in pairs(restore) do module.decorate = decorate end
    local left_out = { exit = true } -- the rail's own button
    for _, id in ipairs(Plan[home and "home" or "reader"].excluded) do left_out[id] = true end
    -- A group without an action of its own is there when everything in it is.
    local function placed(item)
        if rows[item.id] or left_out[item.id] then return true end
        if not item.sub_item_table or item.callback then return false end
        for _, child in ipairs(item.sub_item_table) do if not child.id or not placed(child) then return false end end
        return true
    end
    check(count >= 40, kind .. ": stock registers its items, got " .. count)
    for id, item in pairs(registered) do
        check(placed(item), kind .. ": " .. id .. " is in the panel")
        if rows[id] then check(rawequal(rows[id], item), kind .. ": the row of " .. id .. " is stock's own item") end
    end
    check(rawequal(rows.unfamiliar_plugin, plugin_item), kind .. ": a plugin Fern does not know has its row")
end
T.finish()
