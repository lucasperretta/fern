local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local IconWidget = require("ui/widget/iconwidget")
local IconButton = require("ui/widget/iconbutton")
local InputText = require("ui/widget/inputtext")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local realpath = require("ffi/util").realpath
local time = require("ui/time")
local _ = require("gettext")

local Screen = Device.screen
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Search = {}

-- Home waits through slower typing. Collections and Cover grid layout keep their own timing.
Search.HOME_DELAY = 1.5 -- seconds
Search.APPLY_DELAY = 0.6

-- The books in the folders below Home are read in short steps while Search is
-- open. Input and repaints come between two steps, and a letter puts the next
-- one off until it is on screen.
Search.STEP, Search.PAUSE, Search.AFTER_LETTER = 0.01, 0.01, 0.1 -- seconds

-- KOReader opens these as well, and pictures, but none of them is a book.
local other_files = { log = true, py = true, sh = true }
local function isBook(name)
    return DocumentRegistry:hasProvider(name) and not DocumentRegistry:isImageFile(name)
        and not other_files[(name:match("%.([^.]+)$") or ""):lower()]
end

-- Puts into books the entry Home's grid would have for each book in a folder
-- below Home, in the grid's own order. What the grid hides stays out, by the
-- same rules (stock filechooser.lua, getPathList). read(item) completes an
-- entry. done(complete) comes last, unless stop() came before.
function Search.readFolders(chooser, books, read, done)
    local reading = {}
    local handle, step_end
    local steps = coroutine.create(function()
        local collate = chooser:getCollate()
        local before = chooser:getSortingFunction(collate, G_reader_settings:isTrue("reverse_collate"))
        local folders = { chooser.path }
        local seen = { [realpath(chooser.path) or chooser.path] = true } -- a link can lead back
        local at = 1
        while folders[at] do
            local folder = folders[at]
            local readable, names, open = pcall(lfs.dir, folder)
            handle = readable and open or nil
            for name in readable and names or function() end, open do
                if chooser.show_hidden or name:sub(1, 1) ~= "." then
                    local path = folder .. "/" .. name
                    local attributes = lfs.attributes(path) or {}
                    if attributes.mode == "directory" then
                        local real = name ~= "." and name ~= ".." and chooser:show_dir(name) and (realpath(path) or path)
                        if real and not seen[real] then
                            seen[real], folders[#folders + 1] = true, path
                        end
                    elseif attributes.mode == "file" and at > 1 and name:sub(1, 2) ~= "._" and isBook(name)
                            and chooser:show_file(name, path) then
                        local item = chooser:getListItem(folder, name, path, attributes, collate)
                        read(item)
                        local low, high = 1, #books + 1
                        while low < high do
                            local middle = math.floor((low + high) / 2)
                            if before(item, books[middle]) then high = middle else low = middle + 1 end
                        end
                        table.insert(books, low, item)
                    end
                end
                if time.now() >= step_end then coroutine.yield() end
            end
            handle, at = nil, at + 1
        end
    end)
    local function step()
        step_end = time.now() + time.s(Search.STEP)
        local ok, problem = coroutine.resume(steps)
        if ok and coroutine.status(steps) ~= "dead" then
            UIManager:scheduleIn(Search.PAUSE, step)
            return
        end
        if not ok then
            -- The place in the code only: the rest can name a book.
            logger.warn("Home Search: could not read the folders:", tostring(problem):match("[^/]+%.lua:%d+"))
        end
        reading.stop()
        done(ok)
    end
    function reading.stop()
        UIManager:unschedule(step)
        if handle and handle.close then pcall(handle.close, handle) end
        handle = nil
    end
    function reading.wait()
        UIManager:unschedule(step)
        UIManager:scheduleIn(Search.AFTER_LETTER, step)
    end
    UIManager:scheduleIn(Search.PAUSE, step)
    return reading
end

local function keyboardHeight(row)
    if row.input:isKeyboardVisible() then
        local size = row.input:getKeyboardDimen()
        return size and size.h or 0
    end
    return 0
end

function Search.showKeyboard(row)
    if row.disposed then return end
    row.input:focus()
    row.input:onShowKeyboard()
end

function Search.hideKeyboard(row)
    row.input:onCloseKeyboard()
    row.input:unfocus()
end

-- Apply text still waiting for the pause. It runs one tick later, in the frame
-- after the keyboard's own close refresh, so the results keep their own
-- refresh without a flash.
function Search.applyPending(row)
    if row.disposed or not row.pending then return end
    row.pending = nil
    UIManager:unschedule(row.apply_query)
    if UIManager.tickAfterNext then
        local closing = UIManager:tickAfterNext(row.apply_query)
        if row.home_search then row.closing = closing end
    else
        row.apply_query()
    end
end

function Search.dispose(row)
    if row.disposed then return end
    row.disposed = true
    if row.closing then UIManager:unschedule(row.closing) end
    UIManager:unschedule(row.apply_query)
    Search.hideKeyboard(row)
    if row.input.keyboard then row.input.keyboard:free() end
    row:free()
end

function Search.new(controller, width, height, delay)
    local parent = controller.chooser.ui
    local unit = height / 43
    local icon_size = math.floor(21 * unit + 0.5)
    local search_width = math.floor(38 * unit + 0.5)
    local close_width = math.floor(42 * unit + 0.5)
    local close_side = math.floor((close_width - icon_size) / 2)
    local close_top = math.floor((height - icon_size) / 2)
    local row
    local close = IconButton:new({
        icon = "close",
        width = icon_size,
        height = icon_size,
        padding_left = close_side,
        padding_right = close_width - icon_size - close_side,
        padding_top = close_top,
        padding_bottom = height - icon_size - close_top,
        show_parent = parent,
        allow_flash = false,
        callback = function() controller:toggleSearch() end,
    })
    local input = InputText:new{
        text = controller.query or "",
        hint = _("Title, author, or series"),
        face = Font:getFace("cfont", 16),
        width = math.max(1, width - search_width - close_width),
        height = math.min(Screen:scaleBySize(23), height),
        padding = 0,
        margin = 0,
        bordersize = 0,
        scroll = true,
        focused = false,
        parent = parent,
        enter_callback = function()
            if row and not row.disposed then
                Search.hideKeyboard(row)
                Search.applyPending(row)
            end
        end,
    }
    -- Stock rebuilds the field's text box when it loses focus, and every render
    -- of that box turns off the dithering flag of its window, Home (stock
    -- textboxwidget.lua, _renderImage). The box's other renders ask for a
    -- repaint of Home, which sets the flag again (2-clean-library-grid.lua);
    -- this one asks for none, so the flag is kept here.
    local unfocus = input.unfocus
    function input:unfocus(...)
        local dithered = parent.dithered
        unfocus(self, ...)
        parent.dithered = dithered
    end
    local field = HorizontalGroup:new{
        align = "center",
        CenterContainer:new{
            dimen = Geom:new{w = search_width, h = height},
            IconWidget:new{icon = "lucide-fine/search", width = icon_size, height = icon_size},
        },
        input,
        close,
    }
    row = CenterContainer:new{
        overlap_align = "center",
        dimen = Geom:new{w = width, h = height},
        input = input,
        field,
    }

    row.apply_query = function()
        if row.disposed then return end
        row.pending, row.closing = nil, nil
        controller:setQuery(input:getText())
        if controller.search_refresh then controller.search_refresh.resume(controller.chooser) end
    end
    row.home_search = delay == Search.HOME_DELAY
    if row.home_search then
        -- The keyboard closes after 0.3 s. Restart the typing timer in case
        -- the close is interrupted.
        local addChars = input.addChars
        function input:addChars(chars, ...)
            if chars == "\n" and UIManager:unschedule(row.apply_query) then
                UIManager:scheduleIn(delay, row.apply_query)
            end
            return addChars(self, chars, ...)
        end
    end
    input.edit_callback = function(edited)
        if not edited or row.disposed then return end
        if row.closing then
            UIManager:unschedule(row.closing)
            row.closing = nil
        end
        UIManager:unschedule(row.apply_query)
        row.pending = true
        if controller.search_refresh then controller.search_refresh.pause(controller.chooser) end
        UIManager:scheduleIn(delay or Search.APPLY_DELAY, row.apply_query)
        if controller.folder_reading then controller.folder_reading.wait() end
    end

    -- The native keyboard is a modal window. Let uncovered Home touch targets
    -- receive gestures it did not handle, without changing other dialogs.
    local keyboard = input.keyboard
    if keyboard then
        keyboard.active_widgets = keyboard.active_widgets or {}
        table.insert(keyboard.active_widgets, {
            handleEvent = function(_, event)
                if event.handler ~= "onGesture" or row.disposed then return end
                local gesture = event.args[1]
                if gesture and gesture.pos and gesture.pos.y < Screen:getHeight() - keyboardHeight(row)
                        and UIManager:isWidgetShown(parent) then
                    return parent:handleEvent(event)
                end
            end,
        })
        -- Closing the keyboard, by its own key or by code, applies pending text.
        local closeWidget = keyboard.onCloseWidget
        if type(closeWidget) == "function" then
            function keyboard:onCloseWidget(...)
                Search.applyPending(row)
                return closeWidget(self, ...)
            end
        end
    end
    return row
end

return Search
