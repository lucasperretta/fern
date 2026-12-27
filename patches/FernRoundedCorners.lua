-- Reuse KOReader's RGB corner geometry when its pixel setters run interpreted.
local loaded = package.loaded
if loaded.fern_rounded_corners then return loaded.fern_rounded_corners end
local BB = require("ffi/blitbuffer")
local cache = {}
local cached = 0

local function cornerRuns(stockCorner, radius, border)
    local key = radius .. "/" .. border
    if cache[key] then return cache[key] end

    -- Leave a gap between opposite corners. Stock can draw one pixel past
    -- the radius, so each run has to move with the corner it came from.
    local size = 2 * radius + 3
    local rows = {}
    local pen = {}
    function pen:setPixelClamped(x, y)
        local row = rows[y]
        if not row then
            row = {}
            rows[y] = row
        end
        row[x] = true
    end
    stockCorner(pen, 0, 0, size, size, border, radius, BB.ColorRGB32(0, 0, 0, 255))

    local runs = {}
    for y = 0, size - 1 do
        local row = rows[y]
        if row then
            local x = 0
            while x < size do
                if row[x] then
                    local start = x
                    repeat x = x + 1 until not row[x]
                    runs[#runs + 1], runs[#runs + 2], runs[#runs + 3] = start, y, x - start
                else
                    x = x + 1
                end
            end
        end
    end
    -- A DPI change can introduce new radii. Keep the cache bounded.
    if cached == 16 then
        cache, cached = {}, 0
    end
    cache[key], cached = runs, cached + 1
    return runs
end

local Pen = {}
Pen.__index = Pen

function Pen:paintRectRGB32(...)
    self.bb:paintRectRGB32(...)
end

function Pen:paintRoundedCorner(x, y, w, h, border, radius, color)
    if radius == 0 then return end
    local bb = self.bb
    if BB.isColor8(color) then
        return bb:paintRoundedCorner(x, y, w, h, border, radius, color, 0)
    end
    local runs = cornerRuns(bb.paintRoundedCorner, radius, border)
    local right, bottom = w - (2 * radius + 3), h - (2 * radius + 3)
    for i = 1, #runs, 3 do
        local u, v = runs[i], runs[i + 1]
        bb:paintRectRGB32(x + u + (u > radius and right or 0),
            y + v + (v > radius and bottom or 0), runs[i + 2], 1, color)
    end
end

local function roundedBuffer(bb)
    -- Stock still draws the straight edges and clamps the radius. Leave
    -- native grayscale corners and non-framebuffer callers on the stock path.
    if type(bb) ~= "cdata" or bb:getType() ~= BB.TYPE_BBRGB32 then return bb end
    return setmetatable({
        bb = bb,
        paintBorderRGB32 = bb.paintBorderRGB32,
        paintRoundedRectRGB32 = bb.paintRoundedRectRGB32,
    }, Pen)
end

loaded.fern_rounded_corners = roundedBuffer
return roundedBuffer
