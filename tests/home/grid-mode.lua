-- run-host:
-- covers: assets/home-backgrounds/catalog.lua patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Home always uses the cover grid, whichever display mode stock had saved, and whether Fern starts on Home
-- or in a book. Every other list keeps its own mode. The plugin starts as stock starts it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")

for _, mode in ipairs({ "none", "classic", "unknown", "list_image_meta", "list_only_meta", "list_image_filename",
        "mosaic_text", "mosaic_image" }) do
    for _, in_book in ipairs({ false, true }) do
        local name = ("saved mode %s, %s: "):format(mode, in_book and "in a book" or "on Home")
        T.koreader({ ui = "stock" })
        local home = T.use("grid")
        local saved = home.cover_settings
        if mode ~= "none" then saved.filemanager_display_mode = mode end
        saved.unified_display_mode = "Y"
        saved.history_display_mode, saved.collection_display_mode = "list_only_meta", "mosaic_text"
        local writes, database = 0, require("bookinfomanager")
        local saveSetting = database.saveSetting
        function database:saveSetting(key, value)
            T.eq(key .. "=" .. tostring(value), "filemanager_display_mode=mosaic_image", name .. "only Home's mode is saved")
            writes = writes + 1
            saveSetting(self, key, value)
        end
        home.addBooks(1)
        home.actions.set_display_mode = { event = "SetDisplayMode" } -- as stock's Dispatcher has it
        home.start()
        local loader = require("pluginloader")
        local Browser = loader.enabled_plugins[1]
        if in_book then
            loader:createPluginInstance(Browser, { ui = { document = true, menu = { registerToMainMenu = function() end } } })
        else
            home.show()
        end
        home.plugins.run("coverbrowser", Browser) -- the reader or Home comes later and runs it again
        T.eq(saved.filemanager_display_mode, "mosaic_image", name .. "covers from now on")
        T.eq(writes, mode == "mosaic_image" and 0 or 1, name .. "saved at most once")
        local FileChooser = require("ui/widget/filechooser")
        T.eq(FileChooser.display_mode_type, "mosaic", name .. "a grid")
        T.check(FileChooser._do_cover_images, name .. "with covers")
        T.eq(saved.history_display_mode .. " " .. saved.collection_display_mode, "list_only_meta mosaic_text",
            name .. "History and Collections keep their modes")
        T.eq(table.concat(home.removed_actions, " "), "set_display_mode", name .. "stock's action is removed first, once")
        local action = home.actions.set_display_mode
        T.eq(action.title, "Cover grid (automatic)", name .. "an old gesture keeps a readable name")
        T.check(action.condition == false and not action.event, name .. "and does nothing")
    end
end
T.finish()
