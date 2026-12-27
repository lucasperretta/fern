-- The player paints this directly so page buttons keep reaching it. Its
-- two-second timer, refresh policy and inline bottom player level stay there.
local BB = require("ffi/blitbuffer")
local Center = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local Frame = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Group = require("ui/widget/horizontalgroup")
local Gap = require("ui/widget/horizontalspan")
local Image = require("ui/widget/imagewidget")
local Text = require("ui/widget/textwidget")
local Screen = require("device").screen
local icon_dir = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "icons/lucide-fine/"

local W = package.loaded.fern_window
if not W then
    local ok, window = pcall(function()
        return dofile(require("datastorage"):getDataDir() .. "/patches/FernWindow.lua")
    end)
    if ok then W = window end
end
local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback

-- The plugin can also run without Fern's patches.
local function measurements()
    if W then return W.metrics("volume") end
    local function s(n) return Screen:scaleBySize(n) end
    return { width = s(160), pillHeight = s(60), radius = s(30), edge = s(2),
        pillLeft = s(16), inset = s(20), icon = s(36), pillGap = s(14), title = s(28) }
end

local VolumeIndicator = {}
local function level(pct)
    return math.max(0, math.min(100, math.floor((tonumber(pct) or 0) + 0.5)))
end

function VolumeIndicator.symbol(pct)
    pct = level(pct)
    if pct == 0 then return "volume_mute" end
    if pct <= 50 then return "volume_down" end
    return "volume_up"
end

function VolumeIndicator.label(pct)
    return level(pct) .. "%"
end

local Indicator = {}
Indicator.__index = Indicator

function VolumeIndicator:new(pct)
    local m = measurements()
    local face = Font:getFace("tfont", math.floor(m.title * 100 / Screen:scaleBySize(100) + 0.5))
    local text = Text:new{ text = "100%", face = face, bold = true }
    -- Reserve the widest value. A smaller number must never expose old ink.
    local fixed = m.edge * 2 + m.pillLeft + m.icon + m.pillGap + m.inset
    local w = math.max(m.width, fixed + text:getSize().w)
    local h = m.pillHeight
    local inner_h = h - 2 * m.edge
    local o = setmetatable({ text = text, icon_size = m.icon, size = Geom:new{ w = w, h = h } }, Indicator)
    o.icon_box = Center:new{ dimen = Geom:new{ w = m.icon, h = inner_h } }
    o:setLevel(pct)
    o.frame = Frame:new{
        width = w, height = h, padding = 0, padding_left = m.pillLeft, padding_right = m.inset,
        allow_mirroring = false, bordersize = m.edge, radius = m.radius, background = BB.COLOR_WHITE,
        Group:new{ allow_mirroring = false, o.icon_box, Gap:new{ width = m.pillGap },
            Center:new{ dimen = Geom:new{ w = w - fixed, h = inner_h }, text } },
    }
    return o
end

function Indicator:getSize()
    return self.size
end

function Indicator:setLevel(pct)
    pct = level(pct)
    if pct == self.pct then return false end
    local file = icon_dir .. VolumeIndicator.symbol(pct) .. ".svg"
    if file ~= self.file then
        if self.icon then self.icon:free() end
        self.file, self.tint = file, nil
        self.icon = Image:new{ file = file, is_icon = true, width = self.icon_size, height = self.icon_size }
        self.icon_box[1] = self.icon
    end
    self.pct = pct
    self.text:setText(VolumeIndicator.label(pct))
    return true
end

function Indicator:paintTo(bb, x, y)
    if W and Theme then
        local c, rgb = W.colors(), bb:getType() == BB.TYPE_BBRGB32
        self.frame.background = Theme.color(c.paper, rgb)
        self.frame.color = Theme.color(c.ink, rgb)
        self.text.fgcolor = self.frame.color
        if c.accent ~= self.tint then
            local icon = Theme.tintedIcon(self.file, self.icon_size, c.accent)
            self.icon:free()
            self.icon, self.icon_box[1], self.tint = icon, icon, c.accent
        end
    end
    self.frame:paintTo(bb, x, y)
end

function Indicator:free()
    if self.frame then self.frame:free() end
    self.frame = nil
end

return VolumeIndicator
