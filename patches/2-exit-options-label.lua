-- Distinguish the advanced exit submenu from the direct stock Exit action.
local MenuSorter = require("ui/menusorter")
local _ = require("gettext")

local mergeAndSort = MenuSorter.mergeAndSort
function MenuSorter:mergeAndSort(prefix, items, order)
    if (prefix == "filemanager" or prefix == "reader") and items.exit and items.exit_menu then
        items.exit_menu.text = _("Exit options")
    end
    return mergeAndSort(self, prefix, items, order)
end
