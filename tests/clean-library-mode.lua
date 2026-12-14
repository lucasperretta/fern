-- run-host: {repo} {stock}
-- Run the pinned CoverBrowser initializer before Fern's plugin hook, as
-- PluginLoader does. Use an in-memory settings store and no file chooser UI.
local root, stock = assert(arg[1]), assert(arg[2])
local mods = package.loaded
mods.gettext = function(s) return s end
mods.logger = { dbg = function() end, info = function() end }
mods["ffi/util"], mods["ffi/blitbuffer"] = {}, {}
mods.device = { screen = {} }
mods.datastorage = { getDataDir = function() return "/nonexistent" end }
mods["ui/widget/container/widgetcontainer"] = { extend = function(_, t) return t end }
mods["ui/widget/button"], mods["ui/uimanager"] = {}, {}
mods["apps/filemanager/filemanager"] = { addFileDialogButtons = function() end }
for _, name in ipairs{ "history", "collection", "filesearcher" } do
    mods["apps/filemanager/filemanager" .. name] = {}
end
mods.covermenu, mods.listmenu = {}, {}
G_reader_settings = { isTrue = function(_, key) return key == "coverbrowser_initial_default_setup_done" end }

for _, mode in ipairs{ false, "classic", "unknown", "list_image_meta", "list_only_meta",
        "list_image_filename", "mosaic_text", "mosaic_image" } do
    for _, reader in ipairs{ false, true } do
        local fc, hook, writes, removed = {}, nil, 0, nil
        mods["ui/widget/filechooser"] = fc
        mods.mosaicmenu = {}
        mods.userpatch = {
            registerPatchPluginFunc = function(name, fn) assert(name == "coverbrowser"); hook = fn end,
            getUpValue = function() return nil end, -- no tile renderer in this test
        }
        local prefs = { filemanager_display_mode = mode or nil, unified_display_mode = "Y",
            history_display_mode = "list_only_meta", collection_display_mode = "mosaic_text" }
        mods.bookinfomanager = {
            getSetting = function(_, k) return prefs[k] end,
            saveSetting = function(_, k, v)
                assert(k == "filemanager_display_mode" and v == "mosaic_image", k)
                writes = writes + 1
                prefs[k] = v
            end,
            closeDbConnection = function() end,
        }
        local legacy
        mods.dispatcher = {
            removeAction = function(_, k) assert(k == "set_display_mode"); removed = k end,
            registerAction = function(_, k, action) assert(k == removed); legacy = action end,
        }
        dofile(root .. "/patches/2-clean-library-grid.lua")
        local plugin = dofile(stock .. "/plugins/coverbrowser.koplugin/main.lua")
        local instance = setmetatable({ ui = { document = reader or nil,
            menu = { registerToMainMenu = function() end } } }, { __index = plugin })
        mods.pluginloader = { getPluginInstance = function(_, name) assert(name == "coverbrowser"); return instance end }
        instance:init()
        hook(plugin)
        hook(plugin)
        assert(prefs.filemanager_display_mode == "mosaic_image", tostring(mode))
        assert(fc.display_mode_type == "mosaic" and fc._do_cover_images)
        assert(writes == (mode == "mosaic_image" and 0 or 1))
        assert(legacy.condition == false and legacy.title == "Cover grid (automatic)" and not legacy.event)
    end
end
print("PASS Library uses covers starting on Home or in a book, without changing other modes")
