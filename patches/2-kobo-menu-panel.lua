--[[
Approved Kobo menu redesign: the attached swipe panel.

The panel replaces KOReader's top menu (TouchMenu) at Home and in a book.

Library (Home and every other folder of the file manager): a tap or swipe on
either edge opens the panel (top edge south, bottom zone north), and so does
any other request for the top menu (the ShowMenu event from the Menu key or a
gesture/dispatcher action). At Home it attaches under the Home status bar; in
another folder, under that folder's header (Home, path, +), which stays
visible, with Home's bar divider at the panel's top: a tap on it closes the
panel and reaches the header's Home or +; elsewhere on the header it only closes.
At Home the panel opens while the finger still moves down from the top edge, as
in a book, and the rest of that touch does nothing.
Both are the same panel, with the same tabs. It opens on the first one: Home on
Home, Book in a book.
Reader: the top edge (tap, south swipe), the bottom edge (tap, north swipe),
the Menu key and the ShowMenu event open the panel under the shared status bar,
instead of the top menu and the bottom configuration dialog. The explicit
Show bottom menu action starts on Layout.
Menu search and its dispatcher action walk the same panel rows.

Lifecycle: one panel per host UI. Rotation closes and reopens it on the last
tab, as the stock menus do, when it is on top. Closing the reader or the file
manager closes it first, and so does whatever closes the bottom dialog (page
crop). Resume rebuilds its rows once; nothing is scheduled while it is idle.
KOReader's menu under it is built in a quiet moment before the first opening
(the last section), or by that opening.

Safety: an error while opening the panel is logged and the request falls back
to the stock menu. Set the reader setting kobo_menu_panel_off to true to get
the stock menus everywhere. A missing panel file leaves the stock menus.
]]
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")
local Screen = Device.screen

if not Device:isTouchDevice() then return end

local patch_dir = require("datastorage"):getDataDir() .. "/patches/"
-- KoboMenuPanel loads the generated plan itself.
local ok, Kobo = pcall(dofile, patch_dir .. "KoboMenuPanel.lua")
if not ok then
    logger.warn("Kobo menu panel unavailable:", Kobo)
    return
end
local screens_ok, Screens = pcall(function() return dofile(patch_dir .. "kobo-menu-screens.lua")(Kobo) end)
if not screens_ok then
    logger.warn("Kobo menu panel screens unavailable:", Screens)
    return
end
-- The Storage page puts itself in package.loaded.fern_panel_pages. Without it
-- Home has no Storage row.
local storage_ok, storage_problem = pcall(dofile, patch_dir .. "FernStorage.lua")
if not storage_ok then logger.warn("Storage page unavailable:", storage_problem) end
-- So does Menu search. Without it the panel shows KOReader's search windows.
local search_ok, search_problem = pcall(dofile, patch_dir .. "FernMenuSearch.lua")
if not search_ok then logger.warn("Menu search unavailable:", search_problem) end
local homeTabs, readerTabs = Screens.home, Screens.reader

local function panelOff()
    return G_reader_settings and G_reader_settings:isTrue("kobo_menu_panel_off") or false
end

local function chrome()
    return package.loaded.kobo_reader_chrome
end

local function statusHeight()
    local c = chrome()
    return c and c.StatusBar and c.StatusBar.height() or 0
end

local function atHome(menu)
    local c = chrome()
    local chooser = menu and menu.ui and menu.ui.file_chooser
    return c and c.isHome and chooser and c.isHome(chooser) or false
end

-- Any folder of the file manager, Home or not (gallery QL12: folders outside
-- Home use the Fern panel). Needs Fern's library chrome, as Home does.
local function inLibrary(menu)
    local c = chrome()
    return c and c.isHome and menu and menu.ui and menu.ui.file_chooser ~= nil or false
end

-- Where the Home panel attaches: under Home's status bar, or under the
-- header of another folder (its own height), which stays on screen.
local function libraryTop(ui)
    local menu = ui and ui.menu
    if not menu or atHome(menu) then return statusHeight() end
    local chooser = ui.file_chooser
    local bar = chooser and chooser.custom_title_bar or ui.title_bar
    local ok, height = pcall(function() return bar and bar:getHeight() end)
    if ok and type(height) == "number" and height > 0 then return height end
    return statusHeight()
