-- run-host:
-- covers: patches/KoboTheme.lua patches/kobo-bottom-panel.lua
-- covers: patches/FernWindow.lua icons/lucide-fine/check.svg
-- tier: everyday
-- The Home footer paints over the same art as the cover grid, and falls back to the palette's bar color or white:
-- its text buttons, divider, page count and controls, and the Sync badge that restores what is
-- behind it. Drawn with KOReader's own blitter and widgets.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local color = true
local k = T.koreader()
local widgets = T.use("widgets")
widgets.TextWidget.use_xtext = true -- the footer sets the count's words on one baseline with stock's text shaping
local check, screen = T.check, k.screen
screen.isColorEnabled = function() return color end
local BB, Geom = require("ffi/blitbuffer"), require("ui/geometry")
local Theme, Panel = T.patch("KoboTheme"), T.patch("kobo-bottom-panel")
local W, H = 1264, 86
local canvas = BB.new(W, H, BB.TYPE_BBRGB32)
local function at(x, y, bb)
    local c = (bb or canvas):getPixel(x, y):getColorRGB32()
    return ("%02x%02x%02x"):format(c.r, c.g, c.b)
end
local function hex(c) return ("%02x%02x%02x"):format(c[1], c[2], c[3]) end

-- Supply a mask for the check. The real tint and buffer inversion still apply.
function widgets.IconWidget:_render()
    check(self.file:match("/lucide%-fine/check.svg$") and self.width == 38, "the shelf lists' check")
    self._bb = BB.new(self.width, self.height, BB.TYPE_BB8)
    self._bb:fill(BB.COLOR_WHITE)
    self._bb:paintRect(10, 10, 18, 18, BB.COLOR_BLACK)
end

-- An icon button of the size Home gives it, which paints nothing.
local Control = widgets.class{ target = 0 }
function Control:getSize() return Geom:new{ w = self.target, h = H } end
function Control:paintTo() end

local function paint(selecting, folder)
    local content = {}
    local chooser = { { content }, ui = { selected_files = selecting and { book = true } or nil },
        page = 1, page_num = 1, inner_dimen = Geom:new{ x = 0, y = 0, w = W, h = 1680 } }
    check(Panel.attach(chooser, { at_home = not folder, browser = true, height = H, width = W,
        button = function() return Control:new{} end, icon = function(name) return name end }), "the footer attaches")
    canvas:fill(BB.Color8(0x40))
    chooser._kobo_bottom_panel[1]:paintTo(canvas, 0, 0)
    return chooser
end
-- A blank point of the panel, its divider, and the inside of the left text button (Cancel).
local blank, divider, button = { 600, 60 }, { 600, 0 }, { 40, 60 }

-- The black pixels in the left text button (Cancel): its label, as "left,top-right,bottom".
local function label()
    local left, top, right, bottom = W, H, -1, -1
    for y = 0, H - 1 do
        for x = 0, 291 do
            if at(x, y) == "000000" then
                left, top = math.min(left, x), math.min(top, y)
                right, bottom = math.max(right, x), math.max(bottom, y)
            end
        end
    end
    return ("%d,%d-%d,%d"):format(left, top, right, bottom)
end
-- Stock's button is 292 px wide and as tall as the footer, and centers its label: a 108 px word starts at
-- (292 - 108) / 2.
local LABEL = "92,30-199,52"

Theme.set("bars", false)
paint(true)
check(at(blank[1], blank[2]) == "ffffff", "bars off: white panel")
check(at(divider[1], divider[2]) == "ffffff", "plain Home has no divider")
check(at(button[1], button[2]) == "ffffff", "bars off: the text button stays white")

Theme.set("palette", "rose")
Theme.set("bars", true)
local r = Theme.resolved()
local bar, line = hex(Theme.display(r.bar)), hex(Theme.display(r.bar_line))
-- Rose is #f6dbe1; Strong, the default intensity, takes it 1.5 times as far from white.
check(bar == "f2c9d2" and line == "dfacb8", "Rose at Strong: the bar and its divider, got " .. bar .. " and " .. line)
paint(true)
check(at(blank[1], blank[2]) == bar, "colored bars: the panel is on the tint, got " .. at(blank[1], blank[2]))
check(at(divider[1], divider[2]) == bar, "tinted Home has no divider")
check(at(button[1], button[2]) == bar, "colored bars: the text button shows the tint, not a white box")
paint(false)
check(at(blank[1], blank[2]) == bar, "colored bars, browsing: the panel is on the tint")

