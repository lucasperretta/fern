-- Book cover cropping affects only the cover selected for sleep. KOReader
-- still decides whether a cover is allowed and handles rotation and messages.
local Screen = require("device").screen
local SleepScreen = require("ui/screensaver")
local BookList = require("ui/widget/booklist")
local RenderImage = require("ui/renderimage")
local Blitbuffer = require("ffi/blitbuffer")
local logger = require("logger")
local floor, min, max = math.floor, math.min, math.max

local Crop = {}
local setting = "fern_sleep_cover_crop"
local override = "fern_sleep_cover_always_crop"

function Crop.mode()
    local mode = G_reader_settings:readSetting(setting)
    if mode == "never" or mode == "always" then return mode end
    return "home"
end

function Crop.setMode(mode)
    if mode == "never" or mode == "always" or mode == "home" then
        G_reader_settings:saveSetting(setting, mode)
    end
end

function Crop.limit()
    -- KOReader displays book covers in portrait even after reading in landscape.
    local value = tonumber(G_reader_settings:readSetting("library_grid_crop_tolerance")) or 12
    return max(0, min(30, value))
end

function Crop.forced(settings)
    return settings ~= nil and settings:isTrue(override)
end

function Crop.setForced(settings, enabled)
    if enabled then settings:makeTrue(override) else settings:delSetting(override) end
end

local function bookSettings(ui)
    local file = G_reader_settings:readSetting("lastfile")
    if not file then return end
    if ui.document and ui.document.file == file then return ui.doc_settings end
    if BookList.hasBookBeenOpened(file) then return BookList.getDocSettings(file) end
end

local function croppedCover(ui, source)
    local mode = Crop.mode()
    if mode ~= "always" and Crop.forced(bookSettings(ui)) then mode = "always" end
    if mode == "never" then return end
    local w, h = source:getWidth(), source:getHeight()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    if min(w, h, sw, sh) <= 0 then return end
    local width, height = min(sw, sh), max(sw, sh)
    if w >= h and G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") then
        -- Leave the actual turn and its direction to KOReader's ImageWidget.
        width, height = height, width
    end
    if w * height == h * width then return end
    if mode == "home" then
        -- As on Home, compare the retained fraction after rounding to pixels.
        local limit = Crop.limit()
        local scale = max(width / w, height / h)
        local retained = 1 - limit / 100
        if limit == 0 or width / floor(w * scale + 0.5) < retained
                or height / floor(h * scale + 0.5) < retained then return end
    end

    -- Crop before scaling to bound memory even for a very wide cover.
    local cw = max(1, min(w, floor(h * width / height + 0.5)))
    local ch = max(1, min(h, floor(w * height / width + 0.5)))
    local x, y = floor((w - cw) / 2), floor((h - ch) / 2)
    if cw == width and ch == height then
        -- A no-op scale would return a view into the soon-to-be-freed source.
        local copy = Blitbuffer.new(width, height, source:getType())
        copy:blitFrom(source, 0, 0, x, y, width, height)
        return copy
    end
    return RenderImage:scaleBlitBuffer(source:viewport(x, y, cw, ch), width, height, false)
end

local setup = SleepScreen.setup
function SleepScreen:setup(event, ...)
    setup(self, event, ...)
    -- A custom wallpaper also becomes "cover" during setup. Check both
    -- the user's choice and the result, excluding fallback images and shutdown.
    if event or not self.ui or not self.image or self.screensaver_type ~= "cover"
            or G_reader_settings:readSetting("screensaver_type") ~= "cover" then return end
    local ok, cropped = pcall(croppedCover, self.ui, self.image)
    if not ok then
        logger.warn("Sleep screen: could not crop the book cover", cropped)
    elseif cropped then
        self.image:free()
        self.image = cropped
    end
end

package.loaded.fern_sleep_crop = Crop
