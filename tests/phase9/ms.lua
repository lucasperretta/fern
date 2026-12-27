-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/FernMenuSearch.lua patches/FernWindow.lua patches/KoboMenuPanel.lua patches/2-kobo-menu-panel.lua
-- covers: patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorage.lua
-- covers: patches/FernStorytellerAccount.lua
-- covers: forks/audiobook.koplugin/absbrowse.lua forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/main.lua
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- covers: README.md forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/focusdim.lua patches/*.lua
-- tier: everyday
-- Menu search over the panel on Home, in a folder, in an EPUB and in a PDF: what it finds, what it shows and where a
-- result leads. No row may run from it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, eq, UI, Event = T.check, T.eq, env.UI, env.Event
local H = env.hosts()
package.loaded.pluginloader, package.loaded.userpatch = nil, nil
local plugins = T.use("stock-plugin")
local Screen = env.k.screen
local noop, max = function() end, math.max

-- The field and its keyboard, as stock's: an edit calls edit_callback, Enter calls enter_callback later.
local KEYBOARD = 675 -- as KOReader's own on this screen
local Field = {}
Field.__index = Field
function Field:new(spec) return setmetatable(spec, self) end
function Field:initTextBox(text) self.text = text if self.edit_callback then self.edit_callback(true) end end
function Field:getText() return self.text end
function Field:getSize() return { w = self.width, h = self.height } end
function Field:getLineHeight() return self.height - 10 end
function Field:paintTo() end
function Field:getKeyboardDimen() return { h = self.keyboard_h or KEYBOARD } end
function Field:isKeyboardVisible() return self.keys or false end
function Field:onShowKeyboard() self.keys, self.opened = true, (self.opened or 0) + 1 end
function Field:onCloseKeyboard() self.keys = false end
function Field:onCloseWidget() self.gone = true end
function Field:handleEvent() return self.takes end
-- A buffer big enough for the field's mask, with every drawing call.
local canvas = env.canvas
local field
T.module("ui/widget/inputtext", { new = function(_, spec) field = Field:new(spec) return field end })

T.patch("2-kobo-menu-panel")
if not (package.loaded.fern_panel_pages or {}).search then T.patch("FernMenuSearch") end
local pages = package.loaded.fern_panel_pages
local Search = pages.search
local entriesOf, filter = T.upvalue(Search.open, "entriesOf"), T.upvalue(Search.open, "filter")
local TITLE = "Menu search"

local function type_(text) field:initTextBox(text) env.k.ui.advance(Search.DELAY + 0.05) end
local function press(text) field:initTextBox(text) end
local function openPanel(ui, home)
    env.gesture(ui, "swipe", Screen:getWidth() / 2, home and 20 or Screen:getHeight() - 30, home and "south" or "north")
    return ui._kobo_panel
end
local function openSearch(ui)
    ui.menu:onMenuSearch()
    UI:runTicks()
    UI:runTicks() -- the list comes after the window
    return ui._kobo_panel and ui._kobo_panel.menu_search
end
local function lines(win)
    local all = {}
    for _, item in ipairs(win.items or {}) do
        local text = item.widget and item.widget.text
        if type(text) == "string" then all[#all + 1] = text end
    end
    return all
end
local function shows(win, text)
    for _, line in ipairs(lines(win)) do if line == text then return true end end
    return false
end
local function results(win)
    local n = 0
    while win:control("result" .. (n + 1)) do n = n + 1 end
    return n
end
-- Each result as "name | path", read off the window.
local function rows(win)
    local all, at = {}, {}
    for _, item in ipairs(win.items) do
        if item.widget and type(item.widget.text) == "string" then at[#at + 1] = item end
    end
    for i = 1, results(win) do
        local target, texts = win:control("result" .. i), {}
        for _, item in ipairs(at) do
            if item.y >= target.y and item.y < target.y + target.h then texts[#texts + 1] = item.widget.text end
        end
        all[i] = table.concat(texts, " | ")
    end
    return all
end
local function has(list, wanted)
    for _, line in ipairs(list) do if line == wanted then return true end end
    return false
end
-- Pages that change or ask something when they are built: each counts here, and none may be.
local built = {}
local function page(name)
    return function() built[#built + 1] = name return { { text = "Inside " .. name } } end
end
local function registered(plugin, off)
    return { unfamiliar = plugin, sleeping = off,
        font_ui_fallbacks = { text = "Additional UI fallback fonts", sub_item_table_func = page("fallback fonts") },
        news_downloader = { text = "News downloader (RSS/Atom)", sub_item_table_func = page("news") },
        audiobook_bluetooth = { text = "Bluetooth", sub_item_table_func = page("bluetooth") },
        helped = { text = "Tap for a word (long-press for help)", sorting_hint = "more_tools",
            sub_item_table = { { text = "Only one (long-press for help)" } } },
        audiobook = { text = "Audiobook (Read Aloud)", sub_item_table = {
            { text = "Audiobookshelf", sub_item_table_func = page("audiobookshelf") },
            { text = "General settings", sub_item_table = { { text = "Keep player space" } } } } } }
end
-- Storyteller on Home, as FernStorytellerAccount.lua makes its row from the plugin's class.
local Storyteller = { name = "storytellersync", default_settings = { server_url = "" } }
function Storyteller.getSubMenuItems()
    return { { text = "Server URL" }, { text = "Login" }, { text = "Automatically sync" } }
end
function Storyteller.migrateAutoSync() built[#built + 1] = "storyteller" end
package.loaded.pluginloader.enabled_plugins = { Storyteller }
-- The rows of the panel's pages, walked here without Panel:search: { name, raw, trail, path }. The
-- pages above stay closed.
local unbuilt = { font_ui_fallbacks = true, news_downloader = true, audiobook_bluetooth = true }
local function panelRows(panel)
    local all = {}
    local function walk(list, trail, path)
        for i, item in ipairs(list) do
            local raw = item.kobo_card and item.kobo_card.label or env.text(item)
            if raw and raw ~= "" then
                local name, here = raw:gsub(" %(long%-press for help%)$", ""), path .. "." .. i
                if item.id ~= "search_menu" then all[#all + 1] = { name = name, raw = raw, trail = trail, path = here } end
                local on = item.enabled ~= false and (not item.enabled_func or item.enabled_func() ~= false)
                local closed = item.ignored_by_menu_search or unbuilt[item.id] or name == "Audiobookshelf"
                if on and not closed and not item.tap_input and not item.tap_input_func then
                    walk(item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table or {},
                        trail .. " › " .. name, here)
                end
            end
        end
    end
    for i, tab in ipairs(panel.tab_item_table) do walk(tab, tab.kobo_caption, tostring(i)) end
    return all
end
-- No row of the tree may run while it is looked for or opened.
local ran
local function guard(items)
    for _, item in ipairs(items) do
        if not item.sub_item_table and not item.sub_item_table_func then
            item.callback = function() ran = env.text(item) end
        end
        item.hold_callback = function() ran = env.text(item) end
        if item.sub_item_table then guard(item.sub_item_table) end
    end
end

-- The Storage page needs files this test doesn't have.
pages.storage = pages.storage or { open = noop }
local seen = {}
for _, kind in ipairs{ "home", "folder", "cre", "kopt" } do
    local home = kind == "home" or kind == "folder"
    ran = nil
    local ui = home and H.home_window(kind == "folder" and "/elsewhere" or "/home", kind == "folder" and 150 or nil)
        or H.reader(kind)
    local plugin = { text = "Unfamiliar plugin action", sorting_hint = "more_tools" }
    local off = { text = "Sleeping plugin action", sorting_hint = "more_tools", enabled_func = function() return false end }
    ui.menu.tab_item_table = env.tree(home and "filemanager" or "reader", home and { storyteller_sync = true } or {},
        registered(plugin, off))
    G_reader_settings:saveSetting("lastfile", kind == "home" and T.repo .. "/README.md" or nil)
    for _, tab in ipairs(ui.menu.tab_item_table) do guard(tab) end
    G_reader_settings:saveSetting("menu_search_string", "earlier")

    -- Directly from a gesture, with no panel yet.
    ui.menu:onMenuSearch()
    local panel = ui._kobo_panel
    local win = panel.menu_search
    check(win and env.top() == win and shows(win, TITLE) and field.keys, kind .. ": Menu search is there at once")
    check(results(win) == 0 and #lines(win) == 1, kind .. ": and says nothing before it knows the rows")
    UI:runTicks()
    UI:runTicks()
    check(env.top() == win, kind .. ": Menu search is the top window")
    check(UI:isWidgetShown(panel.show_parent), kind .. ": the panel stays under it")
    eq(field.text, "", kind .. ": the field starts empty")
    eq(field.hint, home and "Search settings on Home" or "Search settings in this book")
    check(field.keys, kind .. ": the keyboard is up")
    -- A keyboard of another height, seen at the next paint.
    local y, h = win.dimen.y, win.dimen.h
    field.keyboard_h = KEYBOARD + 300
    win:paintTo(canvas, 0, 0)
    check(win.dimen.y == y and win.dimen.h < h, kind .. ": gives way to a taller keyboard")
    field.keyboard_h = nil
    win:paintTo(canvas, 0, 0)
    eq(win.dimen.h, h)
    ui.menu:onMenuSearch()
    UI:runTicks()
    check(panel.menu_search == win and env.top() == win, kind .. ": a second gesture opens no second window")
    check(results(win) > 0 and results(win) <= 10, kind .. ": the start lists the first rows")
    eq(rows(win)[1], panel.tab_item_table[1].kobo_caption, "the first category leads the list")

    -- The list changes after a pause, once.
    press("zzz")
    env.k.ui.advance(Search.DELAY / 2)
    check(results(win) > 0, "no change between two letters")
    press("zzzz")
    env.k.ui.advance(Search.DELAY + 0.05)
    eq(results(win), 0)
    check(shows(win, home and "No matches on Home. Settings of a book are found from an open book." or "No matches."),
        kind .. ": says that nothing was found")
    field.enter_callback()
    check(not win.closed, "Enter without a match stays")
    local same = win.items
    type_(" zzzz")
    check(win.items == same, "the same list is not drawn again")

    -- Every row the panel has is found by the name its page shows, under its path, and leads to its page.
    -- Its place is compared for every row; the window opens one row of each page.
    local own_rows, listed, texts, opened = panelRows(panel), {}, {}, 0
    local entries = entriesOf(panel)
    for _, entry in ipairs(entries) do
        if entry.trail ~= "" then listed[#listed + 1] = entry.path .. " " .. entry.trail .. " › " .. entry.name end
    end
    for i, own in ipairs(own_rows) do texts[i] = own.path .. " " .. own.trail .. " › " .. own.name end
    eq(table.concat(listed, "\n"), table.concat(texts, "\n"), kind .. ": the rows of the panel, and no others")
    local function open(own)
        win = panel.menu_search or openSearch(ui)
        local where, at = kind .. ": " .. own.trail .. " › " .. own.name, nil
        -- Common names, such as Off, need a word of the path too.
        for _, text in ipairs{ own.name, own.name .. " " .. own.trail:gsub("›", "") } do
            type_(text)
            for i, row in ipairs(rows(win)) do if row == own.name .. " | " .. own.trail then at = at or i end end
            if at then break end
        end
        check(at, "found " .. where)
        if not at then return end
        win:activate("result" .. at, opened % 2 == 1) -- a tap, then a hold
        opened = opened + 1
        check(win.closed and not panel.menu_search and ui._kobo_panel == panel, "opens " .. where)
        eq(panel.cur_tab, tonumber(own.path:match("^%d+")), "category of " .. where)
        -- The page draws the row under the same name.
        local drawn
        for _, widget in ipairs(panel.widgets) do
            if widget.item and widget.item.kobo_card then drawn = drawn or widget.item.kobo_card.label == own.name end
            for _, part in ipairs(widget.parts or {}) do drawn = drawn or part.widget.text == own.name end
        end
        -- Layout draws itself (FernTextPage.lua).
        for _, part in ipairs(panel.parts.text and panel.parts.text.items or {}) do
            drawn = drawn or part.widget and part.widget.text == own.name
        end
        check(drawn, "the page shows " .. where)
    end
    for i, own in ipairs(own_rows) do
        local found
        for _, entry in ipairs(filter(entries, own.name:upper())) do found = found or entry.path == own.path end
        check(found, kind .. ": found by its name: " .. own.trail .. " › " .. own.name)
        -- The last row of a page, or one whose name was changed. The host before has most pages too.
        local after = own_rows[i + 1]
        local key = own.trail .. "\n" .. own.name
        if not seen[key] and (not after or after.trail ~= own.trail or own.raw ~= own.name) then
            open(own)
            seen[key] = true
        end
    end
    check(kind == "folder" or opened > 10, kind .. ": its pages were opened from the list, got " .. opened)
    eq(ran, nil, kind .. ": a row ran from Menu search")
    eq(table.concat(built, ", "), "", kind .. ": pages built by Menu search")
    texts = table.concat(texts, "\n") .. "\n"
    check(kind ~= "home" or texts:find("Home › Continue reading\n", 1, true), "the last book is found as its card says")
    check(texts:find("Accounts › Audiobookshelf\n", 1, true), "rows whose page stays closed are found")

    -- A plugin added since, and one that is off.
    win = panel.menu_search or openSearch(ui)
    type_("unfamiliar PLUGIN")
    eq(results(win), 1, kind .. ": words in any case")
    check(rows(win)[1]:find("^Unfamiliar plugin action | More"), kind .. ": the plugin's row and path")
    type_("sleeping plugin")
    eq(results(win), 1, kind .. ": a row that is off is found")
    win:control("result1").run()
    check(win.closed and env.rowNamed(panel, "Sleeping plugin action"), kind .. ": its page shows it")
    eq(ran, nil)

    -- Search does not list itself, and nothing here is KOReader's by name.
    win = openSearch(ui)
    type_("menu search")
    check(not has(rows(win), "Menu search | More"), kind .. ": does not find itself")
    for _, line in ipairs(lines(win)) do check(not line:find("KOReader"), line) end
    eq(G_reader_settings:readSetting("menu_search_string"), "earlier", "stock's own text stays")

    -- Back: the keyboard first, then the window; the panel stays where it was.
    local tab = panel.cur_tab
    type_("e")
    local with_keys = results(win)
    win:onBack()
    check(not field.keys and not win.closed, "Back puts the keyboard away")
    check(results(win) >= with_keys, "which leaves room for more rows")
    win:control("field").run()
    check(field.keys, "a tap in the field brings the keyboard back")
    win:onBack()
    win:onBack()
    check(win.closed and field.gone and env.top() == panel.show_parent, "then Back closes the window")
    eq(panel.cur_tab, tab, "and the panel did not move")
    -- × closes at once, and a late pause or Enter does nothing.
    win = openSearch(ui)
    press("night")
    local late = field
    win:activate("close")
    check(win.closed and not late.keys and not panel.menu_search, "× closes at once")
    env.k.ui.advance(1)
    late.enter_callback()
    check(env.top() == panel.show_parent and panel.cur_tab == tab, "late work changes nothing")
    -- A tap beside it, with the keyboard down.
    win = openSearch(ui)
    win:onBack()
    win:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
    check(win.closed and ui._kobo_panel == panel, "a tap outside closes only the window")

    -- Enter right after the last letter takes the first match of the whole text.
    win = openSearch(ui)
    press("unfamiliar")
    field.enter_callback()
    check(win.closed and env.rowNamed(panel, "Unfamiliar plugin action"), kind .. ": Enter opens the first match")
    eq(ran, nil)

    -- The menu changed meanwhile: the list comes back with the text, up to date.
    win = openSearch(ui)
    type_("unfamiliar")
    local openMenu = panel.openMenu
    panel.openMenu = function() end
    win:activate("result1")
    panel.openMenu = openMenu
    UI:runTicks()
    UI:runTicks()
    local again = panel.menu_search
    check(win.closed and again and again ~= win and field.text == "unfamiliar", kind .. ": a stale result asks again")
    eq(results(again), 1)

    -- The panel takes the window with it.
    panel:closeMenu()
    UI:runTicks()
    check(again.closed and not ui._kobo_panel and field.gone, kind .. ": the panel closes its window")
    check(not UI:isWidgetShown(again))
    env.k.ui.advance(1)
end

-- The window waits for no page: a slow submenu is built after it is there, once, and not for a window that closed.
-- Letters and Enter that come first count.
do
    local ui = H.home_window()
    local slow = 0
    ui.menu.tab_item_table = env.tree("filemanager", {}, { slow = { text = "Slow plugin", sorting_hint = "more_tools",
        sub_item_table_func = function() slow = slow + 1 return { { text = "Deep choice" } } end } })
    openPanel(ui, true)
    local panel, before = ui._kobo_panel, slow
    ui.menu:onMenuSearch()
    check(env.top() == panel.menu_search and slow == before, "the window is there before a page is built")
    panel.menu_search:activate("close")
    UI:runTicks()
    UI:runTicks()
    eq(slow, before, "a closed window builds nothing")
    ui.menu:onMenuSearch()
    press("deep")
    UI:runTicks()
    UI:runTicks()
    eq(rows(panel.menu_search)[1], "Deep choice | More › Plugins & profiles › Other registered tools › Slow plugin",
        "letters typed first count")
    env.k.ui.advance(1)
    eq(slow, before + 1, "the list is made once")
    panel.menu_search:activate("close")
    ui.menu:onMenuSearch()
    press("deep")
    field.enter_callback()
    check(not panel.menu_search and env.rowNamed(panel, "Deep choice"), "and so does Enter")
    panel:closeMenu()
    UI:runTicks()
end

-- The panel itself knows no other words and no other place for the window.
do
    local ui = H.home_window()
    openPanel(ui, true)
    local panel, window, opened = ui._kobo_panel, pages.search, 0
    eq(#panel:search("headphones"), 0, "Panel:search finds names only")
    pages.search, package.loaded.fern_menu_search = nil, { open = function() opened = opened + 1 end }
    check(not panel:openPage("search") and opened == 0, "only fern_panel_pages has Menu search")
    pages.search, package.loaded.fern_menu_search = window, nil
    panel:closeMenu()
    UI:runTicks()
end

-- A category opens as from the rail, and other words find a row.
for _, home in ipairs{ true, false } do
    local ui = home and H.home_window() or H.reader("cre")
    ui.menu.tab_item_table = env.tree(home and "filemanager" or "reader", home and { storyteller_sync = true } or {},
        registered())
    openSearch(ui)
    local panel, layout = ui._kobo_panel, 0
    local openPage = panel.openPage
    function panel:openPage(key)
        if key ~= "layout" then return openPage(self, key) end
        layout = layout + 1
        return true
    end
    for i, tab in ipairs(panel.tab_item_table) do
        local win, before = panel.menu_search or openSearch(ui), layout
        type_(tab.kobo_caption)
        local listed, at = rows(win), nil
        for j, row in ipairs(listed) do if row == tab.kobo_caption then at = j end end
        check(at, tab.kobo_caption .. " is listed as a category")
        if at then win:activate("result" .. at) end
        check(win.closed and not panel.closed)
        if tab.kobo_key == "text" then eq(layout, before + 1, "Layout opens its own page")
        else eq(panel.cur_tab, i) eq(layout, before) end
    end
    -- Fern's own pages draw controls that are no rows: the row that opens the page is found by their names.
    local sleep = { text = "Sleep screen cover", sub_item_table_func = function()
        return { { ignored_by_menu_search = true, kobo_widget = function() end } }
    end }
    table.insert(panel.tab_item_table[1], sleep)
    table.insert(panel.tab_item_table[1], { text = "Márgenes de página" })
    local words = { brightness = "frontlight", warmth = "frontlight", palette = "Theme & colors",
        ["add a color"] = "Theme & colors", vivid = "Intensity", cropping = "Sleep screen cover",
        ["cover shadow"] = "Sleep screen cover", blend = "Sleep screen cover", blur = "Sleep screen cover",
        ["around the cover"] = "Sleep screen cover", ["ai sides"] = "Sleep screen cover",
        ["api key"] = "Sleep screen cover", rotate = "Device rotation", orbit = "Device rotation",
        ["time left"] = "Battery statistics", contributors = "About Fern",
        -- Pages that Menu search doesn't build.
        headphones = "Bluetooth settings", headphone = "Bluetooth settings", pair = "Bluetooth settings",
        ["disconnect alert"] = "Bluetooth settings", ["media buttons"] = "Bluetooth settings",
        rss = "News downloader", ["missing characters"] = "Choose fallback fonts", ["log in"] = "Audiobookshelf",
        -- Without spaces, signs or accents, and with them.
        wifi = "Wi-Fi", ["wi-fi"] = "Wi-Fi", ["WIFI"] = "Wi-Fi", ["wifi info"] = "network_info",
        nightmode = "Night mode", batterystatistics = "Battery statistics", margenes = "Márgenes de página",
        ["márgenes"] = "Márgenes de página", ["margenes de pagina"] = "Márgenes de página",
        margenesdepagina = "Márgenes de página" }
    for word, row in pairs(home and { dark = "Night mode", ["last opened"] = "Recently opened",
            storyteller = "Storyteller", login = "Storyteller", ["server url"] = "Storyteller",
            ["automatically sync"] = "Storyteller", ["cover grid"] = "Rows & columns", landscape = "Rows & columns",
            ["free space"] = "Storage" }
            or { ["text size"] = "Size", ["table of contents"] = "Chapters", fontsize = "Size",
            horizontal = "Margins", login = "Storyteller" }) do words[word] = row end
    for _, id in ipairs(home and package.loaded.kobo_theme.grid() or {}) do
        words[package.loaded.kobo_theme.palettes[id].name] = "Theme & colors"
    end
    for word, row in pairs(words) do
        local win, found = panel.menu_search or openSearch(ui), false
        type_(word)
        for _, line in ipairs(rows(win)) do found = found or line:match("^(.-) | ") == row end
        check(found, row .. " is found as " .. word)
    end
    -- Not from the middle of two words: "Wi-Fi" has no "ifi", nor "Font size" "tsize".
    for _, text in ipairs{ "ifi", "tsize" } do
        type_(text)
        for _, line in ipairs(rows(panel.menu_search)) do check(not line:find("^Wi%-Fi") and not line:find("^Font size"), line) end
    end
    type_("wifi")
    check(rows(panel.menu_search)[1]:find("^Wi%-Fi"), "the row of that name leads")
    eq(table.concat(built, ", "), "", "no page was built for its words")
    panel:closeMenu()
    UI:runTicks()
end

-- The pages that Menu search doesn't build, as their owners build them now: their row is found by each row in them.
-- The plugin's own menu also has the row that adds up the audiobook cache for its name.
do
    package.loaded.audiobook_gettext = require("gettext")
    local fork, stock = T.plugin(), T.stock()
    local App, BtUI = dofile(fork .. "/main.lua"), dofile(fork .. "/btui.lua")
    for name, value in pairs{ MenuBuilder = {}, Device = env.k.device, UIManager = UI, BtUI = BtUI, BtMediaControl = {},
        T = require("ffi/util").template, PLUGIN_PATH = fork .. "/" } do T.upvalue(App.addToMainMenu, name, value) end
    -- Values are 7041, so that the names can be compared without them.
    local stored, bt, sums = { bt_disconnect_check = 30 }, {}, 0
    function bt:getStackType() return "bluez" end
    function bt:isPowered() return self.powered end
    function bt:supportsAutoReadAlongBluetooth() return true end
    function bt:autoReadAlongBluetoothEnabled() return true end
    function bt:listAudioDevices() return self.powered and {} or nil end
    function bt:clearAudioDeviceCache() end
    local plugin = setmetatable({ bt_manager = bt, path = fork, _init_ok = true }, { __index = App })
    function plugin:getSetting(key, default) if stored[key] == nil then return default end return stored[key] end
    function plugin:_overlayCacheUsage() sums = sums + 1 return { bytes = 47 * 1048576, books = 2 } end
    local items = {}
    plugin:addToMainMenu(items)

    -- Audiobookshelf, signed out and signed in, without and with downloaded books. No folder is made.
    local ABS, load, downloaded = dofile(fork .. "/absbrowse.lua"), dofile, 0
    local cache = { count = function() return downloaded end, isDownloaded = noop, getTotalSize = noop,
        formatSize = function() return "7041" end }
    local function shelf()
        dofile = function(path) return path:find("abscache", 1, true) and { new = function() return cache end } or {} end
        local ok, menu = pcall(ABS.buildMainMenu, plugin)
        dofile = load
        assert(ok, menu)
        return menu
    end
    local pages_of = { Audiobookshelf = { shelf() } }
    stored.abs_server_url = "7041"
    table.insert(pages_of.Audiobookshelf, shelf())
    stored.abs_api_token, downloaded = "token", 7041
    table.insert(pages_of.Audiobookshelf, shelf())
    -- Bluetooth settings, off and on.
    local bluetooth = items.audiobook_bluetooth.sub_item_table_func
    pages_of["Bluetooth settings"] = { bluetooth() }
    bt.powered = true
    table.insert(pages_of["Bluetooth settings"], bluetooth())
    -- KOReader's News downloader. What it needs to download is no part of its menu.
    local news = stock .. "/plugins/newsdownloader.koplugin/main.lua"
    local file, missing = assert(io.open(news)), {}
    for name in file:read("*a"):gmatch('\nlocal [%w_]+ = require%("([^"]+)"%)') do
        -- Not loaded yet, or the mark a failed require leaves.
        if type(package.loaded[name] or false) ~= "table" then
            env.inert(name)
            missing[#missing + 1] = name
        end
    end
    file:close()
    local News = plugins.new(plugins.load("newsdownloader"), { menu = { registerToMainMenu = noop } })
    for _, name in ipairs(missing) do package.loaded[name] = nil end
    News.lazyInitialization = noop
    pages_of["News downloader"] = { News:getSubMenuItems() }
    -- Storyteller on Home has these rows of its plugin and no others.
    pages_of.Storyteller = { {} }
    for _, forms in pairs(package.loaded.fern_storyteller_account.ROWS) do
        for _, form in ipairs(forms) do table.insert(pages_of.Storyteller[1], { text = form:gsub("%%1", "7041") }) end
    end

    -- Nothing is asked for its text twice while the window opens.
    local asked = {}
    local function count(list, path)
        for i, item in ipairs(list) do
            local ask, here = item.text_func, path .. "." .. i
            if ask then item.text_func = function() asked[here] = (asked[here] or 0) + 1 return ask() end end
            if item.sub_item_table then count(item.sub_item_table, here) end
        end
    end
    count(items.audiobook.sub_item_table, "audiobook")
    local ui = H.home_window()
    ui.menu.tab_item_table = env.tree("filemanager", { storyteller_sync = true }, items)
    openPanel(ui, true)
    local panel = ui._kobo_panel
    asked, sums = {}, 0
    local win, most = openSearch(ui), 0
    for _, times in pairs(asked) do most = max(most, times) end
    eq(most, 1, "each text is asked for once")
    eq(sums, 0, "the audiobook cache isn't added up")
    type_("audiobook cache")
    eq(rows(win)[1], "Audiobook cache | Audio › Playback & recordings › Audio cache & support", "its row has a plain name")
    win:activate("result1")
    check(env.rowNamed(panel, "Audiobook cache: 47 MB in 2 book(s)"), "and its page has the sizes")

    local words = {}
    for _, entry in ipairs(entriesOf(panel)) do words[entry.name] = entry.words end
    for row, builds in pairs(pages_of) do
        local seen_rows = 0
        local function compare(list)
            for _, item in ipairs(list) do
                local name = (item.kobo_panel_label or env.text(item)):lower():gsub("7041", "")
                check((words[row] or ""):find(name, 1, true), row .. " is found by its row " .. name)
                seen_rows = seen_rows + 1
                compare(item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table or {})
            end
        end
        for _, list in ipairs(builds) do compare(list) end
        check(seen_rows > 5, row .. ": its rows were compared, got " .. seen_rows)
    end
    win = openSearch(ui)
    for text, row in pairs{ ["downloaded items"] = "Audiobookshelf", ["cache size"] = "Audiobookshelf",
            ["continue listening"] = "Audiobookshelf", ["browse libraries"] = "Audiobookshelf",
            ["log out"] = "Audiobookshelf", ["edit news feeds"] = "News downloader",
            ["never download images"] = "News downloader", ["delete downloaded"] = "News downloader" } do
        type_(text)
        local found
        for _, line in ipairs(rows(win)) do found = found or line:match("^(.-) | ") == row end
        check(found, row .. " is found as " .. text)
    end
    panel:closeMenu()
    UI:runTicks()
end

-- A row with exactly the typed name leads, before rows that only start with it or have it as another word.
do
    local ui = H.reader("cre")
    openPanel(ui)
    local panel = ui._kobo_panel
    table.insert(panel.tab_item_table[1], 1, { text = "Colors of the page" })
    table.insert(panel.tab_item_table[1], 1, { text = "Go to current page" })
    table.insert(panel.tab_item_table[1], 1, { text = "Colors", radio = true })
    table.insert(panel.tab_item_table[1], { text = "Colors", sub_item_table = {} })
    table.insert(panel.tab_item_table[1], { text = "Page setup", sub_item_table = {} })
    local win = openSearch(ui)
    type_("page setup")
    eq(rows(win)[1], "Page setup | Book", "the page of that name leads")
    type_("Colors")
    local listed = rows(win)
    check(win:control("result1") and listed[1]:find("^Colors |") and listed[2]:find("^Colors |")
        and listed[3]:find("^Colors of the page"), "exact names first: " .. table.concat(listed, ", "))
    local entries = entriesOf(panel)
    local exact = filter(entries, "colors")
    check(not exact[1].choice and exact[2].choice, "a setting before a choice of the same name")
    -- Without its spaces a text needs four letters: "toc" is no "to current".
    for text, wanted in pairs{ toc = false, tocu = true, tocurrent = true } do
        local found = false
        for _, entry in ipairs(filter(entries, text)) do found = found or entry.name == "Go to current page" end
        eq(found, wanted, text)
    end
    panel:closeMenu()
    UI:runTicks()
end

-- The row's glyph and its gray look, and the choices of a setting after the settings, as Panel:search says.
do
    local ui = H.home_window()
    openPanel(ui, true)
    local panel = ui._kobo_panel
    local search = panel.search
    function panel:search(...)
        local found = search(self, ...)
        for _, row in pairs(self.searched_rows) do
            row.glyph, row.off, row.choice = "moon", row.text == "Night mode", row.text == "Night style"
        end
        return found
    end
    table.insert(panel.tab_item_table[1], 1, { text = "Night style" })
    local win = openSearch(ui)
    type_("dark")
    local icons, name = 0, nil
    for _, item in ipairs(win.items) do
        local widget = item.widget
        if widget and widget.tint then icons = icons + (widget.tint == win.colors.disabled and 1 or 0) end
        if widget and widget.text == "Night mode" then name = widget end
    end
    eq(icons, 1, "only the glyph of a row that is off is gray")
    eq(name.fgcolor, win:color("disabled"), "and so is its name")
    type_("night")
    local listed = rows(win)
    check(#listed >= 2 and listed[#listed]:find("^Night style"), "a choice comes after the settings")
    panel:closeMenu()
    UI:runTicks()
end

-- Rotation brings both back, with the text and the category.
do
    local ui = H.reader("cre")
    local win = openSearch(ui)
    local panel = ui._kobo_panel
    local tab = #panel.tab_item_table
    panel:switchMenuTab(tab)
    type_("font")
    panel.reflow_close = true
    panel:closeMenu()
    UI:runTicks()
    UI:runTicks()
    local next_panel = ui._kobo_panel
    check(win.closed and next_panel and next_panel ~= panel and next_panel.menu_search, "rotation opens both again")
    eq(field.text, "font")
    eq(next_panel.cur_tab, tab)
    next_panel:closeMenu()
    -- The next one starts empty.
    UI:runTicks()
    openSearch(ui)
    eq(field.text, "")
    ui._kobo_panel:closeMenu()
end

-- What fits: ten rows upright and six in landscape, fewer above the keyboard, always within the screen.
for _, size in ipairs{ { 1264, 1680, 10 }, { 1680, 1264, 6 } } do
    local w, h, most = unpack(size)
    Screen.getWidth, Screen.getHeight = function() return w end, function() return h end
    Screen.getSize = function() return { w = w, h = h } end
    local ui = H.home_window()
    local panel = openPanel(ui, true)
    local long = ("Endless name "):rep(40)
    for _, name in ipairs{ long, long .. "again" } do
        table.insert(panel.tab_item_table[1], { text = name, sub_item_table = { { text = "Deep " .. name } } })
    end
    local win = openSearch(ui)
    for _, text in ipairs{ "", "e", "bluetooth", "a", "zz", "endless", "deep" } do
        type_(text)
        check(win.dimen.y >= 0 and win.dimen.y + win.dimen.h <= h - KEYBOARD, w .. ": above the keyboard for " .. text)
        check(win.dimen.x >= 0 and win.dimen.w <= w)
        -- One long name and path can take the room of two rows.
        local least = ({ [""] = 2, a = 2, zz = 0 })[text] or 1
        check(results(win) >= least, w .. ": rows above the keyboard for " .. text)
    end
    type_("s")
    local above = results(win)
    win:onBack()
    eq(results(win), most, w .. ": the most rows")
    check(above >= 1 and above < most, w .. ": fewer above the keyboard")
    local more
    for _, line in ipairs(lines(win)) do more = more or line:match("^(%d+) more%. Keep typing to narrow the list%.$") end
    check(tonumber(more), w .. ": says how many are not shown")
    check(win.dimen.y >= 0 and win.dimen.y + win.dimen.h <= h, w .. ": the whole window fits")
    panel:closeMenu()
    UI:runTicks()
end
T.finish()