end

-- ── A drag from Home's top edge ────────────────────────────────────────
-- What became of the touch on the screen: "open", it opened the panel, or "failed", the panel could not open.
-- After "open" the rest of the touch is taken here. Only Home sets this (FileChooser:onPan below).
local drag
local finger = {} -- the gesture detector's contact that opened it
local LIFT = { swipe = true, multiswipe = true, pan_release = true }
local function takeDrag(ges)
    if not drag then return false end
    -- Once that finger is gone the next touch is a new one, also while another finger rests on the screen.
    if ges.ges == "touch" and Device.input.gesture_detector:getContact(finger.slot) ~= finger then drag = nil end
    local taken = drag == "open"
    if LIFT[ges.ges] then drag = nil end
    return taken
end

-- ── Showing the panel ──────────────────────────────────────────────────
local turned_tab -- the tab the panel had when the screen turned; it reopens there
local showPanel, tryPanel
local keepMenu -- the last section

local function closePanel(ui, host_closing)
    -- A close request also cancels a reopen queued by a rotation.
    if ui and ui._kobo_panel_reopen then ui._kobo_panel_reopen = host_closing and "closing" or false end
    local panel = ui and ui._kobo_panel
    if panel then
        panel.host_closing = host_closing
        panel:closeMenu()
    end
end

