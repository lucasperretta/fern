-- Fit the whole binding inside a cover slot without changing the cached cover.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, Hardcover = pcall(dofile, directory .. "FernHardcover.lua")
if not ok then return function() end end

local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local floor, max, min = math.floor, math.max, math.min

local Cover = WidgetContainer:extend{}

function Cover:getSize()
    -- Opening measures the cover inside its fallback guard, before the first paint.
    self[1]:getSize()
    return self.dimen
end

function Cover:paintTo(bb, x, y)
    x, y = x + self.face_x, y + self.face_y
    local image = self[1]
    Hardcover.back(bb, x, y, image.width, image.height, self.depth, self.rise)
    image:paintTo(bb, x, y)
    Hardcover.front(bb, x, y, image.width, image.height, self.depth, self.rise)
end

return function(cover, width, height, alpha)
    if not G_reader_settings or not G_reader_settings:nilOrTrue("library_hardcover") then return end

    local source_w, source_h = cover:getWidth(), cover:getHeight()
    local scale = min(width / source_w, height / source_h)
    local dx, dy = Hardcover.depth(source_w * scale, source_h * scale)
    if dx == 0 or dy == 0 then return end

    scale = min((width - dx) / source_w, (height - dy) / source_h)
    local w, h = max(1, floor(source_w * scale + 0.5)), max(1, floor(source_h * scale + 0.5))
    return Cover:new{
        dimen = Geom:new{ w = width, h = height },
        face_x = floor((width - w - dx) / 2),
        face_y = floor((height - h - dy) / 2) + dy,
        depth = dx, rise = dy,
        ImageWidget:new{ image = cover, image_disposable = false, width = w, height = h, alpha = alpha == true },
    }
end
