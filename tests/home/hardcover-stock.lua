-- run-host:
-- covers: patches/FernHills.lua patches/KoboTheme.lua
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua
-- covers: patches/2-fern-hardcover-stock.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- tier: everyday
-- Hardcover in stock's own screens: History, collections and file search, Book status, a Calibre result and the
-- local cover viewer. The binding stays inside the picture's place, stock keeps the picture and its memory, and
-- where stock's code is not the one expected nothing changes.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ width = 900, height = 1200, color = false, scale = function(n) return math.ceil(n) end })
local W = T.use("widgets")
local BB, BD = require("ffi/blitbuffer"), require("ui/bidi")
local mirrored = false
BD.mirroredUILayout = function() return mirrored end
local warnings = 0
require("logger").warn = function() warnings = warnings + 1 end
local function cover(w, h)
    local bb = BB.new(w or 96, h or 120)
    bb:fill(BB.Color8(150))
    return bb
end
local images = require("ui/renderimage")
function images:scaleBlitBuffer(bb, w, h, free)
    local scaled = bb:scale(math.floor(w), math.floor(h))
    if free then bb:free() end
    return scaled
end
local has_cover = true
T.module("bookinfomanager", {
    getBookInfo = function()
        return { has_cover = has_cover, cover_fetched = true, cover_bb = has_cover and cover() or nil, cover_w = 96, cover_h = 120 }
    end,
    isCachedCoverInvalid = function() end, getSetting = function() end,
    getCachedCoverSize = function() return nil, nil, 1 end,
})
for _, name in ipairs({ "apps/filemanager/filemanagerbookinfo", "ui/widget/screenshoter", "libs/libkoreader-lfs", "document/documentregistry", "readcollection", "metadata", "rapidjson" }) do
    package.loaded[name] = package.loaded[name] or {}
end
package.loaded["apps/filemanager/filemanagerbookinfo"].getCoverImage = function() return cover() end
T.module("persist", { new = function(_, options) return options end })
T.module("ui/widget/booklist", { getBookStatus = function() end, getBookStatusString = function() return "New" end })
package.path = T.stock() .. "/plugins/coverbrowser.koplugin/?.lua;" .. package.path

local List, Grid = require("listmenu"), require("mosaicmenu")
local ListItem, GridItem = T.upvalue(List._updateItemsBuildUI, "ListMenuItem"), T.upvalue(Grid._updateItemsBuildUI, "MosaicMenuItem")
do -- Home wraps the grid before this patch runs.
    local build, update = Grid._updateItemsBuildUI, GridItem.update
    Grid._updateItemsBuildUI = function(...) return build(...) end
    GridItem.update = function(...) return update(...) end
end
local plugins = T.use("stock-plugin")
T.module("extensions", {})
T.module("wireless", { init = function() end })
T.module("dispatcher", { registerAction = function() end })
local Calibre = plugins.load("calibre")
local search = require("search")
local hold = search.onMenuHold
function search:onMenuHold(...) return hold(self, ...) end
local BookStatus, ImageWidget, InfoMessage = require("ui/widget/bookstatuswidget"), require("ui/widget/imagewidget"), require("ui/widget/infomessage")
T.patch("2-fern-hardcover-stock")
plugins.changed("coverbrowser")
local menu = { registerToMainMenu = function() end }
plugins.new(Calibre, { menu = menu })
plugins.new(Calibre, { menu = menu, document = {} })
eq(warnings, 0, "stock's code is the one expected")

-- The picture has a binding, inside its place, and is itself unchanged.
local function bound(image, where)
    check(getmetatable(image) == ImageWidget and image.paintTo ~= ImageWidget.paintTo, where .. ": stock's own picture, drawn by Fern")
    local size = image:getSize()
    local source = image._bb
    local function paint(on)
        k.settings.library_hardcover = on
        local bb = BB.new(size.w + 10, size.h + 10)
        bb:fill(BB.Color8(228))
        image:paintTo(bb, 5, 5)
        return bb
    end
    local flat, first, second = paint(false), paint(true), paint(true)
    k.settings.library_hardcover = nil
    local changed, same, inside = 0, true, true
    for y = 0, size.h + 9 do
        for x = 0, size.w + 9 do
            local pixel = first:getPixel(x, y).a
            same = same and pixel == second:getPixel(x, y).a
            if x < 5 or y < 5 or x >= size.w + 5 or y >= size.h + 5 then inside = inside and pixel == 228
            elseif pixel ~= flat:getPixel(x, y).a then changed = changed + 1 end
        end
    end
    check(changed > 0 and same, where .. ": the binding is there, and again on the next paint")
    check(inside, where .. ": nothing is painted outside the picture's place")
    check(source == image._bb and source:getPixel(0, 0).a == 150, where .. ": the picture is not changed")
    check(image:getSize().w == size.w and image:getSize().h == size.h, where .. ": nor its size")
    for _, bb in ipairs({ flat, first, second }) do bb:free() end
end
local function plain(image, where) eq(image.paintTo, ImageWidget.paintTo, where .. " stays as stock draws it") end

local function item(class, name)
    return class:new{ width = 340, height = 162, entry = { file = "sample.epub" }, text = "Sample", mandatory = "", do_cover_image = true,
        menu = { name = name, getBookInfo = function() return {} end } }