-- The panel has no in-place relayout: close it and reopen it on the same tab
-- after the host has handled the new dimensions. Only a panel that is open
-- and on top comes back: under a dialog (page crop's frame, a native editor)
-- it just closes, as the stock menus do.
local function reflow(ui)
    local panel = ui and ui._kobo_panel
    if not panel or ui._kobo_panel_reopen then return end
    local host = panel.host
    local window = panel.show_parent
    local reopen = UIManager:isWidgetShown(window) and UIManager:getTopmostVisibleWidget() == window
    -- A rotation is not the reader leaving the panel: a Storyteller sign-in
    -- waiting on Home goes on (its code dialog may be what is on top).
    panel.reflow_close, panel.returns = true, reopen
    local tab = panel.last_index
    panel:closeMenu()
    if not reopen then return end
    ui._kobo_panel_reopen = true
    UIManager:nextTick(function()
        local wanted = ui._kobo_panel_reopen
        ui._kobo_panel_reopen = nil
        local menu = ui.menu
        if wanted == "closing" or not (menu and UIManager:isWidgetShown(ui)) then return end
        if host == "home" and not inLibrary(menu) then return end
        turned_tab = tab
        -- It stays away after all: the book tells what its card would have told.
        if not (wanted and tryPanel(host, ui, menu)) then panel:leaveNarration() end
        turned_tab = nil
    end)
end

function showPanel(host, ui, menu_module, resolve)
    local open = ui._kobo_panel
    if open then
        if UIManager:isWidgetShown(open.show_parent) then
            if not resolve then return true end
            local path = resolve(open.tab_item_table)
            if type(path) == "number" then
                open:switchMenuTab(path)
                return true
            end
            return path and open:openMenu(path)
        end
        ui._kobo_panel = nil
    end
    if menu_module.tab_item_table == nil then menu_module:setUpdateItemTable() end
    keepMenu(menu_module)
    local holder = {}
    local function getPanel() return holder.panel end
    local tabs, exit_item = Kobo.build(host, ui, menu_module.tab_item_table, {
        tabs = host == "home" and homeTabs(ui, getPanel) or readerTabs(ui, getPanel),
        panel_ref = getPanel,
    })
    local initial_path = resolve and resolve(tabs)
    if resolve and not initial_path then return false end
    local top = host == "home" and libraryTop(ui) or statusHeight()
    local container = WidgetContainer:new{ covers_header = host == "reader", dimen = Screen:getSize() }
    local status
    local c = chrome()
    if host == "reader" and c and c.StatusBar then
        -- Status-bar Home: close the panel, then the single native book close.
        status = c.StatusBar:new{
            width = container.dimen.w, host = ui, show_parent = container,
            popups = c.StatusPopups, reader = true,
            back = function() c.goHome(ui, false, function() holder.panel:closeMenu() end) end,
            search = function() c.goHome(ui, true, function() holder.panel:closeMenu() end) end,
        }
        top = status:getSize().h
    end
    local panel = Kobo.Panel:new{
        host = host, ui = ui, top = top, tab_item_table = tabs, exit_item = exit_item,
        last_index = type(initial_path) == "number" and initial_path or turned_tab, show_parent = container, not_shown = true,
        paints_strip = status ~= nil,
    }
    holder.panel = panel
    if initial_path and type(initial_path) ~= "number" then
        local ok, opened = pcall(panel.openMenu, panel, initial_path, nil, true)
        if not ok then logger.warn("Kobo menu panel: settings fallback:", opened) end
        if not (ok and opened) then
            panel.closed = true
            panel:freeWidgets()
            if status then status:free() end
            return false
        end
    end
    panel.not_shown = nil
    local closed = false
    panel.close_callback = function()
        -- Native callbacks may close the menu and TouchMenu close it again.
        if closed then return end
        closed = true
        if ui._kobo_panel == panel then ui._kobo_panel = nil end
        UIManager:close(container)
    end
    if host == "home" then
        -- Taps on the Home status bar (or a folder's header) close the panel and reach it.
        -- A folder header's path text takes no taps, so its tap falls through to
        -- the menu's top tap zone: marked, it only closes (onTapShowMenu below).
        panel.forward_outside = function(ges)
            if ges.pos.y >= top then return false end
            panel:closeMenu()
            UIManager:nextTick(function()
                ui._kobo_panel_forwarded = ges
                local sent, err = pcall(UIManager.sendEvent, UIManager, Event:new("Gesture", ges))
                ui._kobo_panel_forwarded = nil
                if not sent then error(err, 0) end
            end)
            return true
        end
    end
    -- Under a folder's header (white, no line of its own) the panel's top
    -- carries Home's status-bar divider, so the header and the panel stay
    -- apart as at Home. It is painted inside the panel's own area: no new refresh.
    local divider = host == "home" and c and c.StatusBar and c.StatusBar.paintDivider
    if divider and atHome(menu_module) then divider = nil end
    container[1] = panel
    local failed = false
    function container:paintTo(bb, x, y)
        if failed then return end
        -- A paint error would recur on every repaint: log it and close the panel.
        local painted, err = pcall(function()
            if status then status:paintTo(bb, x, y) end
            panel:paintTo(bb, x, y)
            if divider then
                local line = math.max(1, c.StatusBar.pixels and c.StatusBar.pixels(1) or 1)
                divider(bb, x, y + top, panel.width, line)
            end
        end)
        if not painted then
            failed = true
            logger.warn("Kobo menu panel: paint failed, closing:", err)
            UIManager:nextTick(function() UIManager:close(container) end)
        end
    end
    function container:propagateEvent(event)
        -- Show and CloseWidget are delivered once, below.
        if event.handler == "onShow" or event.handler == "onCloseWidget" then return false end
        if event.handler == "onGesture" and takeDrag(event.args[1]) then return true end
        return (status and status:handleEvent(event)) or panel:handleEvent(event)
    end
    function container:onShow()
        if status then status:handleEvent(Event:new("Show")) end
        -- Builds the first page (once) and flashes it.
        panel:onShow()
    end
    function container:onCloseWidget()
        closed = true
        if ui._kobo_panel == panel then ui._kobo_panel = nil end
        if status then
            status:handleEvent(Event:new("CloseWidget"))
            if status.free then status:free() end
            status = nil
        end
        panel:onCloseWidget()
    end
    -- Broadcast on hosts that resize the window; Kobo rotation reaches the
    -- host menu modules instead (hooks below).
    function container:onSetDimensions()
        reflow(ui)
    end
    -- Player state, sleep timer and enabled rows may change while asleep.
    function container:onResume()
        if panel.visible then panel:refreshSoon() end
    end
    ui._kobo_panel = panel
    UIManager:show(container)
    if ui.handleEvent then ui:handleEvent(Event:new("HandledAsSwipe")) end
    return true
end

-- Open the panel, or report false so the caller keeps the stock menu: when
-- switched off, or when opening fails (logged; a half-shown panel is closed).
function tryPanel(host, ui, menu_module, resolve)
    if panelOff() or not (ui and menu_module) then return false end
    local shown, result = pcall(showPanel, host, ui, menu_module, resolve)
    if shown and result then return true end
    if not shown then logger.warn("Kobo menu panel: stock menu fallback:", result) end
    local panel = ui._kobo_panel
    ui._kobo_panel = nil
    if panel then
        pcall(function()
            if UIManager:isWidgetShown(panel.show_parent) then UIManager:close(panel.show_parent) end
        end)
    end
    return false
end

-- The native items are regrouped in Fern. Follow the named settings pages
-- instead of searching arbitrary native submenus (which may run callbacks).
-- Home and the book panel both have a Settings tab.
local function settingsPath(tabs, _host, destination)
    for t, tab in ipairs(tabs) do
        if tab.kobo_key == "settings" then
            for i, row in ipairs(tab) do
                if row.kobo_destination == "Settings › " .. destination then
                    return t .. "." .. i .. ".1"
                end
            end
            return
        end
    end
end

-- The page of one named item in a settings group. A group with a single item is that item.
local function itemPath(tabs, destination, id)
    for t, tab in ipairs(tabs) do
        if tab.kobo_key == "settings" then
            for i, row in ipairs(tab) do
                if row.kobo_destination == "Settings › " .. destination then
                    if row.id == id then return t .. "." .. i .. ".1" end
                    for j, item in ipairs(row.sub_item_table_func and row.sub_item_table_func() or {}) do
                        if item.id == id then return t .. "." .. i .. "." .. j .. ".1" end
                    end
                end
            end
        end
    end
end

local destinations = { screen = "Screen & light", network = "Connections" }
local parents = { audiobook_bluetooth = "Connections", autowarmth = "Screen & light" }
local function openAt(ui, id)
    if not (ui and ui.menu) then return false end
    local host = ui.document and "reader" or "home"
    if parents[id] then
        return tryPanel(host, ui, ui.menu, function(tabs) return itemPath(tabs, parents[id], id) end)
    end
    local destination = destinations[id]
    if not destination then return false end
    return tryPanel(host, ui, ui.menu, function(tabs) return settingsPath(tabs, host, destination) end)
end

package.loaded.kobo_menu_panel = { show = tryPanel, close = closePanel, openAt = openAt }

-- ── The stock top menu ─────────────────────────────────────────────────
-- Run a stock menu handler with the panel routing off, so a fallback (panel
-- off or failed) or a rotation of an open stock menu shows the stock menu
-- instead of trying the panel a second time.
local function stockCall(menu, fn, ...)
    local outer = menu._kobo_stock_menu
    menu._kobo_stock_menu = true
    local ok, a, b = pcall(fn, menu, ...)
    menu._kobo_stock_menu = outer
    if not ok then error(a, 0) end
    return a, b
end

-- Every request to show the top menu (ShowMenu from the Menu key, a gesture
-- or dispatcher action, a quick menu) opens the panel where `routes` says so.
-- Keep build-only requests for stock recovery. Intercept the dispatcher
-- before it creates a hidden TouchMenu with a different set of actions.
-- 2-material-library-icons.lua loads later and replaces ReaderMenu.onShowMenu
-- (its stock menu under the status bar), so the routing wraps whatever
-- onShowMenu the class has when its first instance is made, after all patches.
local function routeShowMenu(Menu, host, routes)
    local search = Menu.onMenuSearch
    function Menu:onMenuSearch(...)
        if not self._kobo_stock_menu and routes(self) and tryPanel(host, self.ui, self) then
            return self.ui._kobo_panel:onShowMenuSearch()
        end
        return stockCall(self, search, ...)
    end
    local routed
    local function install()
        local original = rawget(Menu, "onShowMenu")
        if original == routed then return end
        routed = function(self, tab_index, do_not_show, ...)
            if do_not_show ~= true and not self._kobo_stock_menu and routes(self)
                    and tryPanel(host, self.ui, self) then
                return true
            end
            return original(self, tab_index, do_not_show, ...)
        end
        Menu.onShowMenu = routed
    end
    install()
    local init = Menu.init
    function Menu:init(...)
        install()
        return init(self, ...)
    end
end

-- ── Library (Home and other folders) ───────────────────────────────────
local FileManager = require("apps/filemanager/filemanager")
local FileManagerMenu = require("apps/filemanager/filemanagermenu")

routeShowMenu(FileManagerMenu, "home", inLibrary)

local swipe_show = FileManagerMenu.onSwipeShowMenu
function FileManagerMenu:onSwipeShowMenu(ges)
    if takeDrag(ges) then return true end -- the panel it opened is gone already
    if inLibrary(self) and self.activation_menu ~= "tap" and ges.direction == "south"
            and tryPanel("home", self.ui, self) then
        return true
    end
    return stockCall(self, swipe_show, ges)
end

local tap_show = FileManagerMenu.onTapShowMenu
function FileManagerMenu:onTapShowMenu(ges)
    -- The tap that just closed the panel, passed on to the header: taken, no menu.
    if ges ~= nil and self.ui and self.ui._kobo_panel_forwarded == ges then return true end
    if inLibrary(self) and self.activation_menu ~= "swipe" and tryPanel("home", self.ui, self) then
        return true
    end
    return stockCall(self, tap_show, ges)
end

-- At Home the panel opens as the finger moves down, in a book's zones (stock's readermenu_pan and
-- readermenu_ext_pan). The file list takes every pan first, so this is its handler.
local function inTopZone(pos)
    for _, name in ipairs{ "DTAP_ZONE_MENU", "DTAP_ZONE_MENU_EXT" } do
        local zone, w, h = G_defaults:readSetting(name), Screen:getWidth(), Screen:getHeight()
        if Geom:new{ x = zone.x * w, y = zone.y * h, w = zone.w * w, h = zone.h * h }:contains(pos) then return true end
    end
    return false
end
local FileChooser = require("ui/widget/filechooser")
local pan = FileChooser.onPan
function FileChooser:onPan(arg, ges)
    local ui = self.ui
    local menu = ui and ui.file_chooser == self and ui.menu
    -- The swipe at the end of a drag counts where it began: not when that is on the Search field.
    local search = self._library_search_overlay
    if menu and not drag and ges.direction == "south"
            and menu.activation_menu ~= "tap" and atHome(menu)
            and inTopZone(ges.pos) and inTopZone(ges.start_pos) -- the mouse wheel's pan has no start
            and not (search and search.dimen and search.dimen:contains(ges.start_pos)) then
        for _, contact in pairs(Device.input.gesture_detector.active_contacts) do
            if contact.state == contact.panState then finger = contact end
        end
        drag = tryPanel("home", ui, menu) and "open" or "failed"
        return true
    end
    return pan(self, arg, ges)
end

-- The bottom zone: a north swipe in the library opens the same panel (the
-- folder list gives that swipe no use).
local init_gestures = FileManagerMenu.initGesListener
function FileManagerMenu:initGesListener()
    init_gestures(self)
    if not Device:isTouchDevice() then return end
    local zone = G_defaults:readSetting("DTAP_ZONE_CONFIG")
    self:registerTouchZones({
        {
            id = "kobo_home_panel_swipe",
            ges = "swipe",
            screen_zone = { ratio_x = zone.x, ratio_y = zone.y, ratio_w = zone.w, ratio_h = zone.h },
            handler = function(ges)
                -- Off or failed: the swipe keeps its stock meaning (page turn).
                if inLibrary(self) and self.activation_menu ~= "tap" and ges.direction == "north" then
                    return tryPanel("home", self.ui, self) or nil
                end
            end,
        },
        {
            id = "kobo_home_panel_touch",
            ges = "touch",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) takeDrag(ges) end,
        },
    })
