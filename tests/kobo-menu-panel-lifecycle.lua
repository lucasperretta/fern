-- run-host: {repo} {stock}
--[[
Kobo menu panel: gesture hooks and lifecycle against the stock menu modules.

Usage: luajit tests/kobo-menu-panel-lifecycle.lua <repo root> <stock koreader root>

The stock FileManagerMenu, ReaderMenu, ReaderConfig, InputContainer touch zones
and TouchMenu run unchanged; their host UIs are minimal InputContainers.
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, Event, Geom = env.UI, env.Event, env.Geom

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- Stock menu modules with their heavy collaborators inert.
for _, name in ipairs{ "apps/cloudstorage/cloudstorage", "apps/filemanager/filemanagersetdefaults",
    "apps/filemanager/filemanagerutil", "cache", "fontlist", "pluginloader", "readhistory",
    "ui/widget/booklist", "ui/widget/doublespinwidget", "ui/widget/filechooser", "ui/widget/keyvaluepage",
    "ui/widget/spinwidget", "ui/widget/multiconfirmbox" } do
    package.loaded[name] = setmetatable({}, { __index = function() return function() end end })
end
local InputContainer = require("ui/widget/container/inputcontainer")
local closes = {}
local FileManager = InputContainer:extend{ name = "filemanager" }
function FileManager:onClose()
    closes[#closes + 1] = { host = self, panel_open = self._kobo_panel ~= nil }
    UI:close(self)
    return true
end
local ReaderUI = InputContainer:extend{ name = "reader" }
function ReaderUI:onClose()
    closes[#closes + 1] = { host = self, panel_open = self._kobo_panel ~= nil }
    self.document = nil
    UI:close(self)
    return true
end
package.loaded["apps/filemanager/filemanager"] = FileManager
package.loaded["apps/reader/readerui"] = ReaderUI

local dialogs = {}
local ConfigDialog = package.loaded["ui/widget/configdialog"]
function ConfigDialog:new(o)
    local dialog = env.WidgetContainer:new(o)
    dialog.kobo_stock_config = true
    function dialog.onShowConfigPanel() end
    function dialog.init() end -- ReaderConfig:onSetDimensions relayouts an open dialog
    dialogs[#dialogs + 1] = dialog
    return dialog
end

local FileManagerMenu = require("apps/filemanager/filemanagermenu")
local ReaderMenu = require("apps/reader/modules/readermenu")
local ReaderConfig = require("apps/reader/modules/readerconfig")
local stock_show_config = ReaderConfig.onShowConfigMenu
local stock_reader_swipe_menu = ReaderMenu.onSwipeShowMenu
local stock_reader_tap_menu = ReaderMenu.onTapShowMenu

-- Shared reader chrome (2-material-library-icons.lua contract).
local home_calls = {}
local StatusBar = env.WidgetContainer:extend{}
function StatusBar.height() return 129 end
function StatusBar:getSize() return Geom:new{ w = 1264, h = 129 } end
function StatusBar:paintTo() end
function StatusBar.pixels(units) return 3 * units end
local dividers = {}
function StatusBar.paintDivider(_, x, y, width, height) dividers[#dividers + 1] = { x = x, y = y + height - 3, w = width } end
function StatusBar:onShow() self.shown = (self.shown or 0) + 1 end
function StatusBar:onCloseWidget() self.closed = (self.closed or 0) + 1 end
local pending = {}
package.loaded.kobo_reader_chrome = {
    StatusBar = StatusBar, StatusPopups = {},
    isHome = function(chooser) return chooser.path == "/home" end,
    goHome = function(reader, search, before)
        home_calls[#home_calls + 1] = { reader = reader, search = search }
        if pending[reader] or not reader.document then return end
        pending[reader] = true
        if before then before() end
        UI:nextTick(function() if reader.document then reader:onClose() end end)
    end,
}

env.load("2-kobo-menu-panel.lua")
local api = package.loaded.kobo_menu_panel
check(api and api.show, "kobo_menu_panel.show is published")

local W, H = 1264, 1680
local function ges(kind, x, y, direction)
    return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, direction = direction, time = 0 }
end
local function top()
    local entry = UI.stack[#UI.stack]
    return entry and entry.widget
end
local function dirtyCount(mode)
    local n = 0
    for _, d in ipairs(UI.dirty) do if d.mode == mode then n = n + 1 end end
    return n
end

-- ── Home ─────────────────────────────────────────────────────────────────
-- A folder's header (2-material-library-icons.lua, a stock TitleBar): only
-- its Home glyph (left) and + (right) take taps; the path text between them
-- has no handler, so a tap there falls through to the file manager's menu zone.
local HEADER_BUTTON_W = 120
local function folderHeader(header_h)
    local header = env.WidgetContainer:new{ taps = {} }
    function header:getHeight() return header_h end
    function header:handleEvent(event)
        if event.handler ~= "onGesture" then return false end
        local g = event.args[1]
        if g.ges ~= "tap" or g.pos.y >= header_h then return false end
        local button = (g.pos.x < HEADER_BUTTON_W and "home") or (g.pos.x >= W - HEADER_BUTTON_W and "plus") or nil
        if button then self.taps[#self.taps + 1] = button end
        return button ~= nil
    end
    return header
end

local function newHome(path, header_h)
    UI:reset()
    local chooser = { path = path or "/home" }
    local fm = FileManager:new{ file_chooser = chooser }
    fm.menu = FileManagerMenu:new{ ui = fm }
    fm.menu.tab_item_table = env.tree("filemanager", {})
    fm.menu:initGesListener()
    if header_h then
        -- As in the file manager, the layout (with the header) comes before the menu module.
        chooser.custom_title_bar = folderHeader(header_h)
        fm[1], fm[2] = chooser.custom_title_bar, fm.menu
    else
        fm[1] = fm.menu
    end
    UI:show(fm)
    return fm
end

do
    local fm = newHome()
    -- Top edge, south swipe.
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south"))), "home top swipe handled")
    local panel = fm._kobo_panel
    check(panel and panel.host == "home", "home top swipe opens the Home panel")
    check(top() == panel.show_parent, "Home panel is the top window")
    dividers = {}
    panel.show_parent:paintTo(setmetatable({}, { __index = function() return function() end end }), 0, 0)
    check(#dividers == 0, "the Home panel paints no divider of its own (the status bar has it)")
    -- The bottom zone opens the same panel, not a second one.
    local shown = #UI.shown
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north"))), "home bottom swipe handled")
    check(#UI.shown == shown and fm._kobo_panel == panel, "both edges share one panel")
    -- × closes once, with one flash and no late work.
    UI.dirty = {}
    panel:closeMenu()
    panel:closeMenu()
    check(fm._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent), "× closes the Home panel")
    check(dirtyCount("flashui") == 1, "one close refresh after a repeated close, got " .. dirtyCount("flashui"))
    check(#UI.ticks == 0 and #UI.scheduled == 0, "no work queued after dismissal")
    -- The × hit area reaches the screen's right edge (its glyph stays put): a
    -- tap 2 px from the edge at header height closes the panel.
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    panel = fm._kobo_panel
    local stub_bb = setmetatable({}, { __index = function() return function() end end })
    panel:paintTo(stub_bb, 0, 0)
    local close
    for _, widget in ipairs(panel.widgets) do
        if widget.icon_name == "x" then close = widget end
    end
    check(close and close.dimen.x + close.dimen.w >= W - 2, "the × hit area reaches the right edge")
    local cy = close and close.dimen.y + math.floor(close.height / 2) or 0
    panel:handleEvent(Event:new("Gesture", ges("tap", W - 2, cy)))
    UI:runTicks()
    check(fm._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent),
        "a tap 2 px from the right edge at header height closes the panel")
    -- Bottom zone alone.
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north"))), "bottom swipe opens")
    check(fm._kobo_panel ~= nil, "bottom zone north swipe opens the Home panel")
    fm._kobo_panel:closeMenu()
    -- Other directions in the bottom zone are not taken.
    check(not fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "south"))), "bottom south swipe ignored")
    check(fm._kobo_panel == nil, "bottom south swipe does not open the panel")
    -- Tap-only activation: swipes keep their stock meaning.
    fm.menu.activation_menu = "tap"
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    check(fm._kobo_panel == nil, "tap-only activation ignores the bottom swipe")
    fm.menu.activation_menu = "swipe_tap"
end

do
    -- Another folder (gallery QL12, R66): the same Home panel, attached under
    -- the folder's header instead of Home's status bar.
    local HEADER = 97
    local fm = newHome("/books", HEADER)
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south"))), "folder top swipe handled")
    local panel = fm._kobo_panel
    check(panel and panel.host == "home", "a folder's top swipe opens the Home panel")
    check(panel and panel.top == HEADER and panel.dimen.y == HEADER, "the folder panel attaches under the folder header")
    check(panel and top() == panel.show_parent, "the folder panel is the top window")
    -- Home's status-bar divider is painted at the panel's top, inside its own area.
    dividers = {}
    panel.show_parent:paintTo(setmetatable({}, { __index = function() return function() end end }), 0, 0)
    check(#dividers == 1 and dividers[1].y == HEADER and dividers[1].x == 0 and dividers[1].w == panel.width,
        "the folder panel paints the status-bar divider under the header")
    -- The bottom zone opens the same panel, as at Home.
    local shown = #UI.shown
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north"))), "folder bottom swipe handled")
    check(#UI.shown == shown and fm._kobo_panel == panel, "a folder's edges share one panel")
    -- A tap on the header closes the panel and reaches the header's control
    -- (Home, +). The forwarded tap is delivered to the file manager, as
    -- UIManager:sendEvent does with the top window.
    local function headerTap(x, y)
        panel = fm._kobo_panel
        panel:paintTo(setmetatable({}, { __index = function() return function() end end }), 0, 0)
        UI.sent, UI.dirty = {}, {}
        fm.menu.menu_container = nil
        panel:handleEvent(Event:new("Gesture", ges("tap", x, y)))
        local closed = fm._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent)
        UI:runTicks()
        local forwarded = false
        for _, event in ipairs(UI.sent) do
            if event.handler == "onGesture" and event.args[1].pos.x == x and event.args[1].pos.y == y then
                forwarded = true
            end
        end
        return closed, forwarded
    end
    local header = fm.file_chooser.custom_title_bar
    local closed, forwarded = headerTap(40, HEADER - 10)
    check(closed, "a tap on the header's Home glyph closes the folder panel")
    check(forwarded and header.taps[#header.taps] == "home", "the Home glyph tap reaches the folder header")
    check(fm._kobo_panel == nil, "the Home glyph tap leaves the panel closed")
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    closed, forwarded = headerTap(W - 40, HEADER / 2)
    check(closed and forwarded and header.taps[#header.taps] == "plus", "a tap on + closes the panel and reaches +")
    check(fm._kobo_panel == nil, "the + tap leaves the panel closed")
    -- The path text takes no taps: its tap falls through to the menu's top
    -- zone, which must not open the panel (or the stock menu) again.
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    local taps = #header.taps
    closed, forwarded = headerTap(W / 2, 57)
    check(closed and forwarded, "a tap on the folder path closes the panel and is passed on")
    check(fm._kobo_panel == nil, "a tap on the folder path leaves the panel closed")
    check(not (fm.menu.menu_container and UI:isWidgetShown(fm.menu.menu_container)),
        "a tap on the folder path opens no stock menu")
    check(#header.taps == taps, "the path tap reaches no header button")
    check(dirtyCount("flashui") == 1, "a path tap makes only the close refresh, got " .. dirtyCount("flashui"))
    -- The next top tap opens the panel again (the forwarded tap is not remembered).
    fm.menu:handleEvent(Event:new("Gesture", ges("tap", W / 2, 57)))
    check(fm._kobo_panel ~= nil, "a later top tap in the folder still opens the panel")
    fm._kobo_panel:closeMenu()
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    panel = fm._kobo_panel
    check(panel ~= nil, "reopened in the folder")
    -- Remembered tab: shared with Home.
    panel:switchMenuTab(2)
    panel:closeMenu()
    local home = newHome()
    api.show("home", home, home.menu)
    check(home._kobo_panel and home._kobo_panel.cur_tab == 2 and home._kobo_panel.top == 129,
        "Home reopens on the folder's last tab, under its status bar")
    home._kobo_panel:switchMenuTab(1)
    home._kobo_panel:closeMenu()
    -- Without a header to measure, the panel falls back to the status bar height.
    local bare = newHome("/books")
    api.show("home", bare, bare.menu)
    check(bare._kobo_panel and bare._kobo_panel.top == 129, "no header: the status bar height")
    bare._kobo_panel:closeMenu()
    -- Rotation in a folder reopens the panel there, on its tab.
    fm = newHome("/books", HEADER)
    api.show("home", fm, fm.menu)
    panel = fm._kobo_panel
    panel:switchMenuTab(3)
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = H, h = W }))
    UI:runTicks()
    check(fm._kobo_panel and fm._kobo_panel ~= panel and fm._kobo_panel.cur_tab == 3
        and fm._kobo_panel.top == HEADER, "rotation in a folder reopens the folder panel on its tab")
    fm._kobo_panel:switchMenuTab(1)
    fm._kobo_panel:closeMenu()
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = H }))
    UI:runTicks()
end

do
    -- Rotation at Home: close, then reopen on the same tab after the host relayout.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(2)
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = H, h = W }))
    check(not UI:isWidgetShown(panel.show_parent), "rotation closes the panel")
    UI:runTicks()
    local reopened = fm._kobo_panel
    check(reopened and reopened ~= panel and reopened.cur_tab == 2, "rotation reopens the panel on its tab")
    -- Rotation, then the host closes before the tick: no reopen.
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = H }))
    fm:onClose()
    UI:runTicks()
    check(fm._kobo_panel == nil, "no reopen after the host closed")
    -- Opening a book closes FileManager: the panel goes first.
    fm = newHome()
    api.show("home", fm, fm.menu)
    closes = {}
    fm:onClose()
    check(closes[1] and closes[1].panel_open == false, "FileManager close closes the panel first")
    check(#UI.stack == 0, "nothing left on the stack")
end

do
    -- Exit on the rail runs the native Exit action once and closes the panel.
    local fm = newHome()
    local exits = 0
    local tree = fm.menu.tab_item_table
    for _, tab in ipairs(tree) do
        for _, item in ipairs(tab) do
            if item.id == "exit" then item.callback = function() exits = exits + 1 end end
        end
    end
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    check(panel.exit_item and panel.exit_item.id == "exit", "rail Exit is the native exit item")
    panel:onMenuSelect(panel.exit_item)
    check(exits == 1, "rail Exit invokes the native exit once")
    check(fm._kobo_panel == nil, "rail Exit closes the panel")
end

do
    -- Back pops one subpage; at the top it closes, like stock TouchMenu.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(2)
    local first = panel.item_table
    panel:onMenuSelect(first[1])
    check(#panel.item_table_stack == 1 and panel.item_table ~= first, "a group opens a subpage")
    panel:onBack()
    check(#panel.item_table_stack == 0 and panel.item_table == first, "Back pops the subpage")
    check(fm._kobo_panel == panel, "Back on a subpage keeps the panel open")
    panel:onBack()
    check(fm._kobo_panel == nil, "Back on the first screen closes the panel")
end

do
    -- A stale reference (closed elsewhere) does not block opening.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local stale = fm._kobo_panel
    for i = #UI.stack, 1, -1 do if UI.stack[i].widget == stale.show_parent then table.remove(UI.stack, i) end end
    fm._kobo_panel = stale
    api.show("home", fm, fm.menu)
    check(fm._kobo_panel ~= stale and UI:isWidgetShown(fm._kobo_panel.show_parent), "stale panel reference is replaced")
end

-- ── Reader ───────────────────────────────────────────────────────────────
local function newReader(kind)
    UI:reset()
    local doc = env.document(kind or "cre")
    local reader = ReaderUI:new{ document = doc.document, keyselection = { stopHighlightIndicator = function() end } }
    reader.menu = ReaderMenu:new{ ui = reader }
    reader.menu.tab_item_table = env.tree("reader", {})
    reader.menu:initGesListener()
    reader.config = ReaderConfig:new{ ui = reader, document = doc.document, configurable = doc.document.configurable }
    -- ReaderUI registers its modules as child widgets.
    reader[1], reader[2] = reader.menu, reader.config
    reader.handled_as_swipe = 0
    function reader:onHandledAsSwipe() self.handled_as_swipe = self.handled_as_swipe + 1 end
    UI:show(reader)
    return reader
end

check(ReaderConfig.onShowConfigMenu == stock_show_config, "ShowConfigMenu keeps the stock dialog")
check(ReaderMenu.onSwipeShowMenu ~= stock_reader_swipe_menu and ReaderMenu.onTapShowMenu ~= stock_reader_tap_menu,
    "reader top menu gestures are routed to the panel")

do
    local reader = newReader()
    -- Bottom swipe opens the book panel under the status bar.
    check(reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north"))), "reader bottom swipe handled")
    local panel = reader._kobo_panel
    check(panel and panel.host == "reader" and panel.top == 129, "reader bottom swipe opens the book panel")
    check(reader.handled_as_swipe == 1, "pan scroll is cancelled (HandledAsSwipe)")
    check(#panel.tab_item_table == 5 and panel.tab_item_table[1].kobo_key == "book", "book panel rail")
    panel:closeMenu()
    -- The stock dialog stays on its key and dispatcher event.
    reader:handleEvent(Event:new("ShowConfigMenu"))
    check(top() and top().kobo_stock_config and reader._kobo_panel == nil, "ShowConfigMenu opens the stock dialog")
    UI:close(top())
end

-- ── The top menu is the panel (Home and book) ─────────────────────────────
-- The stock TouchMenu container is a CenterContainer holding a TouchMenu,
-- which is inert in this environment (it needs a real screen).
local real_touchmenu = package.loaded["ui/widget/touchmenu"]
local InertTouchMenu = env.WidgetContainer:extend{}
local function stockMenuShown(menu)
    local container = menu.menu_container
    return container ~= nil and UI:isWidgetShown(container) and top() == container
end
local function closeAll(host)
    if host._kobo_panel then host._kobo_panel:closeMenu() end
    while #UI.stack > 1 do UI:close(top()) end
    host.menu.menu_container = nil
end

do
    -- Book: top tap and top south swipe open the book panel, not TouchMenu and the bottom dialog.
    local reader = newReader()
    dialogs = {}
    check(reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20))), "reader top tap handled")
    local panel = reader._kobo_panel
    check(panel and panel.host == "reader" and top() == panel.show_parent, "reader top tap opens the book panel")
    check(reader.menu.menu_container == nil and #dialogs == 0, "reader top tap opens neither TouchMenu nor the bottom dialog")
    -- A second tap reaches the open panel's status bar first, never a second panel.
    local bar
    for i = 1, 8 do
        local name, value = debug.getupvalue(panel.show_parent.paintTo, i)
        if name == "status" then bar = value end
    end
    local taps = 0
    function bar:onGesture(g) if g.pos.y < 129 then taps = taps + 1 return true end end
    top():handleEvent(Event:new("Gesture", ges("tap", W - 40, 20)))
    check(taps == 1 and reader._kobo_panel == panel, "a status bar tap on the open panel reaches the status bar")
    closeAll(reader)
    check(reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south"))), "reader top swipe handled")
    check(reader._kobo_panel and reader.menu.menu_container == nil and #dialogs == 0,
        "reader top swipe opens the book panel")
    check(reader.handled_as_swipe >= 1, "the top swipe cancels the pan scroll")
    closeAll(reader)
    -- Activation setting: tap only ignores the top swipe; swipe only ignores the top tap.
    reader.menu.activation_menu = "tap"
    check(not reader.menu:onSwipeShowMenu(ges("swipe", W / 2, 20, "south")) and reader._kobo_panel == nil,
        "tap-only activation ignores the top swipe")
    check(reader.menu:onTapShowMenu(ges("tap", W / 2, 20)) and reader._kobo_panel ~= nil, "tap-only activation keeps the top tap")
    closeAll(reader)
    reader.menu.activation_menu = "swipe"
    check(not reader.menu:onTapShowMenu(ges("tap", W / 2, 20)) and reader._kobo_panel == nil,
        "swipe-only activation ignores the top tap")
    check(reader.menu:onSwipeShowMenu(ges("swipe", W / 2, 20, "south")) and reader._kobo_panel ~= nil,
        "swipe-only activation keeps the top swipe")
    closeAll(reader)
    reader.menu.activation_menu = "swipe_tap"
    -- A north swipe on the top edge is not a menu request.
    reader.menu:onSwipeShowMenu(ges("swipe", W / 2, 20, "north"))
    check(reader._kobo_panel == nil and reader.menu.menu_container == nil, "a north swipe on the top edge opens nothing")
    -- ShowMenu (Menu key without touch, gesture and dispatcher actions), a quick menu and the Menu key.
    check(reader:handleEvent(Event:new("ShowMenu")) and reader._kobo_panel ~= nil and reader.menu.menu_container == nil,
        "ShowMenu opens the book panel")
    closeAll(reader)
    reader:handleEvent(Event:new("ShowMenu", nil, { qm_show = true }))
    check(reader._kobo_panel ~= nil and reader.menu.menu_container == nil, "ShowMenu from a quick menu opens the book panel")
    closeAll(reader)
    reader.menu:onPressMenu()
    check(reader._kobo_panel ~= nil and reader.menu.menu_container == nil and #dialogs == 0,
        "the Menu key opens the book panel")
    closeAll(reader)
    reader.menu:onKeyPressShowMenu()
    check(reader._kobo_panel ~= nil and reader.menu.menu_container == nil, "KeyPressShowMenu opens the book panel")
    closeAll(reader)
    -- Menu search builds the stock tree without showing it.
    package.loaded["ui/widget/touchmenu"] = InertTouchMenu
    reader.menu:onShowMenu(nil, true)
    check(reader._kobo_panel == nil and reader.menu.menu_container ~= nil
        and not UI:isWidgetShown(reader.menu.menu_container), "menu search keeps the hidden stock menu")
    reader.menu.menu_container = nil
    package.loaded["ui/widget/touchmenu"] = real_touchmenu
end

do
    -- Book fallback: a panel that cannot open leaves the stock top menu (and its
    -- bottom dialog), tried once per request.
    package.loaded["ui/widget/touchmenu"] = InertTouchMenu
    local reader = newReader()
    reader.doc_settings = { saveSetting = function() end } -- the stock menu saves its tab on close
    local bar_new, attempts = StatusBar.new, 0
    StatusBar.new = function() attempts = attempts + 1 error("status bar broke") end
    reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(attempts == 1 and reader._kobo_panel == nil and stockMenuShown(reader.menu),
        "a failing panel falls back to the stock top menu on a top tap (" .. attempts .. " attempts)")
    check(#dialogs == 1, "the stock fallback keeps the stock bottom dialog")
    closeAll(reader)
    attempts = 0
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    check(attempts == 1 and stockMenuShown(reader.menu), "a failing panel falls back on a top swipe")
    closeAll(reader)
    attempts = 0
    reader:handleEvent(Event:new("ShowMenu"))
    check(attempts == 1 and stockMenuShown(reader.menu), "a failing panel falls back on ShowMenu")
    closeAll(reader)
    StatusBar.new = bar_new
    dialogs = {}
    -- Switched off: stock top menu; rotation reopens the stock menu that is open, not the panel.
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(reader._kobo_panel == nil and stockMenuShown(reader.menu), "kobo_menu_panel_off keeps the stock top menu")
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = H }))
    UI:runTicks()
    check(reader._kobo_panel == nil and stockMenuShown(reader.menu), "rotation reopens an open stock menu as stock")
    closeAll(reader)
    dialogs = {}
    package.loaded["ui/widget/touchmenu"] = real_touchmenu
end

do
    -- Home: top tap, ShowMenu and the Menu key open the Home panel; elsewhere stock.
    package.loaded["ui/widget/touchmenu"] = InertTouchMenu
    local fm = newHome()
    check(fm.menu:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20))), "home top tap handled")
    check(fm._kobo_panel and fm._kobo_panel.host == "home" and fm.menu.menu_container == nil,
        "home top tap opens the Home panel")
    closeAll(fm)
    check(fm:handleEvent(Event:new("ShowMenu")) and fm._kobo_panel ~= nil and fm.menu.menu_container == nil,
        "ShowMenu at Home opens the Home panel")
    closeAll(fm)
    fm.menu:onKeyPressShowMenu()
    check(fm._kobo_panel ~= nil and fm.menu.menu_container == nil, "the Menu key at Home opens the Home panel")
    closeAll(fm)
    fm.menu:onShowMenu(nil, true)
    check(fm._kobo_panel == nil and fm.menu.menu_container ~= nil and not UI:isWidgetShown(fm.menu.menu_container),
        "menu search at Home keeps the hidden stock menu")
    fm.menu.menu_container = nil
    -- Fallback at Home.
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    fm:handleEvent(Event:new("ShowMenu"))
    check(fm._kobo_panel == nil and stockMenuShown(fm.menu), "panel off: ShowMenu at Home opens the stock menu")
    closeAll(fm)
    fm.menu:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(fm._kobo_panel == nil and stockMenuShown(fm.menu), "panel off: the Home top tap opens the stock menu")
    closeAll(fm)
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    -- Other folders open the same panel; menu search and the off switch stay stock.
    local other = newHome("/books")
    check(other:handleEvent(Event:new("ShowMenu")) and other._kobo_panel ~= nil and other.menu.menu_container == nil,
        "ShowMenu in another folder opens the Home panel")
    closeAll(other)
    other.menu:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(other._kobo_panel ~= nil and other.menu.menu_container == nil, "a folder's top tap opens the Home panel")
    closeAll(other)
    other.menu:onKeyPressShowMenu()
    check(other._kobo_panel ~= nil, "the Menu key in another folder opens the Home panel")
    closeAll(other)
    other.menu:onShowMenu(nil, true)
    check(other._kobo_panel == nil and other.menu.menu_container ~= nil
        and not UI:isWidgetShown(other.menu.menu_container), "menu search in a folder keeps the hidden stock menu")
    other.menu.menu_container = nil
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    other:handleEvent(Event:new("ShowMenu"))
    check(other._kobo_panel == nil and stockMenuShown(other.menu), "panel off: ShowMenu in a folder opens the stock menu")
    closeAll(other)
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    -- Without Fern's library chrome every folder keeps the stock menu.
    local saved_chrome = package.loaded.kobo_reader_chrome
    package.loaded.kobo_reader_chrome = nil
    other:handleEvent(Event:new("ShowMenu"))
    check(other._kobo_panel == nil and stockMenuShown(other.menu), "no library chrome: the stock menu")
    closeAll(other)
    package.loaded.kobo_reader_chrome = saved_chrome
    package.loaded["ui/widget/touchmenu"] = real_touchmenu
