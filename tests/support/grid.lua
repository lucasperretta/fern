-- Home and its cover grid: stock's own FileManager and Cover browser plugin with 2-clean-library-grid.lua on
-- top, over a library kept in memory. Ask for it after T.koreader({ ui = "stock" }).
--   home.addBooks(count, folder)   book01.epub, book02.epub… in the Home folder, or in another one
--   home.files[path]               "file" or "directory"; home.covers[path]  { width, height }, or false for
--                                  a cover Fern has not read yet; any other book has a 600 × 900 one
--   home.link("patches")           adds a folder of this repo to the data folder, home.data. "assets" is there
--   home.start()                   loads the patch, then the plugin. home.browser is the live plugin
--   home.show(path)                shows Home, or another folder; returns the file chooser. home.chooser()
--   home.rotate(landscape)         turns the screen, as Orbit does; returns the new file chooser
--   home.bars(top, bottom)         gives the status bar and the Home footer these heights
--   home.layout(columns, rows)     another cover grid for this orientation; returns the file chooser
--   home.tiles()                   the tiles of the page in order; home.tile(path)  the one of a book or folder
--   home.menu()                    the rows Cover browser adds to the menu, by name
--   home.paint()                   draws what waits to be drawn, and refreshes the screen
--   home.decoded                   the image files read so far; home.actions  the actions registered, by name
--   home.removed_actions           the names of the actions removed so far, in order
--   home.corrupt[name] = true      an image file with this name exists and cannot be read as an image
local ffi = require("ffi")
ffi.cdef[[ int symlink(const char *target, const char *path); ]]