end

-- Rotation reopens the panel (reflow) or, when it is the one open, the stock menu.
local fm_dimensions = FileManagerMenu.onSetDimensions
function FileManagerMenu:onSetDimensions(...)
    reflow(self.ui)
    return stockCall(self, fm_dimensions, ...)
end

local fm_close = FileManager.onClose
function FileManager:onClose(...)
    closePanel(self, true) -- Exit or a book opening: no last redraw of Home (Panel:onCloseWidget)
    return fm_close(self, ...)
end

-- ── Reader ─────────────────────────────────────────────────────────────
local ReaderConfig = require("apps/reader/modules/readerconfig")
local ReaderMenu = require("apps/reader/modules/readermenu")
local ReaderUI = require("apps/reader/readerui")

routeShowMenu(ReaderMenu, "reader", function() return true end)

-- The top edge. Stock also opens the bottom dialog (show_bottom_menu) with
-- the top menu; the panel stands in for both. The activation setting (tap,
-- swipe or both) applies as on the bottom edge.
local reader_swipe_menu = ReaderMenu.onSwipeShowMenu
function ReaderMenu:onSwipeShowMenu(ges)
    if self.activation_menu ~= "tap" and ges.direction == "south" and tryPanel("reader", self.ui, self) then
        return true
    end
    return stockCall(self, reader_swipe_menu, ges)
