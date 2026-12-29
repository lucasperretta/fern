-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/KoboBatteryIcon.lua patches/KoboPopup.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Sync in the Home footer: quiet while the catalog can be reached, a window that says what is wrong when it
-- can't, and the Sync badge, which shows only a problem that needs the user.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local H = T.use("bars")
H.start()
local UNREACHABLE = "Storyteller network request failed."
local status, message, receipt = "ready", nil, nil
local refreshes, reconnects = 0, 0
local shelf = { attachSearch = function() end, serverBooksVisible = function() return true end,
    catalogStatus = function() return status, message, receipt end }
function shelf:refresh(manual, reconnect, started) -- as StorytellerHome: one receipt per request
    check(self == shelf and manual == true, "the user asked for it")
    refreshes = refreshes + 1
    if reconnect then reconnects = reconnects + 1 end
    receipt = { n = refreshes }
    status = "refreshing"
    if started then started(receipt) end
    self.catalog_changed()
end
H.storyteller(shelf)
k.ui.manager:setDirty(H.home.manager.instance, "ui")
H.home.paint()
local opened = 0
function shelf:showCatalog(options) -- StorytellerHome.lua's window; phase9/dl.lua has its texts and buttons
    check(self == shelf and options == nil, "the footer asks for the catalog's state")
    opened, self.sync_popup = opened + 1, {}
end
local function sync() H.press("refresh-cw") end

do -- The catalog can be reached: no window.
    for i, state in ipairs({ "ready", "refreshing", "unknown" }) do
        status = state
        sync()
        check(opened == 0 and refreshes == i, "Sync is quiet while the catalog is " .. state)
    end
end
do -- A problem: the window, once, and no request by itself. Without Wi-Fi: tests/phase9/sy.lua.
    for i, state in ipairs({ "error", "unreachable", "login", "signed_out", "setup" }) do
        status, message = state, UNREACHABLE
        sync()
        check(opened == i and refreshes == 3, "the window opens and asks for nothing: " .. state)
        sync()
        eq(opened, i, "a tap while it is open opens no second one")
        shelf.sync_popup = nil
    end
end
do -- The badge.
    local button = H.buttons()["refresh-cw"]
    for _, case in ipairs({
        { false, "ready", nil, "no badge while all is well" },
        { false, "unreachable", UNREACHABLE, "no badge after one network failure" },
        { false, "refreshing", nil, "none while the quiet retry runs" },
        { true, "error", UNREACHABLE, "a badge when the failure outlasts the retry" },
        { false, "ready", nil, "a success clears it" },
        { true, "login", "Storyteller rejected the saved sign-in.", "a sign-in problem shows at once" },
        { true, "error", "This account lacks permission to access this resource.", "a permission problem, too" },
        { true, "error", "Storyteller returned HTTP 503.", "and an answer that is an error" },
        { false, "unknown", nil, "an unknown state clears it" },
        { false, "offline", "Wi-Fi is off.", "and so does Wi-Fi off" },
    }) do
        status, message, receipt = case[2], case[3], nil
        shelf.catalog_changed()
        eq(button.warning, case[1], case[4])
    end
end
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
