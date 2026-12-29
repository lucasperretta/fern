-- Keep the binding inside the artwork slot of the stock book widgets.
local logger = require("logger")
local userpatch = require("userpatch")
local ImageWidget = require("ui/widget/imagewidget")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, fitCover = pcall(dofile, directory .. "FernHardcoverCover.lua")
if not ok or type(fitCover) ~= "function" then
    logger.warn("Fern Hardcover: could not load the cover painter")
    return
end

local function child(widget, class, index)
    if type(widget) == "table" and (not class or getmetatable(widget) == class) then
        return widget[index or 1]
    end
end

local function enabled()
    return G_reader_settings and G_reader_settings:nilOrTrue("library_hardcover")
end

local function prepareCover(source, w, h, alpha)
    local fitted = fitCover(source, w, h, alpha)
    -- Prepare the face before any of the binding reaches the display.
    if fitted then fitted[1]:getSize() end
    return fitted
end

local function decorate(image, fitted_viewer)
    if getmetatable(image) ~= ImageWidget or not image.image or image.file
            or image.paintTo ~= ImageWidget.paintTo or image.free ~= ImageWidget.free then return end

    -- Keep stock measurement, original buffer ownership and cleanup. Only
    -- the second, fitted widget borrows the already-rendered artwork.
    local paint, free = image.paintTo, image.free
    local fitted
    function image:paintTo(bb, x, y)
        if self.hide or self.dim or self.invert or (self.alpha and not fitted_viewer)
                or not self.original_in_nightmode or not enabled() then return paint(self, bb, x, y) end
        local size = self:getSize()
        local w, h = self._bb_w, self._bb_h
        local left, top = -self._offset_x, -self._offset_y
        if not self._bb or w <= 0 or h <= 0 or left < 0 or top < 0
                or left + w > size.w or top + h > size.h
                or (not fitted_viewer and (w ~= size.w or h ~= size.h)) then
            return paint(self, bb, x, y)
        end
        if fitted == nil then
            local built, cover = pcall(prepareCover, self._bb, w, h, self.alpha)
            if not built then logger.warn("Fern Hardcover: could not fit the cover") end
            fitted = built and cover or false
        end
        if not fitted then return paint(self, bb, x, y) end
        self.dimen = self.dimen or Geom:new{ w = size.w, h = size.h }
        self.dimen.x, self.dimen.y = x, y
        fitted:paintTo(bb, x + left, y + top)
    end
    function image:free(...)
        if fitted then fitted:free() end
        fitted = nil
        return free(self, ...)
    end
end

local stock_menus = { history = true, collections = true, filesearcher = true }

