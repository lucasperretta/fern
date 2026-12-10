-- run-host: {patches} {stock}
-- LuaJIT <test> <patches directory> <KOReader directory>
-- Home's bottom panel and the theme: with "Color the top and bottom bars" on,
-- the panel paints on the palette color with the palette's divider, its text
-- buttons take that color instead of a white box, and switching the option
-- off or on shows on the next paint. Painted with KOReader's own Lua blitter.
local patches, stock = assert(arg[1]), assert(arg[2])
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
package.path = stock .. "/?.lua;" .. package.path
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")

-- ── Environment ─────────────────────────────────────────────────────────
local screen = { night_mode = false, color = true,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end }
function screen:isColorEnabled() return self.color end
package.loaded.device = { screen = screen }
local settings = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    saveSetting = function(_, key, value) settings[key] = value end,
    delSetting = function(_, key) settings[key] = nil end,
    isTrue = function(_, key) return settings[key] == true end,
}
package.loaded.gettext = function(text) return text end

local base = {}
function base:extend(o) self.__index = self; return setmetatable(o or {}, self) end
function base:new(o) local w = self:extend(o); if w.init then w:init() end; return w end
function base:free() end
-- Containers paint their children where they are, a right-aligned one at the
-- right edge; enough to see the background.
function base:paintTo(bb, x, y)
    for _, child in ipairs(self) do
        local w = child.dimen and child.dimen.w
        child:paintTo(bb, child.overlap_align == "right" and w and x + self.dimen.w - w or x, y)
    end
end
local Geom = {}
function Geom:new(o)
    function o:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
    return o
end
package.loaded["ui/geometry"] = Geom
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
package.loaded["ui/uimanager"] = { setDirty = function() end }
for _, name in ipairs{ "container/bottomcontainer", "container/centercontainer", "horizontalgroup",
        "horizontalspan", "iconwidget", "overlapgroup", "textwidget" } do
    package.loaded["ui/widget/" .. name] = base:extend{}
end
-- A stock-like Button: its frame paints its background (white by default),
-- then the label as a small black block.
local Button = base:extend{}
function Button:init() self.frame = { background = BB.COLOR_WHITE } end
function Button:paintTo(bb, x, y)
    local c = self.frame.background
    if BB.isColor8(c) then bb:paintRect(x, y, self.width, self.height, c)
    else bb:paintRectRGB32(x, y, self.width, self.height, c) end
    bb:paintRect(x + 10, y + 10, 8, 8, BB.COLOR_BLACK)
end
package.loaded["ui/widget/button"] = Button

-- ── Checks ──────────────────────────────────────────────────────────────
local Theme = dofile(patches .. "KoboTheme.lua")
local Panel = dofile(patches .. "kobo-bottom-panel.lua")
local W, H = 1264, 86
local canvas = BB.new(W, H, BB.TYPE_BBRGB32)
local function at(x, y)
    local c = canvas:getPixel(x, y):getColorRGB32()
    return ("%02x%02x%02x"):format(c.r, c.g, c.b)
end
local function hex(c) return ("%02x%02x%02x"):format(c[1], c[2], c[3]) end

local function paint(selecting)
    local content = {}
    local chooser = { { content }, ui = { selected_files = selecting and { book = true } or nil },
        page = 1, page_num = 1, inner_dimen = Geom:new{ x = 0, y = 0, w = W, h = 1680 } }
    assert(Panel.attach(chooser, { at_home = true, height = H, width = W,
        button = function() return base:new{} end, icon = function(name) return name end }))
    canvas:fill(BB.Color8(0x40))
    chooser._kobo_bottom_panel[1]:paintTo(canvas, 0, 0)
end
-- A blank point of the panel, its divider, and the inside of the left text button (Cancel).
local blank, divider, button = { 600, 60 }, { 600, 0 }, { 40, 60 }

paint(true)
assert(at(blank[1], blank[2]) == "ffffff", "bars off: white panel")
assert(at(divider[1], divider[2]) == "aaaaaa", "bars off: gray divider, got " .. at(divider[1], divider[2]))
assert(at(button[1], button[2]) == "ffffff", "bars off: the text button stays white")

Theme.set("palette", "rose")
Theme.set("bars", true)
local r = Theme.resolved()
local bar, line = hex(Theme.display(r.bar)), hex(Theme.display(r.bar_line))
paint(true)
assert(at(blank[1], blank[2]) == bar, "colored bars: the panel is on the tint, got " .. at(blank[1], blank[2]))
assert(at(divider[1], divider[2]) == line, "colored bars: the divider is the palette line")
assert(at(button[1], button[2]) == bar, "colored bars: the text button shows the tint, not a white box")
paint(false)
assert(at(blank[1], blank[2]) == bar, "colored bars, browsing: the panel is on the tint")

-- Grayscale rendering: the tint's gray.
screen.color = false
paint(true)
local gray = ("%02x"):format(Theme.luma(r.bar)):rep(3)
assert(at(blank[1], blank[2]) == gray and at(button[1], button[2]) == gray, "grayscale: the tint's gray")
screen.color = true

-- Switching the option off shows on the next paint.
Theme.set("bars", false)
paint(true)
assert(at(blank[1], blank[2]) == "ffffff" and at(button[1], button[2]) == "ffffff", "bars off again: white")

canvas:free()
print("PASS kobo-bottom-panel-theme: Home bottom panel on the palette color (divider, text buttons, grayscale, live)")
