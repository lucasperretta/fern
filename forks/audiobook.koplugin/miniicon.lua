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

function MiniIcon:setSymbol(symbol)
    if self[1][1] and self.symbol == symbol then return end
    if self[1][1] then self[1][1]:free() end
    self.symbol = symbol
    self[1][1] = ImageWidget:new{
        file = icon_dir .. symbol .. ".svg", is_icon = true,
        width = self.image_size, height = self.image_size,
    }
end

return function(symbol, width, height, callback, framed, background, icon_size)
    return MiniIcon:new{
        symbol = symbol, width = width, height = height, callback = callback,
        bordersize = framed and Size.border.thin or 0,
        radius = framed and Screen:scaleBySize(6) or nil,
        background = background, icon_size = icon_size,
    }
end
