-- Clean image tiles in the file browser. History and collection views keep their own style.
local userpatch = require("userpatch")
local FileChooser = require("ui/widget/filechooser")
local Button = require("ui/widget/button")
local Device = require("device")
local Screen = Device.screen
local Blitbuffer = require("ffi/blitbuffer")
local _ = require("gettext")
local T = require("ffi/util").template

local default_gap = 8
local default_side_margin = 16
local default_radius = 4
local default_crop_tolerance = 12

-- A read that never writes: readSetting(key, default) would save the default, which
-- froze the built-in defaults and the portrait values into the landscape keys.
-- Only the menu's own pickers save these settings.
local function gridSetting(key, default)
    local value = G_reader_settings:readSetting(key)
    if value == nil then
        return default
    end
    return value
end

local function gridMenu(ui, bookinfo)
    local function dimensions(axis, label, minimum, maximum, default, orientation)
        local setting = "nb_" .. axis .. "_" .. orientation
        return {
            text_func = function() return T(label, ui.file_chooser[setting]) .. "  ›" end,
            callback = function()
                local chooser = ui.file_chooser
                local SpinWidget = require("ui/widget/spinwidget")
                require("ui/uimanager"):show(SpinWidget:new{
                    title_text = T(label, chooser[setting]),
                    value = chooser[setting],
                    value_min = minimum,
                    value_max = maximum,
                    default_value = default,
                    precision = "%d",
                    callback = function(picker)
                        local chooser = ui.file_chooser
                        bookinfo:saveSetting(setting, picker.value)
                        chooser[setting], FileChooser[setting] = picker.value, picker.value
                        chooser:updateItems()
                    end,
                })
            end,
        }
    end
    local function appearance(key, label, default, maximum, orientation)
        local setting = orientation == "landscape" and (key .. "_landscape") or key
        local function value() return gridSetting(setting, gridSetting(key, default)) end
        return {
            text_func = function() return T(label, value()) .. "  ›" end,
            callback = function()
                local SpinWidget = require("ui/widget/spinwidget")
                require("ui/uimanager"):show(SpinWidget:new{
                    title_text = T(label, value()),
                    value = value(),
                    value_min = 0,
                    value_max = maximum,
                    default_value = default,
                    precision = "%d",
                    callback = function(picker)
                        G_reader_settings:saveSetting(setting, picker.value)
                        ui.file_chooser:updateItems()
                    end,
                })
            end,
        }
    end
    local function layout(orientation, columns, rows)
        return {
            dimensions("cols", _("Books per row (%1)"), 3, 8, columns, orientation),
            dimensions("rows", _("Rows per page (%1)"), 2, 8, rows, orientation),
            appearance("library_grid_gap", _("Cover spacing (%1)"), default_gap, 24, orientation),
            appearance("library_grid_radius", _("Corner rounding (%1)"), default_radius, 18, orientation),
            appearance("library_grid_side_margin", _("Side margins (%1)"), default_side_margin, 48, orientation),
            appearance("library_grid_crop_tolerance", _("Cover crop tolerance (%1%)"), default_crop_tolerance, 30, orientation),
        }
    end

    return {
        text = _("Grid layout"),
        sub_item_table = {
            { text = _("Portrait"), sub_item_table = layout("portrait", 4, 3) },
            { text = _("Landscape"), sub_item_table = layout("landscape", 5, 2) },
            {
                text = _("Swipe vertically to turn pages"),
                checked_func = function() return G_reader_settings:nilOrTrue("library_grid_vertical_swipe") end,
                callback = function() G_reader_settings:flipNilOrTrue("library_grid_vertical_swipe") end,
            },
        },
    }
end

local function orientedGridSetting(key, default)
    local saved = gridSetting(key, default)
    if Screen:getWidth() > Screen:getHeight() then
        return gridSetting(key .. "_landscape", saved)
    end
    return saved
end

local function fitCover(cover, width, height)
    local size = cover:getSize()
    local scale = math.max(width / size.w, height / size.h)
    local scaled_width = math.max(width, math.floor(size.w * scale + 0.5))
    local scaled_height = math.max(height, math.floor(size.h * scale + 0.5))
    -- Test the final pixel dimensions so the crop stays within the limit after rounding.
    local tolerance = tonumber(orientedGridSetting("library_grid_crop_tolerance", default_crop_tolerance))
        or default_crop_tolerance
    local retained = 1 - math.max(0, math.min(30, tolerance)) / 100
    if width / scaled_width < retained or height / scaled_height < retained then return size end
    if scaled_width ~= size.w or scaled_height ~= size.h then
        local RenderImage = require("ui/renderimage")
        cover._bb = RenderImage:scaleBlitBuffer(cover._bb, scaled_width, scaled_height, cover._bb_disposable)
        cover._bb_disposable = true
    end
    cover.width, cover.height = width, height
    cover._offset_x = math.floor((scaled_width - width) / 2)
    cover._offset_y = math.floor((scaled_height - height) / 2)
    return cover:getSize()
