local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local ImageWidget = require("ui/widget/imagewidget")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local Size = require("ui/size")

local icon_dir = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "icons/lucide-fine/"

-- A fixed hit box with an SVG supplied by the plugin. KOReader's Button.icon
-- looks in global theme directories; player assets stay with their plugin.
local MiniIcon = FrameContainer:extend{ padding = 0, bordersize = 0 }

function MiniIcon:init()
    local border = self.bordersize * 2
    local width, height = self.width - border, self.height - border
    self.image_size = math.min(width, height, Screen:scaleBySize(self.icon_size or 24))
    self[1] = CenterContainer:new{ dimen = Geom:new{ w = width, h = height } }
    self:setSymbol(self.symbol)
end

-- One row of the ring: Color8 values through paintRect, theme colors
-- (ColorRGB32) through paintRectRGB32, as FrameContainer does.
local function span(bb, x, y, w, c)
    if w <= 0 then return end
    if Blitbuffer.isColor8 and not Blitbuffer.isColor8(c) and bb.paintRectRGB32 then
        bb:paintRectRGB32(x, y, w, 1, c)
    else
        bb:paintRect(x, y, w, 1, c)
    end
end

--- Paint a circle `d` wide at (x, y): an outline `bw` thick in `color`,
--- filled with `fill` when given. Drawn one row at a time from pixel
--- centers, so every row reaches the outer edge and the outline is
--- continuous at any size, on any buffer and in night mode (stock
--- paintCircle leaves gaps in a thin ring).
local function paintRing(bb, x, y, d, bw, color, fill)
    local R = d / 2
    local Ri = math.max(0, R - bw)
    for j = 0, d - 1 do
        local dy = j + 0.5 - R
        local half = math.sqrt(math.max(0, R * R - dy * dy))
        local x0, x1 = math.floor(R - half + 0.5), math.floor(R + half + 0.5)
        if math.abs(dy) < Ri then
            local inner = math.sqrt(Ri * Ri - dy * dy)
            local i0, i1 = math.floor(R - inner + 0.5), math.floor(R + inner + 0.5)
            span(bb, x + x0, y + j, i0 - x0, color)
            if fill then span(bb, x + i0, y + j, i1 - i0, fill) end
            span(bb, x + i1, y + j, x1 - i1, color)
        else
            span(bb, x + x0, y + j, x1 - x0, color)
        end
    end
end

--- A round frame (radius of half the size) is painted as a true circle: a
--- rounded rectangle that small leaves gaps in a thin outline.
function MiniIcon:paintTo(bb, x, y)
    if not (self.circle and bb.paintRect) then return FrameContainer.paintTo(self, bb, x, y) end
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local d = math.min(self.width, self.height)
    paintRing(bb, x + math.floor((self.width - d) / 2), y + math.floor((self.height - d) / 2), d,
        math.max(1, self.bordersize), self.color or Blitbuffer.COLOR_BLACK, self.background)
    self[1]:paintTo(bb, x + self.bordersize, y + self.bordersize)
end

function MiniIcon:setSymbol(symbol)
    if self[1][1] and self.symbol == symbol then return end
    if self[1][1] then self[1][1]:free() end
    self.symbol = symbol
    self[1][1] = ImageWidget:new{
        file = icon_dir .. symbol .. ".svg", is_icon = true,
        width = self.image_size, height = self.image_size,
    }
end

--- radius: corner radius of the frame (default 6 dp); half the size draws a
--- circle, as the minified player's play button.
return function(symbol, width, height, callback, framed, background, icon_size, radius)
    return MiniIcon:new{
        symbol = symbol, width = width, height = height, callback = callback,
        bordersize = framed and Size.border.thin or 0,
        radius = framed and (radius or Screen:scaleBySize(6)) or nil,
        -- floor(size / 2) of an odd size is still a circle.
        circle = framed and radius ~= nil and radius * 2 >= math.min(width, height) - 1 or nil,
        background = background, icon_size = icon_size,
    }
end
