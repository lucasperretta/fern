-- run-host: {patches} {stock}
-- Exercise stock Sleep screen selection, cropping and scaling with real
-- blitbuffers. Only the reader, settings, files and UI dependencies are fake.
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local modules = package.loaded
local function noop() end
local function settings(values)
    return {
        readSetting = function(_, k, default) if values[k] == nil then return default end return values[k] end,
        saveSetting = function(_, k, v) values[k] = v end,
        has = function(_, k) return values[k] ~= nil end,
        hasNot = function(_, k) return values[k] == nil end,
        isTrue = function(_, k) return values[k] == true end,
        isFalse = function(_, k) return values[k] == false end,
        makeTrue = function(_, k) values[k] = true end,
        makeFalse = function(_, k) values[k] = false end,
        delSetting = function(_, k) values[k] = nil end,
    }
end
local prefs = {
    screensaver_type = "cover", screensaver_show_message = false, lastfile = "a.epub",
    library_grid_crop_tolerance_landscape = 0, legacy_image_scaling = true,
}
G_reader_settings = settings(prefs)
local sw, sh = 1264, 1680
modules.device = {
    screen = { getWidth = function() return sw end, getHeight = function() return sh end },
    isEmulator = function() return false end,
}
local warnings = 0
modules.logger = { dbg = noop, warn = function() warnings = warnings + 1 end }
modules.gettext = function(s) return s end
modules["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
modules["libs/libkoreader-lfs"] = { attributes = function() return "file" end }
modules["document/documentregistry"] = { isImageFile = function() return false end }
for _, name in ipairs{
    "optmath", "ui/font", "ui/time", "util", "apps/filemanager/filemanagerutil", "ui/uimanager",
    "ui/widget/bookstatuswidget", "ui/widget/container/custompositioncontainer", "ui/widget/infomessage",
    "ui/widget/imagewidget", "ui/widget/overlapgroup", "ui/widget/screensaverwidget",
    "ui/widget/screensaverlockwidget", "ui/widget/spinwidget", "ui/widget/textboxwidget",
    "ui/widget/verticalgroup", "ui/widget/verticalspan",
} do modules[name] = {} end
local books = { ["a.epub"] = settings({}), ["b.epub"] = settings({}) }
modules["ui/widget/booklist"] = {
    hasBookBeenOpened = function(path) return books[path] ~= nil end,
    getDocSettings = function(path) return books[path] end,
}
local source
local info = { getCoverImage = function() return source end }
local reader = { bookinfo = info, document = { file = "a.epub" }, doc_settings = books["a.epub"] }
local Reader = { instance = reader }
modules["apps/reader/readerui"] = Reader
modules["apps/filemanager/filemanager"] = { instance = { bookinfo = info } }
local BB = require("ffi/blitbuffer")
local sleep = require("ui/screensaver")
dofile(patches .. "/2-sleep-screen-crop.lua")
local crop = assert(modules.fern_sleep_crop)
assert(crop.mode() == "home" and crop.limit() == 12 and not crop.forced(reader.doc_settings))
assert(not prefs.fern_sleep_cover_crop and not prefs.library_grid_crop_tolerance)

local function cover(w, h, expected, event, rotated)
    sleep:cleanup()
    source = BB.new(w, h, BB.TYPE_BB8)
    source:fill(BB.Color8(32))
    sleep:setup(event)
    local result = assert(sleep.image)
    assert((result ~= source) == expected, "unexpected fit for " .. w .. " x " .. h)
    if expected then
        assert(result:getWidth() == (rotated and 1680 or 1264))
        assert(result:getHeight() == (rotated and 1264 or 1680))
        assert(result:getPixel(0, 0):getColor8().a == 32)
    end
    result:free()
end

cover(1000, 1500, true)
cover(1045, 1600, false)
prefs.library_grid_crop_tolerance = 14
cover(1045, 1600, true)
prefs.library_grid_crop_tolerance = 0
cover(1000, 1500, false)
prefs.library_grid_crop_tolerance = 12
sw, sh = sh, sw
cover(1000, 1500, true) -- the Sleep screen uses portrait even here
sw, sh = sh, sw
cover(1000, 1000, false)
cover(1600, 1045, false)
prefs.screensaver_rotate_auto_for_best_fit = true
cover(1500, 1000, true, nil, true)
prefs.screensaver_rotate_auto_for_best_fit = false

crop.setMode("never")
cover(1000, 1500, false)
crop.setForced(reader.doc_settings, true)
assert(crop.mode() == "never" and crop.forced(books["a.epub"]))
cover(1045, 1600, true)
Reader.instance = nil
cover(1045, 1600, true)
prefs.lastfile = "b.epub"
cover(1045, 1600, false)
prefs.lastfile, Reader.instance = "a.epub", reader
crop.setForced(reader.doc_settings, false)
cover(1045, 1600, false)

crop.setMode("always")
cover(2200, 900, true)
-- Exact-size center slice owns its pixels after the source is released.
for _, extra in ipairs{ { 80, 0 }, { 0, 80 } } do
    sleep:cleanup()
    source = BB.new(sw + extra[1], sh + extra[2], BB.TYPE_BB8)
    source:fill(BB.Color8(10))
    source:paintRect(extra[1]/2, extra[2]/2, sw, sh, BB.Color8(95))
    sleep:setup()
    assert(sleep.image:getPixel(0, 0):getColor8().a == 95)
    assert(sleep.image:getPixel(sw - 1, sh - 1):getColor8().a == 95)
    sleep.image:free()
end
cover(1000, 1500, false, "poweroff")
cover(1000, 1500, false, "reboot")
prefs.screensaver_type, prefs.screensaver_document_cover = "document_cover", "b.epub"
cover(1000, 1500, false)
prefs.screensaver_type = "cover"
crop.setForced(reader.doc_settings, true)
reader.doc_settings:makeTrue("exclude_screensaver")
sleep:cleanup()
sleep:setup()
assert(not sleep.image and sleep.screensaver_type == "random_image")
reader.doc_settings:delSetting("exclude_screensaver")
sleep:cleanup()
source = nil
sleep:setup()
assert(not sleep.image and sleep.screensaver_type == "random_image")
assert(warnings == 0)
require("ui/renderimage").scaleBlitBuffer = function() error("scale failed") end
cover(1000, 1500, false)
assert(warnings == 1 and prefs.screensaver_stretch_images == false)
print("PASS Sleep screen cropping, per-book overrides, rotation, exclusions and fallback")
