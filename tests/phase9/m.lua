-- run-host:
-- covers: docs/menu-redesign/panel.html KOBO-CUSTOMIZATIONS.md tests/render/phase9.sh
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/KoboMenuPanel.lua patches/kobo-menu-screens.lua patches/2-kobo-menu-panel.lua
-- covers: patches/kobo-menu-plan.lua settings/reader_menu_order.lua settings/filemanager_menu_order.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/absbrowse.lua forks/audiobook.koplugin/abscache.lua
-- covers: forks/audiobook.koplugin/absclient.lua forks/audiobook.koplugin/abssync.lua
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/speedprefs.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-theme-menu.lua
-- covers: docs/menu-redesign/tools/menuplan.py patches/kobo-menu-icons/SOURCE.txt
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Compare the live actions on each host, including actions added after the panel plan.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local H = env.hosts()
T.patch("2-kobo-menu-panel")
local Kobo = T.patch("KoboMenuPanel")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local plan = T.patch("kobo-menu-plan")
-- What KOReader registers for the other kind of book only, and the zoom modes and fonts drawn on Layout.
local other_kind = { cre = { "switch_zoom_mode", "panel_zoom_options", "djvu_render_mode", "page_overlap" },
    kopt = { "style_tweaks", "typography", "set_render_style", "typesetfootnotes", "change_font" } }
