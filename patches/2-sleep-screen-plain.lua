--[[
Black Sleep screen: what shows when there is no picture for it.

KOReader falls back to its logo, for example for a book without a cover, with no
last book, or with an empty picture folder. A picture that can't be read becomes
a checkerboard. Fern shows plain black for both, with the chosen message on it.

The black is a picture, not the Sleep screen's background color: Night mode
turns that color white, and leaves pictures as they are.

This runs on the way to sleep, so it does next to nothing there: one comparison
when there is a picture, and a blank bitmap instead of reading and scaling the
logo when there is none. Prepared covers, the chapter page and the wake are not
touched. Its name keeps it after 2-sleep-screen-crop.lua, so that nothing
handles the black as if it were a cover.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local RenderImage = require("ui/renderimage")
local SleepScreen = require("ui/screensaver")
local ImageWidget = require("ui/widget/imagewidget")
local Screen = Device.screen

local LOGO = "resources/koreader.png" -- stock's fallback, a path of its own code

if type(SleepScreen.setup) == "function" then
    local setup = SleepScreen.setup
    function SleepScreen:setup(...)
        -- Power off while the Kobo sleeps comes here again, with no wake between. The picture
        -- shown until then belongs to its window, which frees it: this time starts without one.
        self.image = nil
        setup(self, ...)
        if self.image_file ~= LOGO or self.image then return end
        -- Stock turns the screen upright for a picture. A new bitmap is black, and stock frees it.
        local w, h = Screen:getWidth(), Screen:getHeight()
        local ok, black = pcall(Blitbuffer.new, math.min(w, h), math.max(w, h), Blitbuffer.TYPE_BB8)
        if ok and black then self.image, self.image_file = black, nil end
    end
end

-- A picture that can't be read: the Sleep screen's own is black, any other keeps the checkerboard. KOReader
-- reads its own in show() to turn it for the best fit, else when the window paints, without its picture cache.
if type(RenderImage.renderCheckerboard) == "function" and type(SleepScreen.show) == "function"
        and type(ImageWidget._loadfile) == "function" then
    local own = false
    local function reading(is_own, read, self, ...)
        local before = own
        own = is_own
        local ok, err = pcall(read, self, ...)
        own = before
        if not ok then error(err, 0) end
    end
    local show, loadfile = SleepScreen.show, ImageWidget._loadfile
    function SleepScreen:show(...) reading(true, show, self, ...) end
    function ImageWidget:_loadfile(...)
        reading(self.file == SleepScreen.image_file and self.file_do_cache == false, loadfile, self, ...)
    end
    local checkerboard = RenderImage.renderCheckerboard
    function RenderImage:renderCheckerboard(width, height, ...)
        if own then
            local ok, black = pcall(Blitbuffer.new, width or Screen:getWidth(), height or Screen:getHeight(), Blitbuffer.TYPE_BB8)
            if ok and black then return black end
        end
        return checkerboard(self, width, height, ...)
    end
end
