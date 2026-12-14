-- USB and battery feedback use the same status bar as the other system events.
local Device = require("device")
if not Device:isKobo() then return end

local UIManager = require("ui/uimanager")
local _ = require("gettext")

-- Set the fresh-install sleep screen before the native menu loads defaults.
-- Previously configured sleep screens and explicit message choices survive.
if G_reader_settings:hasNot("screensaver_type") then
    G_reader_settings:saveSetting("screensaver_type", "cover")
    if G_reader_settings:hasNot("screensaver_show_message") then
        G_reader_settings:makeFalse("screensaver_show_message")
    end
end

if Device:canToggleMassStorage() then
    local MassStorage = require("ui/elements/mass_storage")
    local start, dismiss = MassStorage.start, MassStorage.dismiss

    function MassStorage:start(with_confirmation)
        local sign = package.loaded.kobo_status_sign
        if with_confirmation == nil and self:isEnabled() and self:requireConfirmation()
                and sign and sign.canShow and sign.canShow() then
            sign.show{
                kind = "usb", glyph = "usb-data", text = _("USB sharing ready"), persistent = true,
                on_tap = function()
                    start(self, true)
                    if self.usbms_widget then
                        -- Cancel the native prompt while keeping USB reachable until unplugged.
                        self.usbms_widget.cancel_callback = function() dismiss(self) end
                    end
                end,
            }
            return
        end
        -- Respect explicit starts and the reader's automatic-sharing setting.
        return start(self, with_confirmation)
    end

    function MassStorage:dismiss()
        local sign = package.loaded.kobo_status_sign
        if sign then sign.clear("usb") end
        return dismiss(self)
    end
end

if Device:hasBattery() then
    -- The native toggle removes the alarm key when the user turns it off.
    -- On an existing profile, an absent key may be a previous opt-out.
    if G_reader_settings:hasNot("fern_battery_alarm_initialized") then
        local lfs = require("libs/libkoreader-lfs")
        local file = G_reader_settings.file
        if file and G_reader_settings:hasNot("device_status_battery_alarm")
                and not lfs.attributes(file, "mode") and not lfs.attributes(file .. ".old", "mode") then
            G_reader_settings:saveSetting("device_status_battery_alarm", true)
        end
        G_reader_settings:saveSetting("fern_battery_alarm_initialized", true)
    end
    local Status = require("apps/reader/modules/readerdevicestatus")
    local InfoMessage = require("ui/widget/infomessage")
    local T = require("ffi/util").template
    local power = Device:getPowerDevice()
    local start = Status.startBatteryChecker
    local low_shown = false

    function Status:startBatteryChecker(sync)
        if self.checkLowBatteryLevel and not self._fern_battery_checker then
            self._fern_battery_checker = true
            local check_stock = self.checkLowBatteryLevel
            self.checkLowBatteryLevel = function(aligned)
                if power:isCharging() then
                    low_shown = false
                    return check_stock(aligned)
                end
                local capacity = power:getCapacity()
                local near_empty = capacity <= math.min(self.battery_threshold, 5)
                if near_empty and not low_shown then
                    low_shown = true
                    UIManager:show(InfoMessage:new{ text = T(_("Battery %1 %."), capacity) })
                elseif not near_empty then
                    low_shown = false
                    power:setDismissBatteryStatus(false)
                end
                local offset = aligned and (os.date("%S") - 1) or 0
                UIManager:scheduleIn(self.battery_interval_m * 60 - offset, self.checkLowBatteryLevel)
            end
        end
        return start(self, sync)
    end
end
