-- run-host:
-- covers: patches/FernWindow.lua patches/FernWifiPopup.lua patches/FernConnectionActions.lua
-- covers: patches/FernStorytellerAccount.lua patches/FernBookLink.lua patches/FernFindInBook.lua
-- covers: patches/KoboActionSheet.lua patches/FernBookSearch.lua patches/KoboTheme.lua
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernMarks.lua
-- covers: patches/2-fern-collections.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- tier: everyday
-- Stock UIManager, keyboard and input fields, with the host's text and icon boxes.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local function noop() end

for _, wide in ipairs{ false, true } do
    local w, h = wide and 1680 or 1264, wide and 1264 or 1680
    local k = T.koreader{ ui = "stock", width = w, height = h }
    local ui, widgets = k.ui.manager, T.use("widgets")
    local Geom, Event = require("ui/geometry"), require("ui/event")
    local Container = require("ui/widget/container/widgetcontainer")
    k.device.startTextInput, k.device.stopTextInput, k.device.performHapticFeedback = noop, noop, noop
    widgets.TextBoxWidget._evalCharWidthList, widgets.TextBoxWidget.scrollLines = noop, noop
    function widgets.TextBoxWidget:getCharPos() return 1, 1 end
    local cursor = 0
    function widgets.TextBoxWidget:moveCursorToXY() cursor = cursor + 1 end
    G_reader_settings:saveSetting("flash_keyboard", false)
    local load_file = dofile
    dofile = function(path) return load_file(path:match("^frontend/") and T.stock() .. "/" .. path or path) end
    T.module("ui/network/manager", { quietWifi = {} })
    local theme = T.patch("KoboTheme")
    theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
    local W = T.patch("FernWindow")

    local function tap(x, y)
        ui:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
    end
    local function press(win, id)
        local d, c = win.dimen, assert(win:control(id), id)
        tap(d.x + math.floor(c.x + c.w / 2), d.y + math.floor(c.y + c.h / 2))
    end
    local function checkKeyboard(owner, field, target, id)
        ui:forceRePaint()
        local board = field.keyboard
        T.check(board:isVisible() and ui:getNthTopWidget() == board, id .. " under the keyboard")
        local gestures, handle = 0, owner.handleEvent
        function owner:handleEvent(event)
            if event.handler == "onGesture" then gestures = gestures + 1 end
            return handle(self, event)
        end
        local cover = Container:new{ modal = true }
        ui:show(cover)
        press(target, id)
        ui:close(cover)
        T.eq(gestures, 0, "a window above the keyboard blocks " .. id)
        local before = field:getText()
        local key = board.layout[1][2].dimen
        tap(key.x + math.floor(key.w / 2), key.y + math.floor(key.h / 2))
        T.check(field:getText() ~= before, "the key types into the field")
        if field.input_type == "number" then field:setText(before) end
        tap(0, h - board.dimen.h)
        T.eq(gestures, 0, "keys and gaps never reach " .. id)
        owner.handleEvent = handle
        ui:forceRePaint()
        local box, was = field._frame_textwidget.dimen, cursor
        tap(box.x + 10, box.y + 10)
        T.eq(cursor, was + 1, "the field gets one tap beside " .. id)
        press(target, id)
    end

    local networks = T.patch("FernWifiPopup").new({})
    networks.window = W.frame{ title = "Networks" }
    local networkName = "keyboard-taps-fixture"
    local item = { ssid = networkName, flags = "WPA", record = {} }
    local editor = networks:password(item)
    checkKeyboard(editor, editor.field, editor, "show_password")
    T.eq(editor.field.text_type, "text", "Show password")
    ui:forceRePaint()
    local freed, close = 0, editor.field.onCloseWidget
    function editor.field:onCloseWidget()
        freed = freed + 1
        return close(self)
    end
    tap(1, 1)
    T.eq(freed, 1, "the field is freed once")
    T.check(editor.closed, "outside cancels the password editor")
    T.check(not ui:isWidgetShown(editor.field.keyboard), "canceling removes the password keyboard")
    k.ui.reset()

    -- Stop at the join callback and the Forget question. No radio or saved networks.
    local joined = 0
    function networks:join(network, draft)
        T.check(network == item and draft == "example", "Connect uses the same network and draft")
        joined = joined + 1
    end
    for _, id in ipairs{ "forget", "primary" } do
        editor = networks:password(item, "example")
        ui:forceRePaint()
        press(editor, id)
        T.check(editor.closed and not ui:isWidgetShown(editor.field.keyboard), id .. " closes the password editor")
        if id == "forget" then
            T.check(networks.child ~= editor and ui:isWidgetShown(networks.child), "Forget asks first")
        end
        T.eq(joined, id == "primary" and 1 or 0, "only Connect joins, once")
        k.ui.reset()
    end

    local account = T.patch("FernStorytellerAccount")
    local plugin = { settings = { auto_sync = true, pages_before_update = 5 }, isLoggedIn = function() return true end }
    assert(account.serverAddress(plugin))
    local address = ui:getNthTopWidget(2)
    checkKeyboard(address, address.field, address, "cancel")
    T.check(address.closed and not ui:isWidgetShown(address.field.keyboard), "Cancel closes Server URL")
    k.ui.reset()

    -- Empty and filled drafts both have a one-tap way out.
    for _, text in ipairs{ "", "example" } do
        for _, id in ipairs{ "close", "action1", "outside" } do
            editor = networks:password(item, text)
            ui:forceRePaint()
            if id == "outside" then tap(1, 1) else press(editor, id) end
            T.check(editor.closed and #k.ui.windows() == 0, id .. " closes the password and keyboard")
            k.ui.reset()
        end
        for _, id in ipairs{ "cancel", "outside" } do
            assert(account.serverAddress(plugin))
            address = ui:getNthTopWidget(2)
            address.field:setText(text)
            ui:forceRePaint()
            if id == "outside" then tap(1, 1) else press(address, id) end
            T.check(address.closed and #k.ui.windows() == 0, id .. " closes Server URL and keyboard")
            k.ui.reset()
        end
    end
    plugin.settings.server_url = "https://books.example"
    assert(account.serverAddress(plugin))
    address = ui:getNthTopWidget(2)
    ui:forceRePaint()
    press(address, "primary")
    T.check(address.reason == "primary" and not ui:isWidgetShown(address.field.keyboard), "OK accepts Server URL")
    k.ui.reset()

    function plugin:addToMainMenu(menu)
        menu.storyteller_sync = { sub_item_table = {
            { text = "Server URL" }, { text = account.ROWS.auth[2] }, { text = "Sync every # pages (5)" },
        } }
    end
    account.pluginClass = function() return plugin end
    local panel = { ui = { document = {}, storytellersync = plugin }, top = 117, head_h = 126,
        min_h = 600, show_parent = Container:new{}, onMenuSelect = noop }
    assert(package.loaded.fern_panel_pages.storyteller.open(panel))
    local page = account.pageOf(plugin)
    local row = page.list[1].kobo_widget(panel, w - 242)
    row:activate("period")
    local number = page.window
    checkKeyboard(number, number.field, number, "plus")
    T.eq(number.field:getText(), "6", "Pages before sync changes the draft")
    T.eq(plugin.settings.pages_before_update, 5, "only Set saves it")
    ui:forceRePaint()
    press(number, "primary")
    T.eq(plugin.settings.pages_before_update, 6, "Set saves the draft")
    k.ui.reset()

    package.loaded.fern_reading_find = { sheet = function() return T.patch("KoboActionSheet") end }
    local find = T.patch("FernFindInBook")
    local state = { query = "", large = true }
    panel.ui.search = { _fern_passages = state }
    local host = panel.show_parent
    local bar = find.widget(panel, w - 242)
    host[1] = bar
    ui:show(host, nil, nil, 200, panel.top + panel.head_h)
    ui:forceRePaint()
    press(bar, "field")
    if not wide then
        ui:forceRePaint()
        press(bar, "options")
        local sheet = state.view.sheet
        T.check(sheet and ui:isWidgetShown(sheet), "options open above the field")
        if sheet then
            ui:close(sheet)
            press(bar, "field")
        end
    end
    local input = state.view.input
    -- A nonmodal window can also sit between the keyboard and the panel.
    local other = Container:new{}
    ui:show(other)
    press(bar, "search")
    T.check(state.view.input == input, "Search stays covered under a second window")
    ui:close(other)
    function panel:closeMenu() self.closed = true end
    panel.ui.search.onShowFulltextSearchInput = noop
    checkKeyboard(host, input, bar, "search")
    T.check(not state.view.input and not ui:isWidgetShown(input.keyboard), "Search closes the Find in book keyboard")
    k.ui.reset()
    -- Real editors over an invented note, collection and page map.
    package.loaded.fern_reading_annotations = { noteKey = function() return "example" end }
    local nav, marks = T.patch("FernNavigation"), T.patch("FernMarks")
    for _, module in ipairs{ "ui/widget/booklist", "apps/filemanager/filemanagercollection",
            "document/documentregistry", "ui/widget/filechooser", "readcollection", "readhistory",
            "apps/filemanager/filemanagerutil" } do T.module(module, {}) end
    local collections = T.patch("2-fern-collections")
    local function pageLabel() return "ii" end
    local function openLabel()
        local go = nav.goTo{ ui = {
            getCurrentPage = function() return 1 end, doc_settings = { has = noop },
            document = { getPageXPointer = pageLabel, getPageMap = function() return { { label = "ii" } } end },
            pagemap = { wantsPageLabels = function() return true end, cleanPageLabel = function(_, v) return v end,
                getXPointerPageLabel = pageLabel, getFirstPageLabel = pageLabel, getLastPageLabel = pageLabel },
        } }
        go:activate("key:letters")
        for widget in ui:topdown_widgets_iter() do
            if widget.inputs and widget.inputs.label then return widget, go end
        end
        error("missing page label editor")
    end
    local function openNote()
        return marks.note({ bookmark = { getBookmarkPageString = pageLabel } }, { page = 1, note = "Note" }, {})
    end
    local function openName()
        return collections.nameWindow{ title = "Rename collection", text = "Example", save = noop }
    end
    local function keyboards()
        local count = 0
        for widget in ui:topdown_widgets_iter() do
            if widget.name == "VirtualKeyboard" then count = count + 1 end
        end
        return count
    end
    local function exits(title, open, save)
        for _, action in ipairs{ "cancel", save, "outside", "sleep", "rotation", "rotate and sleep", "close" } do
            local win = open()
            k.ui.tick()
            ui:forceRePaint()
            local why = title .. " " .. action
            T.eq(keyboards(), 1, why .. " starts with one keyboard")
            local function text()
                return win.input and win:input():getText() or win:text(win.inputs.note and "note" or "label")
            end
            local draft = text()
            local rotation = k.screen:getRotationMode()
            if action == "rotation" or action == "rotate and sleep" then
                k.screen:setRotationMode((rotation + 1) % 4)
                ui:broadcastEvent(Event:new("SetDimensions", k.screen:getSize()))
            end
            if action == "sleep" or action == "rotate and sleep" then
                ui:broadcastEvent(Event:new("Suspend"))
                k.ui.tick()
                T.eq(keyboards(), 0, why .. " hides the keyboard")
                ui:broadcastEvent(Event:new("Resume"))
                T.eq(text(), draft, why .. " keeps the draft")
                win:close()
            elseif action == "rotation" then
                k.ui.tick()
                ui:forceRePaint()
                T.eq(keyboards(), 1, why .. " replaces the keyboard")
                T.eq(text(), draft, why .. " keeps the draft")
                press(win, "cancel")
            elseif action == "outside" then
                tap(1, 1)
                T.eq(keyboards(), 0, why .. " hides the keyboard")
                if not win.closed then ui:forceRePaint(); tap(1, 1) end
            elseif action == "close" and not win:control("close") then
                win:close()
            else
                press(win, action)
            end
            k.ui.tick()
            T.check(win.closed and not ui:isWidgetShown(win), why .. " closes the editor")
            T.eq(keyboards(), 0, why .. " leaves no keyboard")
            k.ui.reset()
            k.screen:setRotationMode(rotation)
        end
    end
    exits("Edit note", openNote, "save")
    exits("Rename collection", openName, "primary")
    exits("Go to page with letters", openLabel, "set")

    -- Stock InputText looks up the callback 0.3 s after the Enter tap.
    local function enter()
        k.ui.tick()
        ui:forceRePaint()
        for _, line in ipairs(ui:getNthTopWidget().layout) do
            for _, key in ipairs(line) do
                if key.key == "\n" then
                    local d = key.dimen
                    return tap(d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2))
                end
            end
        end
        error("missing Enter key")
    end
    local function delayed(title, open, cancel)
        for _, action in ipairs{ "enter", cancel or "cancel", "outside", "close" } do
            local saves = 0
            local win = open(function() saves = saves + 1 end)
            enter()
            k.ui.advance(0.1)
            T.eq(saves, 0, title .. " waits for Enter")
            if action == "outside" then
                tap(1, 1)
                if not win.closed then ui:forceRePaint(); tap(1, 1) end
            elseif action == "close" and not win:control("close") then
                win:close()
            elseif action ~= "enter" then
                press(win, action)
            end
            if action ~= "enter" then T.check(win.closed, title .. " closed before Enter ran") end
            k.ui.advance(0.5)
            T.eq(saves, action == "enter" and 1 or 0, title .. " saves after " .. action)
            T.check(win.closed and keyboards() == 0, title .. " leaves no keyboard")
            k.ui.reset()
        end
    end
    delayed("Rename collection", function(save)
        return collections.nameWindow{ title = "Rename collection", text = "Example", save = save }
    end)
    delayed("Chapter title", function(save)
        return nav.chapterTitle{ input = "Example", buttons = { { { text = "Save", callback = save } } } }
    end)
    delayed("Wi-Fi password", function(join)
        networks.join = join
        return networks:password(item, "example")
    end, "action1")
    delayed("Server URL", function(resume)
        assert(account.serverAddress(plugin, { resume = resume }))
        return ui:getNthTopWidget(2)
    end)
    delayed("Go to page with letters", function(applied)
        local win, go = openLabel()
        go.refresh = applied -- Set gives the label back to the number pad.
        return win
    end)

    -- Enter in Edit note inserts a line break. Only Save submits.
    local note = openNote()
    enter()
    k.ui.advance(0.5)
    T.eq(select(2, note:text("note"):gsub("\n", "")), 1, "Enter adds one line in Edit note")
    enter()
    k.ui.advance(0.1)
    ui:forceRePaint()
    press(note, "cancel")
    k.ui.advance(0.5)
    T.check(note.closed and keyboards() == 0, "Cancel after Enter closes Edit note")
    dofile = load_file
end
T.finish()
