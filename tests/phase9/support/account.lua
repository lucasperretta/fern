-- Accounts › Storyteller over the real plugin: Fern's page and windows (FernStorytellerAccount.lua, FernBookLink.lua,
-- FernWindow.lua), the rows' answers (2-fern-reading-sync.lua) and Storyteller Sync as Fern ships it, against the
-- invented server and the clock of tests/support/sync-world.lua. The panel is a frame that only holds the page.
--   local A = T.use("account")(options)   options.signed_out, options.address; options.ui as in sync-world: none
--   A.W, A.k, A.server, A.plugin, A.settings, A.saved   the world, the open book's plugin, its settings, the book's
--   A.panel(home)               opens the page in a new panel, in the book or on Home, and returns the panel
--   A.close()                   closes the panel
--   A.rows()                    the page in words: "Server URL: https://… | Sign out: Signed in | …", as drawn;
--                               "(off)" gray, "[x]"/"[ ]" a switch, "✓" the mark of a result, "!" the outline
--   A.tap(id)                   a tap on a control of the page
--   A.top(), A.windows()        the window on top (nil: none), and how many
--   A.says(), A.title(), A.buttons()   its lines (the bold ones between stars), its title and its buttons ("+": main)
--   A.press(label)              a tap on a button or a control of the top window, by its words or id
--   A.api                       the server's answers: .code, .poll (functions), .books; .asked[name] how many calls
--   A.wifi                      .on; the quiet Wi-Fi of network manager is the test's
return function(T)
    return function(o)
        o = o or {}
        local W = T.use("sync-world")
        local k, manager = W.k, W.k.ui.manager
        local widgets = T.use("widgets")
        local A = { W = W, k = k, server = W.server, wifi = { on = true }, api = { asked = {}, books = {} } }
        local Theme = T.patch("KoboTheme")
        Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
        local Window = T.patch("FernWindow")
        widgets.plain("ui/widget/inputdialog", "ui/widget/confirmbox", "ui/widget/notification", "ui/widget/spinwidget")
        T.module("ui/widget/qrwidget", widgets.class{ init = function(self) self.image = true end,
            getSize = function(self) return { w = self.width, h = self.width } end, paintTo = function() end, free = function() end })
        T.module("dispatcher", { registerAction = function() end })
        manager.getElapsedTimeSinceBoot = k.now

        -- What is drawn, by window and by page.
        local boxed = {}
        local frame = Window.frame
        function Window.frame(spec)
            local build = spec.buildBody
            if build then
                spec.buildBody = function(win, ...)
                    local texts, box, place = {}, win.box, win.place
                    win.box = function(self, text, size, width, opts)
                        local made = box(self, text, size, width, opts)
                        made.words = opts and opts.bold and "*" .. text .. "*" or text
                        return made
                    end
                    win.place = function(self, widget, ...)
                        if widget.text and not widget.is_field then texts[#texts + 1] = widget.words or widget.text end
                        return place(self, widget, ...)
                    end
                    local used = build(win, ...)
                    win.box, win.place = nil, nil
                    boxed[win] = texts
                    return used
                end
            end
            return frame(spec)
        end

        -- A field with its keyboard: typing gives it another text.
        local Geom = require("ui/geometry")
        local Field = widgets.class{ is_field = true }
        function Field:init()
            self.keyboard = { dimen = Geom:new{ x = 0, y = 0, w = 1264, h = 600 }, init = function() end }
            self:initTextBox()
        end
        function Field:initTextBox()
            self.box = widgets.TextBoxWidget:new{ text = self.text, width = self.width, height = self.height, face = self.face, line_height = 0.3 }
            self.box.unfocus = function() end
            self.text_widget = { text_widget = self.box, scrollUp = function() A.scrolled = "up" end, scrollDown = function() A.scrolled = "down" end }
        end
        function Field:getText() return self.text end
        function Field:setText(text) self.text = text; self:initTextBox(); self.edit_callback(true) end
        function Field:getSize() return Geom:new{ w = self.width, h = self.height } end
        function Field:getLineHeight() return self.box:getLineHeight() end
        function Field:getKeyboardDimen() return self.keyboard.dimen end
        function Field:onShowKeyboard() A.keyboard = true end
        function Field:onCloseKeyboard() A.keyboard = false end
        function Field:onCloseWidget() self.freed = true end
        function Field:handleEvent() return false end
        function Field:paintTo() end
        T.module("ui/widget/inputtext", Field)

        -- A worker's answer through a pipe, for the workers that ask for one.
        local util = require("ffi/util")
        local start, sent = util.runInSubProcess, {}
        function util.runInSubProcess(work, pipe)
            if not pipe then return start(work) end
            local at = #sent + 1
            sent[at] = ""
            return start(function() work(1, at) end), at
        end
        function util.writeToFD(at, text) sent[at] = text end
        function util.readAllFromFD(at) return sent[at] end

        require("ffi/utf8proc").lowercase = function(text) return text:lower() end
        local network = require("ui/network/manager")
        network.isConnected = function() return A.wifi.on end
        network.isWifiOn = network.isConnected
        network.isOnline = network.isConnected
        network.willRerunWhenOnline = function(_, rerun)
            if A.wifi.on then return false end
            A.asked_wifi = rerun
            return true
        end
        local Api = require("StorytellerApi")
        local function count(name) A.api.asked[name] = (A.api.asked[name] or 0) + 1 end
        function Api.startDeviceAuth(_, address)
            count("code")
            if A.api.delay then W.sleep(A.api.delay) end
            if A.api.code then return A.api.code(address) end
            return true, { user_code = "FERN-2468", device_code = "device-" .. A.api.asked.code, interval = 5, expires_in = 60,
                verification_uri = "http://0.0.0.0:8001/device", verification_uri_complete = "http://0.0.0.0:8001/device?user_code=FERN-2468" }
        end
        function Api.pollDeviceToken(_, address, device)
            count("poll")
            if A.api.poll then return A.api.poll(address, device) end
            return false, "authorization_pending"
        end
        function Api.getBooks()
            count("books")
            if A.api.delay and coroutine.running() then W.sleep(A.api.delay) end
            if type(A.api.books) == "number" then return false, "HTTP error", A.api.books end
            return true, A.api.books, 200
        end

        T.use("storyteller")()
        package.loaded.StorytellerBookLink = nil -- the plugin's own, not the world's
        -- Use the real offline queue. Only the storage is in memory.
        T.module("persist", { new = function()
            local saved
            return { exists = function() return saved ~= nil end, load = function() return saved end,
                save = function(_, items) saved = items; return true end }
        end })
        A.queue = require("StorytellerQueue")
        -- The sync world loaded BookSync before the real book link module.
        package.loaded.StorytellerBookSync = nil
        local Class = require("main")
        local PluginLoader = require("pluginloader")
        PluginLoader:finalize()
        PluginLoader.enabled_plugins = { Class }
        T.patch("2-fern-reading-sync")
        local register = T.use("registered")
        A.Class, A.loader = Class, PluginLoader
        A.account = T.patch("FernStorytellerAccount")
        A.link = package.loaded.fern_book_link

        -- The open book, at page 10.
        local sizes = {}
        A.sizes = sizes
        local lfs = require("libs/libkoreader-lfs")
        local attributes = lfs.attributes
        lfs.attributes = function(path, field)
            if field == nil and A.ui and path == A.ui.document.file then return { size = sizes[path] } end
            if field == "size" then return sizes[path] end
            return attributes(path, field)
        end
        function A.open(saved, title)
            A.saved = saved or { storyteller_book_uuid = "book", storyteller_book_title = "Paper Mountains" }
            local book = A.saved
            G_reader_settings:saveSetting("storyteller_sync", A.settings or {
                server_url = o.address ~= false and (o.address or "https://books.example") or nil,
                auth_token = not o.signed_out and "token" or nil, auto_sync_choice = false, auto_sync_migrated = true, pages_before_update = 5 })
            local document = { file = "/books/Paper Mountains.epub", info = {}, getCurrentPage = function() return W.page end,
                getPageCount = function() return 100 end, getProps = function() return { title = title or "Paper Mountains" } end,
                isXPointerInCurrentPage = function() end }
            local ui = { document = document, menu = {}, getCurrentPage = document.getCurrentPage,
                rolling = { getLastPercent = function() return W.page / 100 end, getLastProgress = function() return W.page end },
                doc_settings = { readSetting = function(_, key) return book[key] end, flush = function() end,
                    saveSetting = function(_, key, value) book[key] = value end },
                handleEvent = function(_, event) W.page = tonumber(event.args and event.args[1]) or W.page end }
            function ui.menu:registerToMainMenu(plugin) self[#self + 1] = plugin end
            W.page = 10
            local ok, plugin = PluginLoader:createPluginInstance(Class, { ui = ui, document = document, view = { document = document } })
            assert(ok, plugin)
            register(ui, Class, plugin)
            A.ui, A.plugin, A.settings = ui, plugin, plugin.settings
            return plugin
        end
        A.open()

        -- The panel around the page.
        function A.panel(home)
            local panel = { ui = home and { file_chooser = { _storyteller_home = A.home } } or A.ui, top = 116, head_h = 126, min_h = 700, page = 1 }
            A.host = panel
            local function draw()
                local row = panel.item_table[1].kobo_widget(panel, 1000)
                if panel.row then panel.row:free() end
                panel.row = row
            end
            function panel:updateItems() self.updates = (self.updates or 0) + 1; draw() end
            function panel:refreshSoon() self.later = true end
            function panel:onMenuSelect(item) self.item_table = item.sub_item_table; draw() end
            function panel:onCloseWidget() self.closed = true; if self.row then self.row:free() end end
            local opened = package.loaded.fern_panel_pages.storyteller.open(panel)
            return opened and panel or opened
        end
        function A.close()
            local panel = A.host
            panel:onCloseWidget()
            local account = A.account.pageOf(A.plugin)
            if account then error("the page outlives its panel") end
            A.account.panelClosed(panel.ui)
        end
        function A.rows()
            local lines, items = {}, A.host.row.items
            for _, item in ipairs(items) do
                local widget = item.widget
                if widget and widget.text then lines[#lines + 1] = widget.text end
            end
            return table.concat(lines, " | ")
        end
        function A.icons()
            local names = {}
            for _, item in ipairs(A.host.row.items) do
                if item.widget and item.widget.file then names[#names + 1] = item.widget.file:match("([^/]+)%.svg$") end
            end
            return table.concat(names, " ")
        end
        function A.can(id)
            local control = A.host.row:control(id)
            return control ~= nil and control.enabled ~= false and not (type(control.enabled) == "function" and not control.enabled())
        end
        function A.tap(id)
            if not A.can(id) then error("no control " .. id .. " on the page: " .. A.rows(), 2) end
            A.host.row:activate(id)
            k.ui.tick()
        end

        -- The windows, without the panel.
        local function shown()
            local list = {}
            for _, window in ipairs(k.ui.windows()) do list[#list + 1] = window end
            return list
        end
        function A.windows() return #shown() end
        function A.top() local list = shown(); return list[#list] end
        function A.says(win) return table.concat(boxed[win or A.top()] or {}, " | ") end
        function A.title() local top = A.top(); return top and (top.spec and top.spec.title or top.title or top.text) end
        function A.buttons()
            local labels = {}
            for i, action in ipairs(A.top().spec.actions) do labels[i] = (action.primary and "+" or "") .. action.label end
            return table.concat(labels, ", ")
        end
        function A.press(label)
            local top = A.top()
            for _, action in ipairs(top.spec.actions or {}) do
                if action.label == label then label = action.id or label end
            end
            if not top:control(label) then
                local ids = {}
                for _, control in ipairs(top.controls) do ids[#ids + 1] = control.id end
                error("no button " .. label .. ": " .. table.concat(ids, ", "), 2)
            end
            top:activate(label)
            k.ui.tick()
        end
        return A
    end
end