local on_layout = { cre = "change_font", kopt = "switch_zoom_mode" }
local function checkHost(kind)
    local home = kind == "home" or kind == "folder"
    local host = home and "home" or "reader"
    local ui = home and H.home_window(kind == "folder" and "/elsewhere" or "/home", kind == "folder" and 150 or nil)
        or H.reader(kind)
    local skip = {}
    for _, id in ipairs(plan[host].excluded) do
        if id ~= "favorites" and id ~= "speed_reading_module_perception_expander" then skip[id] = true end
    end
    for _, id in ipairs(other_kind[kind] or {}) do skip[id] = true end
    local tree, ids = env.tree(home and "filemanager" or "reader", skip, {
        unfamiliar = { text = "Unfamiliar action" },
        hinted = { text = "Hinted action", sorting_hint = "more_tools" },
    })
    ids.physical_buttons_setup.sub_item_table = {
        { text = "Disable key repeat", checked = false },
        { text = "Invert page-turn buttons", checked = false },
    }
    ids.font_ui_fallbacks.sub_item_table_func = function()
        return { { text = "About additional UI fallback fonts" }, { text = "Font choice" } }
    end
    ui.menu.tab_item_table = tree
    ids.history.hold_callback = function() return "held" end
    ids.history.enabled_func = function() return false end
    local panel = env.showPanel(Kobo, Screens, host, ui, 1, tree)
    -- Opening a result must stop at the containing page, never execute it.
    for _, hit in ipairs(panel:search("")) do
        T.check(panel:openMenu(hit[3]), kind .. " unreachable result " .. hit[4])
    end
    panel:switchMenuTab(1)
    local names, icons, reached = {}, {}, {}
    for i, tab in ipairs(panel.tab_item_table) do
        names[i], icons[i] = tab.kobo_caption, tab.kobo_icon
    end
    env.walk(panel.tab_item_table, function(row, path)
        if row.id then
            T.check(not reached[row.id], kind .. " duplicate " .. row.id)
            reached[row.id] = row
            if os.getenv("FERN_MENU_ROUTES") then print("M_ROUTE", kind, row.id, table.concat(path, " › ")) end
        end
    end)
    T.eq(table.concat(names, "/"), home and "Home/Audio/Accounts/Settings/More"
        or "Book/Layout/Audio/Accounts/Settings/More", kind .. " categories")
    T.eq(table.concat(icons, "/"), home and "grid/headphones/account/gear/ellipsis"
        or "book/type/headphones/account/gear/ellipsis", kind .. " rail icons")
    T.check(panel.exit_item == ids.exit and not reached.exit, "Exit stays on the rail")
    T.check(reached.history.hold_callback() == "held" and not reached.history.enabled_func(), "native hold and condition")
    T.check(not reached.history.kobo_plain_action and not reached.collections.kobo_plain_action,
        "Recently opened and Collections & favorites have page arrows")
    if home then
        T.check(reached.cloud_storage.kobo_plain_action and not reached.cloudstorage.kobo_plain_action,
            "only the native cloud command opens directly")
    end
    T.check(reached.unfamiliar and reached.hinted, "plugins stay reachable")
    T.check(ids.favorites and (home or ids.speed_reading_module_perception_expander), "removed rows registered in fixture")
    env.settings.storyteller_sync = { server_url = "fixture", auth_token = "fixture" }
    T.eq(reached.storyteller_sync.mandatory_func(), "Signed in", "signed in status")
    T.check(reached.storyteller_sync.kobo_mark_func and reached.storyteller_sync.kobo_mark_func(), "signed in check mark")
    env.settings.storyteller_sync = nil
    T.eq(reached.storyteller_sync.mandatory_func(), "Signed out", "live sign-out mark")
    ui.storytellersync = { device_auth_polling = true }
    T.eq(reached.storyteller_sync.mandatory_func(), "Waiting for approval…", "pending approval")
    ui.storytellersync = nil
    T.check(not reached.favorites and not reached.speed_reading_module_perception_expander, "approved removals")
    T.check(reached.collections and reached.audiobook_bluetooth, "combined page and Bluetooth settings")
    if home then T.check(reached.cloud_storage and reached.cloudstorage and reached.file_search, "both clouds and File search") end
    local function placed(item)
        if item.id == "exit" or item.id == "favorites" or item.id == on_layout[kind] or item.id == "speed_reading_module_perception_expander"
                or reached[item.id] then return true end
        if not item.sub_item_table or item.callback then return false end
        for _, child in ipairs(item.sub_item_table) do if not placed(child) then return false end end
        return true
    end
    for id, item in pairs(ids) do
        if item.text then T.check(placed(item), kind .. " missing " .. id) end
        if reached[id] then T.check(env.native(reached[id]) == item, id .. " must retain its original action") end
    end
    panel:closeMenu()
    local opened, done
    local pages = package.loaded.fern_panel_pages
    local search_page = pages.search
    pages.search = { open = function(owner, callback) opened, done = owner, callback end }
    ui.menu:onMenuSearch()
    T.check(opened and opened == ui._kobo_panel and not ui.menu.menu_container, "gesture uses the panel")
    T.check(opened.cur_tab == 1, "normal open starts at first category")
    opened:switchMenuTab(#opened.tab_item_table)
    opened:onMenuSelect(opened.item_table[1])
    T.check(opened == ui._kobo_panel, "More and the gesture use the same search")
    require("ffi/utf8proc").lowercase = string.lower
    local found = opened:search("bluetooth settings")
    T.eq(#found, 1, "one Bluetooth route")
    T.check(opened:openMenu(found[1][3]) and opened:pageTitle() == "Connections", "search navigates to the owning page")
    opened:onBack()
    T.eq(opened:pageTitle(), "Settings", "nested Back")
    opened:closeMenu()
    done()
    T.check(not ui._kobo_panel and not opened.queued, "late return does not reopen the panel")
    pages.search = search_page
    if not home then
        local count = #H.dialogs
        ui:handleEvent(env.Event:new("ShowConfigMenu"))
        T.eq(#H.dialogs, count, "Show bottom menu leaves the old controls closed")
        T.eq(ui._kobo_panel.item_table.kobo_key, "text", kind .. " starts on Layout")
        if kind == "cre" then
            local layout = ui._kobo_panel
            local hits = layout:search("link top and bottom margins")
            T.eq(#hits, 1, "the margins switch is in the live panel")
            T.check(layout:openMenu(hits[1][3]))
            local row
            for _, item in ipairs(layout.item_table) do
                if item.menu_item_id == "kobo_option:sync_t_b_page_margins" then row = item end
            end
            T.check(row and row.hold_callback, "the margins switch keeps its help")
            local linked
            function ui:onSyncPageTopBottomMargins(value) linked = value end
            for i = 2, 1, -1 do
                row.sub_item_table_func()[i].callback()
                env.UI:runTicks()
                T.eq(linked, i == 2, "the native margin event receives the choice")
            end
        end
        ui._kobo_panel:closeMenu()
    end
end
for _, kind in ipairs{ "home", "folder", "cre", "kopt" } do checkHost(kind) end

local function byName(rows, name)
    for _, row in ipairs(rows) do if env.text(row) == name then return row end end
end

-- The gallery gives callback-driven pages the same arrow as submenus.
do
    local function command() end
    local manage = { text_func = function() return "Manage dictionaries: 2/3" end,
        enabled_func = function() return true end, keep_menu_open = true, callback = command }
    local panel = env.showPanel(Kobo, Screens, "home", H.home_window(), 3, { {
        { id = "opds", text = "OPDS catalog", callback = command },
        { id = "wallabag", text = "Wallabag", sub_item_table = { { text = "Settings" } } },
        { id = "dictionary_lookup_history", text = "History", callback = command },
        { id = "cloud_storage", text = "Cloud storage", callback = command },
        { id = "dictionary_settings", text = "Dictionary settings", sub_item_table = {
            manage, { text_func = function() return "Dictionary font size" end, keep_menu_open = true, callback = command },
        } },
    } })
    local function hasArrow(label)
        local row = assert(env.rowNamed(panel, label), label)
        for _, part in ipairs(row.parts) do
            if (part.widget.file or ""):match("/arrow%.svg$") then return true end
        end
        return false
    end
    T.check(not hasArrow("Cloud storage"), "direct cloud command has no arrow")
    panel:onMenuSelect(byName(panel.item_table, "Catalogs & articles"))
    T.check(hasArrow("OPDS catalog"), "OPDS catalog has a page arrow")
    panel:switchMenuTab(5)
    panel:onMenuSelect(byName(panel.item_table, "Words & translation"))
    panel:onMenuSelect(byName(panel.item_table, "Dictionary settings"))
    T.check(hasArrow("Manage dictionaries: 2/3"), "dictionary manager has a page arrow")
    T.check(not hasArrow("Dictionary font size") and not manage.kobo_chevron, "dialog and stock row unchanged")
    panel:closeMenu()
end

-- Dynamic pages must re-evaluate their own child list on display changes.
do
    local ui = H.reader("cre")
    local inverted = { text = "Invert page-turn buttons", checked = false }
    local repeatKey = { text = "Disable key repeat", checked = true }
    local font = { text = "Noto Serif" }
    local tree = { {
        { id = "physical_buttons_setup", text = "Physical buttons setup", sub_item_table = {
            { text = "Physical buttons", sub_item_table = { inverted } }, repeatKey } },
        { id = "font_ui_fallbacks", text = "Additional UI fallback fonts", sub_item_table_func = function()
            return { { text = "About additional UI fallback fonts" }, font }
        end },
        { id = "open_previous_document", text_func = function() return "Open previous document" end },
        { id = "style_tweaks", text = "Blocked", enabled_func = function() return false end,
            sub_item_table = { { text = "Unreachable choice" } } },
    } }
    local panel = env.showPanel(Kobo, Screens, "reader", ui, 1, tree)
    T.eq(#panel:search("unreachable choice"), 0, "no search results beneath disabled parents")
    T.eq(#panel:search("continue reading"), 1, "previous document has the chosen name")
    local function children(label)
        local found
        env.walk(panel.tab_item_table, function(row)
            if env.text(row) == label then found = row end
        end)
        return found and (found.sub_item_table_func and found.sub_item_table_func() or found.sub_item_table) or {}
    end
    local buttons = children("Controls")
    T.check(#buttons == 2 and env.text(buttons[1]) == inverted.text and env.text(buttons[2]) == repeatKey.text,
        "Physical buttons shows both controls in order")
    local fonts = children("System & language")
    T.check(#fonts == 2 and env.text(fonts[1]) == "Choose fallback fonts" and env.text(fonts[2]) == "About fallback fonts"
        and fonts[1].sub_item_table_func()[1] == font, "fallback font actions and native choices")
    panel:closeMenu()
end

for _, kind in ipairs{ "cre", "kopt" } do
    local ui = H.reader(kind)
    local calls = 0
    function ui.menu:onShowCloudStorage() calls = calls + 1 end
    local panel = env.showPanel(Kobo, Screens, "reader", ui, 4, { {} })
    local cloud = byName(panel.item_table, "Cloud storage")
    if cloud then panel:onMenuSelect(cloud) end
    T.eq(calls, 1, "native cloud browser in " .. kind)
    panel:closeMenu()
end

do
    local panel = env.showPanel(Kobo, Screens, "home", H.home_window(), 2, { {} })
    T.check(#panel.item_table > 0 and panel.item_table[1].kobo_widget, "missing audio plugin has an explanation")
    panel:closeMenu()
end

-- Native nested entries. Their stock parents must not be edited in place.
do
    local ui = H.home_window()
    H.FileManager.instance = ui
    env.inert("ui/screensaver")
    local wallpaper = dofile(T.stock() .. "/frontend/ui/elements/screensaver_menu.lua")
    local activation = dofile(T.stock() .. "/frontend/ui/elements/menu_activate.lua")
    local clear = { text = "Clear history of deleted files" }
    local freeze = { text = "Freeze last read date of finished books" }
    local history = { text = "History settings", sub_item_table = { clear, freeze } }
    local tree = env.tree("filemanager", nil, {
        menu_activate = activation, screensaver = { text = "Screen", sub_item_table = wallpaper },
        filebrowser_settings = { text = "Files", sub_item_table = { history, { text = "List settings" } } },
        library_list_settings = { text = "List settings" },
        storage = { text = "Storage" },
    })
    local panel = env.showPanel(Kobo, Screens, "home", ui, 1, tree)
    T.eq(env.text(panel.item_table[#panel.item_table]), "Storage", "Storage ends the Home category")
    for _, removed in ipairs{ "clear history of deleted files", "auto-show bottom menu", "perception expander" } do
        T.eq(#panel:search(removed), 0, removed)
    end
    T.eq(#panel:search("list settings"), 1, "one List settings")
    T.eq(#panel:search("freeze last"), 1, "adjacent history switch")
    T.eq(#history.sub_item_table, 2, "stock history stays intact")
    T.eq(#activation.sub_item_table, 3, "stock recovery stays intact")
    env.settings.screensaver_type = "document_cover"
    env.settings.screensaver_stretch_images = false
    T.eq(#panel:search("custom image fill"), 0, "no selected image")
    env.settings.screensaver_document_cover = T.stock() .. "/resources/koreader.png"
    env.settings.screensaver_dir = T.stock() .. "/resources"
    local util = require("util")
    local oldFind, oldRegistry = util.findFiles, package.loaded["document/documentregistry"]
    local names = { "._sample.png", "readme.txt" }
    util.findFiles = function(dir, cb, recursive)
        T.check(not recursive and dir == env.settings.screensaver_dir, "only selected folder")
        for _, name in ipairs(names) do cb(dir .. "/" .. name, name) end
    end
    package.loaded["document/documentregistry"] = { isImageFile = function(_, path) return path:match("%.png$") end }
    env.settings.screensaver_type = "random_image"
    T.eq(#panel:search("custom image fill"), 0, "no eligible random image")
    names[3] = "sample.png"
    env.settings.screensaver_type = "document_cover"
    env.settings.screensaver_stretch_images = nil
    T.eq(#panel:search("custom image fill"), 0, "unset stretch is full stretch")
    env.settings.screensaver_stretch_images = true
    env.settings.screensaver_stretch_limit_percentage = 8
    T.eq(#panel:search("custom image fill"), 1, "limited stretch may show a border")
    env.settings.screensaver_stretch_limit_percentage = nil
    local found = panel:search("wallpaper options")[1]
    panel:openMenu(found[3])
    panel:onMenuSelect(byName(panel.item_table, "Wallpaper options"))
    env.settings.screensaver_stretch_images = false
    panel:updateItems()
    local labels = {}
    for i, row in ipairs(panel.item_table) do labels[i] = env.text(row) end
    T.eq(table.concat(labels, "|"), "Skip the book cover|Cover stretch limit|Rotate cover for best fit|Custom image fill|Wake message|Custom images",
        "wallpaper order and inline refresh")
    env.settings.screensaver_img_background = "white"
    local fill = byName(panel.item_table, "Custom image fill")
    T.check(fill and fill.mandatory_func and fill.mandatory_func() == "White fill", "show the actual fill choice")
    env.settings.screensaver_type = "disable"
    panel:updateItems()
    for _, name in ipairs{ "Cover stretch limit", "Rotate cover for best fit" } do
        local row = byName(panel.item_table, name)
        T.check(row and row.enabled_func and not row.enabled_func(), name .. " inherits the native condition")
    end
    T.check(not byName(panel.item_table, "Custom image fill"), "hide fill immediately")
    for _, mode in ipairs{ "cover", "random_image", "document_cover", "disable" } do
        env.settings.screensaver_type = mode
        env.settings.screensaver_stretch_images = false
        local custom = mode == "random_image" or mode == "document_cover"
        T.eq(#panel:search("custom image fill"), custom and 1 or 0, "fill with " .. mode)
        env.settings.screensaver_stretch_images = true
        T.eq(#panel:search("custom image fill"), 0, "full stretch has no border")
    end
    util.findFiles, package.loaded["document/documentregistry"] = oldFind, oldRegistry
    panel:closeMenu()
end

-- Wide Settings reads down each column. The page owner receives one live
-- request. Late returns after a second open or dismissal do no work.
do
    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_CLOCKWISE)
    local ui = H.home_window()
    local calls = {}
    package.loaded.fern_panel_pages = { storage = { open = function(panel, done)
        calls[#calls + 1] = done
    end, status = function() return "9 GB available" end } }
    local panel = env.showPanel(Kobo, Screens, "home", ui, 4)
    local rows = panel.parts.rows
    T.check(rows[5].x > rows[1].x and rows[5].y == rows[1].y and panel.page_num == 1, "wide Settings")
    panel:switchMenuTab(1)
    local storage = byName(panel.item_table, "Storage")
    T.check(storage.kobo_icon == "hard-drive" and storage.mandatory_func() == "9 GB available", "Storage says the free space")
    panel:onMenuSelect(storage)
    panel:onMenuSelect(storage)
    calls[1]()
    T.check(not panel.queued, "superseded return")
    calls[2]()
    T.check(panel.queued, "current page refreshes")
    panel:closeMenu()
    env.UI:runTicks()
    T.check(not panel.queued, "no refresh after closing")
    local fallback = env.showPanel(Kobo, Screens, "home", ui, 1)
    package.loaded.fern_panel_pages.storage.open = function() return false end
    fallback:onMenuSelect(byName(fallback.item_table, "Storage"))
    T.check(not byName(fallback.item_table, "Storage"), "declined provider without a fallback is hidden")
    fallback:closeMenu()
    package.loaded.fern_panel_pages = nil
    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_UPRIGHT)
end

-- Real registration, without initializing radios or opening any media.
do
    package.loaded.audiobook_gettext = require("gettext")
    local App = dofile(T.plugin() .. "/main.lua")
    T.upvalue(T.upvalue(App.isCornerSpeedShown, "speedPrefs"), "PLUGIN_PATH", T.plugin() .. "/")
    T.upvalue(App.addToMainMenu, "MenuBuilder", {})
    T.upvalue(App.addToMainMenu, "T", require("ffi/util").template)
    local ui = H.reader("cre")
    local plugin = setmetatable({ ui = ui, path = T.plugin(), _init_ok = true, media_sync = {} }, { __index = App })
    local saved = {}
    function plugin:getSetting(k, default) if saved[k] ~= nil then return saved[k] end return default end
    function plugin:setSetting(k, value) saved[k] = value end
    function plugin:_hasMediaOverlays() return false end
    function plugin:_narrationPlayer() return self.media_sync.playback_bar end
    local scans = 0
    function plugin:_overlayCacheUsage() scans = scans + 1 end
    plugin._page_buttons = dofile(T.plugin() .. "/pagebuttons.lua")
    ui.audiobook = plugin
    local items = {}
    plugin:addToMainMenu(items)
    items.audiobook.id = "audiobook"
    local panel = env.showPanel(Kobo, Screens, "reader", ui, 3, { { items.audiobook } })
    T.eq(scans, 0, "menu construction does not scan audio storage")
    T.check(byName(panel.tab_item_table[4], "Audiobookshelf"), "Audiobookshelf in Accounts")
    local chapters = byName(panel.item_table, "Audio chapters")
    T.check(chapters and chapters.mandatory_func and chapters.mandatory_func() == chapters.help_text,
        "inactive chapters show the reason beside the label")
    plugin.media_sync.state, plugin.media_sync.playback_bar = "playing", {}
    T.check(chapters.enabled_func() and not chapters.mandatory_func(), "hide help when chapters can open")
    plugin.media_sync.state, plugin.media_sync.playback_bar = "stopped", nil
    local playback = byName(panel.item_table, "Playback & recordings")
    local list = playback.sub_item_table_func()
    local support = byName(panel.tab_item_table[6], "Support & diagnostics").sub_item_table_func()
    local recorder = byName(support, "Session recorder").sub_item_table_func()
    local diagnostics = byName(list, "Audio cache & support").sub_item_table_func()
    T.check(byName(recorder, "Start session recorder").kobo_plain_action, "session recorder is a command")
    T.check(byName(diagnostics, "Generate bug report").kobo_plain_action, "bug report is a command")
    local oldPlay = byName(list, "Play a read-along book")
    for _, label in ipairs{ "Play a read-along book", "Play a separate recording", "Start a playlist" } do
        local row = byName(list, label)
        T.check(row and row.kobo_plain_action, label .. " has no arrow")
    end
    local starts, expands = 0, 0
    function plugin:startMediaPlayback() starts = starts + 1 end
    function plugin:openNarrationPlayer() expands = expands + 1 return self:_narrationPlayer() ~= nil end
    local function playing(on)
        plugin.media_sync.state = on and "playing" or "stopped"
        plugin.media_sync.playback_bar = on and { playback_speed = 1 } or nil
        panel:refreshNarrationCard()
    end
    panel:onMenuSelect(playback)
    playing(true)
    T.check(not byName(panel.item_table, "Play a read-along book"), "play command disappears during playback")
    panel:onBack()
    local previous = byName(panel.item_table, "Open the player")
    T.check(previous and env.rowNamed(panel, "Audio chapters").enabled, "player and chapters become available")
    playing(false)
    T.check(not byName(panel.item_table, "Open the player") and not env.rowNamed(panel, "Audio chapters").enabled,
        "stopping updates Audio")
    if previous then panel:onMenuSelect(previous) end
    T.check(starts == 0 and expands == 0 and not panel.closed, "stale Open cannot restart narration")
    playing(true)
    panel:onMenuSelect(oldPlay)
    T.check(starts == 0 and expands == 0 and not panel.closed, "stale Play cannot open the player")
    playing(false)
    local buttons = byName(panel.item_table, "Page & headphone buttons")
    panel:onMenuSelect(buttons)
    local rows = panel.item_table
    T.eq(env.text(rows[3]), "Act on button down", "switch before hold")
    T.check(not rows[4].enabled_func(), "hold disabled by default")
    rows[3].callback()
    T.check(rows[4].enabled_func(), "hold enabled on release")
    rows[1].callback()
    T.check(not rows[4].enabled_func(), "hold disabled when audio control is off")
    panel:onBack()
    T.check(byName(panel.item_table, "Sleep timer") and byName(panel.item_table, "Player settings"), "timer and settings")
    panel:onMenuSelect(byName(panel.item_table, "Playback & recordings"))
    T.check(byName(panel.item_table, "Playback speed") and byName(panel.item_table, "Play a read-along book"), "playback rows")
    panel:onMenuSelect(byName(panel.item_table, "Playback speed"))
    local link = byName(panel.item_table, "Speed button")
    T.check(link and not link.checked_func and link.sub_item_table_func, "speed page has a link")
    if link then
        panel:onMenuSelect(link)
        T.eq(panel:pageTitle(), "Minified player", "link destination")
        local toggle = byName(panel.item_table, "Speed button")
        T.check(toggle.checked_func(), "single switch")
        panel:onMenuSelect(toggle)
        T.check(not toggle.checked_func(), "switch changed")
        T.eq(link.mandatory_func(), "Off, in Minified player", "link follows the switch")
        panel:onBack()
        T.eq(panel:pageTitle(), "Playback speed", "return to dial")
    end
    panel:onBack()
    local pdf = H.reader("kopt")
    pdf.audiobook = plugin
    local other = env.showPanel(Kobo, Screens, "reader", pdf, 3, { { items.audiobook } })
    local recordings = byName(other.item_table, "Playback & recordings")
    T.check(byName(recordings.sub_item_table_func(), "Playback speed"), "PDF playback speed")
    other:closeMenu()
    local behavior = byName(panel.item_table, "Playback behavior")
    T.check(byName(behavior.sub_item_table_func(), "Keep playing when lid is closed"), "sleep cover choice retained")
    for _, name in ipairs{ "speaker playback", "audio output", "highlight words", "auto-advance pages",
            "highlight sentences", "pause reading when", "change speed without", "large player bar" } do
        T.eq(#panel:search(name), 0, name)
    end
    panel:closeMenu()
    -- The player can disappear while closing the panel, even after the
    -- tap passed its live-state guard. Never reinterpret Open as Play.
    plugin.media_sync.state, plugin.media_sync.playback_bar = "playing", { playback_speed = 1 }
    function plugin:openNarrationPlayer() expands = expands + 1 return false end
    local active = env.showPanel(Kobo, Screens, "reader", ui, 3, { { items.audiobook } })
    active:onMenuSelect(byName(active.item_table, "Open the player"))
    T.check(expands == 1 and starts == 0, "failed expansion never starts narration")
end
-- Generate the icon inventory into a scratch directory, never the checkout.
do
    local out = T.folder()
    local function quote(str) return "'" .. str:gsub("'", "'\\''") .. "'" end
    local code = [[
import pathlib, runpy, sys
f = runpy.run_path(sys.argv[1])["write_icons"]
out = pathlib.Path(sys.argv[2])
(out/"kobo-menu-icons/muted").mkdir(parents=True)
f.__globals__["OUT"] = out/"plan.lua"
f()
]]
    local path = T.repo .. "/docs/menu-redesign/tools/menuplan.py"
    local cmd = "python3 -c " .. quote(code) .. " " .. quote(path) .. " " .. quote(out)
    io.stdout:flush()
    T.eq(os.execute(cmd), 0, "generate icons in an empty folder")
    local function read(name)
        local f = assert(io.open(name))
        local data = f:read("*a")
        f:close()
        return data
    end
    local generated = read(out .. "/kobo-menu-icons/SOURCE.txt")
    T.eq(generated, read(T.repo .. "/patches/kobo-menu-icons/SOURCE.txt"), "regeneration keeps every source")
    for _, marker in ipairs{ "fern-usb-session.png", "fern-tab-icon.png", "warning (ink)", "menus.html", "audioshelf", "repeat" } do
        T.check(generated:find(marker, 1, true), "source includes " .. marker)
    end
end
do
    local function read(file)
        local f = assert(io.open(T.repo .. "/" .. file))
        local text = f:read("*a")
        f:close()
        return text
    end
    local data = read("docs/menu-redesign/panel.html")
    for _, label in ipairs{ "Dot leaders", "Shrink bookmark font size to fit more text", "Show in items",
            "Show separator between items", "Show highlight colors", "Also show default highlight color",
            "Books per calendar day", "Show hourly histogram in calendar days", "Document setting overrides" } do
        T.check(not data:find(label, 1, true), label)
    end
    local _, rows = read("KOBO-CUSTOMIZATIONS.md"):gsub("| Find in book |", "")
    T.eq(rows, 1)
    T.check(read("tests/render/phase9.sh"):find('FreeSerif.ttf" "$stage/fern-render-fonts/"', 1, true))
end
T.finish()
