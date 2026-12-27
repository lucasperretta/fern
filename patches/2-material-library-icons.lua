-- Customize the file browser and the displayed reader menu.
local FileChooser = require("ui/widget/filechooser")
local Device = require("device")
local Screen = Device.screen
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local Font = require("ui/font")
local IconButton = require("ui/widget/iconbutton")
local TextWidget = require("ui/widget/textwidget")
local BD = require("ui/bidi")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local Blitbuffer = require("ffi/blitbuffer")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local Geom = require("ui/geometry")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local patch_dir = require("datastorage"):getDataDir() .. "/patches/"
local StatusBar = dofile(patch_dir .. "kobo-status-bar.lua")
-- Stock icons are flattened on white; on a colored bar that is a white box.
-- This button keeps the glyph's alpha (setIcon re-runs init, so it stays).
local BarIconButton = IconButton:extend{}
function BarIconButton:init()
    IconButton.init(self)
    self.image.alpha = true
    self.image:free() -- the next render keeps the alpha
end
local popup_loader = loadfile(patch_dir .. "kobo-status-popups.lua")
local bottom_loader = loadfile(patch_dir .. "kobo-bottom-panel.lua")
local BottomPanel = bottom_loader and bottom_loader()
local StatusPopups = popup_loader and popup_loader() or {
    status = function()
        local network = require("ui/network/manager")
        return {wifi = network:isConnected() and "connected" or network:isWifiOn() and "idle" or "off"}
    end,
    open = function(action, host)
        if action == "screen" then
            host:handleEvent(Event:new("ShowFlDialog"))
        elseif action == "wifi" then
            host:handleEvent(Event:new("ShowNetworkInfo"))
        else
            local _ = require("gettext")
            UIManager:show(require("ui/widget/infomessage"):new{text = _("Bluetooth controls unavailable.")})
        end
    end,
}
local status_font_size = 17

local function barHeight()
    return Screen:scaleBySize(46)
end

local function dividerHeight()
    return Screen:scaleBySize(1)
end

local root = "lucide-fine/"
local addPathPrefix
local names = {
    home = "home", plus = "add", check = "check",
    ["back.top"] = "keyboard_return", ["chevron.up"] = "arrow_upward",
    ["chevron.left"] = "chevron_left", ["chevron.right"] = "chevron_right",
    ["chevron.first"] = "first_page", ["chevron.last"] = "last_page",
}

-- Request the clean launch refresh in the same frame as the initial layout.
UIManager:nextTick(function()
    local window = UIManager:getTopmostVisibleWidget()
    local chooser = window and window.file_chooser
    if chooser and chooser.name == "filemanager" and chooser.ui == window then
        UIManager:setDirty(window, "full")
    end
end)

local function paintHomeStrip(bb, x, y, width, height, bottom)
    local background = package.loaded.kobo_home_background
    if background and background.paintStrip and background.paintStrip(bb, x, y, width, height, bottom) then return true end
    local theme = package.loaded.kobo_theme
    if theme and theme.paintBar(bb, x, y, width, height) then return true end
    bb:paintRect(x, y, width, height, Blitbuffer.COLOR_WHITE)
end

local function homeTime()
    return datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
end

local function styleHeaderButton(button, outer_side, inner_side, bar_height)
    if button._library_folder_styled then return end
    button._library_folder_styled = true
    local width = button.dimen.w
    local height = math.min(button.dimen.h, bar_height)
    local size = Screen:scaleBySize(26)
    local edge = Screen:scaleBySize(16)
    local top = Screen:scaleBySize(10)
    button.width, button.height = size, size
    button[outer_side], button[inner_side] = edge, math.max(0, width - edge - size)
    button.padding_top, button.padding_bottom = top, math.max(0, height - top - size)
    local icon = names[button.icon]
    if icon then
        button:setIcon(root .. icon)
    else
        -- Rebuild the tap target if the icon did not change.
        button:free()
        button:init()
    end
end

