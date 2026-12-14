-- run-host: {patches}
local patches = assert(arg[1])
local prefs = { auto_share = false }
local settings, files = {}, {}
local profile = "settings.reader.lua"
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, key) assert(key == "mode"); return files[path] end,
}
G_reader_settings = {
    file = profile,
    hasNot = function(_, key) return settings[key] == nil end,
    saveSetting = function(_, key, value) settings[key] = value end,
    makeFalse = function(_, key) settings[key] = false end,
    isTrue = function(_, key) return settings[key] == true end,
}
local level, charging, stock_battery = 18, false, 0
local starts, dismisses, alerts = 0, 0, {}
local power = {
    isCharging = function() return charging end,
    getCapacity = function() return level end,
    setDismissBatteryStatus = function() end,
}
package.loaded.device = {
    isKobo = function() return true end,
    canToggleMassStorage = function() return true end,
    hasBattery = function() return true end,
    getPowerDevice = function() return power end,
}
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
package.loaded["ui/elements/mass_storage"] = usb
local sign, reachable = nil, false
package.loaded.kobo_status_sign = {
    canShow = function() return reachable end,
    show = function(spec) sign = spec end,
    clear = function(kind) if sign and sign.kind == kind then sign = nil end end,
}
local battery_ticks = 0
local status = {
    battery_threshold = 20,
    battery_interval_m = 10,
    checkLowBatteryLevel = function() stock_battery = stock_battery + 1 end,
    startBatteryChecker = function(self, sync)
        if G_reader_settings:isTrue("device_status_battery_alarm") then self.checkLowBatteryLevel(sync) end
    end,
}
package.loaded["apps/reader/modules/readerdevicestatus"] = status
package.loaded["ui/widget/infomessage"] = { new = function(_, widget) return widget end }
package.loaded["ui/uimanager"] = {
    show = function(_, widget) alerts[#alerts + 1] = widget end,
    scheduleIn = function(_, seconds, callback)
        assert(seconds > 0 and callback == status.checkLowBatteryLevel)
        battery_ticks = battery_ticks + 1
    end,
}
package.loaded["ffi/util"] = { template = function(s, n) return (s:gsub("%%1", n)) end }
package.loaded.gettext = function(s) return s end

dofile(patches .. "/2-fern-system-notices.lua")
assert(settings.screensaver_type == "cover" and settings.screensaver_show_message == false,
    "a fresh install sleeps on the cover without a message")
usb:start()
assert(usb.usbms_widget and not sign, "plugging in without a reachable status bar opens native Share/Cancel")
usb.usbms_widget.cancel_callback()
assert(not usb.usbms_widget and not sign, "native Cancel dismisses the fallback prompt")
starts, dismisses, reachable = 0, 0, true
usb:start()
assert(sign and sign.kind == "usb" and sign.glyph == "usb-data" and sign.text == "USB sharing ready"
    and sign.persistent and starts == 0, "a pending USB sharing confirmation shows the accessible trident")
sign.on_tap()
assert(starts == 1 and prefs.confirmation == true, "tapping the sign opens the native Share/Cancel dialog")
usb.usbms_widget.cancel_callback()
assert(sign and not usb.usbms_widget, "canceling allows a second attempt while still plugged in")
usb:dismiss()
assert(not sign and dismisses == 2, "unplugging clears the sign and dismisses any native prompt")
usb:start(false)
assert(starts == 2 and prefs.confirmation == false, "manual USB storage uses the original action")
prefs.auto_share = true
usb:start()
assert(starts == 3 and prefs.confirmation == nil, "plugging in preserves an explicit auto-share setting")

status:startBatteryChecker(false)
assert(battery_ticks == 1 and #alerts == 0, "a fresh profile checks the battery quietly at 18 percent")
level = 5
status.checkLowBatteryLevel(false)
status.checkLowBatteryLevel(false)
assert(#alerts == 1 and alerts[1].text == "Battery 5 %.", "one dismissible message near empty")
charging = true
status.checkLowBatteryLevel(false)
assert(stock_battery == 1, "a configured upper charge alert still goes through the stock check")
charging = false
status.checkLowBatteryLevel(false)
assert(#alerts == 2, "the next discharge can warn again")
-- The native toggle uses flipNilOrFalse, so turning a true setting off
-- deletes the key. A new patch load must still see this as an opt-out.
settings.device_status_battery_alarm = nil
dofile(patches .. "/2-fern-system-notices.lua")
assert(settings.device_status_battery_alarm == nil, "turning the stock alarm off survives restart")

settings.device_status_battery_alarm = false
status:startBatteryChecker(false)
assert(#alerts == 2 and settings.device_status_battery_alarm == false, "an explicit opt-out remains off")
-- Neither an existing profile nor a restored backup can be distinguished from
-- a user's old opt-out when the native toggle has deleted the alarm key.
for _, path in ipairs({profile, profile .. ".old"}) do
    settings = {}
    files = {[path] = "file"}
    dofile(patches .. "/2-fern-system-notices.lua")
    status:startBatteryChecker(false)
    assert(settings.device_status_battery_alarm == nil and #alerts == 2,
        path .. ": upgrading must keep an absent battery alarm off")
    settings = {device_status_battery_alarm = true}
    dofile(patches .. "/2-fern-system-notices.lua")
    assert(settings.device_status_battery_alarm == true, "an existing alarm stays enabled")
end
print("USB can be reopened after Cancel. Critical battery feedback starts on fresh profiles and appears once per discharge.")
