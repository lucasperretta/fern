--[[
Approved Kobo menu redesign: the attached swipe panel.

Home (the library home folder): a swipe from either edge opens the panel under
the Home status bar (top edge south, bottom zone north). Other folders keep
the stock file manager menu.
Reader: the bottom swipe opens the panel under the shared status bar instead of
the bottom configuration dialog. The upper-edge menu keeps its gesture.
The stock bottom dialog remains reachable through its key and dispatcher event.

Lifecycle: one panel per host UI. Rotation closes and reopens it on the last
tab, as the stock menus do, when it is on top. Closing the reader or the file
manager closes it first, and so does whatever closes the bottom dialog (page
crop). Resume rebuilds its rows once; nothing is scheduled while it is idle.

Safety: an error while opening the panel is logged and the gesture falls back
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
        ui._kobo_panel_reopen = nil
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

-- ── Home ───────────────────────────────────────────────────────────────
local FileManager = require("apps/filemanager/filemanager")
local FileManagerMenu = require("apps/filemanager/filemanagermenu")

local swipe_show = FileManagerMenu.onSwipeShowMenu
function FileManagerMenu:onSwipeShowMenu(ges)
    if atHome(self) and self.activation_menu ~= "tap" and ges.direction == "south"
            and tryPanel("home", self.ui, self) then
        return true
    end
    return swipe_show(self, ges)
end

local tap_show = FileManagerMenu.onTapShowMenu
function FileManagerMenu:onTapShowMenu(ges)
    if atHome(self) and self.activation_menu ~= "swipe" and tryPanel("home", self.ui, self) then
        return true
    end
    return tap_show(self, ges)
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

local fm_dimensions = FileManagerMenu.onSetDimensions
function FileManagerMenu:onSetDimensions(...)
    reflow(self.ui)
    return fm_dimensions(self, ...)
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

-- Only the gestures change; ShowConfigMenu (key, dispatcher) is stock.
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
    return reader_dimensions(self, ...)
end

local reader_close = ReaderUI.onClose
function ReaderUI:onClose(...)
    closePanel(self)
    return reader_close(self, ...)
end
