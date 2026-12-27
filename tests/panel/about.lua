-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/1-fern-brand-text.lua patches/2-fern-name.lua patches/2-kobo-menu-panel.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboMenuPanel.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernPlugin.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- About Fern: the pill in the panel's header, the More rows, the page's version and credits, the full refreshes
-- at its edges, and the panel without KoboAbout.lua. Fern's renaming of KOReader is installed, as on the Kobo:
-- it may not touch the page's credit. The patches run from a folder of links to them, so the version file can
-- sit next to KoboAbout.lua as the release package puts it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, ges, bb = T.check, env.UI, env.Event, env.ges, env.screen.bb
local W, H = 1264, 1680
env.folder = T.folder()
local patches = env.folder .. "/patches"
assert(T.run(("cd %s && mkdir patches && ln -s %s/patches/* patches/ && ln -s %s/settings . && rm -f patches/fern-version.txt")
    :format(T.quote(env.folder), T.quote(T.repo), T.quote(T.repo))))
local function load(name) return dofile(patches .. "/" .. name .. ".lua") end
local function stamp(text)
    local file = assert(io.open(patches .. "/fern-version.txt", "w"))
    file:write(text)
    file:close()
end
-- The page must not show the upstream revision.
T.module("version", { getCurrentRevision = function() return "v2026.07.1" end })

