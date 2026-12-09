-- Firmware 6 renamed the Libra Colour battery interface after KOReader v2026.07.1.
local Device = require("device")
if Device.model ~= "Kobo_monza" then return end

local power = Device.powerd
local old = "/sys/class/power_supply/bd71827_bat"
local battery = "/sys/class/power_supply/battery"
local util = require("util")
if power.battery_sysfs ~= old or util.pathExists(old .. "/capacity")
        or util.pathExists(old .. "/status") then
    return
end

local capacity = power:unchecked_read_int_file(battery .. "/capacity")
local status = power:read_str_file(battery .. "/status")
local valid_status = { Charging = true, Discharging = true, Full = true, ["Not charging"] = true }
if not capacity or capacity < 0 or capacity > 100 or not valid_status[status] then
    return
end

Device.battery_sysfs = battery
power.battery_sysfs = battery
power.batt_capacity_file = battery .. "/capacity"
power.is_charging_file = battery .. "/status"
power:invalidateCapacityCache()
Device:setupChargingLED()
require("logger").info("Libra Colour: using firmware 6 battery status", capacity, status)
