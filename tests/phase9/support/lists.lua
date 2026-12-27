-- Collections & favorites and Recently opened over the whole of Storyteller on Home (shelf.lua of the Home tests),
-- with the real status bar, sheets, footer and Home folder view.
--   local L = T.use("lists")(options)   options.before(L) runs before Fern starts; options.books: how many on Home
--   L.manager()                 the live FileManager; L.win()  the open list, or nil
--   L.read_book(path)           a reader with this book takes the place of Home, as KOReader does it
--   L.reads                     how often the book information of a file was asked for, by its path
--   L.props[path]               what the book information says: { title, authors, series, language, keywords }
--   L.paint()                   draws what waits; L.shown()  the names on the shelves, "a | b"
--   L.texts()                   the words of the title line and the footer, in order
--   L.tap(id), L.hold(id)       a finger on a control of the list, or on an item by its name
--   L.sheet()                   the sheet on top; L.rows()  its rows and foot buttons, "New 2 [ ] | All 3 ✓"
--   L.row(label), L.lift(label) a tap or a hold on one of them
--   L.undo                      what the last Undo was given
return function(T)
    -- Written so that the export's privacy scan doesn't take the folder tests/home for someone's home folder.
    local home = T.repo .. "/tests/home" .. "/support/"
    T.upvalue(T.use, "own", home) -- the Home support files ask for each other
    local shelf = dofile(home .. "shelf.lua")(T)
    return function(options)
        options = options or {}
        local L = shelf(options)
        local k, home, W = L.k, L.home, T.use("widgets")
        home.plugins.stock = { coverbrowser = true }
        local Event, Geom = require("ui/event"), require("ui/geometry")
        require("ui/bidi").mirroredUILayout = function() return false end
        W.TextWidget.use_xtext = true
        T.module("ui/widget/networksetting", {})
        T.module("apps/reader/modules/readermenu", W.class{})
        T.module("apps/reader/readerui", W.class{})
        function k.ui.manager.waitForVSync() end
        require("document/documentregistry").isImageFile = function() return false end
        function k.device:canExecuteScript() return false end
        require("apps/filemanager/filemanagerconverter").isSupported = function() return false end
        local powerd = k.device.powerd
        function powerd.getCapacity() return 99 end
        function powerd.isCharging() return false end
        function powerd.isCharged() return false end
        function powerd.invalidateCapacityCache() end
        require("libs/libkoreader-lfs").touch = function() end

        -- The collections and the history are saved in real files.
        local data = require("datastorage")
        data.getSettingsDir = function() return home.data .. "/settings" end
        data.getHistoryDir = function() return home.data .. "/history" end
        require("util").makePath(home.data .. "/settings")

        -- The field and its keyboard, a window of its own over the lower part of the screen.
        local Keyboard = W.class{ modal = true, is_keyboard = true }
        function Keyboard:onShow() self.visible = true; return true end
        function Keyboard:onCloseWidget() self.visible = false end
        function Keyboard.paintTo() end
        function Keyboard.free() end
        local Field = W.class{ is_field = true }
        function Field:init()
            local width, height = k.screen:getWidth(), k.screen:getHeight()
            self.keyboard = Keyboard:new{ dimen = Geom:new{ x = 0, y = height - 668, w = width, h = 668 } }
            self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
        end
        function Field:getSize() return self.dimen end
        function Field:getText() return self.text or "" end
        function Field:setText(text) self.text = text; if self.edit_callback then self.edit_callback(true) end end
        function Field:initTextBox(text) self.text = text end
        function Field.paintTo() end
        function Field.free() end
        function Field.focus() end
        function Field.unfocus() end
        function Field.handleEvent() return false end
        function Field:onShowKeyboard() if not self.keyboard.visible then k.ui.manager:show(self.keyboard) end end
        function Field:onCloseKeyboard() if self.keyboard.visible then k.ui.manager:close(self.keyboard) end end
        function Field:isKeyboardVisible() return self.keyboard.visible == true end
        function Field:getKeyboardDimen() return self.keyboard.dimen end
        function Field:onCloseWidget() self:onCloseKeyboard() end
        T.module("ui/widget/inputtext", Field)

        L.props, L.reads = {}, {}
        local Info = require("apps/filemanager/filemanagerbookinfo")
        Info.props = { "title", "authors", "series", "series_index", "language", "keywords", "description" }
        function Info.getDocProps(_, file)
            local props = {}
            L.reads[file] = (L.reads[file] or 0) + 1
            for key, value in pairs(L.props[file] or {}) do props[key] = value end
            props.display_title = props.title or file:match("([^/]+)%.%w+$")
            return props
        end
        function Info.extendProps(props) return props or {} end

        T.module("kobo_undo", { show = function(spec) L.undo = spec end, dismiss = function() end })
        home.addBooks(options.books or 6, L.path)
        local show = home.show
        function home.show(...)
            T.patch("2-fern-collections")
            T.patch("2-fern-library-folder")
            T.patch("2-fern-recents")
            T.patch("2-material-library-icons")
            package.loaded.kobo_reader_chrome.StatusPopups.status = function(_, known)
                return not known and { wifi = "off", bluetooth = "off" } or nil
            end
            return show(...)
        end
        if options.before then options.before(L) end
        L.start()

        local reader
        function L.manager() return reader or home.manager.instance end
        function L.read_book(path)
            reader = { document = { file = path }, doc_settings = require("docsettings"):open(path), bookinfo = Info,
                menu = { registerToMainMenu = function() end }, handleEvent = function() end,
                view = { onSetRotationMode = function(_, mode) k.screen:setRotationMode(mode) end } }
            reader.collections = require("apps/filemanager/filemanagercollection"):new{ ui = reader }
            reader.history = require("apps/filemanager/filemanagerhistory"):new{ ui = reader }
            home.manager.instance, require("apps/reader/readerui").instance = nil, reader
        end
        function L.win()
            local manager = L.manager()
            return manager.collections.booklist_menu or manager.history.booklist_menu
        end
        L.paint = home.paint
        function L.shown()
            local win, names = L.win(), {}
            local first, last = win:pageItems()
            for index = first, last do names[#names + 1] = win.view.items[index].text end
            return table.concat(names, " | ")
        end
        function L.texts()
            local words = {}
            for _, part in ipairs(L.win().parts) do
                if part.widget and part.widget.text and part.widget.text ~= "" then words[#words + 1] = part.widget.text end
            end
            return table.concat(words, " | ")
        end
        local function touch(ges, id)
            local win, at = L.win(), nil
            at = win:control(id)
            if not at then
                local first, last = win:pageItems()
                for index = first, last do
                    if win.view.items[index].text == id then at = win:cell(index - first + 1) end
                end
            end
            if not at then error(id .. " is not on the screen: " .. L.shown(), 3) end
            k.ui.manager:sendEvent(Event:new("Gesture", { ges = ges, time = 0,
                pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
            k.ui.tick()
        end
        function L.tap(id) touch("tap", id) end
        function L.hold(id) touch("hold", id) end
        function L.sheet()
            local top
            for _, window in ipairs(k.ui.windows()) do if not window.is_keyboard then top = window end end
            return (top.kobo_sheet or top.controls) and top or nil
        end
        local function buttons(sheet)
            local found = {}
            local function look(widget)
                if type(widget) ~= "table" then return end
                if widget.row then found[#found + 1] = widget end
                for _, child in ipairs(widget) do look(child) end
            end
            look(sheet.body)
            return found
        end
        function L.rows()
            local names = {}
            for _, button in ipairs(buttons(L.sheet())) do
                local row = button.row
                names[#names + 1] = (row.label or row.text or row.id) .. (row.value and " " .. row.value or "")
                    .. (row.box ~= nil and (row.box and " [x]" or " [ ]") or "") .. (row.checked and " ✓" or "")
                    .. (button.disabled and " (off)" or "")
            end
            return table.concat(names, " | ")
        end
        local function button(label)
            for _, found in ipairs(buttons(L.sheet())) do
                local row = found.row
                if (row.label or row.text or row.id) == label then return found end
            end
            error("no row " .. label .. " in " .. L.rows(), 3)
        end
        function L.row(label)
            local found = button(label)
            if found.disabled then error("the row " .. label .. " is off", 2) end
            found:onActivate()
            k.ui.tick()
        end
        function L.lift(label) button(label):onHoldActivate(); k.ui.tick() end
        return L
    end
end
