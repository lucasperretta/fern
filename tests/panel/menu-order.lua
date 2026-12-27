-- run-host:
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- tier: everyday
-- Stock's own menus with Fern's menu orders: Exit, Exit options and History lead the main tab, the Library
-- settings and the tools keep their order, and a menu built again comes out the same.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
package.loaded.logger.warn = function() end -- items of other plugins the orders name
package.loaded.datastorage.getSettingsDir = function() return T.repo .. "/settings" end
package.loaded["libs/libkoreader-lfs"].attributes = function(path)
    local file = io.open(path)
    return file and file:close() and "file" or nil
end
local Sorter = require("ui/menusorter")
T.patch("2-exit-options-label")

local function ids(list, count)
    local out = {}
    for i = 1, count do out[i] = list[i] and list[i].id or "?" end
    return table.concat(out, " ")
end
for _, prefix in ipairs({ "reader", "filemanager" }) do
    local order = require("ui/elements/" .. prefix .. "_menu_order")
    for pass = 1, 3 do
        local items = {}
        for id in ("KOMenu:menu_buttons main tools exit_menu exit history restart_koreader help audiobook_bluetooth audiobook "
            .. "storyteller_sync ssh"):gmatch("%S+") do items[id] = {} end
        if prefix == "filemanager" then
            for id in ("filemanager_settings library_grid_layout library_home_background library_show_shelves "
                .. "library_shelf_style library_reading_progress"):gmatch("%S+") do items[id] = {} end
        end
        local tabs = {}
        for _, tab in ipairs(Sorter:mergeAndSort(prefix, items, order)) do tabs[tab.id] = tab end
        local label = prefix .. ", build " .. pass .. ": "
        T.eq(ids(tabs.main or {}, 3), "exit exit_menu history", label .. "main")
        local exit_menu = tabs.main and tabs.main[2] or {}
        T.eq(exit_menu.text, "Exit options", label .. "the exit menu's name")
        T.eq(ids(exit_menu.sub_item_table or {}, 1), "restart_koreader", label .. "Exit options")
        T.eq(ids(tabs.tools or {}, 4), "ssh audiobook_bluetooth audiobook storyteller_sync", label .. "tools")
        if prefix == "filemanager" then
            T.eq(ids(tabs.filemanager_settings or {}, 5), "library_grid_layout library_home_background library_show_shelves "
                .. "library_shelf_style library_reading_progress", label .. "Library settings")
        end
    end
end
T.finish()