end

local reader_tap_menu = ReaderMenu.onTapShowMenu
function ReaderMenu:onTapShowMenu(ges)
    if self.activation_menu ~= "swipe" and tryPanel("reader", self.ui, self) then
        return true
    end
    return stockCall(self, reader_tap_menu, ges)
end

-- The Menu key on touch devices (stock: both menus).
local reader_press_menu = ReaderMenu.onPressMenu
function ReaderMenu:onPressMenu(...)
    if tryPanel("reader", self.ui, self) then return true end
    return stockCall(self, reader_press_menu, ...)
end

-- Only the explicit action requests Layout. Edge gestures keep their
-- starting category. A failed top menu already tried the panel once.
local function layoutIndex(tabs)
    for i, tab in ipairs(tabs) do
        if tab.kobo_key == "text" then return i end
    end
end
local show_config = ReaderConfig.onShowConfigMenu
function ReaderConfig:onShowConfigMenu(...)
    local menu = self.ui.menu
    if menu and not menu._kobo_stock_menu and tryPanel("reader", self.ui, menu, layoutIndex) then return true end
    return show_config(self, ...)
end

-- The bottom edge.
local swipe_config = ReaderConfig.onSwipeShowConfigMenu
function ReaderConfig:onSwipeShowConfigMenu(ges)
    if self.activation_menu ~= "tap" and ges.direction == "north" and self.ui.menu
            and tryPanel("reader", self.ui, self.ui.menu) then
        return true
    end
    return swipe_config(self, ges)
