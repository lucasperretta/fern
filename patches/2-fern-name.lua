--[[
Shows the Fern name inside the app.

About keeps the upstream credit and license. Paths, settings and module
names stay unchanged.
]]
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local has_sorter, MenuSorter = pcall(require, "ui/menusorter")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local M = { name = "Fern", logo = patch_dir .. "kobo-menu-icons/fern.svg" }

-- Keep the stock startup and history callers compatible without loading the
-- guide generator. Never read or write its setting or touch existing files.
-- An empty path cannot match a real book or a missing last-file setting.
package.loaded["ui/quickstart"] = {
    isShown = function() return true end,
    quickstart_filename = "",
}

-- The stock file browser title ("KOReader").
require("apps/filemanager/filemanager").title = M.name

function M.aboutText()
    return table.concat({
        M.name,
        _("A reading app for Kobo e-readers."),
        _("Based on KOReader"),
        _("Licensed under Affero GPL v3. All dependencies are free software."),
    }, "\n\n")
end

-- The frond (docs/brand), drawn where the stock dialog shows KOReader's icon.
-- It sits in kobo-menu-icons/, which ships as a whole folder.
-- The dialog frees the image when it closes, so it is rendered per use. The
-- frond's thin strokes need twice the stock icon's size to read as a logo.
function M.aboutLogo()
    local size = Screen:scaleBySize(2 * (DGENERIC_ICON_SIZE or 40))
    local ok, image = pcall(function()
        return require("ui/renderimage"):renderSVGImageFile(M.logo, size, size)
    end)
    if ok and image then return image, size end
end

function M.showAbout()
    local image, size = M.aboutLogo()
    UIManager:show(InfoMessage:new{
        text = M.aboutText(),
        icon = "koreader", -- when the frond cannot be drawn
        image = image, image_width = size, image_height = size,
        alpha = true,
    })
end

-- Both menus build their About and Restart items afresh (the common tables are
-- loaded with dofile per menu), so the items are renamed where each menu is
-- set up. Stock prompts keep their wording.
function M.patchMenu(Menu)
    local setUpdateItemTable = Menu.setUpdateItemTable
    function Menu:setUpdateItemTable(...)
        local result = setUpdateItemTable(self, ...)
        local about = self.menu_items and self.menu_items.about
        if about then about.callback = M.showAbout end
        local restart = self.menu_items and self.menu_items.restart_koreader
        if restart then restart.text = T(_("Restart %1"), M.name) end
        return result
    end
end

-- Neither the upstream updater nor its version row belongs in Fern.
-- Remove both before the native and Fern menus project their rows.
if has_sorter and type(MenuSorter.mergeAndSort) == "function" then
    local mergeAndSort = MenuSorter.mergeAndSort
    function MenuSorter:mergeAndSort(prefix, items, order)
        if prefix == "reader" or prefix == "filemanager" then
            items.ota_update = nil
            items.version = nil
            items.quickstart_guide = nil
        end
        return mergeAndSort(self, prefix, items, order)
    end
end

M.patchMenu(require("apps/filemanager/filemanagermenu"))
M.patchMenu(require("apps/reader/modules/readermenu"))

package.loaded.kobo_fern_name = M
return M
