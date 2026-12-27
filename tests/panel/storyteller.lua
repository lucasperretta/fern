-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- covers: patches/KoboMenuPanel.lua patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- The Storyteller row under Accounts, on Home and in a book. A book's page is Storyteller
-- Sync's own submenu; Home, where KOReader starts no instance of the plugin, offers the rows that work
-- without a book through a stand-in instance. Covered: signing in and out and a new server address from Home,
-- the sync settings, a sign-in still waiting when the panel closes, and no row at all when the plugin, its rows
-- or the module are missing. Storyteller Sync is not in this repository: pluginClass() has its row labels, row
-- fields and account calls.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, stored = T.check, env.settings
local flushes = 0
function G_reader_settings:flush() flushes = flushes + 1 end

-- ── The plugin's class, as far as the panel sees it ─────────────────────
local shown = {}      -- what the plugin showed: dialogs and messages
local registered = 0  -- reader event registrations (a book only)
local polls = 0       -- rounds of the sign-in's wait for approval
local UIManager = env.UI
local SERVER, OTHER_SERVER, TOKEN = "https://storyteller.invalid", "https://other.invalid", "fixture-token"

local function pluginClass()
    local Class = env.WidgetContainer:extend{ name = "storytellersync", is_doc_only = true }
    Class.default_settings = { server_url = nil, auth_token = nil, auto_sync = false, pages_before_update = 5,
        sync_forward = 1, sync_backward = 3 }
    function Class:init()
        local upgraded = G_reader_settings:readSetting("storyteller_sync") ~= nil
        self.settings = G_reader_settings:readSetting("storyteller_sync", self.default_settings)
        self:migrateAutoSync(upgraded)
        self:applyAutoSync()
        self.book_sync = { active = true, cancelKeepKobo = function() end, cancelAuto = function() end }
    end
    function Class:isLoggedIn() return self.settings.server_url and self.settings.auth_token end
    function Class:migrateAutoSync(upgraded)
        local settings = self.settings
        if settings.auto_sync_migrated then return end
        if upgraded and settings.auto_sync_choice == nil and settings.auto_sync == true then
            settings.auto_sync_choice = true
        end
        settings.auto_sync_migrated = true
    end
    function Class:wantsAutoSync() return self.settings.auto_sync_choice ~= false end
    function Class:applyAutoSync()
        self.settings.auto_sync = self:wantsAutoSync() and self:isLoggedIn() and true or false
    end
    function Class:registerEvents()
        self:applyAutoSync()
        registered = registered + 1
        self.onPageUpdate = function() end
    end
    function Class:accountChanged()
        self.book_sync:cancelAuto()
    end
    -- StorytellerAuth.startLogin: needs the server address, then waits for approval.
    local function startLogin(plugin, menu)
        if not plugin.settings.server_url then
            shown[#shown + 1] = { text = "Please set the server URL first." }
            return
        end
        -- The wait for approval: a task kept on the instance that schedules
        -- itself again each round. Only Cancel, approval, a refusal or the
        -- time limit end it; closing the dialog by a tap outside does not.
        plugin.device_auth_polling = true
        plugin.device_auth_poll_task = function()
            if not plugin.device_auth_polling then return end
            polls = polls + 1
            UIManager:scheduleIn(5, plugin.device_auth_poll_task)
        end
        UIManager:scheduleIn(5, plugin.device_auth_poll_task)
        shown[#shown + 1] = { login = true, plugin = plugin, approve = function(token)
            plugin.book_sync:cancelKeepKobo()
            plugin.settings.auth_token = token
            plugin:accountChanged()
            plugin:registerEvents()
            if menu then menu:updateItems() end
            plugin.device_auth_polling = false
        end }
    end
    local function logout(plugin, menu)
        plugin.book_sync:cancelKeepKobo()
        plugin.settings.auth_token = nil
        plugin.settings.auto_sync = false
        plugin:accountChanged()
        plugin:registerEvents()
        if menu then menu:updateItems() end
        shown[#shown + 1] = { text = "Logged out of Storyteller." }
    end
    function Class:showServerUrlDialog()
        shown[#shown + 1] = { server = true, input = self.settings.server_url or "https://", ok = function(url)
            if url ~= self.settings.server_url then
                self.book_sync:cancelKeepKobo()
                self.settings.server_url = url
                self:accountChanged()
            end
        end }
    end
    function Class:getSubMenuItems()
        return {
            { text = "Server URL", keep_menu_open = true, callback = function() self:showServerUrlDialog() end },
            {
                text_func = function() return self:isLoggedIn() and "Logout" or "Login" end,
                keep_menu_open = true,
                callback_func = function()
                    if self:isLoggedIn() then return function(menu) logout(self, menu) end end
                    return function(menu) startLogin(self, menu) end
                end,
                separator = true,
            },
            {
                text = "Sync on open and close",
                checked_func = function() return self.settings.sync_on_book_boundaries ~= false end,
                callback = function()
                    self.settings.sync_on_book_boundaries = self.settings.sync_on_book_boundaries == false
                end,
            },
            {
                text = "Automatically sync",
                checked_func = function() return self:wantsAutoSync() end,
                callback = function()
                    self.settings.auto_sync_choice = not self:wantsAutoSync()
                    self:registerEvents()
                end,
            },
            {
                text_func = function()
                    local period = self.settings.pages_before_update
                    if period and period > 0 then return "Sync every # pages (" .. period .. ")" end
                    return "Sync every # pages (disabled)"
                end,
                enabled_func = function() return self.settings.auto_sync end,
                keep_menu_open = true,
                callback = function(menu)
                    shown[#shown + 1] = { spin = true, set = function(value)
                        self.settings.pages_before_update = value > 0 and value or nil
                        if menu then menu:updateItems() end
                    end }
                end,
                separator = true,
            },
            { text = "Sync now", enabled_func = function() return self:isLoggedIn() end, callback = function() end },
            { text = "Push progress now", enabled_func = function() return self:isLoggedIn() end,
                callback = function() end },
            { text = "Pull progress now", enabled_func = function() return self:isLoggedIn() end,
                callback = function() end, separator = true },
            {
                -- Reads the open book: fails without one.
                text_func = function()
                    local uuid = self.ui.doc_settings:readSetting("storyteller_book_uuid")
                    return uuid and "Book Linked (" .. uuid:sub(1, 8) .. ")" or "Link this book"
                end,
                enabled_func = function() return self:isLoggedIn() end,
                callback = function() end,
            },
        }
    end
    return Class
end

local Class
local loader = {}
package.loaded.pluginloader = loader
-- A new install: nothing stored, and the plugin's class as loaded (its
-- default_settings table is the one KOReader stores, as with the real plugin).
local function fresh()
    stored.storyteller_sync = nil
    Class = pluginClass()
    loader.enabled_plugins = { { name = "coverbrowser" }, Class }
end
fresh()

local Kobo = T.patch("KoboMenuPanel")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local Plan = Kobo.plan or T.patch("kobo-menu-plan")
local Account = Kobo.storyteller
check(type(Account) == "table" and Account.homeRow, "the panel loads FernStorytellerAccount.lua")

local function set(list)
    local s = {}
    for _, id in ipairs(list) do s[id] = true end
    return s
end

local function labels(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = env.text(item) or "?" end
    return table.concat(out, " · ")
end

local function byText(list, text)
    for i, item in ipairs(list) do
        if env.text(item) == text then return item, i end
    end
end

local function open(item)
    return item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
end

-- A TouchMenu tap (stock onMenuSelect): the row's callback gets the menu.
local function tap(item, menu)
    local callback = item.callback_func and item.callback_func() or item.callback
    callback(menu)
    if item.checked_func and menu then menu:updateItems() end
end

local function newMenu()
    local menu = { updates = 0 }
    function menu:updateItems() self.updates = self.updates + 1 end
    return menu
end

local function tabNamed(tabs, key)
    for _, tab in ipairs(tabs) do
        if tab.kobo_key == key then return tab end
    end
end

-- Home's catalog controller: records what the stored sign-in was at each refresh.
local function newController()
    local controller = { calls = {} }
    function controller:refresh(manual)
        local settings = stored.storyteller_sync or {}
        self.calls[#self.calls + 1] = { manual = manual, server = settings.server_url, token = settings.auth_token }
    end
    return controller
end

-- The project's menu order names storyteller_sync for Home too, but the plugin
-- registers nothing there (no instance): the Home tree has no such item,
-- unless `live` supplies one.
local function buildHome(panel, controller, screens, live)
    local ui = { file_chooser = { path = "/home", _storyteller_home = controller } }
    local skip = set(Plan.home.excluded)
    if not live then skip.storyteller_sync = true end
    local tree = env.tree("filemanager", skip, live and { storyteller_sync = live } or nil)
    local tabs = (panel or Kobo).build("home", ui, tree, { tabs = (screens or Screens).home(ui) })
    local more = tabNamed(tabs, "more")
    local services = tabNamed(tabs, "accounts")
    return { ui = ui, tabs = tabs, more = more, services = services, page = services }
end

local function buildReader(kind, with_plugin)
    local ui = env.document(kind)
    ui.doc_settings = { readSetting = function() end }
    local skip, extra = set(Plan.reader.excluded), nil
    local rows
    if with_plugin then
        local instance = Class:new{ ui = ui }
        rows = instance:getSubMenuItems()
        extra = { storyteller_sync = { text = "Storyteller sync", sub_item_table = rows } }
    else
        skip.storyteller_sync = true
    end
    local tree = env.tree("reader", skip, extra)
    local holder = {}
    local tabs = Kobo.build("reader", ui, tree, { tabs = Screens.reader(ui, function() return holder.panel end),
        panel_ref = function() return holder.panel end })
    local more = tabNamed(tabs, "more")
    local services = tabNamed(tabs, "accounts")
    return { ui = ui, tabs = tabs, more = more, services = services, page = services, rows = rows }
end

local HOME_ROWS = "Server URL · Login · Automatically sync · Sync every # pages (5)"
local BOOK_ROWS = "Server URL · Login · Sync on open and close · Automatically sync · Sync every # pages (5) · "
    .. "Sync now · Push progress now · Pull progress now · Link this book"

-- ── The plan ────────────────────────────────────────────────────────────
for _, host in ipairs{ "home", "reader" } do
    check(Plan[host].groups["Accounts"][1] == "storyteller_sync",
        host .. " plan: Storyteller is the first id of Accounts")
    check(Plan[host].groups["More › Storyteller"] == nil, host .. " plan: no More › Storyteller destination")
end

-- ── Home: the row and its page ──────────────────────────────────────────
local other_rows -- Accounts without Storyteller, for the fail-closed cases
do
    fresh()
    local controller = newController()
    local home = buildHome(nil, controller)
    check(labels(home.more):match("^Menu search · Reading statistics · Reading timer · "),
        "Home More keeps its rows: " .. labels(home.more))
    check(not byText(home.more, "Storyteller"), "Home More has no Storyteller row of its own")
    local row, at = byText(home.page or {}, "Storyteller")
    check(row and at == 1, "Home: Storyteller is the first row of Accounts: " .. labels(home.page or {}))
    other_rows = labels(home.page or {}):gsub("^Storyteller · ", "")
    check(other_rows:match("^Calibre · "), "Home: the other rows follow in their order: " .. other_rows)
    check(row and row.kobo_icon == "book-check", "Home: the row has the account glyph")
    check(row and row.menu_item_id == "kobo_native:storyteller_sync", "Home: the row has a stable id")
    check(stored.storyteller_sync == nil, "building the panel and opening Accounts stores nothing")
    check(#controller.calls == 0 and flushes == 0, "building the panel refreshes and saves nothing")

    local page = row and open(row) or {}
    check(labels(page) == HOME_ROWS, "Home page rows: " .. labels(page))
    check(page.kobo_title == "Storyteller", "the Home page is titled Storyteller")
    for _, name in ipairs{ "Sync now", "Push progress now", "Pull progress now", "Link this book",
        "Sync on open and close" } do
        check(not byText(page, name), "Home page leaves out " .. name)
    end
    check(open(row) == page, "the page is built once per panel")
    local settings = stored.storyteller_sync
    check(type(settings) == "table" and settings.pages_before_update == 5 and settings.sync_forward == 1
        and settings.auto_sync_migrated == true and settings.auto_sync == false,
        "opening the page stores the plugin's settings as its init does")

    -- The Home row draws as the book's row does: the account glyph at the row size.
    local panel = Kobo.Panel:new{ host = "home", ui = home.ui, tab_item_table = home.tabs }
    local drawn = Kobo.Row:new{ panel = panel, item = row, width = panel.content_w, height = panel.row_h }
    local icon = drawn.parts[1].widget
    check(icon.file and icon.file:match("/book%-check%.svg$") and icon.width == Kobo.u(21),
        "the Home row draws the account glyph at the standard row size")

    -- Sign in needs the server address first, as in a book.
    local menu = newMenu()
    shown = {}
    tap(byText(page, "Login"), menu)
    check(#shown == 1 and shown[1].text == "Please set the server URL first.", "Login without a server address asks for it")
    check(#controller.calls == 0, "nothing changed: no refresh")

    -- Server URL: the plugin's dialog; OK stores the address and refreshes Home.
    shown = {}
    tap(byText(page, "Server URL"), menu)
    check(#shown == 1 and shown[1].server and shown[1].input == "https://", "Server URL opens the plugin's dialog")
    shown[1].ok(SERVER)
    check(stored.storyteller_sync.server_url == SERVER, "the server address is stored")
    check(#controller.calls == 1 and controller.calls[1].server == SERVER and controller.calls[1].manual == false,
        "a new server address asks Home for its refresh, with the address already stored")
    check(flushes == 1, "the change is saved")
    shown[1].ok(SERVER)
    check(#controller.calls == 1, "the same address again changes nothing")

    -- Login: the plugin's flow; approval stores the sign-in and refreshes Home.
    shown = {}
    tap(byText(page, "Login"), menu)
    check(#shown == 1 and shown[1].login, "Login starts the plugin's sign-in")
    check(stored.storyteller_sync.auth_token == nil and #controller.calls == 1, "nothing stored before approval")
    local updates = menu.updates
    shown[1].approve(TOKEN)
    check(stored.storyteller_sync.auth_token == TOKEN, "the sign-in is stored")
    check(stored.storyteller_sync.auto_sync == true, "Automatically sync is on after sign-in, as the plugin stores it")
    check(#controller.calls == 2 and controller.calls[2].token == TOKEN and controller.calls[2].server == SERVER
        and controller.calls[2].manual == false, "a sign-in asks Home for its refresh, with the sign-in already stored")
    check(flushes == 2, "the sign-in is saved")
    check(menu.updates == updates + 1, "the page is redrawn after sign-in")
    check(labels(page) == "Server URL · Logout · Automatically sync · Sync every # pages (5)",
        "signed in: " .. labels(page))
    check(registered == 0, "Home registers no reader events")

    -- Sync every # pages and Automatically sync: the plugin's stored values.
    local period = page[4]
    check(period.enabled_func() == true, "Sync every # pages is enabled while Automatically sync is on")
    shown = {}
    tap(period, menu)
    check(#shown == 1 and shown[1].spin, "Sync every # pages opens the plugin's picker")
    shown[1].set(12)
    check(stored.storyteller_sync.pages_before_update == 12 and env.text(period) == "Sync every # pages (12)",
        "the interval is stored and shown")
    local auto = byText(page, "Automatically sync")
    check(auto.checked_func() == true, "Automatically sync shows on")
    tap(auto, menu)
    check(stored.storyteller_sync.auto_sync_choice == false and stored.storyteller_sync.auto_sync == false
        and auto.checked_func() == false, "switching Automatically sync off stores the choice")
    check(period.enabled_func() == false, "Sync every # pages is disabled with it")
    tap(auto, menu)
    check(stored.storyteller_sync.auto_sync_choice == true and stored.storyteller_sync.auto_sync == true,
        "switching it on again stores the choice")
    check(#controller.calls == 2, "sync settings do not refresh the catalog")

    -- A book opened later reads the same settings, already migrated.
    local instance = Class:new{ ui = env.document("cre") }
    check(instance.settings == stored.storyteller_sync and instance.settings.auth_token == TOKEN
        and instance.settings.auto_sync == true and instance.settings.pages_before_update == 12,
        "a book opened afterwards has the sign-in and settings made on Home")

    -- Another server address while signed in.
    shown = {}
    tap(byText(page, "Server URL"), menu)
    check(shown[1].input == SERVER, "the dialog shows the stored address")
    shown[1].ok(OTHER_SERVER)
    check(#controller.calls == 3 and controller.calls[3].server == OTHER_SERVER, "another address refreshes Home")

    -- Logout.
    shown = {}
    updates = menu.updates
    tap(byText(page, "Logout"), menu)
    check(stored.storyteller_sync.auth_token == nil and stored.storyteller_sync.auto_sync == false,
        "sign-out clears the stored sign-in")
    check(#controller.calls == 4 and controller.calls[4].token == nil and controller.calls[4].manual == false,
        "a sign-out asks Home for its refresh, with the sign-in already cleared")
    check(flushes == 4, "the sign-out is saved")
    check(menu.updates == updates + 1 and env.text(page[2]) == "Login", "the page shows Login again")
    check(shown[#shown].text == "Logged out of Storyteller.", "the plugin's own message")
    check(registered == 0, "Home registered no reader events through sign-in, settings and sign-out")
end

-- An upgrade: the plugin's own migration runs on Home too.
do
    fresh()
    stored.storyteller_sync = { server_url = SERVER, auth_token = TOKEN, auto_sync = true, pages_before_update = 5,
        sync_forward = 1, sync_backward = 3 }
    local home = buildHome(nil, newController())
    local page = open(byText(home.page, "Storyteller"))
    check(labels(page) == "Server URL · Logout · Automatically sync · Sync every # pages (5)",
        "signed in already: " .. labels(page))
    local settings = stored.storyteller_sync
    check(settings.auto_sync_choice == true and settings.auto_sync_migrated == true and settings.auto_sync == true,
        "a stored choice from an earlier build is kept, as the plugin's init keeps it")
end

-- A plugin entry registered on Home (not so today) is used as it is, once.
do
    fresh()
    local live = { text = "Storyteller sync", sub_item_table = { { text = "Live row", callback = function() end } } }
    local home = buildHome(nil, newController(), nil, live)
    local row, at = byText(home.page or {}, "Storyteller")
    check(row and at == 1 and env.native(row) == live and labels(open(row)) == "Live row",
        "a live Storyteller entry on Home is the row: " .. labels(home.page or {}))
    local count = 0
    for _, item in ipairs(home.page or {}) do
        if env.text(item) == "Storyteller" then count = count + 1 end
    end
    check(count == 1 and stored.storyteller_sync == nil, "and there is one Storyteller row")
end

-- Outside Home (another folder: no controller) and with a failing refresh.
do
    fresh()
    local home = buildHome(nil, nil)
    local page = open(byText(home.page, "Storyteller"))
    shown = {}
    local ok = pcall(function()
        tap(byText(page, "Server URL"), newMenu())
        shown[1].ok(SERVER)
    end)
    check(ok and stored.storyteller_sync.server_url == SERVER, "without Home's controller the address is still stored")

    fresh()
    local broken = { refresh = function() error("refresh failed") end }
    home = buildHome(nil, broken)
    page = open(byText(home.page, "Storyteller"))
    shown = {}
    ok = pcall(function()
        tap(byText(page, "Server URL"), newMenu())
        shown[1].ok(SERVER)
        tap(byText(page, "Login"), newMenu())
        shown[2].approve(TOKEN)
    end)
    check(ok and stored.storyteller_sync.auth_token == TOKEN, "a failing Home refresh does not undo or break the sign-in")
end

-- ── Home: a sign-in still waiting stops when its panel closes ───────────
do
    local function scheduled(task)
        local count = 0
        for _, entry in ipairs(UIManager:scheduled()) do
            if entry.action == task then count = count + 1 end
        end
        return count
    end
    -- One round of the wait, as UIManager runs a scheduled task.
    local function round(task)
        UIManager:unschedule(task)
        task()
    end
    -- Home with its panel, the server address set, Login tapped and the
    -- dialog closed by a tap outside it (no Cancel).
    local function waiting()
        local home = buildHome(nil, newController())
        local panel = Kobo.Panel:new{ host = "home", ui = home.ui, tab_item_table = home.tabs }
        local page = open(byText(home.page, "Storyteller"))
        shown = {}
        tap(byText(page, "Server URL"), newMenu())
        shown[1].ok(SERVER)
        tap(byText(page, "Login"), newMenu())
        local account = shown[2].plugin
        return { home = home, panel = panel, page = page, account = account, task = account.device_auth_poll_task }
    end

    fresh()
    local first = waiting()
    check(byText(first.home.page, "Storyteller").mandatory_func() == "Waiting for approval…", "Home approval status")
    check(type(first.task) == "function" and first.account.device_auth_polling == true and scheduled(first.task) == 1,
        "Login on Home starts the wait for approval")
    polls = 0
    round(first.task)
    check(polls == 1 and scheduled(first.task) == 1 and first.account.device_auth_polling == true,
        "with the panel open the wait goes on after the dialog was closed")

    -- Another Home panel (another ui) with its own sign-in waiting.
    local other = waiting()
    check(other.account ~= first.account and scheduled(other.task) == 1, "a second panel has its own stand-in")

    -- A book's panel closing stops nothing on Home.
    local book = buildReader("cre", true)
    local book_panel = Kobo.Panel:new{ host = "reader", ui = book.ui, tab_item_table = book.tabs }
    UIManager:close(book_panel)
    check(book_panel.closed and scheduled(first.task) == 1 and scheduled(other.task) == 1,
        "a book's panel closing leaves Home's sign-ins waiting")

    UIManager:close(first.panel)
    check(first.panel.closed == true, "the Home panel closed")
    check(scheduled(first.task) == 0, "closing the Home panel leaves no wait scheduled")
    check(first.account.device_auth_polling == false and first.account.device_auth_poll_task == nil,
        "and the stand-in is not waiting any more")
    polls = 0
    first.task()
    check(polls == 0 and scheduled(first.task) == 0, "a round already due does nothing and schedules nothing")
    check(scheduled(other.task) == 1 and other.account.device_auth_polling == true,
        "the other panel's sign-in still waits")
    check(stored.storyteller_sync.server_url == SERVER and stored.storyteller_sync.auth_token == nil,
        "the stored settings are as they were: the address, no sign-in")

    -- Opening a book from Home (the host is being replaced) stops it too.
    other.home.ui.tearing_down = true
    UIManager:close(other.panel)
    check(scheduled(other.task) == 0 and other.account.device_auth_polling == false
        and other.account.device_auth_poll_task == nil, "a panel closed while Home is replaced stops its sign-in")

    -- A rotation closes the panel to lay it out again: the sign-in goes on,
    -- and the next close by the reader stops it.
    fresh()
    local turned = waiting()
    turned.panel.reflow_close = true
    UIManager:close(turned.panel)
    check(turned.panel.closed == true and scheduled(turned.task) == 1 and turned.account.device_auth_polling == true,
        "a panel closed for a rotation leaves its sign-in waiting")
    local back = Kobo.Panel:new{ host = "home", ui = turned.home.ui, tab_item_table = turned.home.tabs }
    UIManager:close(back)
    check(scheduled(turned.task) == 0 and turned.account.device_auth_polling == false,
        "the panel that comes back stops it when the reader closes it")

    -- No sign-in waiting: closing the panel changes nothing.
    fresh()
    local idle = buildHome(nil, newController())
    local idle_panel = Kobo.Panel:new{ host = "home", ui = idle.ui, tab_item_table = idle.tabs }
    open(byText(idle.page, "Storyteller"))
    local before = #UIManager:scheduled()
    local ok = pcall(UIManager.close, UIManager, idle_panel)
    check(ok and idle_panel.closed and #UIManager:scheduled() == before, "a panel without a sign-in closes as before")

    -- Fail closed: without the hook, or with a failing one, the panel still closes.
    local hook = Account.panelClosed
    for label, broken in pairs{ ["no hook"] = false, ["a failing hook"] = function() error("hook failed") end } do
        fresh()
        local third = waiting()
        Account.panelClosed = broken or nil
        ok = pcall(UIManager.close, UIManager, third.panel)
        Account.panelClosed = hook
        check(ok and third.panel.closed == true, label .. ": the Home panel still closes")
        Account.panelClosed(third.home.ui)
        check(scheduled(third.task) == 0, label .. ": (the wait is stopped for the next case)")
    end
    local module = Kobo.storyteller
    Kobo.storyteller = nil
    local bare_panel = Kobo.Panel:new{ host = "home", ui = idle.ui, tab_item_table = idle.tabs }
    ok = pcall(UIManager.close, UIManager, bare_panel)
    Kobo.storyteller = module
    check(ok and bare_panel.closed == true, "module not loaded: the Home panel still closes")
end

-- ── Home: a call the stand-in's book part does not know ─────────────────
do
    fresh()
    -- A later plugin version: a kept row calls something new on book_sync.
    local dialog = Class.showServerUrlDialog
    local account
    function Class:showServerUrlDialog()
        account = self
        self.book_sync:forgetPending("server")
        self.book_sync.cancelQueued(self.book_sync)
        return dialog(self)
    end
    local home = buildHome(nil, newController())
    local page = open(byText(home.page, "Storyteller"))
    shown = {}
    local ok, err = pcall(function()
        tap(byText(page, "Server URL"), newMenu())
        shown[1].ok(SERVER)
    end)
    check(ok, "a call the stand-in does not know does not raise: " .. tostring(err))
    check(ok and stored.storyteller_sync.server_url == SERVER, "and the row still does its work")
    check(account and account.book_sync.active == false, "the stand-in still has no book to sync")
    fresh()
end

-- ── A book: the same page, inside Accounts ──────────────────
do
    fresh()
    local book = buildReader("cre", true)
    check(labels(book.more) == "Menu search · Reading statistics · Reading timer · Annotations & files · Words & translation · Plugins & profiles · Support & diagnostics · About Fern", "book More: " .. labels(book.more))
    check(not byText(book.more, "Storyteller"), "a book's More has no Storyteller row of its own")
    local row, at = byText(book.page or {}, "Storyteller")
    check(row and at == 1, "book: Storyteller is the first row of Accounts: " .. labels(book.page or {}))
    check(labels(book.page or {}):match("^Storyteller · Progress sync · Calibre · "),
        "book: the other rows follow in their order: " .. labels(book.page or {}))
    check(row and env.native(row) and env.native(row).id == "storyteller_sync",
        "book: the row is the plugin's own storyteller_sync item")
    check(row and row.kobo_icon == "book-check", "book: the row keeps the account glyph")
    check(row and rawequal(open(row), book.rows), "book: the page is the plugin's own submenu, the same table")
    check(row and labels(open(row)) == BOOK_ROWS, "book page rows: " .. (row and labels(open(row)) or "none"))
    check(stored.storyteller_sync ~= nil, "(the book's instance stored its settings)")

    -- A PDF: the plugin registers nothing, and there is no row.
    local pdf = buildReader("kopt", false)
    check(not byText(pdf.page or {}, "Storyteller") and not byText(pdf.more, "Storyteller"),
        "a book without the plugin's entry has no Storyteller row")
end

-- ── Fail closed ─────────────────────────────────────────────────────────
do
    local function noRow(label)
        stored.storyteller_sync = nil
        local ok, home = pcall(buildHome, nil, newController())
        check(ok, label .. ": the Home panel still builds: " .. tostring(home))
        if not ok then return end
        check(not byText(home.page or {}, "Storyteller"), label .. ": no Storyteller row")
        check(labels(home.page or {}) == other_rows, label .. ": the other rows are in place: " .. labels(home.page or {}))
        check(stored.storyteller_sync == nil, label .. ": nothing stored")
    end
    local function with(plugins, label)
        fresh()
        loader.enabled_plugins = plugins
        noRow(label)
        fresh()
    end

    with(nil, "plugins not loaded")
    with({}, "no plugins")
    with({ { name = "coverbrowser" }, { name = "kosync", getSubMenuItems = function() return {} end } },
        "plugin absent or disabled")
    with({ { name = "storytellersync" } }, "plugin without its menu rows")
    with({ { name = "storytellersync", getSubMenuItems = function() error("changed") end } }, "plugin rows fail")
    with({ { name = "storytellersync", getSubMenuItems = function() return "rows" end } }, "plugin rows not a list")
    do
        -- Renamed rows: without Server URL and Login there is no Account part.
        local Renamed = pluginClass()
        local rows = Renamed.getSubMenuItems
        function Renamed:getSubMenuItems()
            local list = rows(self)
            list[1].text = "Address"
            return list
        end
        with({ Renamed }, "plugin without its Server URL row")
        local NoLogin = pluginClass()
        local all = NoLogin.getSubMenuItems
        function NoLogin:getSubMenuItems()
            local list = all(self)
            table.remove(list, 2)
            return list
        end
        with({ NoLogin }, "plugin without its Login row")
    end

    fresh()
    package.loaded.pluginloader = nil
    package.preload.pluginloader = function() error("no loader") end
    noRow("no plugin loader")
    package.preload.pluginloader = nil
    package.loaded.pluginloader = loader

    -- An older plugin without Fern's account calls still gets the Account rows.
    local Plain = pluginClass()
    Plain.accountChanged, Plain.migrateAutoSync, Plain.applyAutoSync = nil, nil, nil
    stored.storyteller_sync = nil
    loader.enabled_plugins = { Plain }
    local controller = newController()
    local home = buildHome(nil, controller)
    local page = open(byText(home.page, "Storyteller"))
    check(labels(page) == HOME_ROWS, "a plugin without Fern's account calls: " .. labels(page))
    shown = {}
    tap(byText(page, "Server URL"), newMenu())
    shown[1].ok(SERVER)
    check(stored.storyteller_sync.server_url == SERVER and #controller.calls == 1,
        "its server address is stored and Home refreshed")
    fresh()

    -- The module is absent: no row, nothing else changes.
    local module = Kobo.storyteller
    Kobo.storyteller = nil
    noRow("module not loaded")
    Kobo.storyteller = module

    -- The module's file is missing from the patches folder.
    local patches = T.folder()
    assert(T.run(("cp %s/patches/*.lua %s && rm %s/FernStorytellerAccount.lua"):format(T.quote(T.repo), T.quote(patches), T.quote(patches))))
    local Bare = dofile(patches .. "/KoboMenuPanel.lua")
    check(Bare.storyteller == nil, "without FernStorytellerAccount.lua the panel has no Storyteller module")
    local BareScreens = dofile(patches .. "/kobo-menu-screens.lua")(Bare)
    fresh()
    local ok, bare = pcall(buildHome, Bare, newController(), BareScreens)
    check(ok and not byText(bare.page or {}, "Storyteller") and labels(bare.page or {}) == other_rows,
        "without the file: no Storyteller row, the other rows in place")
end

T.finish()
