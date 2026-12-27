-- run-host:
-- covers: patches/2-fern-system-notices.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- Notices that Fern takes over from stock: sharing over USB waits behind a status sign and can be asked for
-- again after Cancel, the battery warns once per discharge near empty, and a fresh install sleeps on the cover.
-- Existing installs and explicit choices stay as they are.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check = T.check
local prefs = { auto_share = false }
local settings, files = k.settings, {}
local profile = "/data/settings.reader.lua"
G_reader_settings.file = profile
package.loaded["libs/libkoreader-lfs"].attributes = function(path) return files[path] end
-- An install with these settings and files, before Fern's patches load.
local function install(saved, there)
    for key in pairs(settings) do settings[key] = nil end
    for key, value in pairs(saved) do settings[key] = value end
    files = there or files
end
local level, charging, stock_battery = 18, false, 0
local starts, dismisses, alerts = 0, 0, {}
local device, power = k.device, k.device.powerd
device.canToggleMassStorage = function() return true end
device.hasBattery = function() return true end
power.isCharging = function() return charging end
power.getCapacity = function() return level end
power.setDismissBatteryStatus = function() end
local usb = {
    start = function(self, confirmation)
        starts = starts + 1
        prefs.confirmation = confirmation
        if confirmation or (confirmation == nil and self:requireConfirmation()) then
            self.usbms_widget = { cancel_callback = function() self:dismiss() end }
        end
    end,
    dismiss = function(self) dismisses = dismisses + 1; self.usbms_widget = nil end,
    isEnabled = function() return true end,
    requireConfirmation = function() return not prefs.auto_share end,
}
T.module("ui/elements/mass_storage", usb)
local sign, reachable = nil, false
T.module("kobo_status_sign", {
    canShow = function() return reachable end,
    show = function(spec) sign = spec end,
    clear = function(kind) if sign and sign.kind == kind then sign = nil end end,
})
local status = {
    battery_threshold = 20,
    battery_interval_m = 10,
    checkLowBatteryLevel = function() stock_battery = stock_battery + 1 end,
    startBatteryChecker = function(self, sync)
        if G_reader_settings:isTrue("device_status_battery_alarm") then self.checkLowBatteryLevel(sync) end
    end,
}
T.module("apps/reader/modules/readerdevicestatus", status)
T.module("ui/widget/infomessage", { new = function(_, options) return options end })
function k.ui.manager:show(widget) alerts[#alerts + 1] = widget end
-- The battery check asked for its next round.
local function battery_ticks()
    local ticks = 0
    for _, task in ipairs(k.ui.manager._task_queue) do
        if task.action == status.checkLowBatteryLevel and task.time > k.clock then ticks = ticks + 1 end
    end
    return ticks
end

T.patch("2-fern-system-notices")
check(settings.screensaver_type == "cover" and settings.screensaver_show_message == false, "a fresh install sleeps on the cover without a message")
usb:start()
check(usb.usbms_widget and not sign, "plugging in without a reachable status bar opens native Share/Cancel")
usb.usbms_widget.cancel_callback()
check(not usb.usbms_widget and not sign, "native Cancel dismisses the fallback prompt")
starts, dismisses, reachable = 0, 0, true
usb:start()
check(sign and sign.kind == "usb" and sign.glyph == "usb-data" and sign.text == "USB sharing ready"
    and sign.persistent and starts == 0, "a pending USB sharing confirmation shows the accessible trident")
sign.on_tap()
check(starts == 1 and prefs.confirmation == true, "tapping the sign opens the native Share/Cancel dialog")
usb.usbms_widget.cancel_callback()
check(sign and not usb.usbms_widget, "canceling allows a second attempt while still plugged in")
usb:dismiss()
check(not sign and dismisses == 2, "unplugging clears the sign and dismisses any native prompt")
usb:start(false)
check(starts == 2 and prefs.confirmation == false, "manual USB storage uses the original action")
prefs.auto_share = true
usb:start()
check(starts == 3 and prefs.confirmation == nil, "plugging in preserves an explicit auto-share setting")

status:startBatteryChecker(false)
check(battery_ticks() == 1 and #alerts == 0, "a fresh profile checks the battery quietly at 18 percent")
level = 6
status.checkLowBatteryLevel(false)
T.eq(#alerts, 0, "no message at 6 percent")
level = 5
status.checkLowBatteryLevel(false)
status.checkLowBatteryLevel(false)
check(#alerts == 1 and alerts[1].text == "Battery 5 %.", "one dismissible message near empty")
charging = true
status.checkLowBatteryLevel(false)
check(stock_battery == 1, "a configured upper charge alert still goes through the stock check")
charging = false
status.checkLowBatteryLevel(false)
check(#alerts == 2, "the next discharge can warn again")
-- The native toggle uses flipNilOrFalse, so turning a true setting off
-- deletes the key. A new patch load must still see this as an opt-out.
settings.device_status_battery_alarm = nil
T.patch("2-fern-system-notices")
check(settings.device_status_battery_alarm == nil, "turning the stock alarm off survives restart")

settings.device_status_battery_alarm = false
status:startBatteryChecker(false)
check(#alerts == 2 and settings.device_status_battery_alarm == false, "an explicit opt-out remains off")
-- Neither an existing profile nor a restored backup can be distinguished from
-- a user's old opt-out when the native toggle has deleted the alarm key.
for _, path in ipairs({profile, profile .. ".old"}) do
    install({}, { [path] = "file" })
    T.patch("2-fern-system-notices")
    status:startBatteryChecker(false)
    check(settings.device_status_battery_alarm == nil and #alerts == 2, path .. ": upgrading must keep an absent battery alarm off")
    install({ device_status_battery_alarm = true })
    T.patch("2-fern-system-notices")
    check(settings.device_status_battery_alarm == true, "an existing alarm stays enabled")
end

T.finish()
