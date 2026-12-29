-- run-host:
-- covers: patches/2-clean-library-grid.lua patches/2-fern-system-notices.lua patches/FernHardcover.lua
-- covers: patches/FernCurrentBook.lua assets/home-backgrounds/catalog.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- What the Sleep screen starts with. Stock's own ui/screensaver saves "Leave screen as-is" with a message when it
-- loads and finds no choice, and Home's cover grid loads it before the system notices patch runs.
--   1. A new install starts with the book cover and no message: with both patches in the order KOReader loads them,
--      in the other order, and with either one deleted.
--   2. A saved choice stays, "Leave screen as-is" included, and so does a saved message.
--   3. Without these patches, or on another device, stock's own start values stay.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local GRID, NOTICES = "2-clean-library-grid", "2-fern-system-notices"

-- Fern starts once with these saved settings: the patches, then stock's Sleep screen. Returns the settings.
local function start(saved, patches, kobo)
    local k = T.koreader({ ui = "stock", settings = saved })
    T.use("grid")
    T.module("ui/elements/mass_storage", { start = function() end, dismiss = function() end })
    k.device.canToggleMassStorage = function() return true end
    k.device.hasBattery = function() return false end
    if kobo == false then k.device.isKobo = function() return false end end
    T.eq(package.loaded["ui/screensaver"], nil, "stock's Sleep screen is not loaded yet")
    for _, name in ipairs(patches) do
        if name == GRID then T.patch("2-clean-library-grid") else T.patch("2-fern-system-notices") end
    end
    local SleepScreen = require("ui/screensaver")
    T.check(type(SleepScreen.setup) == "function" and k.settings.screensaver_delay == "disable", "it is stock's own")
    return k.settings
end

-- KOReader's own order (userpatch.lua).
T.koreader()
local order = { NOTICES .. ".lua", GRID .. ".lua" }
table.sort(order, require("sort").natsort_cmp())
T.eq(table.concat(order, " "), GRID .. ".lua " .. NOTICES .. ".lua", "KOReader loads the cover grid first")

local LOADS = {
    { "both patches", { GRID, NOTICES } },
    { "both, the other way round", { NOTICES, GRID } },
    { "without the system notices patch", { GRID } },
    { "without the cover grid patch", { NOTICES } },
}
local CHOICES = { -- saved type and message, then what they are after a start
    { "a new install", nil, nil, "cover", false },
    { "a new install with a message chosen", nil, true, "cover", true },
    { "Leave screen as-is, as stock saves it", "disable", true, "disable", true },
    { "Leave screen as-is without a message", "disable", false, "disable", false },
    { "a book cover", "cover", false, "cover", false },
    { "a book cover with a message", "cover", true, "cover", true },
    { "a random image", "random_image", false, "random_image", false },
}
for _, load in ipairs(LOADS) do
    for _, case in ipairs(CHOICES) do
        local name = load[1] .. ", " .. case[1]
        local after = start({ screensaver_type = case[2], screensaver_show_message = case[3] }, load[2])
        T.eq(after.screensaver_type, case[4], name .. ": the wallpaper")
        T.eq(after.screensaver_show_message, case[5], name .. ": the message")
        -- The next start changes nothing, whatever the reader chose in between.
        after.screensaver_type, after.screensaver_show_message = "disable", true
        after = start(after, load[2])
        T.check(after.screensaver_type == "disable" and after.screensaver_show_message == true, name .. ": a later choice stays")
    end
end

for name, after in pairs({ ["no patch"] = start({}, {}), ["another device"] = start({}, { GRID, NOTICES }, false) }) do
    T.check(after.screensaver_type == "disable" and after.screensaver_show_message == true, name .. ": stock's own start")
end
T.finish()