local function stockFunction(fn, suffix)
    if type(fn) ~= "function" then return false end
    local source = debug.getinfo(fn, "S").source
    return source:sub(1, 1) == "@" and source:sub(-#suffix) == suffix
end

-- Home wraps the grid builder and item update in the same plugin classes.
-- Find the stock closures through those two known wrappers.
local function findStockFunction(fn, suffix, wrapper)
    if stockFunction(fn, suffix) then return fn end
    if type(fn) ~= "function" then return end
    local original = userpatch.getUpValue(fn, wrapper)
    if stockFunction(original, suffix) then return original end
end

local wrapped_items = setmetatable({}, { __mode = "k" })
local function hookMenu(module_name, item_name, is_list)
    local loaded, menu = pcall(require, module_name)
    local suffix = "/coverbrowser.koplugin/" .. module_name .. ".lua"
    local build = loaded and type(menu) == "table"
        and findStockFunction(menu._updateItemsBuildUI, suffix, "build")
    local item = build and userpatch.getUpValue(build, item_name)
    if wrapped_items[item] then return end
    local update = type(item) == "table" and item.update
    local stock_update = findStockFunction(update, suffix, "update")
    if not stock_update or userpatch.getUpValue(stock_update, "ImageWidget") ~= ImageWidget then
        logger.warn("Fern Hardcover: stock cover browser hook did not match", module_name)
        return
    end
    local OverlapGroup = is_list and require("ui/widget/overlapgroup")
    local VerticalGroup = is_list and require("ui/widget/verticalgroup")
    -- The stock list reserves a small frame for an indexed book. Its
    -- loading row has no picture slot. The stock grid has a slot in both.
    local fake = not is_list and userpatch.getUpValue(stock_update, "FakeCover")
    local function replaceMissing(row, center, frame)
        local width, height
        if is_list and getmetatable(frame) == FrameContainer and child(frame, nil)
                and getmetatable(frame[1]) == CenterContainer then
            width, height = frame[1].dimen.w, frame[1].dimen.h
        elseif fake and getmetatable(frame) == fake then
            height = row.height
            width = math.min(row.width, math.floor(height * 2 / 3))
        else
            return
        end
        local manager = require("bookinfomanager")
        local ok, info = pcall(manager.getBookInfo, manager, row.filepath, false)
        local bb = dofile(directory .. "FernHills.lua").grid(row.entry, ok and info, math.floor(width), height)
        local image = ImageWidget:new{ image = bb, image_disposable = true }
        if is_list then
            frame[1]:free()
            frame[1] = image
        else
            frame:free()
            center[1] = FrameContainer:new{ margin = 0, bordersize = 0, padding = 0, image }
        end
        row.menu._has_cover_images = true
        decorate(image)
    end
    wrapped_items[item] = true
    function item:update(...)
        local result = update(self, ...)
        if type(self.menu) == "table" and stock_menus[self.menu.name] and self.do_cover_image
                and not (self.is_directory or self.file_deleted) then
            local center = child(self._underline_container)
            if is_list then
                center = child(child(center, VerticalGroup, 2), OverlapGroup)
            end
            local frame = child(center, CenterContainer)
            if frame and not self._has_cover_image then
                replaceMissing(self, center, frame)
            elseif type(frame) == "table" and frame.padding == 0 and frame.margin == 0 then
                decorate(child(frame, FrameContainer))
            end
        end
        return result
    end
end

userpatch.registerPatchPluginFunc("coverbrowser", function()
    hookMenu("mosaicmenu", "MosaicMenuItem", false)
    hookMenu("listmenu", "ListMenuItem", true)
end)

local BookStatus = require("ui/widget/bookstatuswidget")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local genBookInfoGroup = BookStatus.genBookInfoGroup
if stockFunction(genBookInfoGroup, "/ui/widget/bookstatuswidget.lua")
        and userpatch.getUpValue(genBookInfoGroup, "ImageWidget") == ImageWidget then
    function BookStatus:genBookInfoGroup(...)
        local center = genBookInfoGroup(self, ...)
        -- The Sleep screen uses the same widget in read-only mode.
        local group = child(center, CenterContainer)
        local picture = child(group, HorizontalGroup, 2)
        if not self.readonly and getmetatable(picture) == CenterContainer and #group == 2 then
            local props = self.ui.doc_props or {}
            local h = center.dimen.h
            local w = math.min(math.floor(h * 2 / 3), center.dimen.w - group[1].width - picture.dimen.w)
            local face = dofile(directory .. "FernHills.lua").face(props.title or props.display_title,
                props.authors, w, h, props.language, self.ui.document and self.ui.document.file)
            picture = ImageWidget:new{ image = face, image_disposable = true }
            table.insert(group, 2, picture)
        end
        decorate(picture)
        return center
    end
else
    logger.warn("Fern Hardcover: Book status hook did not match")
end

-- Fern marks the local Book cover viewer when it adds the title bar. Decorate
-- only the fitted view, keeping the original image widget for zoom and pan.
local viewer_ok, ImageViewer = pcall(require, "ui/widget/imageviewer")
local newImage = viewer_ok and ImageViewer._new_image_wg
if stockFunction(newImage, "/ui/widget/imageviewer.lua")
        and userpatch.getUpValue(newImage, "ImageWidget") == ImageWidget then
    function ImageViewer:_new_image_wg(...)
        newImage(self, ...)
        if self._fern_titled and self.with_title_bar and self.scale_factor == 0
                and not self.rotated and not self._scaled_image_func and self._image_wg then
            decorate(self._image_wg, true)
        end
    end
end

local has_plugin, H = pcall(dofile, directory .. "FernPlugin.lua")
userpatch.registerPatchPluginFunc("calibre", function(plugin)
    -- Resolve Calibre's own search module. Its name is shared by other plugins.
    local launch = has_plugin and H.get(plugin, "onCalibreSearch")
    local search = stockFunction(launch, "/calibre.koplugin/main.lua")
        and userpatch.getUpValue(launch, "CalibreSearch")
    local hold = type(search) == "table"
        and findStockFunction(search.onMenuHold, "/calibre.koplugin/search.lua", "hold")
    if not hold then
        logger.warn("Fern Hardcover: Calibre result hook did not match")
        return
    end
    local InfoMessage, index = userpatch.getUpValue(hold, "InfoMessage")
    if InfoMessage ~= require("ui/widget/infomessage") or not debug.upvaluejoin then return end
    local isolated = {}
    function isolated:new(settings)
        local notice = InfoMessage:new(settings)
        if settings.image and type(notice) == "table" and notice.movable
                and child(notice[1], CenterContainer) == notice.movable then
            local frame = child(notice.movable)
            local dialogs = package.loaded.fern_dialogs_shared
            if dialogs and dialogs.Shadowed and getmetatable(frame) == dialogs.Shadowed then
                frame = child(frame, dialogs.Shadowed)
            end
            local group = child(frame, FrameContainer)
            local image = child(group, HorizontalGroup)
            if getmetatable(image) == ImageWidget and image.image == settings.image then decorate(image) end
        end
        return notice
    end
    local function constructor() return isolated end
    -- Rebind only this closure. Other callers keep their shared InfoMessage.
    debug.upvaluejoin(hold, index, constructor, 1)
end)
