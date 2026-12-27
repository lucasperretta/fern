-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- tier: everyday
-- The status bar's battery with an outlined number, at every level: the outline fully separates the digits from the
-- fill, so there is no fill inside a counter and no sliver of it between a digit and the end of the fill, while the
-- fill before, over and under the number stays.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ settings = { kobo_battery_contrast = "outline" } })
local bar = T.use("status-bar")
local BB = require("ffi/blitbuffer")
local Battery, Text = package.loaded.kobo_battery_icon, bar.widgets.TextWidget

-- Digits with a counter, as 0, 6, 8 and 9 have.
local solid = Text.paintTo
function Text:paintTo(target, x, y)
    solid(self, target, x, y)
    local size, block = self:getSize(), math.floor(self.face.size * 0.5)
    target:paintRect(x + 4, y + math.floor(size.h * 0.3) + 4, size.w - 8, block - 8, BB.COLOR_WHITE)
end

local H = 60
local mid, g = H / 2, Battery.geometry(H)
local mark = Battery:new{ height = H }
local bb = BB.new(mark.width, H, BB.TYPE_BBRGB32)
-- The mark is on the charger: green fill tells fill from ink.
bar.power.charging = true
local function greenish(x, y)
    local r, gr, b = bar.rgb(bb, x, y)
    return gr > r + 40 and gr > b + 40
end
-- The first pixel of an area, right and bottom edge excluded, with any trace of the fill, however pale.
local function tinged(x0, y0, x1, y1)
    for y = y0, y1 - 1 do
        for x = x0, x1 - 1 do
            local r, gr = bar.rgb(bb, x, y)
            if gr > r + 8 then return x .. "," .. y end
        end
    end
end
-- Where the fill ends at three levels, as x in the mark: 10 px of border and gap before 101 px of fill. The numbers
-- are written here because the cases below take the end of the fill from the module.
local FILL_END, ABOVE_NUMBER = { [12] = 22, [37] = 47, [90] = 101 }, 14
local sliver, strip
for percent = 1, 100 do
    local where = " at " .. percent .. "%"
    bar.power.level = percent
    mark:update(k.device.powerd)
    bb:fill(BB.COLOR_WHITE)
    mark:paintTo(bb, 0, 0)
    local box = mark.label_box
    eq(tinged(box.left, box.top, box.right, box.bottom), nil, "no fill inside the counters" .. where)
    -- The outline reaches 4 px past the ink; `gap` is the fill left beyond it.
    local fill_end = g.inset + Battery.fillWidth(g, percent / 100)
    if FILL_END[percent] then
        local painted
        for x = 0, mark.width - 1 do if greenish(x, ABOVE_NUMBER) then painted = x + 1 end end
        eq(painted, FILL_END[percent], "the painted fill ends there" .. where)
        eq(fill_end, FILL_END[percent], "and the module says so" .. where)
    end
    local gap = fill_end - (box.right + 4)
    if gap >= 2 and gap <= 4 then
        sliver = true
        eq(tinged(box.right, mid, fill_end + 2, mid + 1), nil, "a sliver of fill past the outline becomes paper" .. where)
    elseif gap >= 9 then
        strip = true
        check(greenish(fill_end - 3, mid), "a wide strip of fill past the outline stays" .. where)
    end
    check(greenish(g.inset + 2, mid), "the fill before the number stays" .. where)
    if fill_end >= box.right then
        check(greenish(box.left + 6, g.inset + 1) and greenish(box.left + 6, H - g.inset - 2),
            "the bands of fill over and under the number stay" .. where)
    end
end
check(sliver and strip, "both a sliver and a strip were met")
T.finish()