end

local background_setting = "library_home_background"
local background_dir = require("datastorage"):getDataDir() .. "/assets/home-backgrounds/"
local logger = require("logger")
local catalog_ok, background_catalog = pcall(dofile, background_dir .. "catalog.lua")
if not catalog_ok then background_catalog = {} end

local function homeBackgroundMenu(ui)
    local translate = _
    local function choice(key, label)
        return {
            text = _(label),
            radio = true,
            checked_func = function() return gridSetting(background_setting, "off") == key end,
            callback = function()
                G_reader_settings:saveSetting(background_setting, key)
                ui.file_chooser:updateItems()
                require("ui/uimanager"):setDirty(ui, "full")
            end,
        }
    end

    local entries = { choice("off", "Off") }
    local lfs = require("libs/libkoreader-lfs")
    local function installed(key)
        return lfs.attributes(background_dir .. key .. ".jpg", "mode") == "file"
    end
    for _, group in ipairs(background_catalog) do
        local styles = {}
        for _, definition in ipairs(group[2]) do
            local options = {}
            for number, label in ipairs(definition[3]) do
                local key = definition[1] .. "-" .. number
                if installed(key) then
                    options[#options + 1] = choice(key, label)
                end
            end
            if #options > 0 then
                styles[#styles + 1] = {text = translate(definition[2]), sub_item_table = options}
            end
        end
        if #styles > 0 then
            entries[#entries + 1] = {text = translate(group[1]), sub_item_table = styles}
        end
    end
    if installed("shelf-mono") and installed("shelf-wood") then
        local shelves = {
            choice("shelf-mono", "Grayscale shelves"),
            choice("shelf-mono-roomy", "Grayscale shelves · inset ledges"),
            choice("shelf-wood", "Wood shelves"),
            choice("shelf-wood-roomy", "Wood shelves · inset ledges"),
        }
        if installed("shelf-mono-grain") then
            table.insert(shelves, choice("shelf-mono-grain", "Grayscale shelves · grain"))
            table.insert(shelves, choice("shelf-mono-grain-roomy", "Grayscale grain · inset ledges"))
        end
        if installed("shelf-wood-white") then
            table.insert(shelves, choice("shelf-wood-white-roomy", "Wood shelves · white"))
        end
        if installed("shelf-wood-grain") then
            table.insert(shelves, choice("shelf-wood-grain", "Wood shelves · grain"))
            table.insert(shelves, choice("shelf-wood-grain-roomy", "Wood grain · inset ledges"))
        end
        entries[#entries + 1] = { text = _("Shelves"), sub_item_table = shelves }
    end
    return {text = _("Home background"), sub_item_table = entries}
end

local function clearBackground(chooser)
    local layer = chooser._library_background
    if not layer then return end
    if layer.image then layer.image:free() end
    if layer.ledge then layer.ledge:free() end
    chooser._library_background = nil
end

local function copyBackground(layer, bb, x, y, width, height)
    local left, top = x - layer.x, y - layer.y
    if left < 0 or top < 0 or left + width > layer.w or top + height > layer.h then return end
    bb:blitFrom(layer.image, x, y, left, top, width, height)
    return true
end

local function roundCover(cover, radius, chooser)
    if radius == 0 then return end
    local paint = cover.paintTo
    function cover:paintTo(bb, x, y)
        paint(self, bb, x, y)
        local size = self:getSize()
        local r = math.min(radius, math.floor(math.min(size.w, size.h) / 2))
        local layer = chooser._library_background
        local function corner(left, top, width)
            if layer and layer.image and not Screen.night_mode
                    and copyBackground(layer, bb, left, top, width, 1) then return end
            bb:paintRect(left, top, width, 1, Blitbuffer.COLOR_WHITE)
        end
        for row = 0, r - 1 do
            local dy = r - row - 0.5
            local inset = math.floor(r - math.sqrt(r * r - dy * dy) + 0.5)
            if inset > 0 then
                local right = x + size.w - inset
                local bottom = y + size.h - row - 1
                corner(x, y + row, inset)
                corner(right, y + row, inset)
                corner(x, bottom, inset)
                corner(right, bottom, inset)
            end
        end
    end
end

-- Reuse the footer's otherwise empty left slot when "Show parent folder" is off.
-- FolderUp respects the locked Home folder and focuses the child on return.
local original_page_info = FileChooser.updatePageInfo
function FileChooser:updatePageInfo(...)
    original_page_info(self, ...)
    if self.name ~= "filemanager" or self.onReturn or not self.return_button then return end
    local can_ascend = G_reader_settings:isFalse("show_parent_folder") and self.path ~= "/"
        and not (G_reader_settings:isTrue("lock_home_folder") and self.path == G_reader_settings:readSetting("home_dir"))
    if can_ascend and not self._library_up then
        self._library_up = Button:new{
            icon = "chevron.up",
            bordersize = 0,
            show_parent = self.show_parent,
            callback = function() self:onFolderUp() end,
        }
    end
    local button = can_ascend and self._library_up or self.page_return_arrow
    if button ~= self.return_button[2] then
        self.return_button[2] = button
        self.return_button:resetLayout()
    end
end

local function isLibraryGrid(menu)
    return menu.name == "filemanager" and menu.display_mode_type == "mosaic" and menu._do_cover_images
end

local function isHomeGrid(chooser)
    if not isLibraryGrid(chooser) or not chooser.path then return false end
    local home = require("apps/filemanager/filemanagerutil").getHomeFolder()
    return chooser.path:gsub("/+$", "") == home:gsub("/+$", "")
end

local function setupStorytellerHome(BookInfoManager, CoverBrowser)
    local patches = require("datastorage"):getDataDir() .. "/patches"
    local root = patches .. "/storyteller-home"
    local load = loadfile(root .. "/StorytellerHome.lua")
    if not load then return end
    local ok, Home, Tile, BookActions = pcall(function()
        local actions_path = root .. "/StorytellerBookActions.lua"
        local _, _, actions_errno = require("libs/libkoreader-lfs").attributes(actions_path, "mode")
        if actions_errno == 2 then -- ENOENT
            actions_path = patches .. "/STHOME/BOOKACT.LUA"
        end
        return load(root), dofile(root .. "/StorytellerHomeTile.lua"),
            assert(loadfile(actions_path))(root)
    end)
    if not ok then
        logger.warn("Storyteller Home: could not load the library integration")
        return
    end

    local FileManager = require("apps/filemanager/filemanager")
    local PluginLoader = require("pluginloader")
    local UIManager = require("ui/uimanager")
    local refreshPath = FileChooser.refreshPath
    function FileChooser:refreshPath(...)
        local controller = self._storyteller_home
        local active = isHomeGrid(self)
        if active and not controller then
            local chooser = self
            controller = Home.new(self, function()
                return chooser._storyteller_home ~= nil and isHomeGrid(chooser)
                    and chooser.ui.file_chooser == chooser
                    and UIManager:isWidgetShown(chooser.ui)
            end, function()
                local audio = PluginLoader:getPluginInstance("audiobook")
                if audio and audio._playAudioFile then return audio end
            end)
            self._storyteller_home = controller
            local search = self.ui._home_search_handoff
            if search then
                controller.query, controller.search_open = search.query, search.open
                controller.show_search_keyboard = search.keyboard
            end
        elseif not active and controller then
            BookActions.close(controller)
            controller:dispose()
            if Tile.release then Tile.release() end
            self._storyteller_home, controller = nil, nil
        end
        if controller then controller:useCurrentAccount() end
        self._storyteller_building_items = controller
        local result = refreshPath(self, ...)
        self._storyteller_building_items = nil
        if controller and not controller.rebuilding then
            UIManager:nextTick(function()
                if controller.visible() then controller:refresh(false) end
            end)
        end
        return result
    end

    if CoverBrowser and CoverBrowser.refreshFileManagerInstance then
        local refreshInstance = CoverBrowser.refreshFileManagerInstance
        function CoverBrowser:refreshFileManagerInstance(...)
            local chooser = self.ui.file_chooser
            -- The native display-mode change reuses the old item table.
            if chooser and isHomeGrid(chooser) ~= (chooser._storyteller_home ~= nil) then
                chooser:_recalculateDimen()
                return chooser:refreshPath()
            end
            return refreshInstance(self, ...)
        end
    end

    local genItems = FileChooser.genItemTableFromPath
    function FileChooser:genItemTableFromPath(...)
        local items = genItems(self, ...)
        local controller = self._storyteller_building_items
        if controller then return controller:items(items, BookInfoManager) end
        return items
    end

    local selectItem, holdItem = FileChooser.onMenuSelect, FileChooser.onMenuHold
    function FileChooser:onMenuSelect(entry, ...)
        local controller = self._storyteller_home
        if controller and BookActions.tap(self, entry, controller) then return true end
        return selectItem(self, entry, ...)
    end
    function FileChooser:onMenuHold(entry, ...)
        local controller = self._storyteller_home
        if controller then
            if self.ui.selected_files then return true end
            if BookActions.open(self, entry, controller) then return true end
        end
        return holdItem(self, entry, ...)
    end

    local selectAll = FileChooser.selectAllFilesInFolder
    function FileChooser:selectAllFilesInFolder(do_select)
        if not self._storyteller_home then return selectAll(self, do_select) end
        local selected = self.ui.selected_files
        if do_select and selected then
            for _, entry in ipairs(genItems(self, self.path)) do
                local path = BookActions.localPath(entry)
                local folder = path and path:match("^(.*)/[^/]+$")
                if folder and folder:gsub("/+$", "") == self.path:gsub("/+$", "") then
                    selected[path] = true
                end
            end
        end
        for _, entry in ipairs(self.item_table) do
            local path = BookActions.localPath(entry)
            entry.dim = path and selected and selected[path] or nil
        end
        self:updateItems(1, true)
    end

    local toggleSelect = FileManager.onToggleSelectMode
    function FileManager:onToggleSelectMode(...)
        local entering = not self.selected_files
        local result = toggleSelect(self, ...)
        local chooser = self.file_chooser
        if entering and chooser and chooser._storyteller_home then chooser:updateItems(1, true) end
        return result
    end

    local function disposeChooser(manager)
        -- Home sheets go with the FileManager even when Home's controller is gone.
        local sheets = package.loaded.kobo_home_sheets
        if sheets and sheets.closeAll then sheets.closeAll(manager) end
        local chooser = manager.file_chooser
        if chooser and chooser._storyteller_home then
            local controller = chooser._storyteller_home
            BookActions.close(controller)
            controller:dispose()
            if Tile.release then Tile.release() end
            chooser._storyteller_home = nil
        end
    end

    local closeWidget, setupLayout = FileManager.onCloseWidget, FileManager.setupLayout
    function FileManager:onCloseWidget(...)
        disposeChooser(self)
        -- Opening a book closes Home: its catalog request and retry end here (R80).
        if Home.stopCatalog then Home.stopCatalog() end
        return closeWidget(self, ...)
    end
    function FileManager:setupLayout(...)
        local controller = self.file_chooser and self.file_chooser._storyteller_home
        if controller then self._home_search_handoff = controller:searchSnapshot() end
        disposeChooser(self)
        local result = setupLayout(self, ...)
        self._home_search_handoff = nil
        return result
    end

    local function homeCovers(window)
        local chooser = window.file_chooser
        if chooser and chooser.ui == window and isHomeGrid(chooser) then
            return chooser
        end
    end

    local function visibleWindow()
        for window in UIManager:topdown_widgets_iter() do
            if not window.invisible and not window.toast then return window end
        end
    end

    -- Keep the cleanup pending through nested dialogs and close-and-replace actions.
    local pending = setmetatable({}, { __mode = "k" })
    local closeWindow = UIManager.close
    function UIManager:close(widget, ...)
        local home, chooser
        local bounds = widget and widget.dimen
        if widget and not widget.invisible and not widget.toast then
            local found
            for window in self:topdown_widgets_iter() do
                if found and window.covers_fullscreen then
                    chooser = homeCovers(window)
                    if chooser then home = window end
                    break
                end
                found = found or window == widget
            end
        end
        if widget then pending[widget] = nil end
        local result = closeWindow(self, widget, ...)
        if not home or not self:isWidgetShown(home) then return result end

        local cleanup = pending[home]
        if cleanup and cleanup.chooser ~= chooser then cleanup = nil end
        -- The inline Home search keyboard and timed notices keep their native refreshes.
        local title = chooser.title_bar and chooser.title_bar.dimen
        local overlaps_grid = not bounds or not title
            or (bounds.y or 0) + (bounds.h or Screen:getHeight()) > title.h
        if not cleanup and overlaps_grid and widget.name ~= "VirtualKeyboard" and not widget.timeout then
            cleanup = { chooser = chooser }
        end
        pending[home] = cleanup
        if not cleanup or cleanup.queued or visibleWindow() ~= home then return result end

        cleanup.queued = true
        self:setDirty(home, function()
            cleanup.queued = false
            if pending[home] ~= cleanup then return end
            if homeCovers(home) ~= chooser or not self:isWidgetShown(home) then
                pending[home] = nil
            elseif visibleWindow() == home then
                pending[home] = nil
                -- This runs after paint and joins any refresh already queued for this frame.
                return "full"
            end
        end)
        return result
    end

    local quit = UIManager.quit
    function UIManager:quit(...)
        Home.stopWorkers()
        return quit(self, ...)
    end
    return Tile
end

local function shelfAsset(key)
    if type(key) ~= "string" then return end
    local panel = key:gsub("%-roomy$", "")
    local ledge = panel:gsub("%-grain$", ""):gsub("%-white$", "")
    if ledge == "shelf-mono" or ledge == "shelf-wood" then return panel, ledge end
end

-- "Shelves follow the palette" (Settings › Theme & colors): the shelf panel and
-- ledge to draw for the chosen shelf, and the tone to multiply them with.
-- Wood palettes show the wood shelf as it is; every other palette tones the
-- grayscale shelf. Off (the default) the chosen shelf is drawn untouched.
local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local function shelfTheme(panel, ledge)
    local ok, theme = pcall(function()
        return package.loaded.kobo_theme or dofile(patch_dir .. "KoboTheme.lua")
    end)
    if not ok or not theme or not theme.get("shelves") then return panel, ledge end
    local tokens = theme.resolved()
    local base = tokens.wood and "shelf-wood" or "shelf-mono"
    local themed = base .. panel:sub(#ledge + 1)
    if require("libs/libkoreader-lfs").attributes(background_dir .. themed .. ".jpg", "mode") ~= "file" then
        themed = base
    end
    local tone = not tokens.wood and tokens.shelf or nil
    if tone and not (Screen.isColorEnabled and Screen:isColorEnabled()) then
        local gray = theme.luma(tone)
        tone = { gray, gray, gray }
    end
    return themed, base, tone
end

-- A copy of `source` in 32 bpp multiplied by the tone; frees `source`.
local function toned(source, tone)
    if not source or not tone then return source end
    local w, h = source:getWidth(), source:getHeight()
    local image = source
    if source:getType() ~= Blitbuffer.TYPE_BBRGB32 then
        image = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        image:blitFrom(source, 0, 0, 0, 0, w, h)
        source:free()
    end
    image:multiplyRectRGB(0, 0, w, h, Blitbuffer.ColorRGB32(tone[1], tone[2], tone[3], 0xFF))
    return image
end

local function renderBackground(renderer, path, width, height)
    local source = renderer:renderImageFile(path)
    if not source then return end
    local w, h = source:getWidth(), source:getHeight()
    local crop_w = math.max(1, math.min(w, math.floor(h * width / height + 0.5)))
    local crop_h = math.max(1, math.min(h, math.floor(w * height / width + 0.5)))
    if w == width and h == height then return source end
    local x, y = math.floor((w - crop_w) / 2), math.floor((h - crop_h) / 2)
    local ok, result = pcall(function()
        if crop_w == width and crop_h == height then
            local cropped = Blitbuffer.new(width, height, source:getType())
            cropped:blitFrom(source, 0, 0, x, y, width, height)
            return cropped
        end
        return renderer:scaleBlitBuffer(source:viewport(x, y, crop_w, crop_h), width, height, false)
    end)
    source:free()
    if not ok then logger.warn("Home background:", result); return end
    return result
end

local function paintLibraryBackground(chooser, bb, x, y)
    local key = gridSetting(background_setting, "off")
    if key == "off" or Screen.night_mode or not isHomeGrid(chooser) then
        clearBackground(chooser)
        return
    end

    local width, height = chooser.inner_dimen.w, chooser.inner_dimen.h - chooser.others_height
    if width <= 0 or height <= 0 then return end
    local ledge_height, ledge_inset
    local shelf, shelf_ledge = shelfAsset(key)
    local tone
    if shelf then
        shelf, shelf_ledge, tone = shelfTheme(shelf, shelf_ledge)
        ledge_height = chooser._library_shelf_ledge_height or 0
        if ledge_height == 0 then return end
        local preferred_inset = Screen:scaleBySize(key:match("%-roomy$") and 17 or 4)
        local available_inset = math.max(0, chooser._library_grid_left - Screen:scaleBySize(3))
        ledge_inset = math.min(preferred_inset, available_inset)
    elseif type(key) ~= "string" or not key:match("^[mc][1-9]%-[1-4]$") then
        clearBackground(chooser)
        return
    end

    -- The drawn shelf and its tone are part of the cached layer's identity, so
    -- a palette change repaints the shelves on the next Home paint.
    local look = (shelf or key) .. (tone and ("/" .. table.concat(tone, ",")) or "")
    local layer = chooser._library_background
    if not layer or layer.key ~= key or layer.look ~= look or layer.w ~= width or layer.h ~= height
            or layer.ledge_height ~= ledge_height or layer.ledge_inset ~= ledge_inset then
        clearBackground(chooser)
        layer = { key = key, look = look, w = width, h = height, ledge_height = ledge_height, ledge_inset = ledge_inset }
        chooser._library_background = layer
        local renderer = require("ui/renderimage")
        local ok, image = pcall(renderBackground, renderer, background_dir .. (shelf or key) .. ".jpg", width, height)
        if ok then layer.image = toned(image, tone) else logger.warn("Home background:", image) end
        if layer.image and ledge_height then
            local ledge_ok, ledge = pcall(renderer.renderImageFile, renderer,
                background_dir .. shelf_ledge .. "-ledge.png", false, width - 2 * ledge_inset, ledge_height)
            if ledge_ok then layer.ledge = toned(ledge, tone) else logger.warn("Home shelf:", ledge) end
            if not layer.ledge then
                layer.image:free()
                layer.image = nil
            end
        end
    end
    if not layer.image then return end
    layer.x, layer.y = x, y
    bb:blitFrom(layer.image, x, y, 0, 0, width, height)
    if layer.ledge then
        for row = 1, chooser.nb_rows do
            local top = chooser._library_grid_top + row * chooser.item_height + (row - 1) * chooser._library_row_gap
            if top >= 0 and top < height then
                bb:pmulalphablitFrom(layer.ledge, x + ledge_inset, y + top, 0, 0,
                    width - 2 * ledge_inset, math.min(ledge_height, height - top))
            end
        end
    end
end

-- The shelf painter, for the render harness (tests/menu-render/scene-theme.lua).
package.loaded.kobo_library_shelves = { paint = paintLibraryBackground }

local installed = false
userpatch.registerPatchPluginFunc("coverbrowser", function(coverbrowser)
    if installed then return end
    local mosaic = require("mosaicmenu")
    local item = userpatch.getUpValue(mosaic._updateItemsBuildUI, "MosaicMenuItem")
    if not item then return end
    installed = true
    local InputContainer = require("ui/widget/container/inputcontainer")
    local ImageWidget = require("ui/widget/imagewidget")
    local BookInfoManager = require("bookinfomanager")
    local StorytellerTile = setupStorytellerHome(BookInfoManager, coverbrowser)

    -- FileChooser has its own grid defaults. Honor any density explicitly saved in Cover browser.
    if not BookInfoManager:getSetting("nb_cols_portrait") then FileChooser.nb_cols_portrait = 4 end
    if not BookInfoManager:getSetting("nb_rows_portrait") then FileChooser.nb_rows_portrait = 3 end
    if not BookInfoManager:getSetting("nb_cols_landscape") then FileChooser.nb_cols_landscape = 5 end

    if coverbrowser then
        local addToMainMenu = coverbrowser.addToMainMenu
        function coverbrowser:addToMainMenu(menu_items)
            addToMainMenu(self, menu_items)
            local chooser = self.ui.file_chooser
            if chooser then
                if catalog_ok then menu_items.library_home_background = homeBackgroundMenu(self.ui) end
                menu_items.library_grid_layout = gridMenu(self.ui, BookInfoManager)
            end
        end
    end

    local recalc = mosaic._recalculateDimen
    function mosaic:_recalculateDimen(...)
        recalc(self, ...)
        if not isLibraryGrid(self) then return end
        local gap = Screen:scaleBySize(orientedGridSetting("library_grid_gap", default_gap))
        local margin = Screen:scaleBySize(orientedGridSetting("library_grid_side_margin", default_side_margin))
        local bar_clearance = Screen:scaleBySize(12)
        local width = self.inner_dimen.w
        local height = self.inner_dimen.h - self.others_height
        gap = math.min(gap, math.floor((width - self.nb_cols) / math.max(1, self.nb_cols - 1)),
            math.floor((height - self.nb_rows) / math.max(1, self.nb_rows - 1)))
        gap = math.max(0, gap)
        self.item_margin = gap
        local rows = self.nb_rows
        local ledge_height
        local key = gridSetting(background_setting, "off")
        if isHomeGrid(self) and shelfAsset(key) then
            -- Leave one ledge height of open space above every following row.
            local available = math.floor((height - 2 * bar_clearance - rows) / (2 * rows - 1))
            ledge_height = math.max(0, math.min(Screen:scaleBySize(12), gap + 2, available))
        end
        self._library_shelf_ledge_height = ledge_height
        local row_gap = ledge_height and 2 * ledge_height or gap
        local bottom_ledge = ledge_height or 0
        self._library_row_gap = row_gap
        self.item_width = math.max(1, math.floor((width - 2 * margin - (self.nb_cols - 1) * gap) / self.nb_cols))
        local max_height = math.floor((height - 2 * bar_clearance - (rows - 1) * row_gap - bottom_ledge) / rows)
        self.item_height = math.max(1, math.min(max_height, math.floor(self.item_width * 3 / 2)))
        self.item_dimen.w, self.item_dimen.h = self.item_width, self.item_height
        self._library_grid_left = math.floor((width - self.nb_cols * self.item_width - (self.nb_cols - 1) * gap) / 2)
        self._library_grid_top = math.max(0,
            math.floor((height - rows * self.item_height - (rows - 1) * row_gap - bottom_ledge) / 2))
    end
    -- The plugin copies methods into FileChooser before registered user patches run.
    if FileChooser._recalculateDimen == recalc then
        FileChooser._recalculateDimen = mosaic._recalculateDimen
    end

    local build = mosaic._updateItemsBuildUI
    function mosaic:_updateItemsBuildUI(...)
        local controller = self._storyteller_home
        if controller then
            controller.cover_on_screen, controller.badges = {}, {}
            -- This build draws the page any held turn was waiting for.
            self._fern_turn_pending = nil
            if StorytellerTile and StorytellerTile.beginPage then StorytellerTile.beginPage(self.perpage) end
        end
        local selected = build(self, ...)
        if isHomeGrid(self) and self.ui then
            local refreshUI = require("ui/uimanager")
            if refreshUI:isWidgetShown(self.ui) then
                refreshUI:setDirty(self.ui, "full")
            else
                local chooser = self
                refreshUI:nextTick(function()
                    if chooser.ui.file_chooser == chooser and isHomeGrid(chooser)
                            and refreshUI:isWidgetShown(chooser.ui) then
                        refreshUI:setDirty(chooser.ui, "full")
                    end
                end)
            end
        end
        local group = self.item_group
        if isLibraryGrid(self) and group.paintTo and not group._library_background_paint then
            local paint, chooser = group.paintTo, self
            group._library_background_paint = true
            function group:paintTo(bb, x, y)
                paintLibraryBackground(chooser, bb, x, y)
                return paint(self, bb, x, y)
            end
        end
        if isLibraryGrid(self) and #self.item_group > 1 then
            -- A fixed origin keeps the grid steady across short final pages.
            self.item_group[1].width = self._library_grid_top
            if self._library_shelf_ledge_height then
                self.item_group[#self.item_group].width = self._library_shelf_ledge_height
            end
            for i = 2, #self.item_group - 1, 2 do
                if i > 2 then self.item_group[i - 1].width = self._library_row_gap end
                local row = self.item_group[i][1]
                row[1].width = self._library_grid_left
                row:resetLayout()
            end
        end
        return selected
    end
    if FileChooser._updateItemsBuildUI == build then
        FileChooser._updateItemsBuildUI = mosaic._updateItemsBuildUI
    end
    if coverbrowser then
        local FileManager = require("apps/filemanager/filemanager")
        local swipe = FileManager.onSwipeFM
        function FileManager:onSwipeFM(ges)
            local chooser = self.file_chooser
            if chooser and chooser.page_num > 1 and isLibraryGrid(chooser)
                and G_reader_settings:nilOrTrue("library_grid_vertical_swipe") then
                if ges.direction == "north" then return chooser:onNextPage() end
                if ges.direction == "south" then return chooser:onPrevPage() end
            end
            return swipe(self, ges)
        end
    end

    -- ── Merged Home page-button turns (R69) ──────────────────────────────
    -- A Home page can take about a second to draw, and page-button presses
    -- made meanwhile are read together once it is done. Stock turns and draws
    -- a page for each of them. When the press being handled turns a Home page
    -- and the next input read with it is another page-button press, the turn
    -- only moves the page number; the last press of that run draws the final
    -- page once, with a single turn's refresh. Before any other input (a tap,
    -- a hold, a swipe) is handled, a waiting page is drawn first, so nothing
    -- reaches the previous page's tiles. A lone press, swipes and every turn
    -- off Home are the stock ones.
    local ui_ok, UIManager = pcall(require, "ui/uimanager")
    local Input = Device.input
    if ui_ok and type(UIManager) == "table" and type(UIManager.handleInputEvent) == "function"
            and type(Input) == "table" and type(Input.waitEvent) == "function" then
        local PAGE_KEYS = { LPgBack = true, LPgFwd = true, RPgBack = true, RPgFwd = true }
        local function isPageKey(event)
            if type(event) ~= "table" or (event.handler ~= "onKeyPress" and event.handler ~= "onKeyRelease") then
                return false
            end
            local key = event.args and event.args[1]
            if type(key) ~= "table" or not PAGE_KEYS[key.key] then return false end
            for _, pressed in pairs(key.modifiers or {}) do
                if pressed then return false end
            end
            return true
        end
        local batch, batch_at, depth = nil, 0, 0
        local waitEvent = Input.waitEvent
        Input.waitEvent = function(input, ...)
            local events = waitEvent(input, ...)
            batch, batch_at = type(events) == "table" and events or nil, 0
            return events
        end
        local gotoPage = FileChooser.onGotoPage
        local held -- the chooser whose page waits to be drawn
        local function drawHeld()
            local chooser = held
            held = nil
            if chooser and chooser._fern_turn_pending then
                chooser._fern_turn_pending = nil
                if chooser._storyteller_home and isHomeGrid(chooser) then gotoPage(chooser, chooser.page) end
            end
        end
        local handle = UIManager.handleInputEvent
        local function handled(...)
            depth = depth - 1
            -- The page waits only while more page-button input follows in this batch.
            if depth == 0 and held and not isPageKey(batch and batch[batch_at + 1]) then drawHeld() end
            return ...
        end
        function UIManager:handleInputEvent(event, ...)
            if held and not isPageKey(event) then drawHeld() end
            if depth == 0 and batch then
                local found
                for i = batch_at + 1, #batch do
                    if batch[i] == event then
                        found = i
                        break
                    end
                end
                -- Input from elsewhere: no merging for the rest of this batch.
                if found then batch_at = found else batch = nil end
            end
            depth = depth + 1
            return handled(handle(self, event, ...))
        end
        -- A Home page-button press is being handled and another one is read with it.
        local function morePresses()
            return depth > 0 and batch ~= nil and batch_at > 0
                and isPageKey(batch[batch_at]) and isPageKey(batch[batch_at + 1])
        end
        function FileChooser:onGotoPage(page, ...)
            if not (self._storyteller_home and morePresses() and isHomeGrid(self)) then
                return gotoPage(self, page, ...)
            end
            if held and held ~= self then drawHeld() end
            self.prev_itemnumber = nil
            self.page = page
            if not self._fern_turn_pending then
                local chooser, pending = self, {}
                self._fern_turn_pending, held = pending, self
                -- Only if the input handling above was cut short.
                UIManager:nextTick(function()
                    if chooser._fern_turn_pending == pending and held == chooser then drawHeld() end
                end)
            end
            return true
        end
    end

    local update = item.update
    local FakeCover = userpatch.getUpValue(update, "FakeCover")
    function item:update(...)
        local controller = self.menu._storyteller_home
        self._storyteller_frame = nil
        if not (StorytellerTile and controller and StorytellerTile.update(self, controller, FakeCover)) then
            update(self, ...)
        end
        if not isLibraryGrid(self.menu) then return end
        -- Stock onFocus changes the underline color. Its thickness and reserved space
        -- stay zero in this browser, including after focus and thumbnail refresh.
        local underline = self._underline_container
        underline.linesize, underline.padding, underline.dimen.h = 0, 0, self.height
        local container = underline[1]
        local frame = self.is_directory and container or container[1]
        if not frame or not frame.bordersize then return end
        frame.bordersize = 0
        if getmetatable(frame[1]) == ImageWidget then
            local cover = frame[1]
            local cover_width = math.min(self.width, math.max(1, math.floor(self.height * 2 / 3)))
            local size = fitCover(cover, cover_width, self.height)
            roundCover(cover, Screen:scaleBySize(orientedGridSetting("library_grid_radius", default_radius)), self.menu)
            frame.width, frame.height = size.w, size.h
            -- Shelf ledges follow row bottoms. Taller and shorter covers sit on the same ledge.
            container.ignore = "height"
            local paint, chooser = container.paintTo, self.menu
            function container:paintTo(bb, x, y)
                local layer = chooser._library_background
                if layer and layer.ledge and not Screen.night_mode then
                    y = y + self.dimen.h - self[1]:getSize().h
                end
                return paint(self, bb, x, y)
            end
        end
    end

    local paint = item.paintTo
    function item:paintTo(bb, x, y)
        if isLibraryGrid(self.menu) then
            -- The base painter draws the image/label and native multi-select dimming.
            local result = InputContainer.paintTo(self, bb, x, y)
            if StorytellerTile and self.menu._storyteller_home then
                if self.menu.ui.selected_files then
                    if self.entry.dim then StorytellerTile.paintSelection(self, bb) end
                else
                    StorytellerTile.paintBadge(self, self.menu._storyteller_home, bb)
                end
            end
            return result
        end
        return paint(self, bb, x, y)
    end
end)
