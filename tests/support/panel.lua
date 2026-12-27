-- The panel's scene: stock's menus, option tables and ConfigDialog around the hosts the panel attaches
-- to, on a black-and-white Kobo Libra Colour screen.
--   local env = T.use("panel")           env.screen, env.settings, env.Event, env.Geom, …
--   env.UI                               the UI manager of the library with more lists: dirty (refreshes: widget,
--                                        mode, region, dither, with a mode function called), shown, closed, sent;
--                                        :ticks() and :scheduled() are the tasks due now and later; :runTicks()
--                                        and :reset()
--   env.document(kind)                   the ui of an open book, "cre" (EPUB) or "kopt" (PDF)
--   env.tree(prefix, skip, extra)        a menu of every item that host's menu orders name
--   env.native(item), .text(item)        the native item behind a panel row; a row's label
--   env.walk(tabs, visit)                every row of every page
--   env.walkLayout(panel, visit)         the same for the pages Layout's own controls open
--   env.hosts()                          file browser and reader classes, with stock's menu modules on them
--   env.folder                           where the patches and settings are read from
return function(T)
    local k = T.koreader({ color = false })
    local widgets, stock, loaded, noop = T.use("widgets"), T.stock(), package.loaded, function() end
    local Event, Geom = require("ui/event"), require("ui/geometry")
    local env = { k = k, folder = T.repo, settings = k.settings, screen = k.screen, Event = Event, Geom = Geom,
        class = widgets.class, WidgetContainer = require("ui/widget/container/widgetcontainer") }

    -- Medium intensity draws glyphs from the shipped icon sets; the default (Strong) tints rendered icons.
    k.settings.kobo_theme_intensity = "medium"
    loaded.logger.warn = noop -- the panel warns when it falls back to stock's menu
    loaded.datastorage.getDataDir = function() return env.folder end
    loaded.datastorage.getSettingsDir = function() return env.folder .. "/settings" end
    loaded["libs/libkoreader-lfs"].attributes = function(path, field)
        local file = io.open(path)
        if not file then return nil end
        file:close()
        if field == "mode" then return "file" end
        return field == nil and { mode = "file" } or nil
    end

    -- Images are boxes of the size asked for; a test reads their file name.
    local Image = widgets.class{ width = 10, height = 10 }
    function Image:getSize() return Geom:new{ w = self.width, h = self.height } end
    Image.paintTo, Image.free = noop, noop
    T.module("ui/widget/imagewidget", Image)
    -- An icon rendered for a tint is a full square.
    local BB = require("ffi/blitbuffer")
    function widgets.IconWidget:_render()
        self._bb = BB.new(self.width, self.height, BB.TYPE_BB8A)
        self._bb:fill(BB.Color8A(0, 0xFF))
    end
    widgets.TextWidget.use_xtext = false -- stock sets it from the text shaping setting
    T.module("ui/widget/inputdialog", widgets.class{ onShowKeyboard = noop }) -- typing needs real text
    loaded["ffi/utf8proc"].lowercase = string.lower
    -- What the panel's pages never build, only name: a module whose functions do nothing.
    local function inert(...)
        for _, name in ipairs({ ... }) do
            loaded[name] = setmetatable({}, { __index = function() return noop end })
        end
    end
    env.inert = inert

    -- ── The UI manager ──────────────────────────────────────────────────
    local UI = k.ui.manager
    env.UI = UI
    UI.stack = UI._window_stack
    UI.event_hook = require("ui/hook_container"):new() -- a touch: UI.event_hook:execute("InputEvent")
    local lists = { "dirty", "shown", "closed", "sent" }
    for _, name in ipairs(lists) do UI[name] = {} end
    local show, close, broadcast = UI.show, UI.close, UI.broadcastEvent
    -- dirty is what Fern asks for: the repaint every show and close brings along is not in it.
    local quiet = setmetatable({ setDirty = noop }, { __index = UI, __newindex = UI })
    function UI:show(widget, ...) self.shown[#self.shown + 1] = widget; return show(quiet, widget, ...) end
    function UI:close(widget, ...)
        if widget then self.closed[#self.closed + 1] = widget end
        return close(quiet, widget, ...)
    end
    function UI:setDirty(widget, mode, region, dither)
        if type(mode) == "function" then mode, region, dither = mode() end
        self.dirty[#self.dirty + 1] = { widget = widget, mode = mode, region = region, dither = dither }
    end
    function UI:sendEvent(event)
        self.sent[#self.sent + 1] = event
        local top = self.stack[#self.stack]
        return top and top.widget:handleEvent(event)
    end
    function UI:broadcastEvent(event) self.sent[#self.sent + 1] = event; return broadcast(self, event) end
    local function tasks(later)
        local list = {}
        for _, task in ipairs(UI._task_queue) do
            if (task.time > k.clock) == later then list[#list + 1] = task end
        end
        return list
    end
    function UI:isSubwidgetShown(widget, max_depth) -- as stock's
        for i = #self.stack, 1, -1 do
            local window = self.stack[i].widget
            local matched, depth = require("util").arrayReferences(window, widget, max_depth)
            if matched then return matched, depth, window end
        end
        return false
    end
    function UI:ticks() return tasks(false) end
    function UI:scheduled() return tasks(true) end
    function UI:dropTasks() for i = #self._task_queue, 1, -1 do self._task_queue[i] = nil end end
    function UI:runTicks() self:_checkTasks() end
    function UI:reset()
        k.ui.reset()
        for _, name in ipairs(lists) do self[name] = {} end
    end

    -- ── Books and menus ─────────────────────────────────────────────────
    -- The C libraries behind the option tables: fonts and hyphenation languages, OCR languages.
    for _, name in ipairs({ "document/credocument", "ui/data/ocr" }) do
        loaded[name] = setmetatable({}, { __index = function() return function() return {} end end })
    end
    env.TouchMenu, env.ConfigDialog = require("ui/widget/touchmenu"), require("ui/widget/configdialog")
    env.CreOptions, env.KoptOptions = require("ui/data/creoptions"), require("ui/data/koptoptions")
    local Configurable = require("configurable")
    function env.document(kind)
        local configurable = Configurable:new()
        local options = kind == "kopt" and env.KoptOptions or env.CreOptions
        configurable:loadDefaults(options)
        -- ReaderFont's own rows: its settings, the font families, then the fonts.
        local font = kind ~= "kopt" and { font_face = "Bookerly" } or nil
        if font then
            font.face_table = { { text = "Font settings", sub_item_table = { { text = "Show font names", checked_func = noop } } },
                { text = "Font-family fonts", sub_item_table = { { text = "Use font families", checked_func = noop } } } }
            for _, name in ipairs({ "Bookerly", "Literata", "Serif" }) do
                table.insert(font.face_table, { text = name, menu_item_id = name, radio = true,
                    checked_func = function() return font.font_face == name end,
                    callback = function() font.font_face = name end })
            end
        end
        return {
            font = font,
            document = { configurable = configurable, file = "/book." .. (kind == "kopt" and "pdf" or "epub"),
                koptinterface = kind == "kopt" and {} or nil, info = { has_pages = kind == "kopt" },
                getEmbeddedFontList = function() return { Fixture = {} } end },
            config = { options = options },
        }
    end

    -- Every item the merged stock and Fern menu orders name for the host, minus the ids it does not
    -- register, plus extra (plugin) items. Returns the tabs, the items by id and the ids called.
    function env.tree(prefix, skip, extra)
        loaded["ui/elements/" .. prefix .. "_menu_order"], loaded["ui/menusorter"] = nil, nil
        local order = {}
        for id, list in pairs(require("ui/elements/" .. prefix .. "_menu_order")) do order[id] = { unpack(list) } end
        for id, list in pairs(dofile(env.folder .. "/settings/" .. prefix .. "_menu_order.lua")) do order[id] = list end
        local buttons = "KOMenu:menu_buttons"
        local tabs, calls, items = {}, {}, { [buttons] = {} }
        for _, id in ipairs(order[buttons]) do tabs[id] = true end
        local function add(id)
            if id == buttons or items[id] or skip and skip[id] then return end
            items[id] = tabs[id] and { icon = id } or { text = id, callback = function() calls[#calls + 1] = id end }
        end
        for parent, list in pairs(order) do
            if type(list) == "table" then
                add(parent)
                for _, id in ipairs(list) do if type(id) == "string" and not id:match("^%-%-") then add(id) end end
            end
        end
        for id, item in pairs(extra or {}) do
            item.callback = item.callback or function() calls[#calls + 1] = id end
            items[id] = item
        end
        local sorted, by_id = require("ui/menusorter"):mergeAndSort(prefix, items, order), {}
        -- MenuSorter makes new tables for containers, so the items are looked up in its result.
        local function walk(list)
            for _, item in ipairs(list) do
                if type(item) == "table" then
                    if item.id and not by_id[item.id] then by_id[item.id] = item end
                    if item.sub_item_table then walk(item.sub_item_table) end
                end
            end
        end
        for _, tab in ipairs(sorted) do walk(tab) end
        return sorted, by_id, calls
    end

    -- ── Rows ────────────────────────────────────────────────────────────
    -- Panel rows are proxies of native items: follow them to the table with the id.
    function env.native(item)
        for _ = 1, 11 do
            if not item or rawget(item, "id") ~= nil then return item end
            local meta = getmetatable(item)
            item = meta and type(meta.__index) == "table" and meta.__index or nil
        end
    end
    function env.text(item) if item.text_func then return item.text_func() end return item.text end
    function env.walk(tabs, visit)
        local function rec(list, path, depth)
            assert(depth < 12, "panel tree too deep at " .. table.concat(path, " › "))
            for _, item in ipairs(list) do
                local here = { unpack(path) }
                here[#here + 1] = env.text(item) or (item.kobo_card and item.kobo_card.label) or "?"
                visit(item, here)
                local sub = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
                if sub then rec(sub, here, depth + 1) end
            end
        end
        for _, tab in ipairs(tabs) do rec(tab, { tab.kobo_caption or "?" }, 0) end
    end

    -- Layout draws its settings itself: open each one that has a page of its own.
    function env.walkLayout(panel, visit)
        local at
        for i, tab in ipairs(panel.tab_item_table) do if tab.mount_text then at = i end end
        assert(at, "the panel has no Layout page")
        panel:switchMenuTab(at)
        local ids = {}
        for _, control in ipairs(panel.parts.text.controls) do
            if not control.id:find(".", 1, true) and not ({ back = 1, close = 1, more = 1, scope = 1, text_wrap = 1 })[control.id] then
                ids[#ids + 1] = control.id
            end
        end
        for _, id in ipairs(ids) do
            panel.parts.text:activate(id)
            if #panel.item_table_stack > 0 then
                local rows = { kobo_caption = "Layout › " .. panel:pageTitle() }
                for i, row in ipairs(panel.item_table) do rows[i] = row end
                env.walk({ rows }, visit)
            end
            panel:switchMenuTab(at)
        end
    end

    -- ── The windows the panel attaches to ───────────────────────────────
    function env.ges(kind, x, y, direction)
        return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, direction = direction, time = 0 }
    end
    function env.gesture(widget, ...) return widget:handleEvent(Event:new("Gesture", env.ges(...))) end
    function env.top() return UI.stack[#UI.stack] and UI.stack[#UI.stack].widget end
    -- A canvas that takes every drawing call, for tests about positions and not about pixels.
    env.canvas = setmetatable({}, { __index = function() return noop end })
    function env.rowNamed(panel, label)
        for _, widget in ipairs(panel.widgets) do
            if widget.item and env.text(widget.item) == label then return widget end
        end
    end
    -- A panel on one of its pages, without the gesture that opens it.
    function env.showPanel(Kobo, Screens, host, ui, tab, tree, top)
        local panel
        local function current() return panel end
        local tabs, exit_item = Kobo.build(host, ui, tree or env.tree(host == "home" and "filemanager" or "reader", {}),
            { tabs = host == "home" and Screens.home(ui) or Screens.reader(ui, current), panel_ref = current })
        panel = Kobo.Panel:new{ host = host, ui = ui, top = top or 129, tab_item_table = tabs, exit_item = exit_item,
            last_index = tab, not_shown = true }
        panel.not_shown = nil
        UI:show(panel)
        UI:runTicks()
        panel:paintTo(env.canvas, 0, 0)
        return panel
    end

    -- The file browser and the reader with stock's own menu modules, a status bar 129 px tall, and what
    -- they were asked: closes, dialogs (stock's bottom menu), bars, dividers, home (taps on Home).
    function env.hosts()
        inert("apps/cloudstorage/cloudstorage", "apps/filemanager/filemanagersetdefaults",
            "apps/filemanager/filemanagerutil", "cache", "fontlist", "pluginloader", "readhistory", "ui/widget/booklist",
            "ui/widget/filechooser", "ui/widget/keyvaluepage", "ui/widget/multiconfirmbox")
        local H = { closes = {}, dialogs = {}, bars = {}, dividers = {}, home = {}, header_button = 120 }
        local Host = require("ui/widget/container/inputcontainer"):extend{}
        function Host:onClose()
            H.closes[#H.closes + 1] = { host = self, panel_open = self._kobo_panel ~= nil }
            self.document = nil
            UI:close(self)
            return true
        end
        H.FileManager = T.module("apps/filemanager/filemanager", Host:extend{ name = "filemanager" })
        H.ReaderUI = T.module("apps/reader/readerui", Host:extend{ name = "reader" })
        function env.ConfigDialog.new(_, options)
            local dialog = env.class{ kobo_stock_config = true, onShowConfigPanel = noop }:new(options)
            dialog.init = noop -- ReaderConfig lays an open dialog out again after a rotation
            H.dialogs[#H.dialogs + 1] = dialog
            return dialog
        end
        H.FileManagerMenu = require("apps/filemanager/filemanagermenu")
        H.ReaderMenu, H.ReaderConfig = require("apps/reader/modules/readermenu"), require("apps/reader/modules/readerconfig")

        local StatusBar = env.class{ shown = 0, closed = 0, bar_height = 129 }
        function StatusBar:init() H.bars[#H.bars + 1] = self end
        function StatusBar.height() return StatusBar.bar_height end
        function StatusBar.getSize() return Geom:new{ w = 1264, h = StatusBar.bar_height } end
        function StatusBar.paintTo() end
        function StatusBar:free() self.freed = true end
        function StatusBar.pixels(units) return 3 * units end
        function StatusBar.paintDivider(_, x, y, width, height)
            H.dividers[#H.dividers + 1] = { x = x, y = y + height - 3, w = width }
        end
        function StatusBar:onShow() self.shown = self.shown + 1 end
        function StatusBar:onCloseWidget() self.closed = self.closed + 1 end
        H.StatusBar = StatusBar
        H.chrome = T.module("kobo_reader_chrome", { StatusBar = StatusBar, StatusPopups = {},
            isHome = function(chooser) return chooser.path == "/home" end,
            goHome = function(reader, _, before)
                if H.home[reader] or not reader.document then return end
                H.home[reader] = true
                if before then before() end
                UI:nextTick(function() if reader.document then reader:onClose() end end)
            end })

        -- A folder's header has two buttons at its ends (material-library-icons); the path between them takes no tap.
        local function folderHeader(height)
            local header = env.class{ taps = {} }:new()
            function header.getHeight() return height end
            function header:handleEvent(event)
                local ges = event.handler == "onGesture" and event.args[1]
                if not ges or ges.ges ~= "tap" or ges.pos.y >= height then return false end
                local button = ges.pos.x < H.header_button and "home" or ges.pos.x >= k.screen:getWidth() - H.header_button and "plus"
                if button then self.taps[#self.taps + 1] = button end
                return button and true or false
            end
            return header
        end
        function H.home_window(path, header_height)
            UI:reset()
            local fm = H.FileManager:new{ file_chooser = { path = path or "/home" } }
            fm.menu = H.FileManagerMenu:new{ ui = fm }
            fm.menu.tab_item_table = env.tree("filemanager", {})
            fm.menu:initGesListener()
            fm.file_chooser.custom_title_bar = header_height and folderHeader(header_height) or nil
            fm[1], fm[2] = fm.file_chooser.custom_title_bar or fm.menu, header_height and fm.menu or nil
            UI:show(fm)
            return fm
        end
        function H.reader(kind, options)
            options = options or {}
            UI:reset()
            local book = env.document(kind or "cre")
            local reader = H.ReaderUI:new{ document = book.document, font = book.font, keyselection = { stopHighlightIndicator = noop },
                audiobook = options.plugin, handled_as_swipe = 0 }
            function reader:onHandledAsSwipe() self.handled_as_swipe = self.handled_as_swipe + 1 end
            reader.menu = H.ReaderMenu:new{ ui = reader }
            reader.menu.tab_item_table = env.tree("reader", options.skip or {}, options.extra)
            reader.menu:initGesListener()
            reader.config = H.ReaderConfig:new{ ui = reader, document = book.document, configurable = book.document.configurable }
            if kind ~= "kopt" then book.document.configurable.block_rendering_mode = 3 end -- as ReaderTypeset, for a new book
            reader[1], reader[2] = reader.menu, reader.config
            -- On the device a document module stores each change.
            function reader:onConfigChange(name, value) self.document.configurable[name] = value end
            UI:show(reader)
            return reader
        end
        return H
    end
    return env
end
