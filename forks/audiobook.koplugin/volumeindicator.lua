--[[--
Volume indicator: a rounded capsule with a speaker icon, a fill bar and the
level ("vol 50%"). The bottom player displays the level inline.

It is not a window. The narration player owns one and paints it from its own
paintTo, so the page buttons still find the player in front (pagebuttons.lua)
and closing it is no window close. The player decides where it goes, when it
shows and when it hides (AudiobookPlayer:showVolumeIndicator).

Pure black on white with no grays of its own, so the fast monochrome e-ink
refresh draws it cleanly; the screen inverts it in night mode.

@module koplugin.audiobook.volumeindicator
--]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")
local Screen = require("device").screen

local _
do
    local ok, gettext = pcall(require, "audiobook_gettext")
    if not ok then ok, gettext = pcall(require, "gettext") end
    _ = ok and gettext or function(text) return text end
end

local icon_dir = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "icons/lucide-fine/"

local VolumeIndicator = {
    -- Sizes in dp, before scaleBySize.
    HEIGHT = 48,
    SIDE_PADDING = 16,
    ICON = 34,
    GAP = 12,
    TRACK_WIDTH = 132,
    TRACK_HEIGHT = 12,
    FONT_SIZE = 16,
}

--- The speaker icon for a level: crossed out when silent, one wave up to
--- half, two waves above.
function VolumeIndicator.symbol(pct)
    pct = tonumber(pct) or 0
    if pct <= 0 then return "volume_mute" end
    if pct <= 50 then return "volume_down" end
    return "volume_up"
end

--- The level as text, "vol 0%" to "vol 100%": the volume indicator readout.
function VolumeIndicator.label(pct)
    pct = math.floor((tonumber(pct) or 0) + 0.5)
    return _("vol") .. string.format(" %d%%", math.max(0, math.min(100, pct)))
end

--- Width of the fill for `pct` on a track `w` wide and `h` high. A level
--- above zero shows at least a round dot, never a sliver.
function VolumeIndicator.fillWidth(pct, w, h)
    pct = math.max(0, math.min(100, tonumber(pct) or 0))
    if pct <= 0 then return 0 end
    return math.min(w, math.max(h, math.floor(w * pct / 100 + 0.5)))
end

-- The fill bar: an outlined rounded track filled from the left. Its outline
-- is thicker than the capsule's, so the empty bar at 0 % still reads after a
-- fast e-ink refresh.
local Track = Widget:extend{
    width = 0,
    height = 0,
    pct = 0,
}

function Track:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Track:paintTo(bb, x, y)
    local w, h = self.width, self.height
    self.dimen = Geom:new{ x = x, y = y, w = w, h = h }
    local r = math.floor(h / 2)
    bb:paintRoundedRect(x, y, w, h, Blitbuffer.COLOR_WHITE, r)
    local fill = VolumeIndicator.fillWidth(self.pct, w, h)
    if fill > 0 then
        bb:paintRoundedRect(x, y, fill, h, Blitbuffer.COLOR_BLACK, r)
    end
    bb:paintBorder(x, y, w, h, Size.border.thick, Blitbuffer.COLOR_BLACK, r)
end

local Indicator = {}
Indicator.__index = Indicator

function VolumeIndicator:new(pct)
    local o = setmetatable({}, Indicator)
    o:_build(pct or 0)
    return o
end

function Indicator:_build(pct)
    local s = function(v) return Screen:scaleBySize(v) end
    local V = VolumeIndicator
    local h = s(V.HEIGHT)
    -- The corner pill's thin outline: the capsule and the player read as
    -- one family.
    local border = Size.border.thin
    local face = Font:getFace("cfont", V.FONT_SIZE)
    -- The label box fits the widest label shown, so the capsule never
    -- changes size.
    local function widest(texts)
        local w = 0
        for _i, t in ipairs(texts) do
            local probe = TextWidget:new{ text = t, face = face, bold = true }
            w = math.max(w, probe:getSize().w)
            probe:free()
        end
        return w
    end
    local label_w = widest{ V.label(100), V.label(88) }
    -- "vol " is taken from the track, not added to the capsule: the capsule
    -- keeps the width it had with the bare "100%" and covers no more text.
    local bare_w = widest{ "100%", "88%" }
    local track_w = math.max(s(V.TRACK_HEIGHT) * 4, s(V.TRACK_WIDTH) - math.max(0, label_w - bare_w))
    self.pct = pct
    self.icon_size = s(V.ICON)
    self.icon = ImageWidget:new{
        file = icon_dir .. V.symbol(pct) .. ".svg", is_icon = true,
        width = self.icon_size, height = self.icon_size,
    }
    self.icon_box = CenterContainer:new{
        dimen = Geom:new{ w = self.icon_size, h = self.icon_size },
        self.icon,
    }
    self.track = Track:new{ width = track_w, height = s(V.TRACK_HEIGHT), pct = pct }
    self.text = TextWidget:new{ text = V.label(pct), face = face, bold = true }
    -- Right-aligned: the padding after the label matches the one before
    -- the icon, so the capsule stays balanced for every label.
    self.text_box = RightContainer:new{
        dimen = Geom:new{ w = label_w, h = self.icon_size },
        self.text,
    }
    local inner_w = self.icon_size + s(V.GAP) + self.track.width + s(V.GAP) + label_w
    local pad = s(V.SIDE_PADDING)
    self.frame = FrameContainer:new{
        width = inner_w + 2 * pad + 2 * border,
        height = h,
        padding = 0,
        bordersize = border,
        radius = math.floor(h / 2),
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = Geom:new{ w = inner_w + 2 * pad, h = h - 2 * border },
            HorizontalGroup:new{
                align = "center",
                allow_mirroring = false,
                self.icon_box,
                HorizontalSpan:new{ width = s(V.GAP) },
                self.track,
                HorizontalSpan:new{ width = s(V.GAP) },
                self.text_box,
            },
        },
    }
    self.size = Geom:new{ w = self.frame.width, h = h }
end

function Indicator:getSize()
    return self.size
end

--- Show another level; true when anything visible changed.
function Indicator:setLevel(pct)
    pct = math.max(0, math.min(100, tonumber(pct) or 0))
    if pct == self.pct then return false end
    local symbol = VolumeIndicator.symbol(pct)
    if symbol ~= VolumeIndicator.symbol(self.pct) then
        self.icon:free()
        self.icon = ImageWidget:new{
            file = icon_dir .. symbol .. ".svg", is_icon = true,
            width = self.icon_size, height = self.icon_size,
        }
        self.icon_box[1] = self.icon
    end
    self.pct = pct
    self.track.pct = pct
    self.text:setText(VolumeIndicator.label(pct))
    return true
end

function Indicator:paintTo(bb, x, y)
    self.frame:paintTo(bb, x, y)
end

function Indicator:free()
    if self.frame then self.frame:free() end
    self.frame = nil
end

return VolumeIndicator
