-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboMenuPanel.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- The panel opens, closes and comes back from every gesture, key and event that asks for it, on Home, in
-- a folder and in a book. Stock's menus take over when it cannot open or is switched off.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, Geom, ges, top = T.check, env.UI, env.Event, env.Geom, env.ges, env.top
local H = env.hosts()
local newHome, newReader = H.home_window, H.reader
local stock = { config = H.ReaderConfig.onShowConfigMenu, swipe = H.ReaderMenu.onSwipeShowMenu,
    tap = H.ReaderMenu.onTapShowMenu, home = H.FileManagerMenu.onSwipeShowMenu }
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local W, SH = 1264, 1680
local function dirtyCount(mode)
    local n = 0
    for _, d in ipairs(UI.dirty) do if d.mode == mode then n = n + 1 end end
    return n
end
local function byId(list, id)
    for _, item in ipairs(list) do if item.menu_item_id == id then return item end end
end
local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function texts(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = env.text(item) or (item.kobo_widget and "(note)") or "?" end
    return table.concat(out, " | ")
end
check(api and api.show, "kobo_menu_panel.show is published")

do
    local fm = newHome()
    -- Top edge, south swipe.
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south"))), "home top swipe handled")
    local panel = fm._kobo_panel
    check(panel and panel.host == "home", "home top swipe opens the Home panel")
    check(top() == panel.show_parent, "Home panel is the top window")
    H.dividers = {}
    panel.show_parent:paintTo(env.canvas, 0, 0)
    check(#H.dividers == 0, "the Home panel paints no divider of its own (the status bar has it)")
    -- The bottom zone opens the same panel, not a second one.
    local shown = #UI.shown
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north"))), "home bottom swipe handled")
    check(#UI.shown == shown and fm._kobo_panel == panel, "both edges share one panel")
    -- × closes once, with one flash and no late work.
    UI.dirty = {}
    panel:closeMenu()
    panel:closeMenu()
    check(fm._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent), "× closes the Home panel")
    check(dirtyCount("flashui") == 1, "one close refresh after a repeated close, got " .. dirtyCount("flashui"))
    check(#UI:ticks() == 0 and #UI:scheduled() == 0, "no work queued after dismissal")
    -- The × hit area reaches the screen's right edge (its glyph stays put): a
    -- tap 2 px from the edge at header height closes the panel.
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    panel = fm._kobo_panel
    local stub_bb = env.canvas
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
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north"))), "bottom swipe opens")
    check(fm._kobo_panel ~= nil, "bottom zone north swipe opens the Home panel")
    fm._kobo_panel:closeMenu()
    -- Other directions in the bottom zone are not taken.
    check(not fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "south"))), "bottom south swipe ignored")
    check(fm._kobo_panel == nil, "bottom south swipe does not open the panel")
    -- Tap-only activation: swipes keep their stock meaning.
    fm.menu.activation_menu = "tap"
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    check(fm._kobo_panel == nil, "tap-only activation ignores the bottom swipe")
    fm.menu.activation_menu = "swipe_tap"
end