local hosts = env.hosts()
-- The Home status bar at its height on the Libra Colour (kobo-status-bar.lua: 39 units of 420).
local BAR = math.floor(39 * W / 420 + 0.5)
hosts.StatusBar.bar_height = BAR
local Brand, gettext = load("1-fern-brand-text"), require("gettext")
check(getmetatable(gettext)._fern_brand, "the renaming wraps gettext")
require("ui/renderimage").renderImageFile = function() end -- 2-fern-name.lua uses these two: no-koreader-logo.lua
T.module("userpatch", { registerPatchPluginFunc = function() end })
load("2-fern-name")
load("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
check(api and api.show, "kobo_menu_panel.show is published")

local function u(n) return math.floor(n * W / 568 + 0.5) end
local function newHome()
    local fm = hosts.home_window()
    check(api.show("home", fm, fm.menu), "the Home panel opens")
    return fm, fm._kobo_panel
end
local function newReader(extra, skip)
    local reader = hosts.reader("cre", { extra = extra, skip = skip })
    check(api.show("reader", reader, reader.menu), "the book panel opens")
    return reader, reader._kobo_panel
end

local function widgets(panel)
    panel:paintTo(bb, 0, 0)
    local found = {}
    for _, widget in ipairs(panel.widgets) do
        if widget.pill_w then found.pill = widget end
        if widget.icon_name == "x" then found.close = widget end
        if widget.icon_name == "back" and not widget.slot_w then found.back = widget end
    end
    return found
end

local function byText(list, text)
    for _, item in ipairs(list) do
        if (item.text_func and item.text_func() or item.text) == text then return item end
    end
end

local function labels(list)
    local out = {}
    for _, item in ipairs(list) do
        out[#out + 1] = (item.text_func and item.text_func() or item.text) or (item.kobo_widget and "(widget)") or "?"
    end
    return table.concat(out, " · ")
end

-- Every text the About page shows, in order.
local function pageTexts(panel)
    local texts = {}
    for _, widget in ipairs(panel.widgets) do
        for _, part in ipairs(widget.parts or {}) do
            if widget.build and part.widget.text then texts[#texts + 1] = part.widget.text end
        end
    end
    local page = table.concat(texts, "\n")
    local _, mentions = page:lower():gsub("koreader", "")
    check(mentions == 1 and page:find("\nBased on KOReader\n", 1, true), "only the short KOReader credit appears")
    check(not page:find("2026.07.1", 1, true), "the upstream revision is absent")
    return page
end

-- ── The pill outside More, at Home and in a book ────────────────────────
do
    local _, panel = newHome()
    for t = 1, #panel.tab_item_table do
        panel:switchMenuTab(t)
        local w = widgets(panel)
        local caption = panel.tab_item_table[t].kobo_caption
        check(caption == "More" and not w.pill or caption ~= "More" and w.pill and not w.pill.solo, "Home " .. caption .. ": More has its own About Fern row, other categories have the pill")
        if w.pill and w.close then
            check(w.pill.dimen.x + w.pill.dimen.w <= w.close.dimen.x, "Home " .. caption .. ": the pill's target ends at ×'s")
            check(w.pill.dimen.h == panel.head_h and w.pill.dimen.w >= u(44), "Home " .. caption .. ": a full-height target, 44 px wide at least")
            local pill_right = w.pill.dimen.x + w.pill.pill_x + w.pill.pill_w
            check(pill_right == W - panel.pad_r - u(40), "Home " .. caption .. ": the pill ends 40 design px left of the content edge, got "
                .. pill_right)
            check(panel.parts.title.max_width <= w.pill.dimen.x + w.pill.pill_x - u(8) - panel.parts.head[#panel.parts.head].x,
                "Home " .. caption .. ": the title stops 8 design px before the pill")
            check(w.pill.pill_h == u(44), "the pill is 44 design px tall")
        end
    end
    local _, reader = newReader()
    for t = 1, #reader.tab_item_table do
        reader:switchMenuTab(t)
        local w = widgets(reader)
        -- Layout draws its own heading: the pill is on the pages behind it.
        if reader.parts.text then
            check(not w.pill, "Layout has Back, its options and × only")
            reader.parts.text:activate("more")
            w = widgets(reader)
        end
        local more = reader.tab_item_table[t].kobo_key == "more"
        check(more and not w.pill or not more and w.pill and not w.pill.solo, "book " .. reader.tab_item_table[t].kobo_caption .. ": More has its own About Fern row, other categories have the pill")
    end
    -- Subpages too: every Settings destination at Home.
    panel:switchMenuTab(4)
    local first = {}
    for i, item in ipairs(panel.item_table) do first[i] = item end
    for _, item in ipairs(first) do
        if item.sub_item_table_func and not item.kobo_about and item.menu_item_id ~= "kobo_about" then
            panel:onMenuSelect(item)
            local w = widgets(panel)
            check(w.pill ~= nil, "Settings › " .. tostring(item.text) .. ": the pill is in the header")
            panel:backToUpperMenu(true)
        end
    end
end

-- ── A long title: the frond alone ───────────────────────────────────────
do
    local _, panel = newHome()
    panel:switchMenuTab(1)
    local long = { kobo_title = "Language, time & units and more", { text = "One row", callback = function() end } }
    panel:onMenuSelect({ text = "Long", sub_item_table = long })
    local w = widgets(panel)
    check(w.pill and w.pill.solo, "a long subpage title gets the frond alone")
    if w.pill then
        check(w.pill.caption == nil, "the solo pill has no wordmark")
        check(w.pill.pill_w == u(6) + u(20) + u(6), "the solo pill is the frond's width plus its padding")
        local title = panel.parts.title
        check(title.max_width == w.pill.dimen.x + w.pill.pill_x - u(8) - (panel.rail_w + panel.pad_l + u(30)),
            "the title runs to 8 design px before the solo pill")
    end
    -- The rule: solo exactly when the title would not fit beside the full pill.
    panel:backToUpperMenu(true)
    local fits = { kobo_title = "Short", { text = "One row", callback = function() end } }
    panel:onMenuSelect({ text = "Short", sub_item_table = fits })
    w = widgets(panel)
    check(w.pill and not w.pill.solo, "a short subpage title keeps the full pill")
end

-- ── Touched: the pill looks as at rest ───────────────────────────────────────
do
    local _, panel = newHome()
    local w = widgets(panel)
    local painted = {}
    w.pill.glyph.paintTo = function() painted[#painted + 1] = "outline" end
    panel:paintTo(bb, 0, 0)
    local at_rest = bb:copy()
    UI.dirty = {}
    local d = w.pill.dimen
    panel:handleEvent(Event:new("Gesture", ges("touch", d.x + d.w - 20, d.y + 20)))
    check(#UI.dirty == 0, "touching the pill refreshes nothing")
    panel:paintTo(bb, 0, 0)
    check(#painted == 2, "touched, the pill still draws the outline frond")
    local same = true
    for y = d.y, d.y + d.h - 1 do
        for x = d.x, d.x + d.w - 1 do same = same and bb:getPixel(x, y) == at_rest:getPixel(x, y) end
    end
    check(same, "and looks as it did at rest")
    at_rest:free()
end

-- A full refresh for no window paints nothing: the panel's window has to be marked right before it.
local function fullRefreshes(panel)
    local count = 0
    for i, request in ipairs(UI.dirty) do
        if request.mode == "full" then
            local marked = UI.dirty[i - 1]
            check(request.region == nil, "About refreshes the entire display")
            check(request.widget == "all" or request.widget == nil and marked and marked.widget == panel.show_parent,
                "and paints the panel")
            count = count + 1
        end
    end
    return count
end

-- ── The pill opens About as a subpage; Back returns ─────────────────────
do
    local _, panel = newHome()
    panel:switchMenuTab(1)
    local w = widgets(panel)
    local x = w.pill.dimen.x + w.pill.pill_x + math.floor(w.pill.pill_w / 2)
    local y = panel.dimen.y + math.floor(panel.head_h / 2)
    panel:handleEvent(Event:new("Gesture", ges("tap", x, y)))
    UI:runTicks()
    check(panel.item_table.kobo_about and #panel.item_table_stack == 1, "a tap on the pill opens About Fern as a subpage")
    check(fullRefreshes(panel) == 1, "the pill opens About with one full refresh")
    panel:updateItems()
    check(fullRefreshes(panel) == 1, "updating About does not flash it again")
    check(panel:pageTitle() == "About Fern", "the page is titled About Fern: " .. tostring(panel:pageTitle()))
    w = widgets(panel)
    check(w.pill == nil, "About Fern has no pill")
    check(w.back ~= nil, "About Fern has Back")
    check(panel.page_num == 1, "About Fern is one page at the default text size")
    panel:onBack()
    check(not panel.item_table.kobo_about and #panel.item_table_stack == 0 and panel.cur_tab == 1,
        "Back returns to Library")
    check(UI:isWidgetShown(panel.show_parent), "the panel stays open")
    check(fullRefreshes(panel) == 2, "Back from About refreshes the page underneath")
    panel:openAbout()
    check(fullRefreshes(panel) == 3, "reopening About refreshes it once again")
    -- From page 2 of a tab: Back lands on page 2 again.
    local _, reader = newReader()
    reader:switchMenuTab(5)
    check(reader:pageTitle() == "Settings", "a book's fifth tab is Settings, got " .. tostring(reader:pageTitle()))
    check(reader.page_num == 1, "book Settings fits on one page")
    reader.max_h = reader.head_h + 5 * reader.row_h + reader.pager_h + u(12)
    reader:updateItems()
    check(reader.page_num == 2, "short panel has two Settings pages")
    reader:onNextPage()
    reader:openAbout()
    check(reader.item_table.kobo_about, "the pill opens About over the Settings tab")
    reader:openAbout()
    check(#reader.item_table_stack == 1, "the pill never stacks About on About")
    reader:onBack()
    check(reader:pageTitle() == "Settings" and reader.page == 2 and #reader.item_table_stack == 0,
        "Back returns to page 2 of Settings, got " .. tostring(reader:pageTitle()) .. " p" .. tostring(reader.page))
end

-- Only entry and return flash. The list, choices and rebuilds inside them stay quiet, and so does all of Settings.
do
    local _, panel = newHome()
    panel:switchMenuTab(5)
    UI.dirty = {}
    local stats = byText(panel.item_table, "Reading statistics")
    check(stats ~= nil, "library contains Reading statistics")
    stats.sub_item_table = { { text = "Settings", sub_item_table = { { text = "One" } } } }
    panel:onMenuSelect(stats)
    check(fullRefreshes(panel) == 1, "entering Reading statistics refreshes once")
    panel:onMenuSelect(panel.item_table[1])
    panel:updateItems()
    panel:onBack()
    check(fullRefreshes(panel) == 1, "statistics submenu and items do not flash")
    panel:onBack()
    check(fullRefreshes(panel) == 2, "return to Library from Reading statistics refreshes once")
    panel:switchMenuTab(4)
    check(fullRefreshes(panel) == 2, "entering Home Settings does not flash")
    panel:onMenuSelect(byText(panel.item_table, "Screen & light"))
    check(fullRefreshes(panel) == 2, "nor does opening the Screen settings page")
    panel:onMenuSelect({ text = "Choice", sub_item_table = { { text = "One" } } })
    panel:updateItems()
    panel:onBack()
    check(fullRefreshes(panel) == 2, "settings submenu and same-page rebuild do not flash")
    panel:onBack()
    panel:switchMenuTab(1)
    check(fullRefreshes(panel) == 2, "nor does leaving each settings page")
    panel:openAbout()
    UI.dirty = {}
    panel:closeMenu()
    check(fullRefreshes(panel) == 1, "closing About directly refreshes the library")
    local _, reader = newReader()
    UI.dirty = {}
    reader:switchMenuTab(5)
    reader:onNextPage()
    reader:onPrevPage()
    reader:switchMenuTab(1)
    check(fullRefreshes(reader) == 0, "reader Settings opens, pages and closes to Book without a flash")
end

-- ── The About Fern rows ─────────────────────────────────────────────────
do
    local _, panel = newHome()
    panel:switchMenuTab(4)
    local list = labels(panel.item_table)
    check(list == "Theme & colors · Screen & light · Sleep screen · Connections · Document preferences · Controls · Sleep & power · System & language", "Home Settings: " .. list)
    check(panel.page_num == 1 and panel.perpage == 8, "all eight Settings rows are on one page under a "
        .. BAR .. " px status bar: " .. tostring(panel.page_num) .. " pages, " .. tostring(panel.perpage) .. " rows")
    check(panel.top + panel.dimen.h <= H, "Settings stays on the screen")

    local function checkMore(menu, tab)
        menu:switchMenuTab(tab)
        local rows = labels(menu.item_table)
        -- About Fern is the last row at Home and in a book (Storyteller is under Libraries & services).
        local ending = " · Support & diagnostics · About Fern"
        check(rows:sub(-#ending) == ending, "More row order: " .. rows)
        check(not rows:find("Storyteller", 1, true), "More has no Storyteller row of its own: " .. rows)
        check(not menu.tab_item_table[tab].kobo_stretch, "More never stretches")
        local row = byText(menu.item_table, "About Fern")
        check(row.kobo_icon == "fern" and row.sub_item_table_func and row.menu_item_id == "kobo_about",
            "the About Fern row has the frond and opens a page")
        UI.dirty = {}
        menu:onMenuSelect(row)
        check(fullRefreshes(menu) == 1, "More opens About with one full refresh")
        check(menu.item_table.kobo_about and menu:pageTitle() == "About Fern", "the row opens About Fern")
        menu:onBack()
        check(fullRefreshes(menu) == 2, "Back from About refreshes More once")
        check(#menu.item_table_stack == 0 and menu.cur_tab == tab and menu.page == 1,
            "Back returns to the same page of More")
    end
    checkMore(panel, 5)
    check(panel.page_num == 1, "Home More fits on one page")

    local _, withoutStory = newReader(nil, { storyteller_sync = true })
    checkMore(withoutStory, 6)
    check(withoutStory.page_num == 1, "book More fits on one page without Storyteller Sync")
    local _, reader = newReader({ extra_plugin = { text = "Extra plugin" } })
    checkMore(reader, 6)
    check(reader.page_num == 1, "book More fits on one page with the plugin and a Plugins row")
    reader:switchMenuTab(5)
    local rows = labels(reader.item_table)
    check(rows:match(" · System & language$") and not byText(reader.item_table, "About Fern"),
        "a book's Settings tab ends with System & language and has no About Fern: " .. rows)

    -- More › About opens the same page, not the stock dialog.
    reader:switchMenuTab(6)
    local about
    for _, item in ipairs(reader.item_table) do
        if env.native(item) and env.native(item).id == "about" then about = item end
    end
    check(about ~= nil, "More lists About")
    if about then
        local shown = #UI.shown
        UI.dirty = {}
        reader:onMenuSelect(about)
        check(fullRefreshes(reader) == 1, "More opens About with one full refresh")
        check(reader.item_table.kobo_about, "More › About opens About Fern")
        check(#UI.shown == shown, "no dialog opens")
        reader:onBack()
        check(reader:pageTitle() == "More", "Back returns to More")
        check(fullRefreshes(reader) == 2, "Back from About refreshes More once")
    end
end

-- ── Version source and text ─────────────────────────────────────────────
local function openAboutPage()
    local _, panel = newHome()
    panel:openAbout()
    panel:paintTo(bb, 0, 0)
    return panel
end

do
    local panel = openAboutPage()
    local texts = pageTexts(panel)
    check(texts:find("Development build", 1, true), "without fern-version.txt the page says Development build")
    check(not texts:find("Version ", 1, true), "without fern-version.txt no version is shown")
    panel:onBack()
    panel:switchMenuTab(5)
    local row = panel.item_table[#panel.item_table]
    check(row.mandatory_func() == nil, "without fern-version.txt the row shows no value")

    -- The release package's stamp (release/build-release.py writes it from --version).
    stamp("0.2.0\n")
    check(row.mandatory_func() == "0.2", "the row shows 0.2.0 as the release's name, 0.2: " .. tostring(row.mandatory_func()))
    panel = openAboutPage()
    texts = pageTexts(panel)
    check(texts:find("Fern\nVersion 0.2\n", 1, true), "the card reads Fern, Version 0.2")
    stamp("0.2.1\n")
    check(row.mandatory_func() == "0.2.1", "a patch release keeps all three parts")
    -- A damaged stamp shows no number.
    for _, bad in ipairs{ "", "   \n", "0.2 ; rm", string.rep("9", 40), "../x" } do
        stamp(bad)
        check(row.mandatory_func() == nil, "a malformed stamp is ignored: " .. bad)
    end
    stamp("0.2.0\n")

    -- The renaming leaves the page's credit alone.
    check(texts:find("\nBased on KOReader\n", 1, true), "the credit survives renaming without a version")
    check(Brand.keep == package.loaded.fern_brand_keep and Brand.keep["Based on KOReader"],
        "the exact credit uses the shared exemption")
    for _, wrong in ipairs{ "Based on Fern", "The Fern contributors", "like Fern", "Not affiliated with Fern" } do
        check(not texts:find(wrong, 1, true), "About does not read: " .. wrong)
    end

    -- The credits.
    local repository = "github.com/lucasperretta/fern"
    check(texts:find(repository, 1, true), "the card shows the repository address")
    local handle = repository:match("^github%.com/([^/]+)/")
    check(texts:find("CONTRIBUTORS\n" .. handle .. "\nCreator and maintainer\nBuilt on open source:\n", 1, true),
        "Contributors starts with the maintainer's GitHub username")
    for _, credit in ipairs{
        "CREngine\nVadim Lopatin and contributors\nGPL-2.0",
        "Audiobook Read-Along\nstradichenko\nAGPL-3.0",
        "Storyteller Sync\nSergey Chernyaev\nMIT",
        "NickelMenu\nPatrick Gaskin; Qt6: Nico Verbruggen\nMIT",
        "Storyteller\nRead-along platform Fern works with\nno code",
    } do
        check(texts:find(credit, 1, true), "credit: " .. credit:gsub("\n", " · "))
    end
    check(texts:find("Icons and fonts: Lucide (ISC), Material Icons (Apache-2.0), Noto (OFL-1.1).\n"
        .. "Fern is free software under the GNU AGPL v3. Each part keeps its own license.", 1, true),
        "the licenses note")
    check(texts:find("CLAUDE\nAnthropic\nOpus 5.5 · Fable 5.2 · Sonnet 5.5 · Haiku 5.5\nCODEX\n", 1, true),
        "the Claude card: name and models only")
    check(texts:find("CODEX\nOpenAI\nGPT-6.2 Sol · GPT-6.2 and 6.3 Astra · GPT-6.1 Terra\nNot affiliated", 1, true),
        "the Codex card: name and models only")
    check(not texts:find("Helped ", 1, true), "no line says what each provider did")
    check(texts:sub(-#"Not affiliated with Kobo or Rakuten.") == "Not affiliated with Kobo or Rakuten.",
        "the page ends with the affiliation note")
    -- Nothing private: only the username, never a name with a space after it.
    check(not texts:find(handle .. " ", 1, true) or texts:find(handle .. "\n", 1, true), "the maintainer appears by username only")
    -- The page's sections take no taps and give no press feedback.
    for _, widget in ipairs(panel.widgets) do
        if widget.build then check(widget.enabled == false, "an About section is not a control") end
    end
end

-- ── Without KoboAbout.lua: no pill, no row, the stock About ─────────────
do
    assert(os.remove(patches .. "/KoboAbout.lua"))
    local Kobo = load("KoboMenuPanel")
    check(Kobo.about == nil, "without KoboAbout.lua the panel has no About module")
    local Screens = load("kobo-menu-screens")(Kobo)
    local ui = { file_chooser = { path = "/home" } }
    local holder = {}
    local tabs, exit_item = Kobo.build("home", ui, env.tree("filemanager", {}), { tabs = Screens.home(ui),
        panel_ref = function() return holder.panel end })
    local panel = Kobo.Panel:new{ host = "home", ui = ui, top = BAR, tab_item_table = tabs, exit_item = exit_item,
        last_index = 2 }
    holder.panel = panel
    panel.visible = true
    panel:switchMenuTab(4)
    local list = labels(panel.item_table)
    check(not list:find("About Fern", 1, true), "no About Fern row: " .. list)
    check(panel.page_num == 1, "Settings fits without About Fern")
    check(widgets(panel).pill == nil, "no pill")
    panel:switchMenuTab(5)
    check(not byText(panel.item_table, "About Fern"), "no About Fern row in More")
    local about
    for _, item in ipairs(panel.item_table) do
        if env.native(item) and env.native(item).id == "about" then about = item end
    end
    check(about and about.sub_item_table_func == nil, "About stays the stock item")
end

-- ── The renaming everywhere else ────────────────────────────────────────
do
    check(gettext("Based on KOReader version %1") == "Based on Fern version %1", "the exemption is exact")
    check(gettext("Restart KOReader") == "Restart Fern", "stock strings still read Fern")
    check(gettext("KOReader memory usage (%1)") == "Fern memory usage (%1)", "stock strings still read Fern")
    check(gettext("About Fern") == "About Fern", "the page title")
    local name = package.loaded.kobo_fern_name
    check(name and name.name == "Fern", "2-fern-name.lua loaded")
    check(hosts.FileManager.title == "Fern", "the file browser title reads Fern")
    check(name and name.aboutText():find("Based on KOReader", 1, true), "the stock About dialog keeps its KOReader credit")
end

T.finish()