local function styleFooterButton(button)
    local icon = button and names[button.icon]
    if not icon then return end
    -- Put the smaller glyph in the existing tap target. Reuse the stock RTL arrow choice.
    local size = Screen:scaleBySize(24)
    button.padding_h = button.padding_h + math.ceil((button.icon_width - size) / 2)
    button.padding_v = button.padding_v + math.ceil((button.icon_height - size) / 2)
    button.icon_width, button.icon_height = size, size
    local was_hidden = button.hidden
    if was_hidden then button:show() end
    button:setIcon(root .. icon, button.width)
    if was_hidden then button:hide() end
end

local function homePath()
    local path = filemanagerutil.getHomeFolder()
    if lfs.attributes(path, "mode") ~= "directory" then path = filemanagerutil.getDefaultDir() end
    return ffiUtil.realpath(path) or path
end

local function isHome(chooser)
    local path = (chooser.path or "/"):gsub("/+$", "")
    return path == homePath():gsub("/+$", "")
end

local function syncSearchOverlay(chooser)
    local frame = chooser[1]
    local content = frame and frame[1]
    if not content then return end
    local bar = chooser.custom_title_bar
    local controller = bar._home_controls and chooser._storyteller_home
    local width, height = bar.width, StatusBar.height()
    local field = controller and controller:attachSearch(chooser, width, height)
    local old = chooser._library_search_overlay
    if old and old[1] == field and old.content == content then return end
    if old then
        for i, widget in ipairs(old.content) do
            if widget == old then
                table.remove(old.content, i)
                break
            end
        end
        old[1] = nil -- The controller owns the input widget and keyboard.
        if old.mask then old.mask:free(); old.mask = nil end
        chooser._library_search_overlay = nil
        UIManager:setDirty(chooser.ui, "ui", old.dimen)
    end
    if field then
        local overlay = WidgetContainer:new{
            dimen = Geom:new{w = width, h = height},
            overlap_offset = {0, 0},
            content = content,
            field,
        }
        function overlay:paintTo(bb, x, y)
            self.dimen.x, self.dimen.y = x, y
            if paintHomeStrip(bb, x, y, width, height, false) and x == 0 and y == 0 then
                -- Search renders its text and icons on white. Use their ink
                -- as a mask so the paper shows through the whole field.
                -- One spare column avoids the stock Lua blitter's broken
                -- full-width invertRect path when the C blitter is off.
                self.mask = self.mask or Blitbuffer.new(width + 1, height, Blitbuffer.TYPE_BB8)
                self.mask:fill(Blitbuffer.COLOR_WHITE)
                self[1]:paintTo(self.mask, x, y)
                self.mask:invertRect(0, 0, width, height)
                bb:colorblitFrom(self.mask, x, y, 0, 0, width, height, Blitbuffer.COLOR_BLACK)
            else
                self[1]:paintTo(bb, x, y)
            end
        end
        table.insert(content, overlay)
        chooser._library_search_overlay = overlay
        UIManager:setDirty(chooser.ui, function() return "ui", overlay.dimen end)
    end
end

local function showHomeSearch(manager, toggle)
    local chooser = manager.file_chooser
    if not chooser then return end
    local controller = chooser._storyteller_home
    if not controller then
        manager.filesearcher:onShowFileSearch()
    elseif controller.search_open then
        if toggle then
            controller:toggleSearch()
        elseif controller.search then
            controller.search.input:focus()
            controller.search.input:onShowKeyboard()
        end
    else
        controller.search_open = true
        syncSearchOverlay(chooser)
    end
end

