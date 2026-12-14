local BB = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")

local Device = require("device")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")

-- Each consumer loads its own copy and names its zone (panel, sheet, popup,
-- status or library). The theme decides per zone between the palette tint and
-- the gray press ("Where colors apply").
local Press = { zone = nil }
-- Press feedback uses the palette tint (sage 225,234,220 by default),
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

function Press.iconRegion(ink, x, y, top, height, pixels)
    local padding = pixels(5)
    local h = math.min(height, pixels(30))
    local centered_y = y + math.floor((ink.top + ink.bottom - h) / 2)
    return {
        x = x + ink.left - padding,
        y = math.max(top, math.min(centered_y, top + height - h)),
        w = ink.right - ink.left + 2 * padding,
        h = h,
    }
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

-- For a rounded control, tint its box and put back the corner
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

function Press.cancel(widget, repaint)
    local press = widget._button_press
    if not press then return end
    widget._button_press = nil
    UIManager:unschedule(press.expire)
    if press.reveal then
        UIManager:unschedule(press.reveal)
        return
    end
    if repaint then press.repaint(press.region) end
    return press.region
end

function Press.isDown(widget, target)
    local press = widget._button_press
    return press and press.down and not press.reveal and press.target == target
end

function Press.region(widget, target)
    if Press.isDown(widget, target) then return widget._button_press.region end
end

-- Observe gestures on opted-in controls. Only the existing handlers decide
-- whether a gesture activates a control or is passed to another widget.
function Press.attach(widget, owner, hit, repaint_background, repaint_on_cancel, settle_tap)
    local handle = widget.handleEvent
    local dirty_widget = repaint_background and "all" or owner
    local function repaint(region)
        if UIManager:isWidgetShown(owner) then
            UIManager:setDirty(dirty_widget, "ui", region)
        end
    end
    local function reset(press)
        if widget._button_press == press then Press.cancel(widget, true) end
    end

    function widget:handleEvent(event)
        if event.handler == "onCloseWidget" or event.handler == "onSuspend" then
            Press.cancel(self, repaint_on_cancel)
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
                press = { target = target, region = region, down = true, repaint = repaint }
                self._button_press = press
                -- A second window or a system gesture can take the release.
                press.expire = function() reset(press) end
                UIManager:scheduleIn(0.9, press.expire)
                if settle_tap and Device.isMTK and Device:isMTK() and colorTarget(Device.screen.bb) then
                    -- A quick tap can replace most of the screen with a popup. Give the
                    -- finger time to settle before issuing a separate color update.
                    local pos = { x = gesture.pos.x, y = gesture.pos.y,
                        w = gesture.pos.w or 0, h = gesture.pos.h or 0 }
                    press.reveal = function()
                        if self._button_press ~= press or not press.down then return end
                        local current, current_region = hit(self, pos)
                        if current ~= target or not current_region or not UIManager:isWidgetShown(owner) then
                            Press.cancel(self)
                            return
                        end
                        press.reveal = nil
                        press.region = current_region
                        repaint(current_region)
                    end
                    UIManager:scheduleIn(0.14, press.reveal)
                else
                    repaint(region)
                end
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

local function iconPixels(units)
    local screen = Device.screen
    return math.floor(units * math.min(screen:getWidth(), screen:getHeight()) / 420 + 0.5)
end

function Press.icon(class, spec)
    local Geom = require("ui/geometry")
    local button = class:new(spec)
    local paint, free = button.paintTo, button.free
    function button:paintTo(bb, x, y)
        local region = Press.region(self, self)
        local glyph = self.image.dimen
        local previous_x, previous_y = glyph and glyph.x, glyph and glyph.y
        paint(self, bb, x, y)
        self._button_painted = not self.skip_paint
        if region then
            glyph = self.image.dimen
            if self.skip_paint or not glyph or glyph.x ~= previous_x or glyph.y ~= previous_y then
                Press.cancel(self, true)
            else
                Press.paintRounded(bb, region.x, region.y, region.w, region.h, iconPixels(5))
            end
        end
    end
    function button:free(...)
        Press.cancel(self, true)
        self._button_painted, self._button_ink = nil, nil
        return free(self, ...)
    end
    Press.attach(button, button.show_parent, function(self, pos)
        local bounds = self.dimen
        local image = self.image
        local glyph = image.dimen
        if self._button_painted and glyph and self.enabled and self.callback and pos and bounds:contains(pos) then
            if not self._button_ink then
                image.dimen = nil
                self._button_ink = Press.inkBounds(image)
                image.dimen = glyph
            end
            return self, Geom:new(Press.iconRegion(self._button_ink, glyph.x, glyph.y,
                bounds.y, bounds.h, iconPixels))
        end
    end, false, true, true)
    return button
end

return Press