end
local function picture(row, class)
    local widget = row._underline_container[1]
    if class == ListItem then return widget[2][1][1][1] end
    return widget[1][1]
end

for _, name in ipairs({ "history", "collections", "filesearcher" }) do -- Stock's lists of books.
    for _, class in ipairs({ GridItem, ListItem }) do
        local where = name .. (class == GridItem and ", covers" or ", rows")
        mirrored = name == "collections"
        local row = item(class, name)
        local image = picture(row, class)
        bound(image, where)
        row:update()
        eq(image._bb, nil, where .. ": a picture that is replaced is freed")
        bound(picture(row, class), where .. ", updated")
        row:free()
    end
end
mirrored = false
for _, class in ipairs({ GridItem, ListItem }) do
    local row = item(class, "filemanager")
    plain(picture(row, class), "Home, which has its own")
    row:free()
end
has_cover = false
for _, class in ipairs({ ListItem, GridItem }) do
    local without = item(class, "history")
    check(getmetatable(picture(without, class)) == ImageWidget, "a book without artwork has a Hills cover")
    without:free()
end
has_cover = true

do -- Book status, and the Sleep screen that uses the same widget.
    local function group(readonly)
        local face = W.Font:getFace("cfont")
        return setmetatable({ readonly = readonly, small_font_face = face, medium_font_face = face, large_font_face = face, summary = {}, total_pages = 100, generateRateGroup = function() return W.class{}:new{ dimen = { w = 1, h = 1 } } end,
            ui = { doc_props = {}, getCurrentPage = function() return 20 end, bookinfo = { getCoverImage = function() return has_cover and cover(90, 180) or nil end } },
        }, { __index = BookStatus }):genBookInfoGroup()
    end
    local details, sleep = group(false), group(true)
    bound(details[1][2], "Book status")
    bound(sleep[1][2], "a real picture on the Sleep screen")
    details:free()
    sleep:free()
    has_cover = false
    sleep = group(true)
    check(getmetatable(sleep[1][2]) ~= ImageWidget, "no Hills on the Sleep screen")
    sleep:free()
    has_cover = true
end

do -- A Calibre result, with and without Fern's shadow around the notice.
    local function top() return k.ui.windows()[#k.ui.windows()] end
    search:onMenuHold{ path = "sample.epub", info = "Sample" }
    eq(getmetatable(top()), InfoMessage, "a Calibre result opens stock's notice")
    bound(top().movable[1][1][1], "a Calibre result")
    top():free()
    local Shadowed = W.class{}
    package.loaded.fern_dialogs_shared = { Shadowed = Shadowed }
    local init = InfoMessage.init
    function InfoMessage:init()
        init(self)
        self.movable[1] = Shadowed:new{ self.movable[1] }
    end
    search:onMenuHold{ path = "sample.epub", info = "Sample" }
    bound(top().movable[1][1][1][1], "a Calibre result with a shadow")
    top():free()
    InfoMessage.init = init
    local other = InfoMessage:new{ image = cover(), image_width = 96, image_height = 120 }
    plain(other.movable[1][1][1], "the picture of any other notice")
    other:free()
end

do -- The local viewer.
    local source = cover(96, 120)
    local viewer = setmetatable({ image = source, width = 130, img_container_h = 175, image_padding = 5, with_title_bar = true,
        _fern_titled = true, scale_factor = 0 }, { __index = require("ui/widget/imageviewer") })
    viewer:_new_image_wg()
    bound(viewer._image_wg, "a cover fitted to the screen")
    check(viewer._image_wg.image == source and viewer._image_wg:getSize().w == 120 and viewer._image_wg:getSize().h == 165, "the viewer keeps its picture and size")
    viewer:_clean_image_wg()
    eq(source:getHeight(), 120, "and the picture stays when it draws a new one")
    viewer.scale_factor = 2
    viewer:_new_image_wg()
    plain(viewer._image_wg, "a cover zoomed in")
    viewer:_clean_image_wg()
    viewer.scale_factor, viewer._fern_titled = 0, nil
    viewer:_new_image_wg()
    plain(viewer._image_wg, "any other picture in the viewer")
    viewer:_clean_image_wg()
    source:free()
end

do -- A binding that can't be made leaves the whole cover.
    local row = item(GridItem, "history")
    local image, scale = picture(row, GridItem), images.scaleBlitBuffer
    images.scaleBlitBuffer = function() error("no memory") end
    local bb = BB.new(96, 120)
    bb:fill(BB.Color8(228))
    image:paintTo(bb, 0, 0)
    local whole = true
    for y = 0, 119 do for x = 0, 95 do whole = whole and bb:getPixel(x, y).a == 150 end end
    check(whole and warnings == 1, "the cover shows without a binding, and the log says why")
    images.scaleBlitBuffer = scale
    bb:free()
    row:free()
end

do -- Other code under the same names.
    local other = function() error("not stock's") end
    local real = List._updateItemsBuildUI
    List._updateItemsBuildUI = other
    plugins.changed("coverbrowser")
    plugins.changed("calibre", { onCalibreSearch = function() return { onMenuHold = other } end })
    check(List._updateItemsBuildUI == other and warnings == 3, "code that is not stock's is left alone, with a line in the log")
    List._updateItemsBuildUI = real
end
T.finish()
