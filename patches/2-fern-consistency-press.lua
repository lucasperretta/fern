-- Stock tap and hold feedback already dirties and fences its own region.
-- Change the pixels it draws while keeping that refresh and callback order.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local UIManager = require("ui/uimanager")
local Button = require("ui/widget/button")
local Device = require("device")
local Geom = require("ui/geometry")
local BB = require("ffi/blitbuffer")
local util = require("util")
local userpatch = require("userpatch")
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "popup"

if Button._doFeedbackHighlight and Button._undoFeedbackHighlight and not Button._fern_feedback then
    Button._fern_feedback = true
    function Button:_doFeedbackHighlight()
        local frame = self[1]
        local d = frame.dimen
        Press.paintFrame(Device.screen.bb, frame, d.x, d.y)
        UIManager:setDirty(nil, "fast", d)
    end

    function Button:_undoFeedbackHighlight(is_translucent)
        local frame = self[1]
        local d = frame.dimen
        UIManager:widgetRepaint(frame, d.x, d.y)
        if is_translucent then
            UIManager:setDirty(self.show_parent, "ui", d)
        else
            UIManager:setDirty(nil, self.enabled and "fast" or "ui", d)
        end
    end
end

-- MenuItem and IconButton use stock's paired direct inversions. Save only the
-- pixels in the stock clip rectangle and put them back before the callback.
local function tintInversions(class, method, get_widget)
    local run = class and class[method]
    if type(run) ~= "function" then return end
    class[method] = function(self, ...)
        local widget = get_widget(self)
        local invert = UIManager.widgetInvert
        local saved, region
        UIManager.widgetInvert = function(manager, target, x, y, w, h)
            if target ~= widget then return invert(manager, target, x, y, w, h) end
            local bb = Device.screen.bb
            if target.invert then
                region = Geom:new{ x = x, y = y, w = w or target.dimen.w, h = h or target.dimen.h }
                local crop = target.show_parent and target.show_parent.cropping_widget
                if crop and util.arrayReferences(crop, target) then
                    region = crop:getCropRegion():intersect(region)
                end
                if region.w <= 0 or region.h <= 0 then return end
                saved = BB.new(region.w, region.h, bb:getType())
                saved:setInverse(bb:getInverse())
                saved:blitFrom(bb, 0, 0, region.x, region.y, region.w, region.h)
                Press.paint(bb, region.x, region.y, region.w, region.h)
            elseif saved then
                bb:blitFrom(saved, region.x, region.y, 0, 0, region.w, region.h)
                saved:free()
                saved = nil
            end
        end
        local ok, result = pcall(run, self, ...)
        UIManager.widgetInvert = invert
        if saved then
            Device.screen.bb:blitFrom(saved, region.x, region.y, 0, 0, region.w, region.h)
            saved:free()
        end
        if not ok then error(result, 0) end
        return result
    end
end

local Menu = require("ui/widget/menu")
local original_update = Menu.updateItems
local MenuItem = userpatch.getUpValue(original_update, "MenuItem")
if MenuItem and not MenuItem._fern_feedback then
    MenuItem._fern_feedback = true
    tintInversions(MenuItem, "onTapSelect", function(self) return self[1] end)
    tintInversions(MenuItem, "onHoldSelect", function(self) return self[1] end)
end
local IconButton = require("ui/widget/iconbutton")
if not IconButton._fern_feedback then
    IconButton._fern_feedback = true
    tintInversions(IconButton, "onTapIconButton", function(self) return self.image end)
end
