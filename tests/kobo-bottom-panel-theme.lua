-- run-host: {patches} {stock}
-- LuaJIT <test> <patches directory> <KOReader directory>
-- The Home footer paints over the same art as the cover grid, falling back
-- to the theme or white. Use KOReader's own Lua blitter.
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
local Text = package.loaded["ui/widget/textwidget"]
Text.use_xtext = true
function Text:getSize()
    return { w = #self.text * self.face.size, h = self.forced_height or self.face.size }
end
function Text:getBaseline() return self.face.size - 2 end
local Group = package.loaded["ui/widget/horizontalgroup"]
function Group:getSize()
    local w, h = 0, 0
    for _, child in ipairs(self) do
        local size = child.getSize and child:getSize() or { w = child.width, h = 0 }
        w, h = w + size.w, math.max(h, size.h)
    end
    return { w = w, h = h }
end
-- A stock-like Button: its frame paints its background (white by default),
-- then the label as a small black block.
local Button = base:extend{}
function Button:init()
    self.frame = { background = BB.COLOR_WHITE, dimen = {w=self.width, h=self.height} }
    self.label_container = { dimen = self.frame.dimen, Text:new{} }
    function self.frame:paintTo(bb, x, y)
        local c = self.background
        if c then bb:paintRect(x, y, self.dimen.w, self.dimen.h, c) end
        bb:paintRect(x + 10, y + 10, 8, 8, BB.COLOR_BLACK)
        if self.invert then bb:invertRect(x, y, self.dimen.w, self.dimen.h) end
    end
end
function Button:paintTo(bb, x, y) self.frame:paintTo(bb, x, y) end
package.loaded["ui/widget/button"] = Button

-- ── Checks ──────────────────────────────────────────────────────────────
local Theme = dofile(patches .. "KoboTheme.lua")
local Panel = dofile(patches .. "kobo-bottom-panel.lua")
local W, H = 1264, 86
local canvas = BB.new(W, H, BB.TYPE_BBRGB32)
local function at(x, y, bb)
    local c = (bb or canvas):getPixel(x, y):getColorRGB32()
    return ("%02x%02x%02x"):format(c.r, c.g, c.b)
end
local function hex(c) return ("%02x%02x%02x"):format(c[1], c[2], c[3]) end

local function paint(selecting, folder)
    local content = {}
    local chooser = { { content }, ui = { selected_files = selecting and { book = true } or nil },
        page = 1, page_num = 1, inner_dimen = Geom:new{ x = 0, y = 0, w = W, h = 1680 } }
    assert(Panel.attach(chooser, { at_home = not folder, browser = true, height = H, width = W,
        button = function() return base:new{} end, icon = function(name) return name end }))
    canvas:fill(BB.Color8(0x40))
    chooser._kobo_bottom_panel[1]:paintTo(canvas, 0, 0)
    return chooser
end
-- A blank point of the panel, its divider, and the inside of the left text button (Cancel).
local blank, divider, button = { 600, 60 }, { 600, 0 }, { 40, 60 }

paint(true)
assert(at(blank[1], blank[2]) == "ffffff", "bars off: white panel")
assert(at(divider[1], divider[2]) == "ffffff", "plain Home has no divider")
assert(at(button[1], button[2]) == "ffffff", "bars off: the text button stays white")

Theme.set("palette", "rose")
Theme.set("bars", true)
local r = Theme.resolved()
local bar, line = hex(Theme.display(r.bar)), hex(Theme.display(r.bar_line))
paint(true)
assert(at(blank[1], blank[2]) == bar, "colored bars: the panel is on the tint, got " .. at(blank[1], blank[2]))
assert(at(divider[1], divider[2]) == bar, "tinted Home has no divider")
assert(at(button[1], button[2]) == bar, "colored bars: the text button shows the tint, not a white box")
paint(false)
assert(at(blank[1], blank[2]) == bar, "colored bars, browsing: the panel is on the tint")

-- A different color at each edge exposes a solid box over the art.
local strips = 0
package.loaded.kobo_home_background = {paintStrip = function(bb, x, y, w, h, bottom)
    strips = strips + 1
    assert(bottom and x==0 and y==0 and w==W and h==H)
    bb:paintRect(0, 0, W, H, BB.Color8(0x77))
    bb:paintRect(0, 0, W, 1, BB.Color8(0x88))
    return true
end}
local chooser = paint(true)
assert(at(0,0)=="888888" and at(W-1,0)=="888888" and at(0,H-1)=="777777")
assert(at(40,60)=="777777" and at(10,10)=="000000" and strips==1)
local cancel = chooser._kobo_bottom_panel[1][1][1].frame
chooser._library_background = {x=0, image=true, copy=function(_, bb, x, y, w, h)
    assert(x==0 and y==0 and w==292 and h==H)
    bb:paintRect(x,y,w,h,BB.Color8(0x77))
    return true
end}
cancel.invert=true
cancel:paintTo(canvas,0,0)
assert(at(40,60)=="888888")
cancel.invert=false
cancel:paintTo(canvas,0,0)
assert(at(40,60)=="777777" and strips==1, "press feedback restores only the button area")
paint(false)
assert(at(W-1,H-1)=="777777" and strips==2)
paint(false, true)
assert(at(600,0)==line and at(600,60)==bar and strips==2, "folders keep their own bar")
package.loaded.kobo_home_background = {paintStrip = function() return false end}

-- The five glyphs move to the approved centers and retain wide targets.
-- The native page input and the Cloud toggle stay bound to their controls.
local calls, cloud_visible, status = {}, true, "ready"
local controller = {
    catalogStatus = function() return status end,
    serverBooksVisible = function() return cloud_visible end,
    toggleServerBooks = function() cloud_visible = not cloud_visible end,
    showSortMenu = function() calls.sort = true end,
}
local home = {
    { {} }, ui = {}, page = 1, page_num = 18, _storyteller_home = controller,
    inner_dimen = Geom:new{ x = 0, y = 0, w = W, h = 1680 },
    onFolderUp = function() calls.up = true end,
    page_info_text = {
        hold_input = "page",
        onInput = function(_, input) calls.page = input end,
    },
}
local options = {
    at_home = true, browser = true, height = 117, width = W,
    icon = function(name) return name end,
    button = function(name, callback, width, glyph)
        return base:new{
            icon = name, callback = callback, target = width, glyph = glyph,
            setIcon = function(self, icon) self.icon = icon end,
        }
    end,
}
local Press = dofile(patches .. "KoboPressFeedback.lua")
Press.zone = "library"
local pressed, draw_sync = false, true
local makeButton = options.button
function options.button(name, callback, width, glyph)
    local control = makeButton(name, callback, width, glyph)
    if name == "refresh-cw" then
        control.width, control.padding_left, control.padding_top = glyph, 30, 29
        control.dimen = { w = width, h = options.height }
        control.image = base:new{}
        function control.image:paintTo(bb, x, y)
            if draw_sync then bb:paintRect(x, y + 8, glyph, 1, BB.COLOR_BLACK) end
        end
        function control:paintTo(bb, x, y)
            self.image:paintTo(bb, x + self.padding_left, y + self.padding_top)
            if pressed then Press.paint(bb, x, y, self.dimen.w, self.dimen.h) end
        end
    end
    return control
end
local Icon = package.loaded["ui/widget/iconwidget"]
function Icon:paintTo(bb, x, y)
    assert(self.alpha and self.width == 39 and self.height == 39)
    assert(x == 1160 and y == 18, "Sync badge keeps its position")
    bb:paintRect(x + 19, y + 21, 1, 1, BB.COLOR_BLACK)
end
assert(Panel.attach(home, options))
local footer = home._kobo_bottom_panel[1]
local left, middle, right = footer[1], footer[2][1], footer[3]
local function checkIcons(group, x, expected)
    local index = 0
    for _, item in ipairs(group) do
        if item.target then
            index = index + 1
            local name, center = unpack(expected[index])
            assert(item.icon == name and item.glyph == 59 and item.target == 120)
            assert(x + item.target / 2 == center)
        end
        x = x + (item.target or item.width)
    end
    assert(index == #expected)
end
checkIcons(left, 0, {{ "fern-up", 110 }, { "more", 244 }})
local right_width = 0
for _, item in ipairs(right) do right_width = right_width + (item.target or item.width) end
checkIcons(right, W - right_width, {{ "arrow-down-wide-narrow", 886 }, { "cloud", 1020 }, { "refresh-cw", 1154 }})
local parts = middle.label_widget
assert(parts[1].text == "1" and parts[1].face.size == 17 and parts[1].bold)
assert(parts[2].width == 12 and parts[4].width == 12)
assert(parts[3].text == "of" and parts[3].face.size == 14 and parts[3].forced_baseline == parts[1]:getBaseline())
assert(parts[5].text == "18" and parts[5].face.size == 17)
left[2].callback()
middle.callback()
right[1].callback()
right[3].callback()
assert(calls.up and calls.sort and calls.page == "page" and not cloud_visible)
assert(Panel.attach(home, options) and right[3].icon == "cloud-off" and right[3].glyph == 59)

-- Compare the area behind the warning with the same paint with no Sync strokes.
local sync = right[5]
local function syncPaint(state, glyph)
    status, draw_sync = state, glyph
    controller.catalog_changed()
    if not Theme.paintBar(canvas, 1094, 0, 120, H) then
        for y = 0, H - 1 do
            canvas:paintRect(1094, y, 120, 1, BB.ColorRGB32(140 + y, 149, 205 - y, 0xff))
            canvas:paintRect(1175, y, 39, 1, BB.ColorRGB32(154, 130 + y, 201, 0xff))
        end
    end
    sync:paintTo(canvas, 1094, 0)
end
for _, variant in ipairs{
    { name = "pattern" },
    { name = "palette", tint = true },
    { name = "pressed pattern", press = true },
    { name = "press", tint = true, press = true },
    { name = "Night mode", tint = true, press = true, night = true },
} do
    Theme.set("bars", variant.tint or false)
    pressed, screen.night_mode = variant.press, variant.night or false
    canvas:setInverse(variant.night and 1 or 0)
    syncPaint("ready", false)
    local behind = canvas:copy()
    syncPaint("ready", true)
    local normal = canvas:copy()
    for _, state in ipairs{ "ready", "unreachable", "refreshing", "login", "error", "ready" } do
        syncPaint(state, true)
        local marked = state == "login" or state == "error"
        assert(sync.warning == marked, state)
        for y = 17, 57 do
            for x = 1140, 1199 do
                local expected = normal
                if marked and (x - 1179)^2 + (y - 37)^2 <= 20^2 then expected = behind end
                local color = marked and x == 1179 and y == 39 and "000000" or at(x, y, expected)
                assert(at(x, y) == color,
                    ("%s, %s at (%d, %d): Sync badge pixels differ"):format(variant.name, state, x, y))
            end
        end
    end
    behind:free()
    normal:free()
end
pressed, screen.night_mode = false, false
canvas:setInverse(0)
Theme.set("bars", true)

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
print("PASS kobo-bottom-panel-theme: Home footer art, press feedback, theme, grayscale and folders")
