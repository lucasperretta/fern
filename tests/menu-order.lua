local dir, frontend = arg[1], arg[2]
package.path = frontend.."/?.lua;"..package.path
package.loaded.device = setmetatable({}, {__index=function() return function() return true end end})
package.loaded.gettext = function(s) return s end
package.loaded.logger={warn=function()end}
package.loaded["ffi/util"]={orderedPairs=pairs}
package.loaded.datastorage={getSettingsDir=function()return dir end}
package.loaded["libs/libkoreader-lfs"]={attributes=function(path)local f=io.open(path); if f then f:close(); return true end end}
local sorter = require("ui/menusorter")
if arg[3] then dofile(arg[3]) end
for _,prefix in ipairs({"reader","filemanager"}) do
    local stock=require("ui/elements/"..prefix.."_menu_order")
    for pass=1,3 do
        local m={["KOMenu:menu_buttons"]={},main={},tools={},exit_menu={},exit={},history={},
            restart_koreader={},help={},audiobook_bluetooth={},audiobook={},storyteller_sync={},ssh={}}
        if prefix=="filemanager" then
            m.filemanager_settings={}
            m.library_grid_layout={}
            m.library_home_background={}
            m.library_show_shelves={}
            m.library_shelf_style={}
            m.library_reading_progress={}
        end
        local tabs=sorter:mergeAndSort(prefix,m,stock)
        local found={}
        for _,tab in ipairs(tabs) do
            if tab.id=="main" then
                assert(tab[1].id=="exit" and tab[2].id=="exit_menu")
                assert(tab[2].text=="Exit options" and tab[2].sub_item_table[1].id=="restart_koreader")
                assert(tab[3].id=="history")
                found.main=true
            elseif tab.id=="filemanager_settings" then
                assert(tab[1].id=="library_grid_layout" and tab[2].id=="library_home_background"
                    and tab[3].id=="library_show_shelves" and tab[4].id=="library_shelf_style"
                    and tab[5].id=="library_reading_progress")
                found.grid=true
            elseif tab.id=="tools" then
                assert(tab[1].id=="ssh" and tab[2].id=="audiobook_bluetooth" and tab[3].id=="audiobook" and tab[4].id=="storyteller_sync")
                found.tools=true
            end
        end
        assert(found.main and found.tools and (prefix=="reader" or found.grid))
    end
end
print("Direct Exit, Exit options, Grid layout, Tools ordering, and repeated rebuilds passed")