end

do
    -- A patch loaded after this one (2-material-library-icons.lua) replaces
    -- ReaderMenu.onShowMenu with its stock menu under the status bar: the
    -- routing still applies, and the fallback reaches that replacement.
    local routed, later = ReaderMenu.onShowMenu, 0
    function ReaderMenu:onShowMenu() later = later + 1 return true end
    local reader = newReader()
    reader:handleEvent(Event:new("ShowMenu"))
    check(reader._kobo_panel ~= nil and later == 0, "ShowMenu opens the panel over a later onShowMenu patch")
    closeAll(reader)
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    reader:handleEvent(Event:new("ShowMenu"))
    reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(reader._kobo_panel == nil and later == 2, "the fallback reaches the later onShowMenu patch, once per request")
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    closeAll(reader)
    dialogs = {}
    ReaderMenu.onShowMenu = routed
end

do
    -- Status-bar Home: one panel close and one native book close.
    local reader = newReader()
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local container = panel.show_parent
    local status
    for _, entry in ipairs(UI.stack) do if entry.widget == container then status = true end end
    check(status, "reader panel container shown")
    closes = {}
    -- The container's status bar is the first child handler; reach its callbacks.
    local bar
    local up = 1
    while true do
        local name, value = debug.getupvalue(container.paintTo, up)
        if not name then break end
        if name == "status" then bar = value end
        up = up + 1
    end
    check(bar and bar.back, "reader panel has the shared status bar")
    bar.back()
    bar.back()
    check(reader._kobo_panel == nil, "Home closes the panel first")
    UI:runTicks()
    check(#closes == 1 and closes[1].host == reader, "Home closes the book once")
    check(bar.shown == 1 and bar.closed == 1, "status bar shown and closed once")
end

do
    -- Reader closes while the panel is open (another path than Home).
    local reader = newReader()
    api.show("reader", reader, reader.menu)
    closes = {}
    reader:onClose()
    check(closes[1] and closes[1].panel_open == false, "reader close closes the panel first")
    check(#UI.stack == 0, "reader and panel gone")
    check(#UI.ticks == 0 and #UI.scheduled == 0, "no late work after reader close")
end

do
    -- Rotation in a book: ReaderView sends SetDimensions to the reader's modules.
    local reader = newReader("kopt")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = H, h = W }))
    check(not UI:isWidgetShown(panel.show_parent), "rotation closes the reader panel")
    UI:runTicks()
    check(reader._kobo_panel and reader._kobo_panel.cur_tab == 2, "rotation reopens the reader panel on its tab")
    -- Text tab of a PDF has the fixed-layout rows.
    local rows = {}
    for _, item in ipairs(reader._kobo_panel.tab_item_table[2]) do rows[#rows + 1] = env.text(item) end
    check(table.concat(rows, "|") == "Zoom|Cropping|Contrast|Reflow & columns|More page options",
        "PDF Text tab rows: " .. table.concat(rows, "|"))
    reader._kobo_panel:closeMenu()
end

do
    -- Suspend and resume: one rebuild on resume, nothing while idle or after close.
    local reader = newReader()
    reader.audiobook = {
        _init_ok = true, _hasMediaOverlays = function() return true end,
        media_sync = { state = "playing", playback_bar = { chapter_title = "Chapter 8" } },
        onMediaPlayPause = function(self)
            self.toggled = (self.toggled or 0) + 1
            self.media_sync.state = "playing"
        end,
        startMediaPlayback = function(self, options)
            self.started = (self.started or 0) + 1
            self.start_options = options
        end,
    }
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(1)
    UI:runTicks()
    check(#UI.ticks == 0 and #UI.scheduled == 0, "no idle work while the panel is open")
    local card = panel.tab_item_table[1][1].kobo_card
    check(card and card.glyph == "pause" and card.detail == "Playing · Chapter 8", "narration card shows playing")
    UI:broadcastEvent(Event:new("Suspend"))
    reader.audiobook.media_sync.state = "paused"
    UI:broadcastEvent(Event:new("Resume"))
    check(#UI.ticks == 1, "resume queues one rebuild")
    UI.dirty = {}
    UI:runTicks()
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui", "resume rebuild is one ui refresh")
    check(card.glyph == "play" and card.detail == "Paused · Chapter 8", "narration card follows the player after resume")
    -- Tapping the card pauses or resumes and leaves the panel where it is
    -- (R18 U9): the card redraws with the new state, no flash.
    local bb = setmetatable({}, { __index = function() return function() end end })
    panel:paintTo(bb, 0, 0)
    UI.dirty = {}
    panel:onMenuSelect(panel.tab_item_table[1][1])
    check(reader.audiobook.toggled == 1 and reader._kobo_panel == panel and not panel.closed,
        "narration card toggles and the panel stays open")
    check(dirtyCount("flashui") == 0 and #UI.dirty >= 1, "narration card redraws in place, no flash")
    -- Stopped: a single tap starts narration, with the original panel above it.
    reader.audiobook.media_sync.state = "stopped"
    UI.dirty = {}
    panel:onMenuSelect(panel.tab_item_table[1][1])
    check(reader.audiobook.started == 1 and reader._kobo_panel == panel, "start keeps the panel")
    check(reader.audiobook.start_options.underneath == panel.show_parent, "start puts the bar under the panel")
    reader.audiobook.media_sync.state = "playing"
    reader.audiobook.start_options.on_state_changed()
    check(card.glyph == "pause" and dirtyCount("flashui") == 0, "start updates the card without a flash")
    reader.audiobook.media_sync.state = "stopped"
    reader.audiobook._overlay_job = {}
    reader.audiobook.media_sync.stop = function()
        reader.audiobook._overlay_job = nil
        reader.audiobook.start_options.on_state_changed()
    end
    check(card.detail == "Cancel loading", "loading has a visible Cancel")
    panel:onMenuSelect(panel.tab_item_table[1][1])
    check(reader.audiobook._overlay_job == nil and reader._kobo_panel == panel, "Cancel stops loading and keeps the panel")
    panel:closeMenu()
    UI.dirty = {}
    reader.audiobook.start_options.on_state_changed()
    check(#UI.dirty == 0, "completion leaves the closed panel alone")
    UI:broadcastEvent(Event:new("Resume"))
    check(#UI.ticks == 0 and #UI.scheduled == 0, "no work after dismissal on resume")
    -- A loading player is not started twice.
    reader.audiobook.media_sync.state = "loading"
    api.show("reader", reader, reader.menu)
    reader._kobo_panel:onMenuSelect(reader._kobo_panel.tab_item_table[1][1])
    check(reader.audiobook.started == 1 and reader.audiobook.toggled == 1, "loading narration is not restarted")
end

do
    -- The mini player can start loading before the panel exists.
    local reader = newReader()
    local plugin = {
        _init_ok = true, _hasMediaOverlays = function() return true end,
        _overlay_job = {}, media_sync = { state = "stopped" },
        onMediaPlayPause = function(self) self.toggled = (self.toggled or 0) + 1 end,
    }
    reader.audiobook = plugin
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    UI:runTicks()
    local bb = setmetatable({}, { __index = function() return function() end end })
    panel:switchMenuTab(1)
    panel:paintTo(bb, 0, 0)
    local widget = panel.parts.rows[1].widget
    local function drawnDetail()
        return panel.parts.rows[1].widget.parts[3].widget.text
    end
    check(drawnDetail() == "Cancel loading", "the open card renders Cancel while the mini player's job runs")
    plugin._overlay_job = nil
    plugin.media_sync.state = "playing"
    UI.dirty = {}
    widget:onTapSelect()
    check(not plugin.toggled, "a tap on the painted Cancel cannot pause playback")
    if panel.refreshNarrationCard then panel:refreshNarrationCard() end
    check(drawnDetail() == "Playing", "completion from the mini player redraws the actual card widget")
    panel:paintTo(bb, 0, 0)
    widget:onTapSelect()
    check(plugin.toggled == 1, "a tap on the updated card controls playback")
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui" and UI.dirty[1].region.h == widget.height,
        "completion refreshes only the narration card")
    if panel.refreshNarrationCard then panel:refreshNarrationCard() end
    check(#UI.dirty == 1, "an unchanged state does not refresh again")
    panel:closeMenu()
    UI.dirty = {}
    if panel.refreshNarrationCard then panel:refreshNarrationCard() end
    check(#UI.dirty == 0, "a closed panel does not refresh")
end

do
    -- Audio speed stepper: player limits, and the row value refreshes.
    local reader = newReader()
    local speeds = {}
    local bar = { tts_mode = false, playback_speed = 0.5, _speedText = function(self) return self.playback_speed .. "×" end }
    bar.on_speed = function(speed) speeds[#speeds + 1] = speed; bar.playback_speed = speed end
    reader.audiobook = { _init_ok = true, media_sync = { state = "playing", playback_bar = bar } }
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local speed = panel.tab_item_table[3][1]
    check(speed.kobo_stepper and speed.enabled_func(), "speed stepper enabled while narration plays")
    speed.kobo_stepper.step("-")
    check(speeds[1] == 0.5, "speed stays at the player minimum")
    speed.kobo_stepper.step("+")
    check(speeds[2] == 0.55, "speed steps by 0.05")
    check(#UI.ticks == 1, "stepper refreshes the panel once")
    UI:runTicks()
    panel:closeMenu()
    -- Text-to-speech: its bar is the sync controller's; the row is disabled
    -- and a step does not reach either bar.
    reader.audiobook.media_sync.state = "stopped"
    local tts = { tts_mode = true, playback_speed = 0.25 }
    tts.on_speed = function(speed) speeds[#speeds + 1] = speed end
    reader.audiobook.sync_controller = { playback_bar = tts }
    api.show("reader", reader, reader.menu)
    speed = reader._kobo_panel.tab_item_table[3][1]
    check(speed.enabled_func() == false, "speed disabled during text-to-speech")
    speed.kobo_stepper.step("-")
    check(#speeds == 2, "a step during text-to-speech sets no speed")
    reader._kobo_panel:closeMenu()
    reader.audiobook.sync_controller = nil
    reader.audiobook.media_sync.state = "stopped"
    api.show("reader", reader, reader.menu)
    check(reader._kobo_panel.tab_item_table[3][1].enabled_func() == false, "speed disabled without narration")
end

-- ── Refresh regions, press feedback and row input ────────────────────────
-- A blitbuffer stand-in: the panel paints through it, nothing is drawn.
local bb = setmetatable({}, { __index = function() return function() end end })
local function paintShown(panel)
    panel.show_parent:paintTo(bb, 0, 0)
end
local function rowNamed(panel, label)
    for _, widget in ipairs(panel.widgets) do
        local item = widget.item
        if item and env.text(item) == label then return widget end
    end
end

do
    local chrome = package.loaded.kobo_reader_chrome
    chrome.hasHomeStatusBar = function() return true end
    local home = newHome()
    api.show("home", home, home.menu)
    home._kobo_panel:switchMenuTab(1)
    home._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", home, home.menu)
    local panel = home._kobo_panel
    local open = UI.dirty[#UI.dirty]
    check(UI.dirty[1].widget == home and UI.dirty[1].mode == nil,
        "opening marks the Home window for paint without a separate refresh")
    check(open.mode == "flashui" and open.region.y == 0, "opening refreshes the Home status bar with the panel")
    local more
    for _, part in ipairs(panel.parts.rail) do
        if part.widget.caption_text == "More" then
            more = part.widget.glyph.file or part.widget.icon_name
        end
    end
    check(more == "ellipsis" or more and more:match("/ellipsis%.svg$"),
        "More uses three dots on the panel rail")
    local theme = package.loaded.kobo_theme
    local surfaces = theme.get("surfaces")
    theme.set("surfaces", not surfaces)
    UI.dirty = {}
    panel:updateItems()
    local restyle = UI.dirty[#UI.dirty]
    check(UI.dirty[1].widget == home and restyle.mode == "ui" and restyle.region.y == 0,
        "changing the rail colors repaints the attached Home status bar")
    theme.set("surfaces", surfaces)
    UI.dirty = {}
    panel:closeMenu()
    local close = UI.dirty[#UI.dirty]
    check(close.mode == "flashui" and close.region.y == 0, "closing refreshes the Home status bar with the panel")
    chrome.hasHomeStatusBar = nil
end

do
    -- Open flashes once (is_fresh survives init) and, in a book, covers the
    -- status-bar strip the container paints; close covers it too.
    local reader = newReader()
    UI.dirty = {}
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local open = UI.dirty[1]
    check(#UI.dirty == 1 and open.mode == "flashui", "reader open is one flashui refresh, got "
        .. tostring(open and open.mode) .. " x" .. #UI.dirty)
    check(open and open.widget == panel.show_parent, "reader open refresh targets the shown container")
    check(open and open.region.y == 0 and open.region.y + open.region.h >= panel.top + panel.dimen.h,
        "reader open refresh includes the status-bar strip")
    UI.dirty = {}
    panel:switchMenuTab(2)
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui" and UI.dirty[1].region.y == panel.top,
        "a later rebuild is a ui refresh of the panel only")
    UI.dirty = {}
    panel:closeMenu()
    local close = UI.dirty[#UI.dirty]
    check(close and close.mode == "flashui" and close.region.y == 0
        and close.region.h >= panel.top + panel.dimen.h, "reader close refresh includes the status-bar strip")
end

do
    -- The remembered Settings tab covers a whole page. The Library menu
    -- still uses just the panel area, with no status strip in its regions.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    fm._kobo_panel:switchMenuTab(2)
    fm._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", fm, fm.menu)
    check(#UI.dirty == 1 and UI.dirty[1].mode == "full" and not UI.dirty[1].region,
        "opening directly on Settings refreshes the whole display")
    fm._kobo_panel:switchMenuTab(1)
    fm._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    check(#UI.dirty == 1 and UI.dirty[1].mode == "flashui" and UI.dirty[1].region.y == panel.top,
        "home open is one flashui refresh of the panel")
    UI.dirty = {}
    panel:closeMenu()
    check(UI.dirty[1] and UI.dirty[1].region.y == panel.top, "home close refreshes the panel area")
end

do
    -- No close flash while the host is being replaced (stock TouchMenu).
    local reader = newReader()
    api.show("reader", reader, reader.menu)
    reader.tearing_down = true
    UI.dirty = {}
    reader:onClose()
    check(dirtyCount("flashui") == 0, "no close flash while the reader tears down")
end

do
    -- Press feedback through the real container: touch, paint, release.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(1)
    paintShown(panel)
    local row = rowNamed(panel, "Recently opened")
    check(row ~= nil, "Recently opened row painted")
    local d = row.dimen
    local pos = { x = d.x + 20, y = d.y + 10 }
    UI.dirty = {}
    UI:sendEvent(Event:new("Gesture", ges("touch", pos.x, pos.y)))
    check(panel._button_press and panel._button_press.down and panel._button_press.target == row,
        "touch on a row starts press feedback")
    check(UI.dirty[1] and UI.dirty[1].widget == panel.show_parent and UI.dirty[1].mode == "ui",
        "press feedback repaints the shown container")
    paintShown(panel)
    UI:sendEvent(Event:new("Gesture", ges("tap", pos.x, pos.y)))
    check(not (panel._button_press and panel._button_press.down), "release clears press feedback")
    if fm._kobo_panel then fm._kobo_panel:closeMenu() end
    check(#UI.scheduled == 0, "no press expiry left after close")
end

do
    -- Checkbox rows: a tap on the drawn box reaches checkmark_callback, a tap
    -- on the label the item callback (stock TouchMenu).
    UI:reset()
    local calls = {}
    local item = { text = "Font family fonts", checked_func = function() return false end, keep_menu_open = true,
        callback = function() calls[#calls + 1] = "callback" end,
        checkmark_callback = function() calls[#calls + 1] = "checkmark" end }
    local container = env.WidgetContainer:new{ dimen = Geom:new{ w = W, h = H } }
    local panel = env.load("KoboMenuPanel.lua").Panel:new{ host = "reader", top = 129, show_parent = container,
        tab_item_table = { { kobo_caption = "T", kobo_icon = "type", item } }, not_shown = true }
    panel.not_shown = nil
    container[1] = panel
    UI:show(container)
    panel:onShow()
    panel:updateItems(1)
    panel:paintTo(bb, 0, 0)
    local row = rowNamed(panel, "Font family fonts")
    local d = row.dimen
    panel:handleEvent(Event:new("Gesture", ges("tap", d.x + d.w - 5, d.y + math.floor(d.h / 2))))
    panel:paintTo(bb, 0, 0)
    row = rowNamed(panel, "Font family fonts")
    d = row.dimen
    panel:handleEvent(Event:new("Gesture", ges("tap", d.x + 30, d.y + math.floor(d.h / 2))))
    check(calls[1] == "checkmark" and calls[2] == "callback",
        "checkbox tap reaches checkmark_callback, label tap the callback: " .. table.concat(calls, ","))
    UI:close(container)
end

do
    -- Glyphs: radio choices show only the ✓ of the chosen row (no empty box);
    -- with color rendering off (this environment) green glyphs use the ink set.
    UI:reset()
    local function glyphs(row)
        local files = {}
        for _, part in ipairs(row.parts) do
            local file = part.widget.file
            if file then files[#files + 1] = file:match("([^/]+/[^/]+)%.svg$") end
        end
        return table.concat(files, ",")
    end
    local tab = { kobo_caption = "T", kobo_icon = "type",
        { text = "Chosen", radio = true, checked_func = function() return true end, callback = function() end },
        { text = "Other", radio = true, checked_func = function() return false end, callback = function() end },
        { text = "Toggle", checked_func = function() return false end, callback = function() end },
    }
    local panel = env.load("KoboMenuPanel.lua").Panel:new{ host = "home", top = 129,
        tab_item_table = { tab }, not_shown = true }
    panel.not_shown = nil
    UI:show(panel)
    panel:updateItems(1)
    check(glyphs(rowNamed(panel, "Chosen")) == "ink/check", "chosen radio shows ✓: " .. glyphs(rowNamed(panel, "Chosen")))
    check(glyphs(rowNamed(panel, "Other")) == "", "unchosen radio shows nothing: " .. glyphs(rowNamed(panel, "Other")))
    check(glyphs(rowNamed(panel, "Toggle")):match("ink/box$") ~= nil, "unchecked toggle shows an empty box: "
        .. glyphs(rowNamed(panel, "Toggle")))
    tab.kobo_key = "settings"
    panel:updateItems(1)
    check(glyphs(rowNamed(panel, "Chosen")) == "ink/setting,ink/check",
        "selected Settings choices keep the check beside a leading icon")
    check(glyphs(rowNamed(panel, "Other")) == "ink/setting",
        "unselected Settings choices also show a leading icon")
    check(glyphs(rowNamed(panel, "Toggle")) == "ink/setting,ink/box",
        "Settings switches keep their checkbox beside a leading icon")
    UI:close(panel)
end

do
    -- Option values honor the stock precision; untitled options read as words.
    local Kobo = env.load("KoboMenuPanel.lua")
    local doc = env.document("kopt")
    doc.document.configurable.page_margin = 0.15
    local margin = Kobo.optionItem(function() end, doc, "page_margin")
    check(margin and margin.kobo_stepper and margin.kobo_stepper.value() == "0.15",
        "PDF page margin shows two decimals: " .. tostring(margin and margin.kobo_stepper and margin.kobo_stepper.value()))
    -- The presets and the stepper are told apart, in sentence case, in both formats.
    for _, kind in ipairs{ "kopt", "cre" } do
        local d = kind == "kopt" and doc or env.document("cre")
        local size = Kobo.optionItem(function() end, d, "font_size")
        local fine = Kobo.optionItem(function() end, d, "font_fine_tune")
        check(size and env.text(size) == "Font size presets", kind .. " font_size row is Font size presets: "
            .. tostring(size and env.text(size)))
        check(fine and env.text(fine) == "Font size", kind .. " font_fine_tune row is Font size: "
            .. tostring(fine and env.text(fine)))
    end
    local spacing = Kobo.optionItem(function() end, env.document("cre"), "line_spacing")
    check(spacing and spacing.kobo_stepper.value() == "100%", "EPUB line spacing reads 100% as in the gallery: "
        .. tostring(spacing and spacing.kobo_stepper.value()))
end

do
    -- Every page and subpage builds without error, in EPUB, PDF and at Home
    -- (catches option rows whose stock fields have unexpected types).
    local pages = 0
    local function walk(panel, path, depth)
        if depth > 6 then return end
        for p = 1, panel.page_num or 1 do
            local ok, err = pcall(panel.onGotoPage, panel, p)
            pages = pages + 1
            check(ok, "page builds: " .. path .. " p" .. p .. ": " .. tostring(err))
        end
        local list = {}
        for _, item in ipairs(panel.item_table) do list[#list + 1] = item end
        for _, item in ipairs(list) do
            if item.sub_item_table_func or item.sub_item_table then
                local name = item.text_func and item.text_func() or item.text or "?"
                local before = #panel.item_table_stack
                local ok, err = pcall(panel.onMenuSelect, panel, item)
                check(ok, "subpage opens: " .. path .. " › " .. tostring(name) .. ": " .. tostring(err))
                if ok and #panel.item_table_stack > before then
                    walk(panel, path .. " › " .. tostring(name), depth + 1)
                    panel:backToUpperMenu(true)
                end
            end
        end
    end
    for _, kind in ipairs{ "cre", "kopt" } do
        local reader = newReader(kind)
        reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
        local panel = reader._kobo_panel
        for t = 1, #panel.tab_item_table do
            panel:switchMenuTab(t)
            walk(panel, kind .. ":" .. panel.tab_item_table[t].kobo_caption, 0)
        end
    end
    local fm = newHome()
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    local panel = fm._kobo_panel
    for t = 1, #panel.tab_item_table do
        panel:switchMenuTab(t)
        walk(panel, "home:" .. panel.tab_item_table[t].kobo_caption, 0)
    end
    check(pages > 100, "page walk covered " .. pages .. " pages")
end

do
    -- Pager targets (Decision 85, option A): each arrow's target runs from its
    -- row end to the count, as on the reader sheets and the picker; the glyph
    -- and its press chip stay in the gallery's 44 px slot, 40 px from center.
    local function u(n) return math.floor(n * W / 568 + 0.5) end
    local stub_bb = setmetatable({}, { __index = function() return function() end end })
    local fm = newHome()
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    local panel = fm._kobo_panel
    local function arrows()
        panel:paintTo(stub_bb, 0, 0)
        local prev, next_
        for _, widget in ipairs(panel.widgets) do
            if widget.icon_name == "back" and widget.slot_w then prev = widget end
            if widget.icon_name == "skip" and widget.slot_w then next_ = widget end
        end
        return prev, next_
    end
    local function findPaged(depth)
        if (panel.page_num or 1) > 1 then return true end
        if depth > 3 then return false end
        local list = {}
        for _, item in ipairs(panel.item_table) do list[#list + 1] = item end
        for _, item in ipairs(list) do
            if item.sub_item_table_func or item.sub_item_table then
                local before = #panel.item_table_stack
                if pcall(panel.onMenuSelect, panel, item) and #panel.item_table_stack > before then
                    if findPaged(depth + 1) then return true end
                    panel:backToUpperMenu(true)
                end
            end
        end
        return false
    end
    local found = false
    for t = 1, #panel.tab_item_table do
        panel:switchMenuTab(t)
        if findPaged(0) then found = true break end
    end
    check(found, "a paged panel page exists for the pager check")
    if found then
        panel:onGotoPage(1)
        local prev, next_ = arrows()
        check(prev and next_, "the pager shows both arrows")
        if prev and next_ then
            local prev_slot = prev.dimen.x + prev.slot_x
            local next_slot = next_.dimen.x + next_.slot_x
            check(prev.slot_w == u(44) and next_.slot_w == u(44), "the glyph slots stay 44 units")
            check(next_slot - (prev_slot + u(44)) == 2 * u(40), "the slots stay 40 units either side of the center")
            check(prev.dimen.w > u(44) and next_.dimen.w > u(44), "both targets are wider than the old slots")
            check(prev.dimen.x + prev.dimen.w <= next_.dimen.x, "the two targets do not overlap")
            check(prev.dimen.x + prev.dimen.w > prev_slot + u(44) - 1 and next_.dimen.x <= next_slot,
                "each target covers its old slot")
            local _, region = prev:pressTarget()
            check(region.x >= prev_slot and region.x + region.w <= prev_slot + u(44)
                and region.w < prev.slot_w, "the press refreshes the padded glyph within the slot")
            local padding = u(5 * 568 / 420)
            check(region.x + padding == prev.glyph_x + prev.glyph_ink.left
                and region.x + region.w - padding == prev.glyph_x + prev.glyph_ink.right,
                "the press has equal padding around the arrow ink")
            -- A tap at the row's left end pages back (wrapping from page 1).
            local cy = prev.dimen.y + math.floor(prev.dimen.h / 2)
            local start = panel.page
            panel:handleEvent(Event:new("Gesture", ges("tap", prev.dimen.x + 2, cy)))
            UI:runTicks()
            check(panel.page ~= start, "a tap at the left row end pages: " .. tostring(panel.page))
            local _, n2 = arrows()
            local after = panel.page
            -- The last page is shorter, so its pager sits higher.
            cy = n2.dimen.y + math.floor(n2.dimen.h / 2)
            panel:handleEvent(Event:new("Gesture", ges("tap", n2.dimen.x + n2.dimen.w - 2, cy)))
            UI:runTicks()
            check(panel.page ~= after, "a tap at the right row end pages")
        end
    end
    panel:closeMenu()
end

if failures > 0 then
    io.stderr:write(failures .. " lifecycle failure(s)\n")
    os.exit(1)
end
print("Panel lifecycle passed: Home edges, top and bottom edges, ShowMenu and Menu key to the panel, stock fallback and config dialog, ×, Back, Exit, status-bar Home, rotation, host close, suspend/resume, narration and speed")
