-- run-host: {repo} {stock} {tmp}
--[[
About Fern (patches/KoboAbout.lua): the header pill, the More rows, the
navigation and the version source, with the stock FileManagerMenu, ReaderMenu
and TouchMenu.

Usage: luajit tests/kobo-about.lua <repo root> <stock koreader root> <empty temp dir>

The patches run from a copy in the temp directory, so the version file sits
next to KoboAbout.lua as the release package puts it, without touching the repo.

Covers: the pill on every tab at Home and in a book, the frond alone for a title
that would not fit beside the full pill, none on About itself; its target beside
×; the pressed look; the pill opens About as a subpage and Back returns to the
page it covered; Home Settings fits eleven rows under the real status bar;
About Fern follows Power options in both More tabs; More › Help › About
opens the page; the version from fern-version.txt (none in a development
tree), the unversioned KOReader credit; the other credits; and the panel
without KoboAbout.lua.
]]
local root, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root"), assert(arg[3], "temp dir")
os.execute(("cp -R '%s/patches' '%s/patches' && cp -R '%s/settings' '%s/settings'"):format(root, tmp, root, tmp))
local f = io.open(tmp .. "/patches/KoboAbout.lua")
assert(f, "patches copied"):close()
os.remove(tmp .. "/patches/fern-version.txt")

local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(tmp, stock)
env.settings.kobo_theme_intensity = "medium"
local UI, Event, Geom = env.UI, env.Event, env.Geom
local W, H = 1264, 1680

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- Text that has a width: half the face size per character, 1.4 sizes tall.
do
    local Stub = package.loaded["ui/widget/textwidget"]
    function Stub:getSize()
        local size = self.face and self.face.orig_size or 16
        local w = math.floor(#(self.text or "") * size * 0.5)
        if self.max_width and w > self.max_width then w = self.max_width end
        return Geom:new{ w = w, h = math.floor(size * 1.4) }
    end
end

-- Give the page a real revision so a leaked upstream version is visible to the test.
package.loaded.version = { getCurrentRevision = function() return "v2026.07.1" end }

for _, name in ipairs{ "apps/cloudstorage/cloudstorage", "apps/filemanager/filemanagersetdefaults",
    "apps/filemanager/filemanagerutil", "cache", "fontlist", "pluginloader", "readhistory",
    "ui/widget/booklist", "ui/widget/doublespinwidget", "ui/widget/filechooser", "ui/widget/keyvaluepage",
    "ui/widget/spinwidget", "ui/widget/multiconfirmbox" } do
    package.loaded[name] = setmetatable({}, { __index = function() return function() end end })
end
local InputContainer = require("ui/widget/container/inputcontainer")
local FileManager = InputContainer:extend{ name = "filemanager" }
function FileManager:onClose() UI:close(self) return true end
local ReaderUI = InputContainer:extend{ name = "reader" }
function ReaderUI:onClose() self.document = nil UI:close(self) return true end
package.loaded["apps/filemanager/filemanager"] = FileManager
package.loaded["apps/reader/readerui"] = ReaderUI

-- The Home status bar at its real height on the Libra Colour (kobo-status-bar.lua: 39 units of 420).
local BAR = math.floor(39 * W / 420 + 0.5)
local StatusBar = env.WidgetContainer:extend{}
function StatusBar.height() return BAR end
function StatusBar:getSize() return Geom:new{ w = W, h = BAR } end
function StatusBar:paintTo() end
function StatusBar.paintDivider() end
package.loaded.kobo_reader_chrome = {
    StatusBar = StatusBar, StatusPopups = {},
    isHome = function(chooser) return chooser.path == "/home" end,
    goHome = function() end,
}

local FileManagerMenu = require("apps/filemanager/filemanagermenu")
local ReaderMenu = require("apps/reader/modules/readermenu")
local ReaderConfig = require("apps/reader/modules/readerconfig")
-- tests/kobo-about-brand.lua runs this file again with Fern's renaming installed here.
if KOBO_ABOUT_BEFORE_PANEL then KOBO_ABOUT_BEFORE_PANEL(env, tmp) end
env.load("2-kobo-menu-panel.lua")
local api = package.loaded.kobo_menu_panel
check(api and api.show, "kobo_menu_panel.show is published")

local stub_bb = setmetatable({}, { __index = function() return function() end end })
-- Scratch buffers (the gray press frame) paint into the same inert buffer.
rawset(package.loaded["ffi/blitbuffer"], "new", function() return stub_bb end)
local function u(n) return math.floor(n * W / 568 + 0.5) end
local function ges(kind, x, y)
    return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = 0 }
