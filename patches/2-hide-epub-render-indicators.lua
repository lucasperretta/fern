-- Keep EPUB reflow active and omit its temporary upper-corner indicators.
local flipping = require("apps/reader/modules/readerflipping")
if type(flipping.rolling_rendering_state_icons) == "table" then
    flipping.rolling_rendering_state_icons = {}
end