-- A different color at each edge exposes a solid box over the art.
local strips = 0
package.loaded.kobo_home_background = {paintStrip = function(bb, x, y, w, h, bottom)
    strips = strips + 1
    check(bottom and x==0 and y==0 and w==W and h==H, "the art is asked for the whole footer")
    bb:paintRect(0, 0, W, H, BB.Color8(0x77))
    bb:paintRect(0, 0, W, 1, BB.Color8(0x88))
    return true
end}
local chooser = paint(true)
check(at(0,0)=="888888" and at(W-1,0)=="888888" and at(0,H-1)=="777777", "the art shows from edge to edge")
check(at(40,60)=="777777" and strips==1, "the text button is on the art, painted once")
T.eq(label(), LABEL, "Cancel's label is centered in its button, over the art")
local actions = chooser._kobo_bottom_panel[1][3][1]
local sent = 0
function chooser.ui:onShowPlusMenu() sent = sent + 1 end
actions.callback()
T.eq(sent, 1, "Actions still opens Selection actions once")
check(actions.dimen.w == 292 and actions.dimen.h == H, "Actions keeps its whole tap area")
local action_x = W - 292 + math.floor((292 - actions.label_widget:getSize().w) / 2)
T.eq(at(action_x + 10, H/2), hex(Theme.display(Theme.primaryFill())), "Actions uses the palette")
T.eq(at(action_x, 4), "777777", "the art shows at the rounded corner")
T.eq(at(action_x + 40, 4), hex(Theme.display(Theme.primaryFill())), "the top edge beside the corner")
local cancel = chooser._kobo_bottom_panel[1][1][1].frame
chooser._library_background = {x=0, image=true, copy=function(_, bb, x, y, w, h)
    check(x==0 and y==0 and w==292 and h==H, "the pressed button asks for the art behind it")
    bb:paintRect(x,y,w,h,BB.Color8(0x77))
    return true
end}
-- Stock's own mark on a tap, where 2-fern-consistency-press.lua was taken out.
cancel.invert=true
cancel:paintTo(canvas,0,0)
check(at(40,60)=="888888", "a press inverts the art")
cancel.invert=false
cancel:paintTo(canvas,0,0)
check(at(40,60)=="777777" and strips==1, "and gives back only the button area")
paint(false)
check(at(W-1,H-1)=="777777" and strips==2, "browsing draws the art too")
paint(false, true)
check(at(600,0)==line and at(600,60)==bar and strips==2, "folders keep their own bar")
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
        return Control:new{
            icon = name, callback = callback, target = width, glyph = glyph,
            setIcon = function(self, icon) self.icon = icon end,
        }
    end,
}
local draw_sync = true
local makeButton = options.button
function options.button(name, callback, width, glyph)
    local control = makeButton(name, callback, width, glyph)
    if name == "refresh-cw" then
        control.width, control.padding_left, control.padding_top = glyph, 30, 29
        control.dimen = { w = width, h = options.height }
        control.image = Control:new{}
        function control.image:paintTo(bb, x, y)
            if draw_sync then bb:paintRect(x, y + 8, glyph, 1, BB.COLOR_BLACK) end
        end
        function control:paintTo(bb, x, y)
            self.image:paintTo(bb, x + self.padding_left, y + self.padding_top)
        end
    end
    return control
end
function widgets.IconWidget:paintTo(bb, x, y)
    check(self.alpha and self.width == 39 and self.height == 39, "the badge is a 39 px icon")
    check(x == 1160 and y == 18, "Sync badge keeps its position")
    bb:paintRect(x + 19, y + 21, 1, 1, BB.COLOR_BLACK)