do
    -- Another folder: the same Home panel, attached under
    -- the folder's header instead of Home's status bar.
    local HEADER = 97
    local fm = newHome("/books", HEADER)
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south"))), "folder top swipe handled")
    local panel = fm._kobo_panel
    check(panel and panel.host == "home", "a folder's top swipe opens the Home panel")
    check(panel and panel.top == HEADER and panel.dimen.y == HEADER, "the folder panel attaches under the folder header")
    check(panel and top() == panel.show_parent, "the folder panel is the top window")
    -- Home's status-bar divider is painted at the panel's top, inside its own area.
    H.dividers = {}
    panel.show_parent:paintTo(env.canvas, 0, 0)
    check(#H.dividers == 1 and H.dividers[1].y == HEADER and H.dividers[1].x == 0 and H.dividers[1].w == panel.width,
        "the folder panel paints the status-bar divider under the header")
    -- The bottom zone opens the same panel, as at Home.
    local shown = #UI.shown
    check(fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north"))), "folder bottom swipe handled")
    check(#UI.shown == shown and fm._kobo_panel == panel, "a folder's edges share one panel")
    -- A tap on the header closes the panel and reaches the header's control
    -- (Home, +). The forwarded tap is delivered to the file browser, as
    -- UIManager:sendEvent does with the top window.
    local function headerTap(x, y)
        panel = fm._kobo_panel
        panel:paintTo(env.canvas, 0, 0)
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
    -- Opened again, it starts on Library, wherever it was left.
    panel:switchMenuTab(2)
    panel:closeMenu()
    local home = newHome()
    api.show("home", home, home.menu)
    check(home._kobo_panel and home._kobo_panel.cur_tab == 1 and home._kobo_panel.top == 129,
        "Home opens on Library, not on the last tab, under its status bar")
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
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = SH, h = W }))
    UI:runTicks()
    check(fm._kobo_panel and fm._kobo_panel ~= panel and fm._kobo_panel.cur_tab == 3
        and fm._kobo_panel.top == HEADER, "rotation in a folder reopens the folder panel on its tab")
    fm._kobo_panel:switchMenuTab(1)
    fm._kobo_panel:closeMenu()
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = SH }))
    UI:runTicks()
end

