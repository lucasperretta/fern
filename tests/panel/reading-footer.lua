-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/2-fern-reading-footer.lua patches/KoboMenuPanel.lua patches/kobo-menu-screens.lua
-- covers: patches/kobo-menu-plan.lua docs/menu-redesign/FULL-PLAN.md docs/menu-redesign/nested.json
-- covers: docs/menu-redesign/supplement.json docs/menu-redesign/panel.html docs/menu-redesign/gallery.html
-- covers: docs/menu-redesign/complete-preview.html patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernStorytellerAccount.lua patches/KoboAbout.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-theme-menu.lua settings/reader_menu_order.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Reading footer in the panel: the rows of the progress bar and of the page count (Current page)
-- are gone from the page and from Menu search, and the page's other rows are the stock ones, in stock order
-- (2-fern-reading-footer.lua). The menu plan has no such rows either. The setting for chapter ticks stays, and
-- its label and help name no bar in the reading footer. The rows are the stock ReaderFooter's and ReaderToc's
-- own, placed by the real panel. The same panel without the patch must offer them; that is the check that the
-- test can fail. reading/reading-footer.lua has what the footer paints.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local function noop() end
env.inert("ui/widget/fontchooser", "ui/widget/booklist", "ui/widget/multiinputdialog", "ui/widget/spinwidget", "ui/widget/progresswidget")
package.loaded["ui/widget/fontchooser"] = { isFontRegistered = noop, getFontNameText = tostring }
package.loaded.dispatcher = { removeAction = noop, registerAction = noop }
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
local Screens = T.patch("kobo-menu-screens")(Kobo)

local function open(fern, kind)
    package.loaded["apps/reader/modules/readerfooter"] = nil
    package.loaded["apps/reader/modules/readertoc"] = nil
    local Footer = require("apps/reader/modules/readerfooter")
    local Toc = require("apps/reader/modules/readertoc")
    if fern then T.patch("2-fern-reading-footer") end
    -- An open book's footer, as far as its settings page reads it.
    local footer = setmetatable({
        settings = {}, mode_index = {}, percent_finished = 0.25, custom_text = "Fern", custom_text_repetitions = 1,
        view = { footer_visible = true }, preset_obj = { presets = {} }, additional_footer_content = {},
        ui = kind == "cre" and { crelistener = { getAltStatusBarMenu = function()
            return { text = "Alt status bar", sub_item_table = { { text = "Chapter marks" } } }
        end } } or {},
    }, { __index = Footer })
    for key, value in pairs(Footer.default_settings) do footer.settings[key] = value end
    footer.settings.custom_text = false
    local menu = {}
    footer:addToMainMenu(menu)
    local toc = setmetatable({ toc_ticks_ignored_levels = {}, ui = { document = { canHaveAlternativeToc = noop } },
        getTocTicks = function() return { { 20, 80, 140 } } end }, { __index = Toc })
    toc:addToMainMenu(menu)
    local ticks = menu.toc_ticks_level_ignore
    local tree, by_id = env.tree("reader", nil, { status_bar = menu.status_bar, toc_ticks_level_ignore = ticks })
    by_id.status_bar.callback = nil
    local ui, holder = env.document(kind), {}
    local tabs = Kobo.build("reader", ui, tree, { tabs = Screens.reader(ui, function() return holder.panel end),
        panel_ref = function() return holder.panel end })
    holder.panel = Kobo.Panel:new{ host = "reader", ui = ui, tab_item_table = tabs }
    local page
    env.walk(tabs, function(item, path)
        if env.text(item) == "Reading footer" then page = item end
    end)
    T.check(page, "the page is in the panel")
    local labels = {}
    local function walk(rows, trail)
        for _, row in ipairs(rows) do
            local label = trail .. tostring(env.text(row))
            labels[#labels + 1] = label
            local children = row.sub_item_table_func and row.sub_item_table_func() or row.sub_item_table
            if children then walk(children, label .. " › ") end
        end
    end
    walk(page.sub_item_table_func and page.sub_item_table_func() or page.sub_item_table, "")
    return labels, holder.panel, ticks
end

local COUNT = "Reading footer items › Current page (/)"
local SEARCHES = { "current page (/)", "progress bar", "chapter-progress", "chapter marker", "initial-position marker", "lock width at minimum" }
for _, kind in ipairs({ "cre", "kopt" }) do
    local before, stock_panel, stock_ticks = open(false, kind)
    local after, panel, ticks = open(true, kind)
    local kept, dropped, count = {}, 0, 0
    for _, label in ipairs(before) do
        if label == COUNT then count = count + 1 elseif label:find("^Progress bar") then dropped = dropped + 1 else kept[#kept + 1] = label end
    end
    T.check(dropped > 10, kind .. ": without the patch the page has the bar's rows")
    T.check(count == 1, kind .. ": without the patch the page has the page count's row")
    T.check(#kept > 30 and #kept == #after, kind .. ": " .. #kept .. " other rows, got " .. #after)
    for i, label in ipairs(kept) do assert(after[i] == label, kind .. ": " .. label .. " became " .. tostring(after[i])) end
    for _, query in ipairs(SEARCHES) do
        T.check(#stock_panel:search(query) > 0, kind .. ": without the patch Menu search finds " .. query)
        local found = panel:search(query)
        T.check(#found == 0, kind .. ": Menu search still offers " .. (found[1] and found[1][4] or ""))
    end
    T.check(#stock_panel:search("progress bars:") == 1 and stock_ticks.help_text:find("bars in the footer", 1, true),
        kind .. ": without the patch the chapter ticks row names the footer's bar")
    T.check(#panel:search("chapter ticks") == 1, kind .. ": Menu search finds the chapter ticks row")
    T.check(ticks.text_func():match("%d+") == stock_ticks.text_func():match("%d+"), kind .. ": the row keeps its count")
    T.check(not ticks.help_text:find("footer", 1, true), kind .. ": its help still names the footer")
    T.check(#ticks.sub_item_table_func() == #stock_ticks.sub_item_table_func(), kind .. ": its own rows stay")
    for _, query in ipairs({ "current time", "current page in chapter", "pages left in book", "status bar presets", "lock status bar", "alignment", "progress percentage" }) do
        T.check(#panel:search(query) > 0, kind .. ": Menu search finds " .. query)
    end
end

-- The written plan, its data and its previews.
for _, name in ipairs({ "FULL-PLAN.md", "nested.json", "supplement.json", "panel.html", "gallery.html", "complete-preview.html" }) do
    local file = assert(io.open(T.repo .. "/docs/menu-redesign/" .. name))
    local text = file:read("*a")
    file:close()
    for _, label in ipairs({ "Show progress bar", "Show chapter-progress bar instead", "Show chapter markers", "Chapter marker width" }) do
        T.check(not text:find(label, 1, true), name .. " still lists " .. label)
    end
    -- The page count's name is also the start of Current page in chapter, which stays.
    for _, label in ipairs({ '"Current page"', "› Current page\"", "- Current page\n" }) do
        T.check(not text:find(label, 1, true), name .. " still lists the page count")
    end
end
T.finish()
