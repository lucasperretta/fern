local BB = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")

local Device = require("device")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")

-- Each consumer loads its own copy and names its zone (panel, sheet, popup,
-- status or library). The theme decides per zone between the palette tint and
-- the gray press ("Where colors apply").
local Press = { zone = nil }
-- Press tint: the palette tint (the gallery's sage 225,234,220 by default),
-- applied as a multiply so text and icons stay visible. Without color, or
-- where the tint does not apply, the press darkens by the intensity's amount
-- (10% at Medium, the luma of the sage tint).
-- We chose the tint as a trial on 2026-12-09; the previous shade was a 24% darken.
local tint_key, tint_color

local function colorTarget(bb)
    local screen = Device.screen
    return screen and screen.isColorEnabled and screen:isColorEnabled()
        and bb:getType() == BB.TYPE_BBRGB32
end

-- The multiply color when this zone's press is tinted on this target, and the
-- gray press opacity otherwise.
local function tintFor(bb)
    local tinted, tint, opacity = Theme.press(Press.zone)
    if not (tinted and colorTarget(bb)) then return nil, opacity end
    local key = tint[1] * 0x10000 + tint[2] * 0x100 + tint[3]
    if key ~= tint_key then
        tint_key, tint_color = key, BB.ColorRGB32(tint[1], tint[2], tint[3], 0xFF)
    end
    return tint_color, opacity
end

function Press.paint(bb, x, y, w, h)
    local tint, opacity = tintFor(bb)
    if tint then
        if bb:getInverse() == 1 then
            -- Night mode stores inverted pixels and would also invert the tint
            -- (a near-black multiply). Tint the day-space pixels instead: the
            -- inverse of the day press.
            bb:invertRect(x, y, w, h)
            bb:setInverse(0)
            bb:multiplyRectRGB(x, y, w, h, tint)
            bb:setInverse(1)
            bb:invertRect(x, y, w, h)
        else
            bb:multiplyRectRGB(x, y, w, h, tint)
        end
    else
        -- In night mode the blend's black is inverted with the buffer: the
        -- tint lightens the stored pixels, which is the inverse of the day press.
        bb:darkenRect(x, y, w, h, opacity)
    end
end

-- Offsets, in a square 2r wide, of the pixels a rounded rectangle of radius
-- r leaves untouched: the same corners blitbuffer rounds for the control.
local outside_corner = {}
local function outsideCorner(r)
    local list = outside_corner[r]
    if list then return list end
    list = {}
    local mask = BB.new(2 * r, 2 * r, BB.TYPE_BB8)
    mask:fill(BB.Color8(0))
    mask:paintRoundedRect(0, 0, 2 * r, 2 * r, BB.Color8(0xFF), r)
    for my = 0, 2 * r - 1 do
        for mx = 0, 2 * r - 1 do
            if mask:getPixel(mx, my).a == 0 then list[#list + 1] = { mx, my } end
        end
    end
    mask:free()
    outside_corner[r] = list
    return list
end

-- Press tint for a rounded control: tint its box, then put back the corner
-- pixels outside the rounding (in color the tint is a multiply, which has no
-- rounded form). Shared by the panel, the sheets, the Playback speed sheet and the picker.
function Press.paintRounded(bb, x, y, w, h, r)
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    if r < 1 then return Press.paint(bb, x, y, w, h) end
    local corners = BB.new(2 * r, 2 * r, bb:getType())
    corners:setInverse(bb:getInverse())
    for _, c in ipairs({ { 0, 0 }, { r, 0 }, { 0, r }, { r, r } }) do
        corners:blitFrom(bb, c[1], c[2], x + (c[1] == 0 and 0 or w - r), y + (c[2] == 0 and 0 or h - r), r, r)
    end
    Press.paint(bb, x, y, w, h)
    for _, o in ipairs(outsideCorner(r)) do
        local px = x + (o[1] < r and o[1] or w - 2 * r + o[1])
        local py = y + (o[2] < r and o[2] or h - 2 * r + o[2])
        bb:setPixel(px, py, corners:getPixel(o[1], o[2]))
    end
    corners:free()
end
function Press.paintFrame(bb, frame, x, y)
    local w, h = frame.width or frame.dimen.w, frame.height or frame.dimen.h
    local radius = frame.radius
    local tint, opacity = tintFor(bb)
    if not radius or radius == 0 then return Press.paint(bb, x, y, w, h) end
    -- In color the multiply keeps the control's rounded corners.
    if tint then return Press.paintRounded(bb, x, y, w, h, radius) end

    -- Match FrameContainer's fill and border, including antialiased edges.
    local mask = BB.new(w, h, BB.TYPE_BB8)
    local inverse = bb:getInverse()
    mask:setInverse(inverse)
    mask:fill(BB.COLOR_BLACK)
    local alpha = BB.Color8(0xFF * opacity)
    local border, margin = frame.bordersize, frame.margin
    if frame.background then
        mask:paintRoundedRect(0, 0, w, h, alpha, radius + border)
    end
    if border > 0 then
        mask:paintBorder(margin, margin, w - 2 * margin, h - 2 * margin, border, alpha, radius,
            G_reader_settings:nilOrTrue("anti_alias_ui"))
    end
    -- The source supplies opacity values even when the destination is inverted.
    if inverse == 1 then
        mask:invertRect(0, 0, w, h)
        mask:setInverse(0)
    end
    bb:colorblitFrom(mask, x, y, 0, 0, w, h, BB.COLOR_BLACK)
    mask:free()
end

function Press.cancel(widget)
    local press = widget._button_press
    if not press then return end
    widget._button_press = nil
    UIManager:unschedule(press.expire)
end

function Press.isDown(widget, target)
    local press = widget._button_press
    return press and press.down and press.target == target
end

-- Observe gestures on opted-in controls. Only the existing handlers decide
-- whether a gesture activates a control or is passed to another widget.
function Press.attach(widget, owner, hit, repaint_background)
    local handle = widget.handleEvent
    local dirty_widget = repaint_background and "all" or owner
    local function reset(press)
        if widget._button_press ~= press then return end
        Press.cancel(widget)
        if UIManager:isWidgetShown(owner) then
            UIManager:setDirty(dirty_widget, "ui", press.region)
        end
    end

    function widget:handleEvent(event)
        if event.handler == "onCloseWidget" or event.handler == "onSuspend" then
            Press.cancel(self)
        end
        if event.handler ~= "onGesture" then return handle(self, event) end
        local gesture = event.args[1]
        local press = self._button_press
        if gesture.ges == "touch" then
            local target, region
            if not event.kobo_press_observed then target, region = hit(self, gesture.pos) end
            local can_press = region and UIManager:isWidgetShown(owner)
            -- Adjacent native hit bounds can both include their shared edge.
            if can_press then event.kobo_press_observed = true end
            if can_press and press and press.target == target then return handle(self, event) end
            if press then reset(press) end
            if can_press then
                press = { target = target, region = region, down = true }
                self._button_press = press
                -- A second window or a system gesture can take the release.
                press.expire = function() reset(press) end
                UIManager:scheduleIn(0.9, press.expire)
                UIManager:setDirty(dirty_widget, "ui", region)
            end
        elseif press and press.down then
            -- Clear the paint state before the action. A close or rebuild
            -- owns the resulting redraw and invalidates this press.
            press.down = false
            local handled = handle(self, event)
            reset(press)
            return handled
        end
        return handle(self, event)
    end
end

function Press.icon(class, spec)
    local button = class:new(spec)
    local paint, free = button.paintTo, button.free
    function button:paintTo(bb, x, y)
        paint(self, bb, x, y)
        self._button_painted = true
        if Press.isDown(self, self) then
            Press.paint(bb, x, y, self.dimen.w, self.dimen.h)
        end
    end
    function button:free(...)
        Press.cancel(self)
        self._button_painted = nil
        return free(self, ...)
    end
    Press.attach(button, button.show_parent, function(self, pos)
        local bounds = self.dimen
        if self._button_painted and self.enabled and self.callback and pos and bounds:contains(pos) then
            return self, bounds:copy()
        end
    end)
    return button
end

return Press