do
    -- Rotation at Home: close, then reopen on the same tab after the host relayout.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(2)
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = SH, h = W }))
    check(not UI:isWidgetShown(panel.show_parent), "rotation closes the panel")
    UI:runTicks()
    local reopened = fm._kobo_panel
    check(reopened and reopened ~= panel and reopened.cur_tab == 2, "rotation reopens the panel on its tab")
    -- Rotation, then the host H.closes before the tick: no reopen.
    fm.menu:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = SH }))
    fm:onClose()
    UI:runTicks()
    check(fm._kobo_panel == nil, "no reopen after the host closed")
    -- Opening a book H.closes FileManager: the panel goes first.
    fm = newHome()
    api.show("home", fm, fm.menu)
    H.closes = {}
    fm:onClose()
    check(H.closes[1] and H.closes[1].panel_open == false, "FileManager close closes the panel first")
    check(#UI.stack == 0, "nothing left on the stack")
end

do
    -- A redraw of Home that a page left waiting (end_wait, set by the cover grid): closing the panel ends
    -- the wait; Exit and a book opening end it without that redraw.
    local ended
    local function waitingPanel()
        local fm = newHome()
        api.show("home", fm, fm.menu)
        ended = {}
        fm._kobo_panel.end_wait = function(leaving) ended[#ended + 1] = leaving and "dropped" or "drawn" end
        return fm, fm._kobo_panel
    end
    local fm, panel = waitingPanel()
    panel:closeMenu()
    check(table.concat(ended, " ") == "drawn", "closing the panel ends the wait: " .. table.concat(ended, " "))
    fm = waitingPanel()
    api.close(fm)
    check(table.concat(ended, " ") == "drawn", "so does a close from elsewhere: " .. table.concat(ended, " "))
    fm = waitingPanel()
    fm:onClose()
    check(table.concat(ended, " ") == "dropped", "Exit does not wait for a redraw: " .. table.concat(ended, " "))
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
    -- Back pops one subpage; at the top it H.closes, like stock TouchMenu.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(4)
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

check(H.ReaderConfig.onShowConfigMenu ~= stock.config, "Show bottom menu routes to Layout")
check(H.ReaderMenu.onSwipeShowMenu ~= stock.swipe and H.ReaderMenu.onTapShowMenu ~= stock.tap,
    "reader top menu gestures are routed to the panel")

do
    local reader = newReader()
    -- Bottom swipe opens the book panel under the status bar.
    check(reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north"))), "reader bottom swipe handled")
    local panel = reader._kobo_panel
    check(panel and panel.host == "reader" and panel.top == 129, "reader bottom swipe opens the book panel")
    check(reader.handled_as_swipe == 1, "pan scroll is cancelled (HandledAsSwipe)")
    check(#panel.tab_item_table == 6 and panel.tab_item_table[1].kobo_key == "book", "book panel rail")
    panel:closeMenu()
    -- The explicit action has its own starting category.
    reader:handleEvent(Event:new("ShowConfigMenu"))
    local layout = reader._kobo_panel
    check(layout and layout.item_table.kobo_key == "text", "Show bottom menu opens Layout")
    layout:switchMenuTab(1)
    reader:handleEvent(Event:new("ShowConfigMenu"))
    check(reader._kobo_panel == layout and layout.item_table.kobo_key == "text", "reuse the open panel")
    layout:closeMenu()
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    reader:handleEvent(Event:new("ShowConfigMenu"))
    G_reader_settings:delSetting("kobo_menu_panel_off")
    check(top() and top().kobo_stock_config and not reader._kobo_panel, "off keeps the stock dialog")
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
    H.dialogs = {}
    check(reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20))), "reader top tap handled")
    local panel = reader._kobo_panel
    check(panel and panel.host == "reader" and top() == panel.show_parent, "reader top tap opens the book panel")
    check(reader.menu.menu_container == nil and #H.dialogs == 0, "reader top tap opens neither TouchMenu nor the bottom dialog")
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
    check(reader._kobo_panel and reader.menu.menu_container == nil and #H.dialogs == 0,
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
    check(reader._kobo_panel ~= nil and reader.menu.menu_container == nil and #H.dialogs == 0,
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
    local bar_new, attempts = H.StatusBar.new, 0
    H.StatusBar.new = function() attempts = attempts + 1 error("status bar broke") end
    reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(attempts == 1 and reader._kobo_panel == nil and stockMenuShown(reader.menu),
        "a failing panel falls back to the stock top menu on a top tap (" .. attempts .. " attempts)")
    check(#H.dialogs == 1, "the stock fallback keeps the stock bottom dialog")
    closeAll(reader)
    attempts = 0
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    check(attempts == 1 and stockMenuShown(reader.menu), "a failing panel falls back on a top swipe")
    closeAll(reader)
    attempts = 0
    reader:handleEvent(Event:new("ShowMenu"))
    check(attempts == 1 and stockMenuShown(reader.menu), "a failing panel falls back on ShowMenu")
    closeAll(reader)
    H.StatusBar.new = bar_new
    H.dialogs = {}
    -- Switched off: stock top menu; rotation reopens the stock menu that is open, not the panel.
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    reader:handleEvent(Event:new("Gesture", ges("tap", W / 2, 20)))
    check(reader._kobo_panel == nil and stockMenuShown(reader.menu), "kobo_menu_panel_off keeps the stock top menu")
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = SH }))
    UI:runTicks()
    check(reader._kobo_panel == nil and stockMenuShown(reader.menu), "rotation reopens an open stock menu as stock")
    closeAll(reader)
    H.dialogs = {}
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
    -- H.ReaderMenu.onShowMenu with its stock menu under the status bar: the
    -- routing still applies, and the fallback reaches that replacement.
    local routed, later = H.ReaderMenu.onShowMenu, 0
    function H.ReaderMenu:onShowMenu() later = later + 1 return true end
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
    H.dialogs = {}
    H.ReaderMenu.onShowMenu = routed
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
    H.closes = {}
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
    check(#H.closes == 1 and H.closes[1].host == reader, "Home closes the book once")
    check(bar.shown == 1 and bar.closed == 1, "status bar shown and closed once")
end

do
    -- Reader H.closes while the panel is open (another path than Home).
    local reader = newReader()
    api.show("reader", reader, reader.menu)
    H.closes = {}
    reader:onClose()
    check(H.closes[1] and H.closes[1].panel_open == false, "reader close closes the panel first")
    check(#UI.stack == 0, "reader and panel gone")
    check(#UI:ticks() == 0 and #UI:scheduled() == 0, "no late work after reader close")
end

do
    -- Rotation in a book: ReaderView sends SetDimensions to the reader's modules.
    local reader = newReader("kopt")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = SH, h = W }))
    check(not UI:isWidgetShown(panel.show_parent), "rotation closes the reader panel")
    UI:runTicks()
    check(reader._kobo_panel and reader._kobo_panel.cur_tab == 2, "rotation reopens the reader panel on its tab")
    check(reader._kobo_panel.parts.text:control("zoom_mode_type"), "Layout of a PDF shows its page controls again")
    reader._kobo_panel:closeMenu()
end

-- ── Page crop: Manual and Semi-auto leave the crop frame on top ──────────
for _, mode in ipairs{ "Manual", "Semi-auto" } do
    local reader = newReader("kopt")
    local crop
    -- ReaderCropping:onPageCrop for the two framed modes: close the bottom
    -- menu, change the view's dimensions, then show the frame (stock order).
    function reader:onPageCrop(arg)
        if arg ~= "manual" and arg ~= "semi-auto" then return end
        self:handleEvent(Event:new("CloseConfigMenu"))
        self:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = SH }))
        crop = env.WidgetContainer:new{ name = "bbox" }
        UI:show(crop)
        return true
    end
    check(api.show("reader", reader, reader.menu), mode .. ": panel opens")
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    panel.parts.text:activate("trim_page")
    local cropping = byId(panel.item_table, "kobo_option:trim_page")
    check(cropping, mode .. ": Layout of a PDF has Cropping")
    panel:onMenuSelect(cropping)
    local choice = byText(panel.item_table, mode)
    check(choice, mode .. ": crop choice listed: " .. texts(panel.item_table))
    panel:onMenuSelect(choice)
    UI:runTicks()
    check(crop and top() == crop, mode .. ": the crop frame is on top")
    check(reader._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent), mode .. ": the panel is closed")
    UI:runTicks()
    check(reader._kobo_panel == nil and top() == crop, mode .. ": the panel does not reopen over the crop frame")