end

local tap_config = ReaderConfig.onTapShowConfigMenu
function ReaderConfig:onTapShowConfigMenu()
    if self.activation_menu ~= "swipe" and self.ui.menu and tryPanel("reader", self.ui, self.ui.menu) then
        return true
    end
    return tap_config(self)
end

-- The panel stands in for the bottom dialog: whatever closes that dialog
-- (page crop, a profile, a reload) closes the panel too.
local close_config = ReaderConfig.onCloseConfigMenu
function ReaderConfig:onCloseConfigMenu(...)
    closePanel(self.ui)
    return close_config(self, ...)
end

local reader_dimensions = ReaderMenu.onSetDimensions
function ReaderMenu:onSetDimensions(...)
    reflow(self.ui)
    return stockCall(self, reader_dimensions, ...)
end

local reader_close = ReaderUI.onClose
function ReaderUI:onClose(...)
    closePanel(self, true) -- its wait or failure goes with it (Panel:onCloseWidget)
    return reader_close(self, ...)
end

-- ── KOReader's menu, built ahead ───────────────────────────────────────
-- The first opening on each Home and in each book builds KOReader's whole menu.
-- One task does it earlier, QUIET seconds after the last touch. The build can't
-- be stopped halfway, so while something plays, syncs, downloads or lays the
-- book out again it is left to the next quiet moment after a touch, and an
-- opening that comes first builds the menu itself, as it always did. A build
-- lasts no longer than the extra time of a first opening: 175 ms on Home, 110 to
-- 362 ms in a book, measured on the test Kobo before this change. The build's
-- own length is still to be timed on the Kobo.
local QUIET = 5
local waiting -- the menu of the Home or book on screen, until it is built
local early -- the one built ahead and not used yet, with the items it was built from
local build