return function(T)
    local k, W, plugins = T.k, T.use("widgets"), T.use("registry")
    local BB, data = require("ffi/blitbuffer"), T.folder()
    local home = { data = data, path = "/library", files = { ["/library"] = "directory" }, covers = {}, decoded = {},
        actions = {}, removed_actions = {}, corrupt = {}, plugins = plugins, cover_settings = {} }
    local noop = function() end
    local function yes() return true end

    -- The library's folders in memory, and the files really in the data folder.
    local lfs = require("libs/libkoreader-lfs")
    function lfs.currentdir() return "/koreader" end
    function lfs.attributes(path, field)
        path = #path > 1 and path:gsub("/+$", "") or path
        local mode, size = home.files[path], 1000
        if not mode and path:sub(1, #data) == data then
            local file = io.open(path, "rb")
            if file then
                mode = select(3, file:read(1)) == 21 and "directory" or "file" -- EISDIR
                size = file:seek("end")
                file:close()
            end
        end
        if not mode then return nil, "cannot obtain information from file '" .. path .. "'", 2 end
        local found = { mode = mode, size = size, access = 1, modification = 1, change = 1 }
        if field then return found[field] end
        return found
    end
    function lfs.dir(path)
        local names, prefix = {}, (path:gsub("/+$", "")) .. "/"
        for file in pairs(home.files) do
            local name = file:sub(1, #prefix) == prefix and file:sub(#prefix + 1)
            if name and name ~= "" and not name:find("/", 1, true) then names[#names + 1] = name end
        end
        table.sort(names)
        local i = 0
        return function() i = i + 1; return names[i] end
    end
    require("ffi/util").realpath = function(path)
        local parts = {}
        for part in path:gmatch("[^/]+") do
            if part == ".." then parts[#parts] = nil elseif part ~= "." then parts[#parts + 1] = part end
        end
        return "/" .. table.concat(parts, "/")
    end
    function home.addBooks(count, folder)
        folder = folder or home.path
        home.files[folder] = "directory"
        for i = 1, count do home.files[("%s/book%02d.epub"):format(folder, i)] = "file" end
    end
    function home.link(name) assert(ffi.C.symlink(T.repo .. "/" .. name, data .. "/" .. name) == 0, name) end
    home.link("assets")
    require("datastorage").getDataDir = function() return data end
    require("datastorage").getFullDataDir = require("datastorage").getDataDir

    -- What Home never opens here, and what needs a C library.
    for _, name in ipairs({ "apps/filemanager/filemanagerbookinfo", "apps/filemanager/filemanagerconverter",
            "languagesupport", "ui/network/networklistener", "apps/reader/modules/readerdevicestatus",
            "apps/reader/modules/readerdictionary", "apps/reader/modules/readerwikipedia", "ui/widget/screenshoter",
            "device/devicelistener", "ui/widget/dictquicklookup" }) do T.module(name, W.class{}) end
    T.module("apps/filemanager/filemanagermenu", W.class{ registerToMainMenu = noop })
    T.module("document/documentregistry", { hasProvider = yes, getProvider = function() return {} end })
    T.module("dispatcher", { removeAction = function(_, name)
            home.removed_actions[#home.removed_actions + 1], home.actions[name] = name, nil
        end,
        registerAction = function(_, name, action) home.actions[name] = home.actions[name] or action end }) -- as stock's
    k.device.input.waitEvent = noop
    require("ffi/utf8proc").lowercase = string.lower

    -- Images have a size and no content.
    local images = require("ui/renderimage")
    function images:scaleBlitBuffer(bb, width, height, free)
        assert(width >= 1 and height >= 1, "no image can be scaled to nothing")
        if bb:getWidth() == width and bb:getHeight() == height then return bb end
        local scaled = BB.new(width, height, bb:getType())
        if free ~= false then bb:free() end
        return scaled
    end
    function images:renderImageFile(path, _, width, height)
        home.decoded[#home.decoded + 1] = path
        if home.corrupt[path:match("[^/]+$")] then return nil end -- as stock, which logs it
        if lfs.attributes(path, "mode") == "file" then return BB.new(width or 768, height or 912, BB.TYPE_BBRGB32) end
    end

    -- The plugin's database: every book is in it, unless home.covers says its cover is not.
    local function shape(path) return home.covers[path] == nil and { 600, 900 } or home.covers[path] end
    T.module("bookinfomanager", {
        getSetting = function(_, key) return home.cover_settings[key] end,
        saveSetting = function(_, key, value) home.cover_settings[key] = value end,
        closeDbConnection = noop, terminateBackgroundJobs = noop, cleanUp = noop, isCachedCoverInvalid = noop,
        isExtractingInBackground = noop, extractInBackground = yes,
        getBookInfo = function(_, path, with_cover)
            local size = shape(path)
            return size and { title = path:match("([^/]+)%.%w+$"), authors = "An Author", cover_fetched = true,
                has_cover = true, cover_w = size[1], cover_h = size[2],
                cover_bb = with_cover and BB.new(size[1], size[2], BB.TYPE_BB8) or nil } or nil
        end,
        getCachedCoverSize = function(w, h, max_w, max_h) -- as stock's
            local width = math.floor(max_h * w / h + 0.5)
            if max_w >= width then return width, max_h, width / w end
            local height = math.floor(max_w * h / w + 0.5)
            return max_w, height, height / h
        end,
    })

    function home.start()
        G_reader_settings:saveSetting("home_dir", home.path)
        G_reader_settings:saveSetting("coverbrowser_initial_default_setup_done", true)
        T.patch("2-clean-library-grid")
        local folder = T.stock() .. "/plugins/coverbrowser.koplugin/"
        package.path = package.path .. ";" .. folder .. "?.lua"
        local loader = require("pluginloader")
        if plugins.stock and plugins.stock.coverbrowser then
            T.use("stock-plugin").load("coverbrowser")
        else
            loader.enabled_plugins, loader.disabled_plugins, loader.loaded_plugins = { dofile(folder .. "main.lua") }, {}, {}
        end
        -- Stock collects all garbage after every few pages. Here that only takes time.
        T.upvalue(require("covermenu").updateItems, "NB_DRAWINGS_BETWEEN_COLLECTGARBAGE", math.huge)
        local create = loader.createPluginInstance
        function loader:createPluginInstance(plugin, attributes) -- stock runs the registered functions here
            local ok, instance = create(self, plugin, attributes)
            assert(ok, instance)
            if plugin.name == "coverbrowser" then home.browser = instance end
            if plugins.functions[plugin.name] then plugins.run(plugin.name, plugin) end
            return ok, instance
        end
        home.manager = require("apps/filemanager/filemanager")
    end
    function home.chooser() return home.manager.instance.file_chooser end
    function home.show(path)
        if home.manager.instance then home.chooser():changeToPath(path or home.path)
        else home.manager:showFiles(path or home.path) end
        return home.chooser()
    end
    function home.rotate(landscape)
        home.manager.instance:onSetRotationMode(landscape and 1 or 0)
        return home.chooser()
    end
    function home.bars(top, bottom)
        local chooser = home.chooser()
        chooser.title_bar.dimen.h = top
        function chooser.page_info:getSize() return { w = 1, h = bottom } end
        chooser:updateItems()
    end
    function home.layout(columns, rows)
        local chooser = home.chooser()
        local suffix = k.screen:getWidth() > k.screen:getHeight() and "_landscape" or "_portrait"
        chooser["nb_cols" .. suffix], chooser["nb_rows" .. suffix] = columns, rows
        chooser:updateItems()
        return chooser
    end
    function home.tiles()
        local tiles = {}
        for _, row in ipairs(home.chooser().layout) do
            for _, tile in ipairs(row) do if tile.entry then tiles[#tiles + 1] = tile end end
        end
        return tiles
    end
    function home.tile(path)
        for _, tile in ipairs(home.tiles()) do if tile.entry.path == path then return tile end end
    end
    function home.menu()
        local rows = {}
        home.browser:addToMainMenu(rows)
        return rows
    end
    function home.paint() k.ui.tick(); k.ui.manager:_repaint() end
    return home
end
