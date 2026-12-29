-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/KoboBatteryIcon.lua patches/KoboPopup.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- A folder above Home when Fern's footer is not there (kobo-bottom-panel.lua missing): stock's own row shows
-- through, so its button to go up and its page arrows wear Fern's icons at their old tap size.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { show_parent_folder = false } })
local H = T.use("bars")
local loadfile = _G.loadfile
function _G.loadfile(path, ...)
    if path:match("kobo%-bottom%-panel%.lua$") then return nil, "missing" end
    return loadfile(path, ...)
end
local chooser = H.start()
_G.loadfile = loadfile
local home, px = H.home, function(n) return k.screen:scaleBySize(n) end
local Button = require("ui/widget/button")
local function stock(icon) return Button:new{ icon = icon, bordersize = 0 } end
local function styled(button, icon, was, what)
    eq(button.icon, "lucide-fine/" .. icon, what .. " has Fern's icon")
    check(button.icon_width == px(24) and button.icon_height == px(24), what .. " is 24 units large")
    local size, before = button:getSize(), stock(was):getSize()
    check(size.w >= before.w and size.h >= before.h, what .. " is as easy to hit as stock's")
end

chooser:changeToPath("/library/Sea/Deep") -- forty books: several pages
home.paint()
check(not chooser._library_bottom_active and not chooser._kobo_bottom_panel, "the footer is missing")
local row = chooser.return_button
styled(row[2], "arrow_upward", "chevron.up", "the button to go up")
styled(chooser.page_info_right_chev, "chevron_right", "chevron.right", "the arrow to the next page")
eq(row[1].width + row[2].padding_h, px(16), "the glyph stands at the header's margin")
local pad = row[2].padding_h
chooser:updatePageInfo()
eq(row[2].padding_h, pad, "and does not move with each page")
local at = row[2].dimen
check(at and at.y + at.h > k.screen:getHeight() - 2 * at.h, "the button is painted at the bottom of the screen")
H.tap(at.x + math.floor(at.w / 2), at.y + math.floor(at.h / 2))
k.ui.tick()
eq(chooser.path, "/library/Sea", "a tap on it goes to the folder above")

-- With the folder above in the list there is nothing to go up with, and stock's hidden return arrow takes the place.
k.settings.show_parent_folder = true
chooser:updatePageInfo()
eq(row[2], chooser.page_return_arrow, "stock's return arrow is back in the row")
styled(row[2], "keyboard_return", "back.top", "the return arrow")
check(row[2].hidden, "and stays hidden")
eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
