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

--- A round frame (radius of half the size) is painted as a true circle: a
--- rounded rectangle that small leaves gaps in a thin outline.
function MiniIcon:paintTo(bb, x, y)
    if not (self.circle and bb.paintCircle) then return FrameContainer.paintTo(self, bb, x, y) end
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local r = math.floor((math.min(self.width, self.height) - 1) / 2)
    local cx, cy = x + math.floor(self.width / 2), y + math.floor(self.height / 2)
    if self.background then bb:paintCircle(cx, cy, r, self.background) end
    bb:paintCircle(cx, cy, r, self.color or Blitbuffer.COLOR_BLACK, math.max(1, self.bordersize))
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
--- circle, as the corner player's play button.
return function(symbol, width, height, callback, framed, background, icon_size, radius)
    return MiniIcon:new{
        symbol = symbol, width = width, height = height, callback = callback,
        bordersize = framed and Size.border.thin or 0,
        radius = framed and (radius or Screen:scaleBySize(6)) or nil,
        circle = framed and radius ~= nil and radius * 2 >= math.min(width, height) or nil,
        background = background, icon_size = icon_size,
    }
end
