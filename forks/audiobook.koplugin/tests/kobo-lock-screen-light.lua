-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- The listening lock screen's light (lockscreen.lua's round button) on KOReader's own Kobo power code,
-- including the Libra Colour's delayed ramps: the light goes off with the lock, comes on for the listening lock screen
-- only, and what the reader had is back after an unlock or a sleep, also when a ramp was under way.
-- Only the lamp, clock and suspend notifications are simulated.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, L = T.check, T.use("lock-screen")()
local UI, Device, LockScreen = L.UI, L.Device, L.LockScreen
local reset, advance, powerPress, gesture = L.reset, L.advance, L.powerPress, L.gesture

T.module("device/kobo/nickel_conf", {})
T.module("device/sysfs_light", {})
T.module("ffi/rtc", { HCToSys = function() end })
local KoboPowerD = dofile(T.stock() .. "/frontend/device/kobo/powerd.lua")
local lamp
Device.frontlight_settings = { ramp_delay = 0.025, ramp_off_delay = 0, delay_ramp_start = true }
Device.hasNaturalLightMixer = function() return true end
Device._beforeSuspend = function() UI:broadcastEvent{ handler = "onSuspend", args = {} } end
Device._afterResume = function() UI:broadcastEvent{ handler = "onResume", args = {} } end
local function lockWithLamp(level, on)
    reset()
    lamp = on and level or 0
    L.powerd = setmetatable({
        device = Device, fl = { setBrightness = function(_, n) lamp = n end },
        is_fl_on = on, fl_was_on = on, fl_intensity = level, fl_warmth = 64, hw_intensity = lamp,
        getCapacity = L.powerd.getCapacity, isCharging = L.powerd.isCharging,
    }, { __index = KoboPowerD })
    L.powerd:UIManagerReadyHW(UI)
    powerPress()
    UI:repaint()
    advance(1)
    check(LockScreen.isLocked() and lamp == 0, "entered with light off")
end
lockWithLamp(37, true)
gesture("tap", 632, 52)
advance(1)
check(lamp == 37, "sun restores the saved brightness")
UI.event_handlers.SleepCoverClosed()
gesture("tap", 632, 52)
advance(120)
check(LockScreen.isLocked() and lamp == 0, "cover closed over the sun turns the lamp off")
UI.event_handlers.SleepCoverOpened()
advance(1)
check(lamp == 37 and not LockScreen.isLocked(), "opening restores the original light")

for _, unlock in ipairs{ false, true } do
    lockWithLamp(1, false)
    gesture("tap", 632, 52)
    advance(0) -- the first ramp step would still be queued at 1%
    if unlock then LockScreen.unlock("immediate") else gesture("tap", 632, 52) end
    advance(1)
    check(lamp == 0, unlock and "immediate unlock at 1%" or "second tap at 1%")
end

-- A stock ramp queued before Suspend has no running flag until the next tick.
lockWithLamp(1, false)
L.powerd:turnOnFrontlight()
L.powerd:beforeSuspend()
advance(1)
check(lamp == 0, "a queued ramp cannot light the sleeping screen")

for _, on in ipairs{ false, true } do
    lockWithLamp(37, on)
    gesture("tap", 632, 52)
    advance(1)
    -- Exercise both the second tap and an already running stock ramp.
    if on then L.powerd:turnOffFrontlight() else gesture("tap", 632, 52) end
    advance(0.03)
    if on then check(lamp == 20, "stock fade in progress at suspend") end
    L.powerd:beforeSuspend()
    advance(1)
    check(lamp == 0 and not LockScreen.isLocked(), "sleep during fade leaves no light: " .. lamp)
    L.powerd:afterResume()
    advance(1)
    check(lamp == (on and 37 or 0) and L.powerd.fl_was_on == on, "wake restores the pre-lock light: " .. lamp)
    check(L.powerd.fl_intensity == 37 and L.powerd.fl_warmth == 64 and L.settings_writes == 0, "saved levels kept")
end

T.finish()
