-- run-host: {patches} {stock}
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. package.path
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")
local bb = BB.new(100, 100, BB.TYPE_BBRGB32)
local screen = { bb = bb, isColorEnabled = function() return true end }
local dirty, pressed, callbacks = {}, nil, 0
local function pixel()
    local c = bb:getPixel(11, 11):getColorRGB32()
    return c.r * 65536 + c.g * 256 + c.b
end
local UI = {
    widgetInvert = function(_, _, x, y, w, h) bb:invertRect(x, y, w, h) end,
    widgetRepaint = function(_, widget, x, y) bb:paintRect(x, y, widget.dimen.w, widget.dimen.h, BB.COLOR_WHITE) end,
    setDirty = function(_, _, tag, region) dirty[#dirty + 1] = { tag, region } end,
    forceRePaint = function() pressed = pixel() end,
}
local function nativeInversions(self, frame)
    if self.flash then
        local d = frame.dimen
        frame.invert = true
        UI:widgetInvert(frame, d.x, d.y, d.w, d.h)
        UI:setDirty(nil, "fast", d)
        UI:forceRePaint()
        frame.invert = false
        UI:widgetInvert(frame, d.x, d.y, d.w, d.h)
        UI:setDirty(nil, "ui", d)
    end
    callbacks = callbacks + 1
    assert(pixel() == 0xffffff, "the unhighlight did not restore the frame before the callback")
end
local Button = { _doFeedbackHighlight = function() end, _undoFeedbackHighlight = function() end }
local MenuItem = { onTapSelect = function(self) nativeInversions(self, self[1]) end }
local IconButton = { onTapIconButton = function(self) nativeInversions(self, self.image) end }
package.loaded["ui/widget/button"] = Button
package.loaded["ui/widget/menu"] = { updateItems = function() end }
package.loaded["ui/widget/iconbutton"] = IconButton
package.loaded["ui/uimanager"] = UI
package.loaded["ui/geometry"] = { new = function(_, bounds) return bounds end }
package.loaded.device = { screen = screen }
package.loaded.util = {}
package.loaded.userpatch = { getUpValue = function(_, name) return name == "MenuItem" and MenuItem end }
package.loaded.kobo_theme = { press = function() return true, {225, 234, 220}, 0.1 end }
local invert = UI.widgetInvert
dofile(patches .. "/2-fern-consistency-press.lua")
local frame = { dimen = { x = 10, y = 10, w = 20, h = 20 } }
local function reset()
    bb:fill(BB.COLOR_WHITE)
    dirty, pressed, callbacks = {}, nil, 0
end
local function checkPair(first_mode, second_mode)
    assert(pressed == 0xe1eadc, "highlight did not use the configured sage tint")
    assert(#dirty == 2 and dirty[1][1] == first_mode and dirty[2][1] == second_mode, "the refresh sequence changed")
    assert(dirty[1][2] == frame.dimen and dirty[2][2] == frame.dimen, "the refreshed region changed")
    assert(pixel() == 0xffffff, "the original pixels were not restored")
end
for _, item in ipairs{
    { MenuItem.onTapSelect, {frame, flash = true} },
    { IconButton.onTapIconButton, {image = frame, flash = true} },
} do
    reset()
    item[1](item[2])
    checkPair("fast", "ui")
    assert(callbacks == 1 and UI.widgetInvert == invert)
    reset()
    item[2].flash = false
    item[1](item[2])
    assert(#dirty == 0 and not pressed and callbacks == 1, "disabled flash generated a repaint")
end
reset()
local button = { frame, enabled = true }
Button._doFeedbackHighlight(button)
UI:forceRePaint()
Button._undoFeedbackHighlight(button)
checkPair("ui", "ui")

reset()
bb:paintRect(10, 10, 20, 20, BB.ColorRGB32(190, 155, 110, 255))
local original = pixel()
Button._doFeedbackHighlight(button)
assert(pixel() ~= original, "the transparent button tinted its background")
Button._undoFeedbackHighlight(button)
assert(pixel() == original, "the transparent button restored the original pixels")

local Press = dofile(patches .. "/KoboPressFeedback.lua")
local timers = {}
local hit_region = { x = 10, y = 10, w = 20, h = 20 }
local owner, button_target = {}, {}
local widget = { handleEvent = function(_, event)
    if event.args[1].ges == "tap" then callbacks = callbacks + 1 end
end }
package.loaded.device.isMTK = function() return true end
UI.isWidgetShown = function(_, shown) return shown == owner end
UI.scheduleIn = function(_, delay, action) timers[delay] = action end
UI.unschedule = function(_, action)
    for delay, scheduled in pairs(timers) do
        if action == scheduled then timers[delay] = nil end
    end
end
Press.attach(widget, owner, function(_, pos)
    local right, bottom = pos.x + pos.w, pos.y + pos.h
    if pos.x >= hit_region.x and right <= hit_region.x + hit_region.w
            and pos.y >= hit_region.y and bottom <= hit_region.y + hit_region.h then
        return button_target, hit_region
    end
end, false, true, true)
local function gesture(kind)
    widget:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = 13, y = 13, w = 0, h = 0 } } } }
end
reset()
gesture("touch")
assert(not Press.region(widget, button_target) and #dirty == 0, "a quick tap does not submit a color update")
gesture("tap")
assert(callbacks == 1 and not next(timers) and #dirty == 0, "the tap runs and cancels the pending tint")
gesture("touch")
hit_region = { x = 11, y = 12, w = 20, h = 20 }
timers[0.14]()
assert(Press.region(widget, button_target) == hit_region and dirty[1][2] == hit_region,
    "a held press uses the current bounds")
gesture("tap")
assert(callbacks == 2 and dirty[2][2] == hit_region, "release restores the painted bounds")
gesture("touch")
hit_region = { x = 30, y = 30, w = 20, h = 20 }
timers[0.14]()
assert(not widget._button_press and #dirty == 2, "a moved target outside the touch point is never tinted")
bb:free()
print("OK fern-consistency-press")
