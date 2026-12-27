-- Where a widget's marks sit inside its box. The status bar places its icons
-- and labels by them.
local BB = require("ffi/blitbuffer")

local Press = {}

-- Measure the marks made by the same widget that paints on screen.
-- Text can have bearings beyond its measured advance or line height.
function Press.inkBounds(widget, threshold, margin)
    local size = widget:getSize()
    local w, h = size.w, size.h
    if w == 0 or h == 0 then return { left = 0, right = w, top = 0, bottom = h } end
    margin = margin or 0
    threshold = threshold or 160
    local bb = BB.new(w + 2 * margin, h + 2 * margin, BB.TYPE_BB8)
    bb:fill(BB.COLOR_WHITE)
    widget:paintTo(bb, margin, margin)
    local left, right, top, bottom = w + margin, -margin, h + margin, -margin
    for y = -margin, h + margin - 1 do
        for x = -margin, w + margin - 1 do
            if bb:getPixel(x + margin, y + margin).a < threshold then
                left, right = math.min(left, x), math.max(right, x + 1)
                top, bottom = math.min(top, y), math.max(bottom, y + 1)
            end
        end
    end
    bb:free()
    if left >= right then left, right, top, bottom = 0, w, 0, h end
    return { left = left, right = right, top = top, bottom = bottom }
end

return Press