end

do
    -- Rotation while a dialog covers the panel: it closes and stays closed.
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local dialog = env.WidgetContainer:new{ name = "dialog" }
    UI:show(dialog)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = SH, h = W }))
    UI:runTicks()
    check(not UI:isWidgetShown(panel.show_parent) and reader._kobo_panel == nil,
        "rotation under a dialog closes the panel without reopening it")
    check(top() == dialog, "the dialog stays on top")
    UI:close(dialog)
    -- On top, rotation still reopens it.
    api.show("reader", reader, reader.menu)
    local open = reader._kobo_panel
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = SH }))
    UI:runTicks()
    check(reader._kobo_panel and reader._kobo_panel ~= open, "rotation on top reopens the panel")
    -- A profile that rotates and then closes the menu: the queued reopen is cancelled.
    local again = reader._kobo_panel
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = SH, h = W }))
    reader:handleEvent(Event:new("CloseConfigMenu"))
    UI:runTicks()
    check(reader._kobo_panel == nil or not UI:isWidgetShown(reader._kobo_panel.show_parent),
        "a close request after a rotation keeps the panel closed")
    check(again ~= nil, "the panel was open before the rotation")
    if reader._kobo_panel then reader._kobo_panel:closeMenu() end
end

do
    -- Other CloseConfigMenu senders (a profile, a reload) close the panel too.
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    reader:handleEvent(Event:new("CloseConfigMenu"))
    check(reader._kobo_panel == nil, "CloseConfigMenu closes the reader panel")
end

local function openHome(fm)
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    return fm._kobo_panel
end

