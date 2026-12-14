-- run-host: {patches} {stock}
-- Use the pinned constructors, layout and image painting with synthetic artwork.
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. stock .. "/frontend/?.lua;"
    .. stock .. "/plugins/coverbrowser.koplugin/?.lua;" .. package.path
local function noop() end
local function identity(v) return v or "" end
local screen = {}
function screen:getWidth() return 900 end
function screen:getHeight() return 1200 end
function screen:getSize() return require("ui/geometry"):new{ w = 900, h = 1200 } end
function screen:scaleBySize(n) return math.ceil(n) end
function screen:scaleByDPI(n) return n end
function screen:isColorEnabled() return false end
function screen:getScreenMode() return "portrait" end
local hardcover, mirrored = true, false
G_reader_settings = {
    isTrue = function() return false end,
    nilOrTrue = function(_, key) return key ~= "library_hardcover" or hardcover end,
}
local warnings = {}
package.loaded.logger = {
    warn = function(...) warnings[#warnings + 1] = {...} end,
    dbg = noop, setLevel = noop, levels = {},
}
package.loaded.device = { screen = screen, hasKeys = noop, isTouchDevice = noop, input = {} }
package.loaded["ui/bidi"] = { mirroredUILayout = function() return mirrored end, auto = identity, wrap = identity }
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end, template = identity }
package.loaded.gettext = setmetatable({ ngettext = identity }, { __call = function(_, s) return s end })
package.loaded.cache = { new = function() return {} end }
package.loaded.util = {
    splitFilePathName = function(s) return "", s end,
    arrayReverse = function(t)
        for i = 1, math.floor(#t / 2) do t[i], t[#t + 1 - i] = t[#t + 1 - i], t[i] end
    end,
}
local BB = require("ffi/blitbuffer")
local function cover(w, h)
    local bb = BB.new(w or 96, h or 120)
    bb:fill(BB.Color8(150))
    return bb
end
package.loaded["ui/renderimage"] = {
    scaleBlitBuffer = function(_, bb, w, h, free)
        local resized = bb:scale(math.floor(w), math.floor(h))
        if free then bb:free() end
        return resized
    end,
}
local Container = require("ui/widget/container/widgetcontainer")
local Leaf = require("ui/widget/widget"):extend{}
function Leaf:getSize() return { w = self.width or 30, h = self.height or 20 } end
package.loaded["ui/widget/container/inputcontainer"] = Container:extend{}
package.loaded["ui/widget/container/movablecontainer"] = Container:extend{}
package.loaded["ui/widget/focusmanager"] = Container:extend{}
package.loaded["ui/font"] = { getFace = function() return {} end }
package.loaded["ui/gesturerange"] = Leaf
package.loaded["apps/filemanager/filemanagerutil"] = { splitFileNameType = function(s) return s, "epub" end }
package.loaded["apps/filemanager/filemanagerbookinfo"] = { getCoverImage = function() return cover() end }
package.loaded["ui/widget/booklist"] = { getBookStatus = noop, getBookStatusString = function() return "New" end }
for _, name in ipairs({
    "button", "buttontable", "confirmbox", "iconwidget", "inputdialog", "linewidget", "menu", "progresswidget",
    "screenshoter",
    "scrolltextwidget", "textboxwidget", "textwidget", "titlebar", "toggleswitch",
}) do
    package.loaded["ui/widget/" .. name] = Leaf
end
for _, name in ipairs({ "datetime", "ffi/utf8proc", "libs/libkoreader-lfs", "metadata",
        "rapidjson", "readcollection", "sort", "ui/time" }) do
    package.loaded[name] = {}
end
package.loaded.persist = { new = function(_, t) return t end }
package.loaded.datastorage = { getDataDir = function() return "." end }
local shown
package.loaded["ui/uimanager"] = { show = function(_, widget) shown = widget end }
local has_cover = true
package.loaded.bookinfomanager = {
    getBookInfo = function()
        return { has_cover = has_cover, cover_fetched = true, cover_bb = has_cover and cover(),
            cover_w = 96, cover_h = 120 }
    end,
    isCachedCoverInvalid = noop,
    getCachedCoverSize = function() return nil, nil, 1 end,
    getSetting = noop,
}
local hooks = {}
local function upvalue(fn, name)
    for i = 1, math.huge do
        local key, value = debug.getupvalue(fn, i)
        if not key then return end
        if key == name then return value, i end
    end
end
package.loaded.userpatch = {
    getUpValue = upvalue,
    registerPatchPluginFunc = function(name, fn) hooks[name] = fn end,
}

local List = require("listmenu")
local Grid = require("mosaicmenu")
local ListItem = assert(upvalue(List._updateItemsBuildUI, "ListMenuItem"))
local GridItem = assert(upvalue(Grid._updateItemsBuildUI, "MosaicMenuItem"))
local original_build, original_update = Grid._updateItemsBuildUI, GridItem.update
-- Exercise the known wrappers installed by Home before this user patch.
local function wrap(fn)
    local build = fn
    return function(...) return build(...) end
end
Grid._updateItemsBuildUI = wrap(original_build)
local function wrapUpdate(fn)
    local update = fn
    return function(...) return update(...) end
end
GridItem.update = wrapUpdate(original_update)

local path = stock .. "/plugins/calibre.koplugin/"
local search = dofile(path .. "search.lua")
local hold = search.onMenuHold
function search:onMenuHold(...) return hold(self, ...) end
local launch = assert(loadstring(
    "local CalibreSearch = ...; return function() return CalibreSearch:ShowSearch() end",
    "@" .. path .. "main.lua"))(search)
local status = require("ui/widget/bookstatuswidget")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")

dofile(patches .. "/2-fern-hardcover-stock.lua")
hooks.coverbrowser()
hooks.calibre({ onCalibreSearch = launch })
hooks.calibre({ onCalibreSearch = launch })
assert(#warnings == 0)

local function checkArtwork(image)
    assert(getmetatable(image) == ImageWidget and image.paintTo ~= ImageWidget.paintTo)
    local size = image:getSize()
    local source = image._bb
    local function paint()
        local bb = BB.new(size.w + 10, size.h + 10)
        bb:fill(BB.Color8(228))
        image:paintTo(bb, 5, 5)
        return bb
    end
    hardcover = false
    local flat = paint()
    hardcover = true
    local bound, repeated = paint(), paint()
    local changes = 0
    for y = 0, size.h + 9 do
        for x = 0, size.w + 9 do
            local pixel = bound:getPixel(x, y).a
            assert(pixel == repeated:getPixel(x, y).a)
            if x < 5 or y < 5 or x >= size.w + 5 or y >= size.h + 5 then
                assert(pixel == 228, "paint escaped the artwork slot")
            elseif pixel ~= flat:getPixel(x, y).a then
                changes = changes + 1
            end
        end
    end
    assert(changes > 0 and source == image._bb)
    assert(source:getPixel(0, 0).a == 150, "the rendered source was modified")
    assert(image:getSize().w == size.w and image:getSize().h == size.h)
    flat:free()
    bound:free()
    repeated:free()
end

local function item(class, name)
    return class:new{
        width = 340, height = 162, entry = { file = "sample.epub" }, text = "Sample",
        do_cover_image = true, menu = { name = name, getBookInfo = function() return {} end },
    }
end
local function imageIn(row, list)
    local widget = row._underline_container[1]
    return list and widget[2][1][1][1] or widget[1][1]
end
for _, name in ipairs({ "history", "collections", "filesearcher" }) do
    for _, class in ipairs({ GridItem, ListItem }) do
        mirrored = name == "collections"
        local row = item(class, name)
        local image = imageIn(row, class == ListItem)
        checkArtwork(image)
        row:update()
        assert(image._bb == nil, "a replaced cover kept its stock buffer")
        checkArtwork(imageIn(row, class == ListItem))
        row:free()
    end
end
mirrored = false
for _, class in ipairs({ GridItem, ListItem }) do
    local row = item(class, "filemanager")
    assert(imageIn(row, class == ListItem).paintTo == ImageWidget.paintTo)
    row:free()
end

has_cover = false
local placeholder = item(ListItem, "history")
assert(getmetatable(imageIn(placeholder, true)) ~= ImageWidget)
placeholder:free()
has_cover = true

local function statusGroup(readonly)
    local instance = setmetatable({
        readonly = readonly,
        summary = {},
        total_pages = 100,
        generateRateGroup = function() return Leaf:new{} end,
        ui = {
            doc_props = {},
            getCurrentPage = function() return 20 end,
            bookinfo = { getCoverImage = function() return cover(90, 180) end },
        },
    }, { __index = status })
    return instance:genBookInfoGroup()
end
local details, sleep = statusGroup(false), statusGroup(true)
checkArtwork(details[1][2])
assert(sleep[1][2].paintTo == ImageWidget.paintTo)
details:free()
sleep:free()

search:onMenuHold{ path = "sample.epub", info = "Sample" }
assert(getmetatable(shown) == InfoMessage)
checkArtwork(shown.movable[1][1][1])
shown:free()

-- Fern wraps the same window frame in its popup shadow.
local Shadowed = Container:extend{}
package.loaded.fern_dialogs_shared = { Shadowed = Shadowed }
local init = InfoMessage.init
function InfoMessage:init()
    init(self)
    self.movable[1] = Shadowed:new{ self.movable[1] }
end
search:onMenuHold{ path = "sample.epub", info = "Sample" }
checkArtwork(shown.movable[1][1][1][1])
shown:free()
InfoMessage.init = init

-- Keep the local viewer's image widget, source and zoom geometry at fit.
local ImageViewer = require("ui/widget/imageviewer")
local source = cover(96, 120)
local viewer = setmetatable({
    image = source, width = 130, img_container_h = 175, image_padding = 5,
    with_title_bar = true, _fern_titled = true, scale_factor = 0,
}, { __index = ImageViewer })
viewer:_new_image_wg()
checkArtwork(viewer._image_wg)
assert(viewer._image_wg.image == source and viewer._image_wg:getSize().w == 120 and viewer._image_wg:getSize().h == 165)
viewer:_clean_image_wg()
assert(source:getHeight() == 120)
viewer.scale_factor = 2
viewer:_new_image_wg()
assert(viewer._image_wg.paintTo == ImageWidget.paintTo)
viewer:_clean_image_wg()
viewer.scale_factor, viewer._fern_titled = 0, nil
viewer:_new_image_wg()
assert(viewer._image_wg.paintTo == ImageWidget.paintTo)
viewer:_clean_image_wg()
source:free()

local ordinary = InfoMessage:new{ image = cover(), image_width = 96, image_height = 120 }
assert(ordinary.movable[1][1][1].paintTo == ImageWidget.paintTo)
ordinary:free()

-- A failed second scale falls back before any binding pixels are painted.
local row = item(GridItem, "history")
local image = imageIn(row, false)
local render = package.loaded["ui/renderimage"]
local scale = render.scaleBlitBuffer
render.scaleBlitBuffer = function() error("test scale failure") end
local fallback = BB.new(96, 120)
fallback:fill(BB.Color8(228))
image:paintTo(fallback, 0, 0)
assert(#warnings == 1)
for y = 0, 119 do
    for x = 0, 95 do assert(fallback:getPixel(x, y).a == 150) end
end
render.scaleBlitBuffer = scale
fallback:free()
row:free()

-- A foreign implementation with the same method names must fail closed.
local foreign = { onMenuHold = function() error("unexpected call") end }
local foreign_launch = function() return foreign end
local wrong_update = function() error("unexpected call") end
local original = List._updateItemsBuildUI
List._updateItemsBuildUI = wrong_update
hooks.coverbrowser()
hooks.calibre({ onCalibreSearch = foreign_launch })
assert(List._updateItemsBuildUI == wrong_update and #warnings == 3)
List._updateItemsBuildUI = original
print("stock Hardcover scopes, pixel bounds, artwork ownership and fallback passed")