end
check(Panel.attach(home, options), "Home's footer attaches")
local footer = home._kobo_bottom_panel[1]
local left, middle, right = footer[1], footer[2][1], footer[3]
local function checkIcons(group, x, expected)
    local index = 0
    for _, item in ipairs(group) do
        if item.target then
            index = index + 1
            local name, center = unpack(expected[index])
            check(item.icon == name and item.glyph == 59 and item.target == 120, "the control, its glyph and its target")
            check(x + item.target / 2 == center, "the control's center")
        end
        x = x + (item.target or item.width)
    end
    check(index == #expected, "number of controls")
end
checkIcons(left, 0, {{ "fern-up", 110 }, { "more", 244 }})
local right_width = 0
for _, item in ipairs(right) do right_width = right_width + (item.target or item.width) end
checkIcons(right, W - right_width, {{ "arrow-down-wide-narrow", 886 }, { "cloud", 1020 }, { "refresh-cw", 1154 }})
local parts = middle.label_widget
check(parts[1].text == "1" and parts[1].face.orig_size == 17 and parts[1].bold, "the page is 17 px and bold")
check(parts[2].width == 12 and parts[4].width == 12, "the gaps around of are 12 px")
check(parts[3].text == "of" and parts[3].face.orig_size == 14 and parts[3].forced_baseline == parts[1]:getBaseline(), "of is 14 px on the page's baseline")
check(parts[5].text == "18" and parts[5].face.orig_size == 17, "the page count is 17 px")
left[2].callback()
middle.callback()
right[1].callback()
right[3].callback()
check(calls.up and calls.sort and calls.page == "page" and not cloud_visible, "Up, Sort, the page count and Cloud do their work")
check(Panel.attach(home, options) and right[3].icon == "cloud-off" and right[3].glyph == 59, "Cloud off changes the glyph")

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
    -- background: the color in the middle of the badge's circle.
    { name = "pattern", background = "a7a7a7" },
    { name = "palette", tint = true, background = "f2c9d2" },
    { name = "Night mode", tint = true, night = true, background = "c9f2e9" }, -- inverts to the same hue
} do
    Theme.set("bars", variant.tint or false)
    screen.night_mode = variant.night or false
    canvas:setInverse(variant.night and 1 or 0)
    syncPaint("ready", false)
    local behind = canvas:copy()
    T.eq(at(1179, 37, behind), variant.background, variant.name .. ": the color behind Sync")
    syncPaint("ready", true)
    local normal = canvas:copy()
    for _, state in ipairs{ "ready", "unreachable", "refreshing", "login", "error", "ready" } do
        syncPaint(state, true)
        local marked = state == "login" or state == "error"
        check(sync.warning == marked, state)
        -- The badge shows what is behind Sync in a circle, and its mark; the rest of Sync is as without a badge.
        local wrong
        for y = 17, 57 do
            for x = 1140, 1199 do
                local expected = normal
                if marked and (x - 1179)^2 + (y - 37)^2 <= 20^2 then expected = behind end
                local want = marked and x == 1179 and y == 39 and "000000" or at(x, y, expected)
                if not wrong and at(x, y) ~= want then wrong = ("%s at (%d, %d), not %s"):format(at(x, y), x, y, want) end
            end
        end
        check(not wrong, ("%s, %s: Sync badge pixels differ: %s"):format(variant.name, state, tostring(wrong)))
    end
    behind:free()
    normal:free()
end
screen.night_mode = false
canvas:setInverse(0)
Theme.set("bars", true)

-- Grayscale rendering: the tint's gray.
color = false
paint(true)
local gray = ("%02x"):format(Theme.luma(r.bar)):rep(3)
check(at(blank[1], blank[2]) == gray and at(button[1], button[2]) == gray, "grayscale: the tint's gray")
T.eq(gray, "d6d6d6", "grayscale: Rose at Strong as a gray")
color = true

-- Switching the option off shows on the next paint.
Theme.set("bars", false)
paint(true)
check(at(blank[1], blank[2]) == "ffffff" and at(button[1], button[2]) == "ffffff", "bars off again: white")

-- Vary the art under the button, including the extremes. Its two
-- colors must be independent of every pixel underneath it.
for _, night in ipairs{ false, true } do
    screen.night_mode = night
    canvas:setInverse(night and 1 or 0)
    for _, shade in ipairs{0, 18, 127, 201, 255} do
        package.loaded.kobo_home_background = { paintStrip = function(bb, x, y, w, h)
            bb:paintRect(x, y, w, h, BB.Color8(shade))
            return true
        end }
        paint(true)
        canvas:setInverse(0)
        local fill = Theme.display(Theme.primaryFill())
        if night then fill = { 255-fill[1], 255-fill[2], 255-fill[3] } end
        T.eq(at(action_x+10,H/2), hex(fill), "Actions fill")
        T.eq(at(action_x+49,H/2), night and "000000" or "ffffff", "Actions check")
        T.eq(at(action_x+88,H/2), night and "000000" or "ffffff", "Actions label")
        canvas:setInverse(night and 1 or 0)
    end
end
canvas:free()
T.finish()
