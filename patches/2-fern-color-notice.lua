-- On a color screen with no saved Color rendering choice, KOReader saves it as on and
-- shows a notice about grayscale devices, right after these patches load.
-- Save the same value first, so the notice has nothing to announce.
-- A saved choice and a grayscale screen are left as they are.
local Device = require("device")
if Device:hasColorScreen() and not G_reader_settings:has("color_rendering") then
    G_reader_settings:makeTrue("color_rendering")
end
