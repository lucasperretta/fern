--[[
Shows the Fern name inside the app, and the frond or a plain warning where
KOReader shows its logo. The Sleep screen has its own patch
(2-sleep-screen-plain.lua).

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

local M = {
    name = "Fern",
    logo = patch_dir .. "kobo-menu-icons/fern.svg",
    tab_icon = patch_dir .. "kobo-menu-icons/fern-tab-icon.png",
}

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
        image = image, image_width = size, image_height = size,
        alpha = true,
    })
end

-- Both menus load fresh items. The stock sorter consumes them, so update
-- their callbacks before it builds the tree used by Menu search and Fern.
if has_sorter and type(MenuSorter.mergeAndSort) == "function" then
    local mergeAndSort = MenuSorter.mergeAndSort
    function MenuSorter:mergeAndSort(prefix, items, order)
        if prefix == "reader" or prefix == "filemanager" then
            if items.about then items.about.callback = M.showAbout end
            if items.restart_koreader then items.restart_koreader.text = T(_("Restart %1"), M.name) end
            items.ota_update = nil
            items.version = nil
            items.quickstart_guide = nil
        end
        return mergeAndSort(self, prefix, items, order)
    end
end

-- An OPDS page that can't be loaded: KOReader returns its logo in place of the
-- page. A white page with the usual warning icon says more. The viewer frees
-- it like any page.
local LOGO = "resources/koreader.png" -- a path in stock's own code
local has_images, RenderImage = pcall(require, "ui/renderimage")
if has_images and type(RenderImage.renderImageFile) == "function" then
    local renderImageFile = RenderImage.renderImageFile
    local function failedPage()
        local BB = require("ffi/blitbuffer")
        local w, h = Screen:getWidth(), Screen:getHeight()
        local page = BB.new(w, h, BB.TYPE_BB8)
        page:fill(BB.COLOR_WHITE)
        local size = Screen:scaleBySize(3 * (DGENERIC_ICON_SIZE or 40))
        pcall(function()
            local icon = RenderImage:renderSVGImageFile("resources/icons/mdlight/notice-warning.svg", size, size)
            page:alphablitFrom(icon, math.floor((w - size) / 2), math.floor((h - size) / 2), 0, 0, size, size)
            icon:free()
        end)
        return page
    end
    function RenderImage:renderImageFile(file, ...)
        if file == LOGO and not Device.screen_saver_mode then -- the Sleep screen's is not this patch's
            local ok, page = pcall(failedPage)
            if ok and page then return page end
        end
        return renderImageFile(self, file, ...)
    end
end

-- The HTTP inspector shares its class across Home and books.
local has_hook, userpatch = pcall(require, "userpatch")
local has_plugin, H = pcall(dofile, patch_dir .. "FernPlugin.lua")
if has_plugin and has_hook and type(userpatch.registerPatchPluginFunc) == "function" then
    userpatch.registerPatchPluginFunc("httpinspector", function(plugin)
        local onRequest = H.get(plugin, "onRequest")
        if not onRequest or plugin.fern_tab_icon then return end
        plugin.fern_tab_icon = true
        H.replace(plugin, "onRequest", function(self, data, request_id, ...)
            if data:match("^GET /favicon%.ico HTTP/") then
                local file = io.open(M.tab_icon, "rb")
                local icon = file and file:read("*a")
                if file then file:close() end
                local reqinfo = { request_id = request_id, fragments = {}, uri = "/favicon.ico" }
                if icon then return self:sendResponse(reqinfo, 200, "image/png", icon) end
                return self:sendResponse(reqinfo, 404, "text/plain", "")
            end
            return onRequest(self, data, request_id, ...)
        end)
    end)
end

package.loaded.kobo_fern_name = M
return M