-- Where the folder is (FO2): the folders above it, muted, before the
-- folder's own name on the title line ("Home / Sea / " + "Short pieces").
-- The Home folder is called "Home". A long path is cut at its left ("… /
-- Sea / "); the name is never cut for it. Same line, same bar height.
local function pathPrefix(path)
    local home = homePath():gsub("/+$", "")
    local parent = path:match("^(.*)/[^/]+$")
    if not parent then return {} end
    local parts = {}
    local rest = parent
    if home ~= "" and (parent == home or parent:sub(1, #home + 1) == home .. "/") then
        parts[1] = require("gettext")("Home")
        rest = parent:sub(#home + 2)
    end
    for part in rest:gmatch("[^/]+") do parts[#parts + 1] = BD.directory(part) end
    return parts
end

addPathPrefix = function(bar, path)
    local title = bar.title_widget
    local group = bar.title_group
    -- setTitle keeps the title line's widgets, so the last folder's path is
    -- still around the title: take it off before adding this folder's.
    local old = group and group._library_path_prefix
    if old then
        group[2], group._library_path_prefix = title, nil
        group:resetLayout()
        old:free()
    end
    if not (title and group and group[2] == title and title.max_width and title.getWidth and group.resetLayout) then
        return
    end
    local parts = pathPrefix(path)
    if #parts == 0 then return end
    local room = title.max_width - title:getWidth() - Screen:scaleBySize(4)
    local sheets = package.loaded.kobo_home_sheets
    local colors = sheets and sheets.palette and sheets.palette()
    local muted = colors and colors.muted or Blitbuffer.COLOR_DARK_GRAY
    local face = Font:getFace("cfont", status_font_size)
    local prefix
    for first = 1, #parts do
        local text = table.concat(parts, " / ", first) .. " / "
        if first > 1 then text = "… / " .. text end
        local probe = TextWidget:new{ text = text, face = face, fgcolor = muted, padding = 0 }
        if probe:getWidth() <= room then prefix = probe; break end
        probe:free()
    end
    if not prefix then return end
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    group[2] = HorizontalGroup:new{ align = "center", prefix, title }
    group._library_path_prefix = prefix
    group:resetLayout()
end

local function syncHeader(chooser, bar)
    bar._library_path = chooser.path
    local at_home = isHome(chooser)
    bar._library_home_title = at_home
    if at_home then
        if not bar._home_controls then
            local manager = chooser.ui
            bar._home_controls = StatusBar:new{
                width = bar.width, host = manager, show_parent = manager, popups = StatusPopups,
                back = bar._library_exit, back_hold = bar.left_icon_hold_callback,
                search = function() showHomeSearch(manager, true) end,
                is_current = function() return manager.file_chooser == chooser end,
            }
            table.insert(bar, bar._home_controls)
        end
        return
    end
    if bar._home_controls then
        for i, widget in ipairs(bar) do
            if widget == bar._home_controls then
                table.remove(bar, i):free()
                break
            end
        end
        bar._home_controls = nil
    end
    styleHeaderButton(bar.left_button, "padding_left", "padding_right", bar.titlebar_height)
    styleHeaderButton(bar.right_button, "padding_right", "padding_left", bar.titlebar_height)
    local path = (chooser.path or "/"):gsub("/+$", "")
    bar:setTitle(BD.directory(path:match("[^/]+$") or "/"), true)
    addPathPrefix(bar, path)
    bar.left_button:setIcon(root .. "home")
    bar.right_button:setIcon(root .. (chooser.ui.selected_files and "check" or "add"))
end

local function stylePageInfo(chooser)
    local page_info = chooser.page_info
    local label = chooser.page_info_text
    if page_info and label and not page_info._library_native_size then
        local getSize = page_info.getSize
        local paint = page_info.paintTo
        page_info._library_native_size = getSize
        function page_info:getSize()
            local size = getSize(self)
            -- Folders above Home reserve the same footer height as Home.
            if not (isHome(chooser) or BottomPanel) then return size end
            return {w = size.w, h = StatusBar.height()}
        end
        function page_info:paintTo(bb, x, y)
            if not isHome(chooser) then return paint(self, bb, x, y) end
            if chooser._library_bottom_active then return end
            local size, height = label:getSize(), StatusBar.height()
            local width = chooser.inner_dimen.w
            paintHomeStrip(bb, x - math.floor((width - self:getSize().w) / 2), y, width, height, true)
            local frame = label.frame
            local color = frame and frame.background
            if frame then frame.background = nil end
            label:paintTo(bb, x + math.floor((self:getSize().w - size.w) / 2), y + math.floor((height - size.h) / 2))
            if frame then frame.background = color end
        end
    end
end

-- Prepare a single-line title before the menu measures the header and grid.
local syncPageControls
local init = FileChooser.init
function FileChooser:init(...)
    if self.name == "filemanager" and self.custom_title_bar then
        local bar = self.custom_title_bar
        local chooser = self
        -- FileManager:setupLayout replaces the chooser without closing it.
        local previous = self.ui and self.ui.file_chooser
        local previous_title = previous and previous.custom_title_bar
        if previous_title and previous_title._home_controls then
            previous_title._home_controls:stop()
        end
        -- The stock and Cover Browser layouts both measure the footer before updatePageInfo.
        -- Above Home the Fern list (2-fern-library-browser.lua) names the
        -- drawing's own measurement in _fern_base_dimen; Home's grid uses the class's.
        function self:_recalculateDimen(...)
            stylePageInfo(self)
            -- Cover Browser reads dimen.h directly, before the first paint
            -- and again on returning from a folder with a shorter header.
            if self.title_bar == bar and bar.dimen then bar.dimen.h = bar:getHeight() end
            return (self._fern_base_dimen or FileChooser._recalculateDimen)(self, ...)
        end
        bar:clear()
        bar._home_controls, bar._library_home_title = nil, nil
        bar.title, bar.subtitle = homeTime(), nil
        bar.title_face = Font:getFace("tfont", 22)
        -- Size the padding for the face the title is drawn in, so subfolder bars keep their height.
        local probe = TextWidget:new{text = bar.title, face = bar.title_face, padding = 0}
        local line_height = probe:getSize().h
        probe:free()
        bar.title_top_padding = math.max(0, math.floor((barHeight() - dividerHeight() - line_height) / 2))
        bar.bottom_v_padding = barHeight() - bar.title_top_padding - line_height
        bar:init()
        bar._library_exit = function() UIManager:broadcastEvent(Event:new("Exit")) end
        local paint = bar._library_paint or bar.paintTo
        local propagate = bar._library_propagate or bar.propagateEvent
        local get_height = bar._library_height or bar.getHeight
        local get_size = bar._library_size or bar.getSize
        bar._library_paint, bar._library_propagate = paint, propagate
        bar._library_height, bar._library_size = get_height, get_size
        function bar:getHeight()
            return isHome(chooser) and StatusBar.height() or get_height(self)
        end
        function bar:getSize()
            if isHome(chooser) then return Geom:new{w = self.width, h = StatusBar.height()} end
            return get_size(self)
        end
        function bar:paintTo(bb, x, y)
            if self._home_controls then
                self.dimen.x, self.dimen.y, self.dimen.h = x, y, StatusBar.height()
                return self._home_controls:paintTo(bb, x, y)
            end
            self.dimen.h = get_height(self)
            return paint(self, bb, x, y)
        end
        function bar:propagateEvent(event)
            if self._home_controls then return self._home_controls:handleEvent(event) end
            return propagate(self, event)
        end
        local chooser_propagate = chooser._library_propagate or chooser.propagateEvent
        chooser._library_propagate = chooser_propagate
        function chooser:propagateEvent(event)
            local overlay = self._library_search_overlay
            if overlay and event.handler == "onGesture" then
                local pos = event.args[1].pos
                if pos and pos:intersectWith(overlay.dimen) then
                    overlay:handleEvent(event)
                    return true
                end
            end
            return chooser_propagate(self, event)
        end
        -- KOReader adds shortcut stars and announces Home changes through the subtitle callback.
        function bar:setSubTitle()
            local was_home = self._library_home_title
            local same_path = self._library_path == chooser.path
            syncHeader(chooser, self)
            syncSearchOverlay(chooser)
            if was_home ~= self._library_home_title and chooser.page_info then
                if same_path then
                    -- Changing the Home designation also changes which controller supplies items.
                    chooser:refreshPath()
                else
                    syncPageControls(chooser, self)
                end
                UIManager:setDirty(self.show_parent, "ui")
            else
                UIManager:setDirty(self.show_parent, "ui", self.dimen)
            end
        end
    end
    return init(self, ...)
end

local function syncHomeFooter(chooser, bar)
    local frame = chooser[1]
    local content = frame and frame[1]
    if not content then return end
    if not bar._library_home_title then
        for i, widget in ipairs(content) do
            if widget == chooser._library_footer then
                table.remove(content, i):free()
                break
            end
        end
        chooser._library_footer = nil
        return
    end
    local controller = not chooser.ui.selected_files and chooser._storyteller_home
    local has_cloud = not not controller
    local function cloudIcon()
        return root .. (controller:serverBooksVisible() and "cloud" or "cloud-off")
    end
    local height = StatusBar.height()
    local current = chooser._library_footer and chooser._library_footer[1]
    if current and current.dimen.h == height and (current._cloud ~= nil) == has_cloud then
        if current._cloud then current._cloud:setIcon(cloudIcon()) end
        return
    end
    for i, widget in ipairs(content) do
        if widget == chooser._library_footer then
            table.remove(content, i):free()
            break
        end
    end
    local Geom = require("ui/geometry")
    local BottomContainer = require("ui/widget/container/bottomcontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local size = Screen:scaleBySize(24)
    local top = math.floor((height - size) / 2)
    local more = BarIconButton:new({
        icon = root .. "more", width = size, height = size,
        padding_left = Screen:scaleBySize(12), padding_right = Screen:scaleBySize(16),
        padding_top = top, padding_bottom = math.max(0, height - size - top),
        allow_flash = false, show_parent = chooser.ui, callback = bar.right_icon_tap_callback,
    })
    local buttons = HorizontalGroup:new{overlap_align = "right", more}
    local cloud
    if has_cloud then
        table.insert(buttons, 1, BarIconButton:new({
            icon = root .. "refresh-cw", width = size, height = size,
            padding_left = Screen:scaleBySize(12), padding_right = Screen:scaleBySize(12),
            padding_top = top, padding_bottom = math.max(0, height - size - top),
            allow_flash = false, show_parent = chooser.ui, callback = function()
                local shelf = chooser._storyteller_home
                if shelf then shelf:refresh(true) end
            end,
        }))
        cloud = BarIconButton:new({
            icon = cloudIcon(), width = size, height = size,
            padding_left = Screen:scaleBySize(12), padding_right = Screen:scaleBySize(12),
            padding_top = top, padding_bottom = math.max(0, height - size - top),
            allow_flash = false, show_parent = chooser.ui, callback = function()
                local shelf = chooser._storyteller_home
                if shelf then
                    shelf:toggleServerBooks()
                    syncHomeFooter(chooser, bar)
                    UIManager:setDirty(chooser.ui, "ui")
                end
            end,
        })
        table.insert(buttons, 1, cloud)
        table.insert(buttons, 1, BarIconButton:new({
            icon = root .. "arrow-down-wide-narrow", width = size, height = size,
            padding_left = Screen:scaleBySize(12), padding_right = Screen:scaleBySize(12),
            padding_top = top, padding_bottom = math.max(0, height - size - top),
            allow_flash = false, show_parent = chooser.ui, callback = function()
                local shelf = chooser._storyteller_home
                if shelf then shelf:showSortMenu() end
            end,
        }))
    end
    local footer = OverlapGroup:new{
        dimen = Geom:new{w = chooser.inner_dimen.w, h = height},
        _cloud = cloud, buttons,
    }
    chooser._library_footer = BottomContainer:new{dimen = chooser.inner_dimen:copy(), footer}
    table.insert(content, chooser._library_footer)
end

syncPageControls = function(self, bar)
    stylePageInfo(self)
    local arrows = {self.page_info_first_chev, self.page_info_left_chev,
        self.page_info_right_chev, self.page_info_last_chev}
    for _, button in ipairs(arrows) do
        if not button._library_native_event then
            local handle = button.handleEvent
            button._library_native_event = handle
            function button:handleEvent(...)
                if bar._library_home_title then return false end
                return handle(self, ...)
            end
        end
        if bar._library_home_title then
            button:hide()
        elseif self.item_table and #self.item_table > 0 then
            button:show()
            styleFooterButton(button)
        end
    end
    self.page_info:resetLayout()
    self._library_bottom_active = BottomPanel and BottomPanel.attach(self, {
        at_home = bar._library_home_title,
        browser = true,
        status_popups = StatusPopups,
        height = StatusBar.height(),
        width = self.inner_dimen.w,
        icon = function(name) return root .. name end,
        button = function(name, callback, width, glyph)
            local height = StatusBar.height()
            glyph = glyph or StatusBar.pixels(21)
            local x, y = math.floor((width - glyph) / 2), math.floor((height - glyph) / 2)
            return BarIconButton:new({
                icon = root .. name, width = glyph, height = glyph,
                padding_left = x, padding_right = width - glyph - x,
                padding_top = y, padding_bottom = height - glyph - y,
                allow_flash = false, show_parent = self.ui, callback = callback,
            })
        end,
    })
    if not self._library_bottom_active then syncHomeFooter(self, bar) end
    for _, widget in ipairs{self.page_info, self.return_button} do
        if not widget._library_footer_event then
            local handle, paint = widget.handleEvent, widget.paintTo
            widget._library_footer_event = handle
            function widget:handleEvent(...)
                if not self._library_footer_chooser._library_bottom_active then return handle(self, ...) end
            end
            function widget:paintTo(...)
                if not self._library_footer_chooser._library_bottom_active then return paint(self, ...) end
            end
        end
        widget._library_footer_chooser = self
    end
end

-- Runs after the cover-grid patch's updatePageInfo has installed the current parent button.
local updatePageInfo = FileChooser.updatePageInfo
function FileChooser:updatePageInfo(...)
    updatePageInfo(self, ...)
    if self.name ~= "filemanager" or not self.custom_title_bar then return end

    local bar = self.custom_title_bar
    if bar._material_library ~= bar.right_button then
        if not bar._material_library then
            local chooser = self
            function bar:setRightIcon()
                syncHeader(chooser, self)
                UIManager:setDirty(self.show_parent, "ui", self.dimen)
            end
        end
        bar._material_library = bar.right_button
    end
    syncHeader(self, bar)
    if self.page_info_text and self.item_table and #self.item_table > 0 then
        self.page_info_text.text_font_size = status_font_size
        -- Match the Home footer when the native page button is the fallback.
        local separator = isHome(self) and require("gettext")("of") or "/"
        self.page_info_text:setText(self.page_num <= 1 and "" or
            string.format("%d %s %d", self.page, separator, self.page_num))
        if self.page_num == 1 then self.page_info_text:disableWithoutDimming() end
    end
    syncPageControls(self, bar)
    styleFooterButton(self.page_return_arrow)
    styleFooterButton(self.return_button[2])
    self.page_info_spacer.width = Screen:scaleBySize(12)
    self.page_info:resetLayout()
    self.return_button[1].width = math.max(0, Screen:scaleBySize(16) - self.return_button[2].padding_h)
    self.return_button:resetLayout()
    syncSearchOverlay(self)
end

-- Status-bar Home: close the open book once and return to the library.
-- Shared with the swipe panel through package.loaded.kobo_reader_chrome.
local home_navigation_pending = setmetatable({}, {__mode = "k"})
local function readerGoHome(reader, search, before)
    if home_navigation_pending[reader] or not reader.document then return end
    home_navigation_pending[reader] = true
    if before then
        local ok, err = pcall(before)
        if not ok then
            -- A failed menu teardown must not block every later Home/Search tap.
            home_navigation_pending[reader] = nil
            error(err, 0)
        end
    end
    UIManager:nextTick(function()
        if not reader.document then return end
        -- ReaderUI dispatches the native CloseDocument event before closing
        -- the document. Storyteller observes it through its existing plugin.
        -- Audiobook Read-Along reads this mark: Fern goes on after this close.
        reader.fern_going_home = true
        local ok, err = pcall(reader.onClose, reader)
        if not ok then
            reader.fern_going_home = nil
            -- A failed close must not block every later Home/Search tap either.
            home_navigation_pending[reader] = nil
            error(err, 0)
        end
        local FileManager = require("apps/filemanager/filemanager")
        local path = homePath()
        if FileManager.instance then
            local chooser = FileManager.instance.file_chooser
            if not isHome(chooser) then chooser:changeToPath(path) end
        else
            FileManager:showFiles(path)
        end
        if search then
            local manager = FileManager.instance
            UIManager:nextTick(function()
                if manager and FileManager.instance == manager and UIManager:isWidgetShown(manager) then
                    showHomeSearch(manager)
                end
            end)
        end
    end)
end

package.loaded.kobo_reader_chrome = {
    StatusBar = StatusBar, StatusPopups = StatusPopups, goHome = readerGoHome,
    isHome = isHome, homePath = homePath,
    hasHomeStatusBar = function(ui)
        local chooser = ui and ui.file_chooser
        local bar = chooser and chooser.custom_title_bar
        return bar and bar._home_controls ~= nil
    end,
    -- That status bar, for the panel to paint by itself. Not while the Search field covers it.
    homeStatusBar = function(ui)
        local chooser = ui and ui.file_chooser
        local bar = chooser and chooser.custom_title_bar
        return bar and not chooser._library_search_overlay and bar._home_controls or nil
    end,
    -- Folders above Home show Home's footer, whose Up replaces the "../" row.
    browser_footer = BottomPanel ~= nil,
}

-- The stock reader menu under the Status Bar. The Fern panel
-- (2-kobo-menu-panel.lua) opens instead whenever it can; this menu remains its
-- fallback, the menu-search tree, and the reader menu without the panel patch.
-- Retain the native [1] TouchMenu for remembered tabs, lookup and close handling.
-- The Status Bar gets first refusal of gestures before the outside-close listener.
local ReaderMenu = require("apps/reader/modules/readermenu")
local show_menu = ReaderMenu.onShowMenu
function ReaderMenu:onShowMenu(tab_index, do_not_show)
    if not Device:isTouchDevice() then return show_menu(self, tab_index, do_not_show) end
    self.ui.keyselection:stopHighlightIndicator(true)
    if self.tab_item_table == nil then self:setUpdateItemTable() end

    local reader = self.ui
    local container = WidgetContainer:new{covers_header = true, dimen = Screen:getSize()}
    local function goHome(search)
        readerGoHome(reader, search, function() self:onTapCloseMenu() end)
    end
    local status = StatusBar:new{
        width = container.dimen.w, host = reader, show_parent = container,
        popups = StatusPopups, reader = true,
        back = function() goHome(false) end,
        search = function() goHome(true) end,
    }
    local touch_menu = require("ui/widget/touchmenu"):new{
        width = container.dimen.w,
        height = container.dimen.h - status:getSize().h,
        last_index = tab_index or self.last_tab_index,
        tab_item_table = self.tab_item_table,
        show_parent = container,
        not_shown = do_not_show,
    }
    -- The bar owns time and battery. Retain the stock footer's Up and page controls.
    table.remove(touch_menu.device_info, 1)
    touch_menu.device_info:resetLayout()
    touch_menu.close_callback = function() self:onCloseReaderMenu() end
    touch_menu.touch_menu_callback = function() reader:handleEvent(Event:new("CloseConfigMenu")) end
    container[1], container[2] = touch_menu, status
    function container:paintTo(bb, x, y)
        status:paintTo(bb, x, y)
        touch_menu:paintTo(bb, x, y + status:getSize().h)
    end
    function container:propagateEvent(event)
        return status:handleEvent(event) or touch_menu:handleEvent(event)
    end
    function container:onShow()
        UIManager:setDirty(self, "ui", status.dimen)
    end
    self.menu_container = container
    if not do_not_show then UIManager:show(container) end
    return true
end