end

local function newHome()
    UI:reset()
    local fm = FileManager:new{ file_chooser = { path = "/home" } }
    fm.menu = FileManagerMenu:new{ ui = fm }
    fm.menu.tab_item_table = env.tree("filemanager", {})
    fm.menu:initGesListener()
    fm[1] = fm.menu
    UI:show(fm)
    check(api.show("home", fm, fm.menu), "the Home panel opens")
    return fm, fm._kobo_panel
end

local function newReader(extra, skip)
    UI:reset()
    local doc = env.document("cre")
    local reader = ReaderUI:new{ document = doc.document, keyselection = { stopHighlightIndicator = function() end } }
    reader.menu = ReaderMenu:new{ ui = reader }
    reader.menu.tab_item_table = env.tree("reader", skip, extra)
    reader.menu:initGesListener()
    reader.config = ReaderConfig:new{ ui = reader, document = doc.document, configurable = doc.document.configurable }
    reader[1], reader[2] = reader.menu, reader.config
    UI:show(reader)
    check(api.show("reader", reader, reader.menu), "the book panel opens")
    return reader, reader._kobo_panel
end

local function widgets(panel)
    panel:paintTo(stub_bb, 0, 0)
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

-- ── The pill on every tab, at Home and in a book ────────────────────────
local About
do
    local _, panel = newHome()
    for t = 1, #panel.tab_item_table do
        panel:switchMenuTab(t)
        local w = widgets(panel)
        local caption = panel.tab_item_table[t].kobo_caption
        check(w.pill and not w.pill.solo, "Home " .. caption .. ": the full Fern pill is in the header")
        if w.pill and w.close then
            check(w.pill.dimen.x + w.pill.dimen.w <= w.close.dimen.x, "Home " .. caption .. ": the pill's target ends at ×'s")
            check(w.pill.dimen.h == panel.head_h and w.pill.dimen.w >= u(44), "Home " .. caption .. ": a full-height target, 44 px wide at least")
            local pill_right = w.pill.dimen.x + w.pill.pill_x + w.pill.pill_w
            check(pill_right == W - panel.pad_r - u(40), "Home " .. caption .. ": the pill ends 40 design px left of the content edge, got "
                .. pill_right)
            check(panel.parts.title.max_width <= w.pill.dimen.x + w.pill.pill_x - u(8) - panel.parts.head[#panel.parts.head].x,
                "Home " .. caption .. ": the title stops 8 design px before the pill")
            check(w.pill.pill_h == u(31), "the pill is 31 design px tall")
        end
    end
    local _, reader = newReader()
    for t = 1, #reader.tab_item_table do
        reader:switchMenuTab(t)
        local w = widgets(reader)
        check(w.pill and not w.pill.solo, "book " .. reader.tab_item_table[t].kobo_caption .. ": the full Fern pill is in the header")
    end
    -- Subpages too: every Settings destination at Home.
    panel:switchMenuTab(2)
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

-- ── Pressed: the press tint and the solid frond ─────────────────────────
do
    local _, panel = newHome()
    local w = widgets(panel)
    local painted = {}
    w.pill.glyph.paintTo = function() painted[#painted + 1] = "outline" end
    w.pill.glyph_down.paintTo = function() painted[#painted + 1] = "solid" end
    panel:paintTo(stub_bb, 0, 0)
    check(painted[#painted] == "outline", "at rest the pill draws the outline frond")
    local target, region = w.pill:pressTarget()
    check(target == w.pill and region.w == w.pill.pill_w and region.h == w.pill.pill_h,
        "the press region is the pill itself")
    panel._button_press = { down = true, target = w.pill, region = region }
    panel:paintTo(stub_bb, 0, 0)
    check(painted[#painted] == "solid", "pressed, the pill draws the solid frond")
    panel._button_press = nil
end

local function fullRefreshes()
    local count = 0
    for _, request in ipairs(UI.dirty) do
        if request.mode == "full" then
            check(request.region == nil and request.widget == "all", "About refreshes the entire display")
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
    check(fullRefreshes() == 1, "the pill opens About with one full refresh")
    panel:updateItems()
    check(fullRefreshes() == 1, "updating About does not flash it again")
    check(panel:pageTitle() == "About Fern", "the page is titled About Fern: " .. tostring(panel:pageTitle()))
    w = widgets(panel)
    check(w.pill == nil, "About Fern has no pill")
    check(w.back ~= nil, "About Fern has Back")
    check(panel.page_num == 1, "About Fern is one page at the default text size")
    panel:onBack()
    check(not panel.item_table.kobo_about and #panel.item_table_stack == 0 and panel.cur_tab == 1,
        "Back returns to the Library tab")
    check(UI:isWidgetShown(panel.show_parent), "the panel stays open")
    check(fullRefreshes() == 2, "Back from About refreshes the page underneath")
    panel:openAbout()
    check(fullRefreshes() == 3, "reopening About refreshes it once again")
    -- From page 2 of a subpage: Back lands on page 2 again, and that page's
    -- own Back still finds its row.
    local _, reader = newReader()
    reader:switchMenuTab(4)
    local settings = byText(reader.item_table, "Settings")
    reader:onMenuSelect(settings)
    check(reader.page_num == 2, "a book's More › Settings has two pages, got " .. tostring(reader.page_num))
    reader:onNextPage()
    reader:openAbout()
    check(reader.item_table.kobo_about, "the pill opens About over a subpage")
    reader:openAbout()
    check(#reader.item_table_stack == 2, "the pill never stacks About on About")
    reader:onBack()
    check(reader:pageTitle() == "Settings" and reader.page == 2, "Back returns to page 2 of Settings, got "
        .. tostring(reader:pageTitle()) .. " p" .. tostring(reader.page))
    reader:onBack()
    check(#reader.item_table_stack == 0 and reader.page == 1, "Settings' own Back returns to More, page 1")
end

-- Only page boundaries flash. The list, choices and rebuilds inside them stay quiet.
do
    local _, panel = newHome()
    panel:switchMenuTab(1)
    UI.dirty = {}
    local stats = byText(panel.item_table, "Reading statistics")
    check(stats ~= nil, "library contains Reading statistics")
    stats.sub_item_table = { { text = "Settings", sub_item_table = { { text = "One" } } } }
    panel:onMenuSelect(stats)
    check(fullRefreshes() == 1, "entering Reading statistics refreshes once")
    panel:onMenuSelect(panel.item_table[1])
    panel:updateItems()
    panel:onBack()
    check(fullRefreshes() == 1, "statistics submenu and items do not flash")
    panel:onBack()
    check(fullRefreshes() == 2, "return to Library from Reading statistics refreshes once")
    panel:switchMenuTab(2)
    check(fullRefreshes() == 3, "entering Home Settings refreshes once")
    panel:onMenuSelect(byText(panel.item_table, "Screen"))
    check(fullRefreshes() == 4, "opening the Screen settings page refreshes once")
    panel:onMenuSelect({ text = "Choice", sub_item_table = { { text = "One" } } })
    panel:updateItems()
    panel:onBack()
    check(fullRefreshes() == 4, "settings submenu and same-page rebuild do not flash")
    panel:onBack()
    panel:switchMenuTab(1)
    check(fullRefreshes() == 6, "leaving each settings page refreshes once")
    panel:openAbout()
    UI.dirty = {}
    panel:closeMenu()
    check(fullRefreshes() == 1, "closing About directly refreshes the library")
    local _, reader = newReader()
    reader:switchMenuTab(4)
    UI.dirty = {}
    reader:onMenuSelect(byText(reader.item_table, "Settings"))
    reader:onNextPage()
    reader:onPrevPage()
    check(fullRefreshes() == 1, "reader Settings opens once and paging does not flash")
    reader:onBack()
    check(fullRefreshes() == 2, "leaving reader Settings refreshes once")
end

-- ── The About Fern rows ─────────────────────────────────────────────────
do
    local _, panel = newHome()
    panel:switchMenuTab(2)
    local list = labels(panel.item_table)
    check(list == "Library · Screen · Theme & colors · Connections · Controls · Sleep & power · Audio · Documents · "
        .. "Language, time & units · Device · Lookup & search", "Home Settings: " .. list)
    check(panel.tab_item_table[2].kobo_stretch == 7, "Home Settings asks for 7 design px more")
    check(panel.page_num == 1 and panel.perpage == 11, "all eleven Settings rows are on one page under a "
        .. BAR .. " px status bar: " .. tostring(panel.page_num) .. " pages, " .. tostring(panel.perpage) .. " rows")
    check(panel.top + panel.dimen.h <= H, "Settings stays on the screen")

    local function checkMore(menu, tab, story)
        menu:switchMenuTab(tab)
        local rows = labels(menu.item_table)
        local ending = " · Power options · About Fern" .. (story and " · Storyteller" or "")
        check(rows:sub(-#ending) == ending, "More row order: " .. rows)
        check(not menu.tab_item_table[tab].kobo_stretch, "More never stretches")
        -- Storyteller can fit on this page in the host fixture. The render checks the real page break.
        local row = byText(menu.item_table, "About Fern")
        check(row.kobo_icon == "fern" and row.sub_item_table_func and row.menu_item_id == "kobo_about",
            "the About Fern row has the frond and opens a page")
        UI.dirty = {}
        menu:onMenuSelect(row)
        check(fullRefreshes() == 1, "More opens About with one full refresh")
        check(menu.item_table.kobo_about and menu:pageTitle() == "About Fern", "the row opens About Fern")
        menu:onBack()
        check(fullRefreshes() == 2, "Back from About refreshes More once")
        check(#menu.item_table_stack == 0 and menu.cur_tab == tab and menu.page == 1,
            "Back returns to the same page of More")
    end
    checkMore(panel, 3)
    check(panel.page_num == 1, "Home More fits on one page")

    local _, withoutStory = newReader(nil, { storyteller_sync = true })
    checkMore(withoutStory, 4)
    check(withoutStory.page_num == 1, "book More fits on one page without Storyteller")
    local _, reader = newReader({ extra_plugin = { text = "Extra plugin" } })
    checkMore(reader, 4, true)
    reader:onMenuSelect(byText(reader.item_table, "Settings"))
    local rows = labels(reader.item_table)
    check(rows:match(" · Status bar$") and not byText(reader.item_table, "About Fern"),
        "a book's More › Settings ends with Status bar and has no About Fern: " .. rows)

    -- More › Help › About opens the same page, not the stock dialog.
    reader:onBack()
    reader:switchMenuTab(4)
    reader:onMenuSelect(byText(reader.item_table, "Help"))
    local about
    for _, item in ipairs(reader.item_table) do
        if env.native(item) and env.native(item).id == "about" then about = item end
    end
    check(about ~= nil, "Help lists About")
    if about then
        local shown = #UI.shown
        UI.dirty = {}
        reader:onMenuSelect(about)
        check(fullRefreshes() == 1, "Help opens About with one full refresh")
        check(reader.item_table.kobo_about, "Help › About opens About Fern")
        check(#UI.shown == shown, "no dialog opens")
        reader:onBack()
        check(reader:pageTitle() == "Help", "Back returns to Help")
        check(fullRefreshes() == 2, "Back from About refreshes Help once")
    end
end

-- ── Version source and text ─────────────────────────────────────────────
local function openAboutPage()
    local _, panel = newHome()
    panel:openAbout()
    panel:paintTo(stub_bb, 0, 0)
    return panel
end

do
    local panel = openAboutPage()
    local texts = pageTexts(panel)
    check(texts:find("Development build", 1, true), "without fern-version.txt the page says Development build")
    check(not texts:find("Version ", 1, true), "without fern-version.txt no version is shown")
    panel:onBack()
    panel:switchMenuTab(3)
    local row = panel.item_table[#panel.item_table]
    check(row.mandatory_func() == nil, "without fern-version.txt the row shows no value")

    -- The release package's stamp (release/build-release.py writes it from --version).
    local stamp = io.open(tmp .. "/patches/fern-version.txt", "w")
    stamp:write("0.2.0\n")
    stamp:close()
    check(row.mandatory_func() == "0.2", "the row shows 0.2.0 as the release's name, 0.2: " .. tostring(row.mandatory_func()))
    panel = openAboutPage()
    texts = pageTexts(panel)
    if KOBO_ABOUT_PAGE_TEXTS then KOBO_ABOUT_PAGE_TEXTS(texts) end
    check(texts:find("Fern\nVersion 0.2\n", 1, true), "the card reads Fern, Version 0.2")
    stamp = io.open(tmp .. "/patches/fern-version.txt", "w")
    stamp:write("0.2.1\n")
    stamp:close()
    check(row.mandatory_func() == "0.2.1", "a patch release keeps all three parts")
    -- A damaged stamp shows no number.
    for _, bad in ipairs{ "", "   \n", "0.2 ; rm", string.rep("9", 40), "../x" } do
        stamp = io.open(tmp .. "/patches/fern-version.txt", "w")
        stamp:write(bad)
        stamp:close()
        check(row.mandatory_func() == nil, "a malformed stamp is ignored: " .. bad)
    end
    stamp = io.open(tmp .. "/patches/fern-version.txt", "w")
    stamp:write("0.2.0\n")
    stamp:close()

    -- The credits, as approved (about-content.md).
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
    os.remove(tmp .. "/patches/KoboAbout.lua")
    local Kobo = env.load("KoboMenuPanel.lua")
    check(Kobo.about == nil, "without KoboAbout.lua the panel has no About module")
    local Screens = dofile(tmp .. "/patches/kobo-menu-screens.lua")(Kobo)
    local ui = { file_chooser = { path = "/home" } }
    local holder = {}
    local tabs, exit_item = Kobo.build("home", ui, env.tree("filemanager", {}), { tabs = Screens.home(ui),
        panel_ref = function() return holder.panel end })
    local panel = Kobo.Panel:new{ host = "home", ui = ui, top = BAR, tab_item_table = tabs, exit_item = exit_item,
        last_index = 2 }
    holder.panel = panel
    panel.visible = true
    panel:switchMenuTab(2)
    local list = labels(panel.item_table)
    check(not list:find("About Fern", 1, true), "no About Fern row: " .. list)
    check(panel.tab_item_table[2].kobo_stretch == 7, "eleven rows keep the 7 px stretch")
    check(widgets(panel).pill == nil, "no pill")
    panel:switchMenuTab(3)
    check(not byText(panel.item_table, "About Fern"), "no About Fern row in More")
    panel:onMenuSelect(byText(panel.item_table, "Help"))
    local about
    for _, item in ipairs(panel.item_table) do
        if env.native(item) and env.native(item).id == "about" then about = item end
    end
    check(about and about.sub_item_table_func == nil, "About stays the stock item")
end

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("About Fern: ok")