-- The panel loads Menu search with it. Without that file, KOReader's own dialog opens over the panel.
-- Results open in the panel.
do
    local fm = newHome()
    local panel = openHome(fm)
    local pages = package.loaded.fern_panel_pages
    local search_page = pages.search
    check(search_page and search_page.open, "Menu search loads with the panel")
    local owner
    pages.search = { open = function(on) owner = on end }
    local windows = #UI.shown
    UI:sendEvent(Event:new("ShowMenuSearch"))
    UI:runTicks()
    check(owner == panel and #UI.shown == windows, "the event opens Fern's Menu search over the panel")
    pages.search = nil
    local InputDialog = require("ui/widget/inputdialog")
    local keyboard_shown = false
    InputDialog.onShowKeyboard = function() keyboard_shown = true end
    UI:sendEvent(Event:new("ShowMenuSearch"))
    UI:runTicks()
    local dialog = UI.shown[#UI.shown]
    check(keyboard_shown and dialog.title == "Search menu entry", "Menu search opens the native input dialog")
    check(fm._kobo_panel == panel and UI:isWidgetShown(panel.show_parent), "Menu search keeps the panel")
    UI:close(dialog)
    pages.search = search_page
    check(#panel:search("cover image") == 0, "Menu search omits cover export")

    -- A result has the glyph its row draws, and says when the row is off.
    local Panel = getmetatable(panel)
    local rowGlyph = T.upvalue(Panel.search, "rowGlyph")
    local drawn = {}
    T.upvalue(Panel.search, "rowGlyph", function(item, text, on)
        local glyph = rowGlyph(item, text, on)
        if on == panel then drawn[item] = { glyph } end
        return glyph
    end)
    local compared, off = 0, 0
    table.insert(panel.tab_item_table[1], { text = "A row that is off", enabled_func = function() return false end })
    for _, result in ipairs(panel:search("")) do
        drawn = {}
        check(panel:openMenu(result[3]), "reaches " .. result[4])
        local row = panel.searched_rows[result[3]]
        local index = tonumber(result[3]:match("(%d+)$"))
        local item = panel.item_table[index]
        if drawn[item] then
            compared = compared + 1
            check(drawn[item][1] == row.glyph, "the row's glyph for " .. result[4] .. ": " .. tostring(row.glyph))
        end
        local enabled = item.enabled
        if item.enabled_func then enabled = item.enabled_func() end
        check(row.off == (enabled == false), "off or not, as its row: " .. result[4])
        off = off + (row.off and 1 or 0)
    end
    T.upvalue(Panel.search, "rowGlyph", rowGlyph)
    table.remove(panel.tab_item_table[1])
    check(off > 0, "a row that is off is found")
    check(compared > 50, "glyphs compared with their rows: " .. compared)
    panel:switchMenuTab(1)

    local results = panel:search("e")
    check(#results > 0, "the panel tree is searchable")
    local walked, errors = 0, 0
    for i = 1, math.min(#results, 60) do
        local path = results[i][3]
        local done, failure = pcall(function() panel:openMenu(path); panel:openMenu(path, true); UI:runTicks() end)
        if not done then
            errors = errors + 1
            io.stderr:write("  openMenu " .. path .. ": " .. tostring(failure) .. "\n")
        end
        if not fm._kobo_panel then panel = openHome(fm) end
        walked = walked + 1
    end
    check(errors == 0, "openMenu walks every search result path without error (" .. walked .. " paths)")
    -- A walked path shows the page holding the target row.
    local deep
    for _, r in ipairs(results) do if select(2, r[3]:gsub("%.", "")) >= 2 then deep = r break end end
    if deep then
        panel:openMenu(deep[3])
        local found = false
        for _, part in ipairs(panel.parts.rows) do
            local item = part.widget.item
            if item and (item.text_func and item.text_func() or item.text) == deep[1] then found = true end
        end
        check(found and #panel.item_table_stack > 0, "openMenu " .. deep[3] .. " shows " .. tostring(deep[1]))
    end
    panel:closeMenu()

    -- A background radio change can move a plain device action into the
    -- index that pointed to the disconnect alert submenu in search.
    panel = openHome(fm)
    local devices = {
        { text = "Disconnect alert", sub_item_table = { { text = "15 seconds" } } },
    }
    panel.tab_item_table[2] = { kobo_key = "settings", kobo_icon = "gear", kobo_caption = "Settings", {
        text = "Bluetooth settings", sub_item_table_func = function() return devices end,
    } }
    local result = assert(panel:search("15 seconds")[1])
    local calls = 0
    table.insert(devices, 1, { text = "Speaker", callback = function() calls = calls + 1 end })
    check(not panel:openMenu(result[3]) and calls == 0, "a stale search path never runs a device action")
    panel:switchMenuTab(1)
    panel:closeMenu()
end

-- The status popup opens the projected Screen settings directly. All of the
-- native Screen container's children may have been moved out into that page.
do
    local api = assert(package.loaded.kobo_menu_panel)
    for _, makeHost in ipairs({ newHome, newReader }) do
        local host = makeHost()
        local function warmth(list) -- the plugin's page, not the plain row of the test's menu
            for _, item in ipairs(list) do
                if item.id == "autowarmth" then item.callback, item.sub_item_table = nil, { { text = "Activate" } } end
                warmth(item.sub_item_table or item)
            end
        end
        warmth(host.menu.tab_item_table)
        local windows = #UI.shown
        check(api.openAt(host, "screen") == true, "Advanced screen settings opens the panel")
        check(#UI.shown == windows + 1, "the settings handoff shows exactly one window")
        local panel = host._kobo_panel
        check(panel and panel:pageTitle() == "Screen & light", "Advanced screen settings lands on Screen")
        check(panel and #panel.item_table_stack == 1,
            "Screen settings is reached without a second tap")
        -- The next scheduled Warmth in Frontlight leads to that page, one level deeper.
        check(api.openAt(host, "autowarmth") == true, "the Warmth schedule opens the panel")
        T.eq(host._kobo_panel:pageTitle(), "Automatic warmth", "on its own page")
        host._kobo_panel:backToUpperMenu()
        T.eq(host._kobo_panel:pageTitle(), "Screen & light", "Back from it")
        host._kobo_panel:closeMenu()
        check(api.openAt(host, "screen") == true, "and Advanced opens again")
        panel = host._kobo_panel
        if panel then
            panel:switchMenuTab(1)
            panel.openMenu = function() error("fixture: settings walk failed") end
            check(api.openAt(host, "screen") == false and not host._kobo_panel,
                "a failed settings walk leaves the caller free to show its fallback")
        end

        -- An empty host has no projected Screen settings, so the caller
        -- can fall back without showing any panel on the way there.
        host.menu.tab_item_table = {}
        check(api.openAt(host, "screen") == false and not host._kobo_panel,
            "missing projected page leaves the caller free to show its fallback")
    end
end

-- Nit: the reader panel's status bar is freed on close.
do
    H.bars = {}
    local reader = newReader("cre")
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    reader._kobo_panel:closeMenu()
    check(#H.bars == 1 and H.bars[1].freed, "the panel's status bar is freed on close")
end

-- ── H1: a failing panel falls back to the stock menu; off switch ─────────
do
    local fm = newHome()
    local stock_shown = 0
    fm.menu.onShowMenu = function() stock_shown = stock_shown + 1 return true end
    -- Break the panel: the host's menu tree is not a table.
    fm.menu.tab_item_table = { "not a tab" }
    local ok, err = pcall(function()
        return fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    end)
    check(ok, "a failing panel does not raise: " .. tostring(err))
    check(stock_shown == 1, "a failing panel falls back to the stock top menu")
    check(fm._kobo_panel == nil and #UI.stack == 1, "no half-shown panel is left on screen")
    -- The bottom zone falls back to its stock meaning.
    local handled
    ok, err = pcall(function()
        handled = fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    end)
    check(ok and not handled, "a failing bottom swipe is left to stock: " .. tostring(err))
    -- Paint failures close the panel instead of recurring.
    fm.menu.tab_item_table = env.tree("filemanager", {})
    local panel = openHome(fm)
    local container = panel.show_parent
    panel.paintTo = function() error("paint broke") end
    ok = pcall(container.paintTo, container, {}, 0, 0)
    UI:runTicks()
    check(ok and not UI:isWidgetShown(container), "a paint error closes the panel")
end

do
    local fm = newHome()
    local stock_shown = 0
    fm.menu.onShowMenu = function() stock_shown = stock_shown + 1 return true end
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    check(fm._kobo_panel == nil and stock_shown == 1, "kobo_menu_panel_off keeps stock's menu on Home")
    local reader = newReader("cre")
    local stock_config = 0
    reader.config.onShowConfigMenu = function() stock_config = stock_config + 1 return true end
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    check(reader._kobo_panel == nil, "kobo_menu_panel_off keeps the stock reader bottom menu")
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    check(reader._kobo_panel ~= nil, "the panel returns once the switch is cleared")
end
check(H.FileManagerMenu.onSwipeShowMenu ~= stock.home, "the Home swipe hook is installed")

T.finish()
