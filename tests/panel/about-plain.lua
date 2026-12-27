-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/2-kobo-menu-panel.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernStorytellerAccount.lua patches/KoboAbout.lua patches/KoboMenuPanel.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua
-- covers: patches/kobo-theme-menu.lua settings/filemanager_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- About Fern on an install without Fern's renaming (1-fern-brand-text.lua removed): each user patch can be deleted
-- on its own, so the pill and the page behind it are still there. The page itself is checked in about.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI = T.check, env.UI
local hosts = env.hosts()
T.patch("2-kobo-menu-panel")
local home = hosts.home_window()
check(package.loaded.kobo_menu_panel.show("home", home, home.menu), "the panel opens")
local panel = home._kobo_panel
T.eq(getmetatable(require("gettext"))._fern_brand, nil, "the renaming is not installed")

local function pill()
    panel:paintTo(env.canvas, 0, 0)
    for _, widget in ipairs(panel.widgets) do if widget.pill_w then return widget end end
end
local header = pill()
check(header and not header.solo, "the Fern pill is in the header")
if header then
    env.gesture(panel, "tap", header.dimen.x + header.pill_x + math.floor(header.pill_w / 2),
        panel.dimen.y + math.floor(panel.head_h / 2))
    UI:runTicks()
end
check(panel.item_table.kobo_about and panel:pageTitle() == "About Fern", "a tap on it opens About Fern")
local credit
for _, widget in ipairs(panel.widgets) do
    for _, part in ipairs(widget.build and widget.parts or {}) do
        if part.widget.text == "Based on KOReader" then credit = true end
    end
end
check(credit, "the page has its credit")
T.finish()