local function wait()
    UIManager:unschedule(build)
    if not waiting or Device.screen_saver_mode then return end
    -- Not scheduleIn: while Link this book is at work, 2-fern-reading-sync.lua
    -- wraps the tasks that go through it, and this one would not be found again.
    UIManager:schedule(time.now() + time.s(QUIET), build)
end

-- The playback check is a short copy of the one in FernSleepCovers.lua (busy): a
-- new kind of playback goes into both.
local function busy(ui)
    local player, sync = ui.audiobook, ui.storytellersync
    if player then
        for _, name in ipairs{ "media_sync", "media_engine", "sync_controller" } do
            if player[name] and player[name]:isPlaying() then return true end
        end
        if player.isNarrationStartPending and player:isNarrationStartPending(true) then return true end
    end
    if sync and sync.engine and sync.engine.is_syncing then return true end
    if ui.rolling and ui.rolling._stepRerenderingAutomation then return true end
    local downloads = package.loaded.storyteller_home_working
    return downloads and downloads()
end

function build()
    local menu = waiting
    if not menu or Device.screen_saver_mode or panelOff() then return end
    if menu.tab_item_table then waiting = nil return end
    local known, is_busy = pcall(busy, menu.ui)
    if not known or is_busy then return end
    waiting = nil
    -- Building takes these items apart. Another build starts from a copy.
    local items = {}
    for id, item in pairs(menu.menu_items) do
        items[id] = {}
        for key, value in pairs(item) do items[id][key] = value end
    end
    local built, err = pcall(menu.setUpdateItemTable, menu)
    if built then
        early = { menu = menu, items = items }
    else
        logger.warn("Kobo menu panel: the menu is left to the first opening:", err)
        menu.menu_items, menu.tab_item_table = items, nil
    end
end

-- The menu is in use, or its host closes: nothing is left to do for it.
function keepMenu(menu)
    if early and early.menu == menu then early = nil end
    if waiting ~= menu then return end
    waiting = nil
    UIManager:unschedule(build)
    UIManager:unschedule(wait)
end

-- What an unused menu was built from changed.
local function buildAgain(menu)
    if not early or early.menu ~= menu then return end
    menu.menu_items, menu.tab_item_table = early.items, nil
    early, waiting = nil, menu
    wait()
end

for Host, Menu in pairs{ [FileManager] = FileManagerMenu, [ReaderUI] = ReaderMenu } do
    local init, register, dimensions = Menu.init, Menu.registerToMainMenu, Menu.onSetDimensions
    local suspend, close = Menu.onSuspend, Host.onClose
    function Menu:init(...)
        waiting = self
        UIManager:schedule(time.now(), wait) -- once the book or Home is loaded
        return init(self, ...)
    end
    function Menu:registerToMainMenu(widget, ...)
        buildAgain(self)
        -- Both plugins register before handling their first event.
        local name = widget and widget.name
        if name == "profiles" then
            local tools = package.loaded.fern_extensions
            if tools and tools.installProfiles then tools.installProfiles(widget) end
        elseif name == "externalkeyboard" then
            local tools = package.loaded.fern_language_tools
            if tools and tools.installKeyboard then tools.installKeyboard(widget) end
        end
        return register(self, widget, ...)
    end
    -- Also when Home gets a new file list, which some rows hold on to.
    function Menu:onSetDimensions(...)
        buildAgain(self)
        return dimensions(self, ...)
    end
    function Menu:onSuspend(...)
        UIManager:unschedule(build) -- the first touch after wake starts the wait again
        return suspend and suspend(self, ...)
    end
    function Host:onClose(...)
        keepMenu(self.menu)
        return close(self, ...)
    end
end
UIManager.event_hook:register("InputEvent", function()
    if waiting then wait() end
end)
