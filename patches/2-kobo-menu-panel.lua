--[[
Approved Kobo menu redesign: the attached swipe panel.

The panel replaces KOReader's top menu (TouchMenu) at Home and in a book.

Home (the library home folder): a tap or swipe on either edge opens the panel
under the Home status bar (top edge south, bottom zone north), and so does any
other request for the top menu (the ShowMenu event from the Menu key or a
gesture/dispatcher action). Other folders keep the stock file manager menu.
Reader: the top edge (tap, south swipe), the bottom edge (tap, north swipe),
the Menu key and the ShowMenu event open the panel under the shared status bar,
instead of the top menu and the bottom configuration dialog. The stock bottom
dialog remains reachable through its key and dispatcher event (ShowConfigMenu).
Menu search (More › Help & about, the dispatcher action) still walks the stock
menu tree, which opens itself on the chosen result.

Lifecycle: one panel per host UI. Rotation closes and reopens it on the last
tab, as the stock menus do, when it is on top. Closing the reader or the file
manager closes it first, and so does whatever closes the bottom dialog (page
crop). Resume rebuilds its rows once; nothing is scheduled while it is idle.

Safety: an error while opening the panel is logged and the request falls back
to the stock menu. Set the reader setting kobo_menu_panel_off to true to get
the stock menus everywhere. A missing panel file leaves the stock menus.
]]
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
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

-- ── Showing the panel ──────────────────────────────────────────────────
local last_tab = { home = 1, reader = 1 }
local showPanel, tryPanel

local function closePanel(ui)
    -- A close request also cancels a reopen queued by a rotation.
    if ui and ui._kobo_panel_reopen then ui._kobo_panel_reopen = false end
    local panel = ui and ui._kobo_panel
    if panel then panel:closeMenu() end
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
    panel:closeMenu()
    if not reopen then return end
    ui._kobo_panel_reopen = true
    UIManager:nextTick(function()
        local wanted = ui._kobo_panel_reopen
        ui._kobo_panel_reopen = nil
        if not wanted then return end
        local menu = ui.menu
        if not (menu and UIManager:isWidgetShown(ui)) then return end
        if host == "home" and not atHome(menu) then return end
        tryPanel(host, ui, menu)
    end)
end

function showPanel(host, ui, menu_module)
    local open = ui._kobo_panel
    if open then
        if UIManager:isWidgetShown(open.show_parent) then return true end
        ui._kobo_panel = nil
    end
    if menu_module.tab_item_table == nil then menu_module:setUpdateItemTable() end
    local holder = {}
    local function getPanel() return holder.panel end
    local tabs, exit_item = Kobo.build(host, ui, menu_module.tab_item_table, {
        tabs = host == "home" and homeTabs(ui) or readerTabs(ui, getPanel),
        panel_ref = getPanel,
    })
    local top = statusHeight()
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
        last_index = last_tab[host], show_parent = container, not_shown = true,
        paints_strip = status ~= nil,
    }
    holder.panel = panel
    panel.not_shown = nil
    local closed = false
    panel.close_callback = function()
        -- Native callbacks may close the menu and TouchMenu close it again.
        if closed then return end
        closed = true
        last_tab[host] = panel.last_index or last_tab[host]
        if ui._kobo_panel == panel then ui._kobo_panel = nil end
        UIManager:close(container)
    end
    if host == "home" then
        -- Taps on the Home status bar close the panel and reach the bar.
        panel.forward_outside = function(ges)
            if ges.pos.y >= top then return false end
            panel:closeMenu()
            UIManager:nextTick(function()
                UIManager:sendEvent(Event:new("Gesture", ges))
            end)
            return true
        end
    end
    container[1] = panel
    local failed = false
    function container:paintTo(bb, x, y)
        if failed then return end
        -- A paint error would recur on every repaint: log it and close the panel.
        local painted, err = pcall(function()
            if status then status:paintTo(bb, x, y) end
            panel:paintTo(bb, x, y)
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
function tryPanel(host, ui, menu_module)
    if panelOff() or not (ui and menu_module) then return false end
    local shown, result = pcall(showPanel, host, ui, menu_module)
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

package.loaded.kobo_menu_panel = { show = tryPanel, close = closePanel }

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
-- A build-only call (do_not_show == true: menu search) stays stock: it walks
-- the native tree and shows the stock menu on the chosen result.
-- 2-material-library-icons.lua loads later and replaces ReaderMenu.onShowMenu
-- (its stock menu under the status bar), so the routing wraps whatever
-- onShowMenu the class has when its first instance is made, after all patches.
local function routeShowMenu(Menu, host, routes)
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

-- ── Home ───────────────────────────────────────────────────────────────
local FileManager = require("apps/filemanager/filemanager")
local FileManagerMenu = require("apps/filemanager/filemanagermenu")

routeShowMenu(FileManagerMenu, "home", atHome)

local swipe_show = FileManagerMenu.onSwipeShowMenu
function FileManagerMenu:onSwipeShowMenu(ges)
    if atHome(self) and self.activation_menu ~= "tap" and ges.direction == "south"
            and tryPanel("home", self.ui, self) then
        return true
    end
    return stockCall(self, swipe_show, ges)
end

local tap_show = FileManagerMenu.onTapShowMenu
function FileManagerMenu:onTapShowMenu(ges)
    if atHome(self) and self.activation_menu ~= "swipe" and tryPanel("home", self.ui, self) then
        return true
    end
    return stockCall(self, tap_show, ges)
end

-- The bottom zone: a north swipe at Home opens the same panel.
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
                if atHome(self) and self.activation_menu ~= "tap" and ges.direction == "north" then
                    return tryPanel("home", self.ui, self) or nil
                end
            end,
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
    closePanel(self)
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

-- The bottom edge; ShowConfigMenu (key, dispatcher) keeps the stock dialog.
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
    closePanel(self)
    return reader_close(self, ...)
end
