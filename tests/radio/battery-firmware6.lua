-- run-host:
-- covers: patches/2-kobo-fw6-battery.lua
-- tier: everyday
-- Firmware 6 renamed the files with the Libra Colour's charge. The patch moves KOReader's own battery code to the new
-- ones, only on this model, only when the old ones are gone and the new ones hold sensible values.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local open = io.open

local OLD, NEW = "/sys/class/power_supply/bd71827_bat", "/sys/class/power_supply/battery"
-- files: { path = contents }. Returns the power device after the patch, and what the patch did besides.
local function start(files, model, sysfs)
    local k = T.koreader()
    local did = { led = 0 }
    k.device.model = model or "Kobo_monza"
    k.device.battery_sysfs = sysfs or OLD
    k.device.setupChargingLED = function() did.led = did.led + 1 end
    k.device.total_standby_time, k.device.total_suspend_time = 0, 0
    -- KOReader's own battery functions, over the fields its start sets.
    local power = { device = k.device, battery_sysfs = sysfs or OLD, batt_capacity_file = (sysfs or OLD) .. "/capacity",
        is_charging_file = (sysfs or OLD) .. "/status", batt_capacity = 0, last_capacity_pull_time = k.now() }
    k.device.powerd = setmetatable(power, { __index = require("device/kobo/powerd") })
    require("util").pathExists = function(path) return files[path] ~= nil end
    io.open = function(path, ...)
        if path:sub(1, 5) ~= "/sys/" then return open(path, ...) end
        if not files[path] then return nil, path .. ": No such file or directory" end
        local file = io.tmpfile()
        file:write(files[path])
        file:seek("set")
        return file
    end
    T.patch("2-kobo-fw6-battery")
    did.moved = power.battery_sysfs == NEW
    return power, did, k
end
local function firmware6(capacity, status) return { [NEW .. "/capacity"] = capacity, [NEW .. "/status"] = status } end

local power, did, k = start(firmware6("87\n", "Charging\n"))
eq(k.device.battery_sysfs, NEW, "the device names the new folder")
eq(power.battery_sysfs, NEW, "and so does its power device")
eq(power.batt_capacity_file, NEW .. "/capacity", "the charge comes from the new file")
eq(power.is_charging_file, NEW .. "/status", "and so does the state")
eq(power:getCapacity(), 87, "the charge is read at once, not a minute later")
eq(power:isCharging(), true, "it charges")
eq(did.led, 1, "the charging light is set up for the new files")
for status, charging in pairs{ Discharging = false, Full = true, ["Not charging"] = true } do
    power, did = start(firmware6("5\n", status .. "\n"))
    check(did.moved, status .. " is a state Fern knows")
    eq(power:isCharging(), charging, status .. ": charging")
end
for _, capacity in ipairs{ "0\n", "100\n" } do
    power, did = start(firmware6(capacity, "Full\n"))
    eq(power:getCapacity(), tonumber(capacity), "a charge of " .. tonumber(capacity))
end

local function untouched(what, ...)
    power, did, k = start(...)
    local folder = select(3, ...) or OLD
    check(not did.moved, what .. ": the folder stays")
    eq(k.device.battery_sysfs, folder, what .. ": the device keeps it")
    eq(power.batt_capacity_file, folder .. "/capacity", what .. ": the charge file stays")
    eq(power.is_charging_file, folder .. "/status", what .. ": the state file stays")
    eq(did.led, 0, what .. ": the charging light is left alone")
end
local both = firmware6("87\n", "Charging\n")
both[OLD .. "/capacity"] = "42\n"
untouched("an older firmware with the charge file", both)
eq(power:getCapacityHW(), 42, "it reads its own charge")
both[OLD .. "/capacity"], both[OLD .. "/status"] = nil, "Discharging\n"
untouched("an older firmware with the state file", both)
untouched("neither the old files nor the new ones", {})
untouched("no state", { [NEW .. "/capacity"] = "87\n" })
untouched("no charge", { [NEW .. "/status"] = "Charging\n" })
untouched("a charge over 100", firmware6("101\n", "Charging\n"))
untouched("a charge below 0", firmware6("-1\n", "Charging\n"))
untouched("a charge that is no number", firmware6("unknown\n", "Charging\n"))
untouched("an unknown state", firmware6("87\n", "Unknown\n"))
untouched("another model", firmware6("87\n", "Charging\n"), "Kobo_spaColour")
untouched("another battery driver", firmware6("87\n", "Charging\n"), nil, "/sys/class/power_supply/mc13892_bat")
T.finish()
