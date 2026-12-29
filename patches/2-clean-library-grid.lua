-- Clean image tiles in the file browser. History and collection views keep their own style.
local userpatch = require("userpatch")
local FileChooser = require("ui/widget/filechooser")
local Button = require("ui/widget/button")
local Device = require("device")
local Screen = Device.screen
local Blitbuffer = require("ffi/blitbuffer")
local _ = require("gettext")
local T = require("ffi/util").template

local default_gap = 8
local default_side_margin = 16
local default_crop_tolerance = 12
local home_cover_scale = 0.96
local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local BackgroundColors, SearchRefresh
if Device.model == "Kobo_monza" then
    local ok, module = pcall(dofile, patch_dir .. "FernHomeColors.lua")
    if ok then BackgroundColors = module end
    if rawget(Screen, "update_data") then
        ok, module = pcall(dofile, patch_dir .. "FernHomeSearchRefresh.lua")
        if ok then SearchRefresh = module end
    end
end
local has_binding, Hardcover = pcall(dofile, patch_dir .. "FernHardcover.lua")
if not has_binding or type(Hardcover) ~= "table" or not (Hardcover.depth and Hardcover.front
        and Hardcover.back and Hardcover.ledge) then Hardcover = nil end

-- A read that never writes: readSetting(key, default) would save the default, which
-- froze the built-in defaults and the portrait values into the landscape keys.
-- Only the menu's own pickers save these settings.
local function gridSetting(key, default)
    local value = G_reader_settings:readSetting(key)
    if value == nil then
        return default
    end
    return value
end

local function gridPanelPage(Kobo, layouts, switches)
    local kit = Kobo.kit
    local u, rect, fillRound, outline = kit.u, kit.rect, kit.fillRound, kit.outline
    local InputContainer = require("ui/widget/container/inputcontainer")
    local floor, max, min = math.floor, math.max, math.min
    local landscape = Screen:getWidth() > Screen:getHeight()
    local Orientation = InputContainer:extend{} -- Portrait or Landscape, whose values the page shows

    function Orientation:init()
        kit.rowGestures(self)
        self.signature = landscape and "landscape" or "portrait"
        local p = kit.palette()
        self.labels = {}
        for i, label in ipairs{ _("Portrait"), _("Landscape") } do
            self.labels[i] = kit.TextWidget:new{
                text = label, face = kit.face(u(15)), fgcolor = p.ink,
                bold = (i == 2) == landscape and kit.MEDIUM or nil,
                max_width = floor(self.width / 2) - u(14),
            }
        end
    end

    function Orientation:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        self._painted = true
        local p = kit.palette()
        local half, control_h = floor(self.width / 2), u(44)
        local inset, border = u(3), max(1, u(1))
        for i, label in ipairs(self.labels) do
            local left = x + (i - 1) * half + inset
            local width, height = half - 2 * inset, control_h - 2 * inset
            local active = (i == 2) == landscape
            fillRound(bb, left, y + inset, width, height, active and p.rail_active or p.paper, u(5))
            outline(bb, left, y + inset, width, height, border, active and p.mark or p.rail_line, u(5))
            local size = label:getSize()
            label:paintTo(bb, left + floor((width - size.w) / 2), y + floor((control_h - size.h) / 2))
        end
    end

    function Orientation:pressTarget(pos)
        local x, y = pos.x - self.dimen.x, pos.y - self.dimen.y
        if x < 0 or x >= self.width or y < 0 or y >= u(44) then return end
        local half, inset = floor(self.width / 2), u(3)
        local index = x < half and 1 or 2
        return self.labels[index], rect(self.dimen.x + (index - 1) * half + inset,
            self.dimen.y + inset, half - 2 * inset, u(44) - 2 * inset)
    end

    function Orientation:onTapSelect(_, ges)
        if not self._painted or not ges or not ges.pos then return true end
        local target = self:pressTarget(ges.pos)
        if target then
            local chosen = target == self.labels[2]
            if landscape ~= chosen then
                landscape = chosen
                self.panel.refresh_row = nil
                self.panel:configChanged()
            end
        end
        return true
    end

    function Orientation:free()
        for _, label in ipairs(self.labels) do label:free() end
    end

    local function page()
        local entries = { kobo_title = _("Cover grid layout"), refresh_func = page }
        entries[1] = {
            kobo_widget = function(panel, width)
                return Orientation:new{ panel = panel, width = width, height = u(44) }
            end,
            ignored_by_menu_search = true,
        }
        for _, option in ipairs(layouts[landscape and 2 or 1]) do
            local row = { text = option.label, kobo_icon = option.icon, keep_menu_open = true,
                callback = option.open }
            row.kobo_widget = function(panel, width)
                row.kobo_stepper = {
                    value = function() return option.value() .. option.unit end,
                    widest = option.maximum .. option.unit,
                    step = function(direction)
                        local value = option.value()
                        local step = direction == "-" and -option.step or option.step
                        local next_value = max(option.minimum, min(option.maximum, value + step))
                        if next_value ~= value then
                            option.apply(next_value, panel)
                        else
                            panel.refresh_row = nil
                            option.unchanged(panel)
                        end
                    end,
                }
                return Kobo.Row:new{ panel = panel, item = row, width = width, height = panel.row_h }
            end
            entries[#entries + 1] = row
        end
        for _, switch in ipairs(switches) do entries[#entries + 1] = switch end
        return entries
    end
    return page()
end

-- Loading stock's Sleep screen, as Home does next, saves "Leave screen as-is" with a message on a new
-- install. Fern starts with the book cover, so that is saved first. 2-fern-system-notices.lua does the
-- same, because either patch can be deleted. Only a missing choice is set: this is on the sleep path.
if Device:isKobo() and G_reader_settings:hasNot("screensaver_type") then
    G_reader_settings:saveSetting("screensaver_type", "cover")
    if G_reader_settings:hasNot("screensaver_show_message") then
        G_reader_settings:makeFalse("screensaver_show_message")
    end
end

-- Every way out of the Sleep screen ends in cleanup, before Home is drawn again. With the page left as
-- it is and an unlock gesture, no event tells it (stock, screensaverlockwidget.lua).
local after_sleep -- set while Home waits for a redraw
local SleepScreen = require("ui/screensaver")
local cleanup = SleepScreen.cleanup
function SleepScreen:cleanup(...)
    cleanup(self, ...)
    if after_sleep then after_sleep() end
end

local function gridMenu(ui, bookinfo)
    local UIManager = require("ui/uimanager")
    local function shownOrientation()
        return Screen:getWidth() > Screen:getHeight() and "landscape" or "portrait"
    end
    local function visibleHome()
        local home = ui.file_chooser and ui.file_chooser._storyteller_home
        return home and home.visible() and home or nil
    end

    -- Behind the open panel, Home redraws once per pause in the taps on Columns and Rows, with the
    -- last values. Closing the panel, leaving About Fern and waking up end the wait early.
    local waiting_panel
    local afterPause
    local function endWait(leaving)
        UIManager:unschedule(afterPause)
        if waiting_panel then waiting_panel.end_wait = nil end
        waiting_panel, after_sleep = nil, nil
        if leaving or ui.tearing_down or not visibleHome() then return end
        local chooser, orientation = ui.file_chooser, shownOrientation()
        -- Another redraw may have shown these values already (a rotation, a new cover).
        if chooser.nb_cols ~= chooser["nb_cols_" .. orientation]
                or chooser.nb_rows ~= chooser["nb_rows_" .. orientation] then
            chooser:updateItems()
        end
    end
    function afterPause()
        -- Not under the Sleep screen or About Fern: waking up and leaving About Fern draw it.
        if Device.screen_saver_mode or waiting_panel and waiting_panel.item_table.kobo_about then return end
        endWait()
    end
    -- Every tap on Columns or Rows starts a running wait again. Only one that changes Home starts one.
    local function waitForPause(panel, changes_home)
        local home = visibleHome()
        if not home or not (changes_home or waiting_panel) then return end
        UIManager:unschedule(afterPause)
        waiting_panel, panel.end_wait, after_sleep = panel, endWait, afterPause
        UIManager:scheduleIn(home.Search.APPLY_DELAY, afterPause)
    end

    local function setting(orientation, waits, label, stock_label, icon, step, unit, minimum, maximum, default, value, save)
        local function title() return T(stock_label, value()) end
        local function apply(next_value, panel)
            save(next_value, panel)
            local open = panel and not panel.closed
            local shown = orientation == shownOrientation()
            if not (open and visibleHome()) or shown and not waits then
                if open then panel.refresh_row = nil end -- Home and the panel both change
                ui.file_chooser:updateItems()
            elseif waits then
                waitForPause(panel, shown)
            end
            if open then panel:configChanged() end
        end
        local function open(panel)
            local SpinWidget = require("ui/widget/spinwidget")
            UIManager:show(SpinWidget:new{
                title_text = title(), value = value(), value_min = minimum, value_max = maximum,
                default_value = default, precision = "%d",
                callback = function(picker) apply(picker.value, panel) end,
            })
        end
        return {
            label = label, icon = icon, step = step, unit = unit, minimum = minimum, maximum = maximum,
            value = value, apply = apply, open = open,
            unchanged = function(panel) if waits then waitForPause(panel) end end, -- a tap at the limit
            native = { text_func = function() return title() .. "  ›" end, callback = function() open() end },
        }
    end
    local function layout(orientation, columns, rows)
        local function dimensions(axis, label, stock_label, icon, default)
            local key = "nb_" .. axis .. "_" .. orientation
            return setting(orientation, true, label, stock_label, icon, 1, "", 2, 8, default,
                function() return ui.file_chooser[key] or default end,
                function(value)
                    bookinfo:saveSetting(key, value)
                    ui.file_chooser[key], FileChooser[key] = value, value
                end)
        end
        local function appearance(key, label, stock_label, icon, step, unit, default, maximum)
            local landscape_name = key .. "_landscape"
            local name = orientation == "landscape" and landscape_name or key
            return setting(orientation, false, label, stock_label, icon, step, unit, 0, maximum, default,
                function() return gridSetting(name, gridSetting(key, default)) end,
                function(value, panel)
                    -- Preserve the old value in the other orientation if it still inherits this one.
                    if panel and name == key and gridSetting(landscape_name) == nil then
                        local previous = gridSetting(key, default)
                        if value ~= previous then G_reader_settings:saveSetting(landscape_name, previous) end
                    end
                    G_reader_settings:saveSetting(name, value)
                end)
        end
        return {
            dimensions("cols", _("Columns"), _("Books per row (%1)"), "columns", columns),
            dimensions("rows", _("Rows"), _("Rows per page (%1)"), "pages", rows),
            appearance("library_grid_gap", _("Cover spacing"), _("Cover spacing (%1)"), "spacing", 2, "", default_gap, 24),
            appearance("library_grid_side_margin", _("Side margins"), _("Side margins (%1)"), "margin", 2, "", default_side_margin, 48),
            appearance("library_grid_crop_tolerance", _("Crop tolerance"), _("Cover crop tolerance (%1%)"), "book", 1, "%", default_crop_tolerance, 30),
        }
    end
    local function toggle(label, icon, key, redraw)
        return {
            text = label, kobo_icon = icon,
            checked_func = function() return G_reader_settings:nilOrTrue(key) end,
            callback = function()
                G_reader_settings:flipNilOrTrue(key)
                if redraw then ui.file_chooser:updateItems() end
            end,
        }
    end
    local layouts = { layout("portrait", 4, 3), layout("landscape", 5, 2) }
    local swipe = toggle(_("Swipe vertically to turn pages"), "tap", "library_grid_vertical_swipe", false)
    local current = toggle(_("Show current book"), "book", "library_show_current_book", true)
    local hardcover = Hardcover and toggle(_("Hardcover"), "book", "library_hardcover", true)
    local function stockRows(layout_rows)
        local rows = {}
        for _, option in ipairs(layout_rows) do rows[#rows + 1] = option.native end
        return rows
    end

    return {
        text = _("Cover grid layout"),
        kobo_panel_sub_item_table_func = function(Kobo)
            local switches = { current }
            if hardcover then switches[#switches + 1] = hardcover end
            switches[#switches + 1] = swipe
            return gridPanelPage(Kobo, layouts, switches)
        end,
        sub_item_table = {
            { text = _("Portrait"), sub_item_table = stockRows(layouts[1]) },
            { text = _("Landscape"), sub_item_table = stockRows(layouts[2]) },
            swipe, current, hardcover or nil,
        },
    }
end

local function orientedGridSetting(key, default)
    local saved = gridSetting(key, default)
    if Screen:getWidth() > Screen:getHeight() then
        return gridSetting(key .. "_landscape", saved)
    end
    return saved
end

local function fitCover(cover, width, height, depth_x, depth_y, cover_scale)
    local size = cover:getSize()
    local scale = math.max(width / size.w, height / size.h)
    local scaled_width = math.max(width, math.floor(size.w * scale + 0.5))
    local scaled_height = math.max(height, math.floor(size.h * scale + 0.5))
    -- Test the final pixel dimensions so the crop stays within the limit after rounding.
    local tolerance = tonumber(orientedGridSetting("library_grid_crop_tolerance", default_crop_tolerance))
        or default_crop_tolerance
    local retained = 1 - math.max(0, math.min(30, tolerance)) / 100
    if width / scaled_width < retained or height / scaled_height < retained then
        if not depth_x and cover_scale == 1 then return size end
        -- Keep unusually wide or tall covers proportional, with space for the binding.
        scale = math.min(cover_scale - (depth_x or 0) / size.w, cover_scale - (depth_y or 0) / size.h)
        width, height = math.max(1, math.floor(size.w * scale)), math.max(1, math.floor(size.h * scale))
        scaled_width, scaled_height = width, height
    end
    if scaled_width ~= size.w or scaled_height ~= size.h then
        local RenderImage = require("ui/renderimage")
        cover._bb = RenderImage:scaleBlitBuffer(cover._bb, scaled_width, scaled_height, cover._bb_disposable)
        cover._bb_disposable = true
    end
    cover.width, cover.height = width, height
    cover._offset_x = math.floor((scaled_width - width) / 2)
    cover._offset_y = math.floor((scaled_height - height) / 2)
    return cover:getSize()
end

local background_setting = "library_home_background"
local default_shelf_material = "shelf-wood"
local shelf_angles = { flatter = 25, current = 32, deeper = 39 }
local shelf_face, shelf_shadow, shelf_slope = 20, 11, 13
local wood_setting, grain_setting, angle_setting =
    "library_shelf_wood_color", "library_shelf_grain", "library_shelf_angle"
local default_wood = "walnut"
local background_dir = require("datastorage"):getDataDir() .. "/assets/home-backgrounds/"
local logger = require("logger")
local catalog_ok, background_catalog = pcall(dofile, background_dir .. "catalog.lua")
if not catalog_ok then background_catalog = {} end

local function shelfAsset(key)
    if type(key) ~= "string" then return end
    local panel = key:gsub("%-roomy$", "")
    local ledge = panel:gsub("%-grain$", ""):gsub("%-white$", "")
    if ledge == "shelf-mono" or ledge == "shelf-wood" then return panel, ledge end
end

-- Read earlier combined choices without rewriting them. A background change
-- remembers both parts before replacing the old preset.
local function shelves()
    local key = gridSetting(background_setting, default_shelf_material)
    local _, previous_material = shelfAsset(key)
    local _, saved_material = shelfAsset(gridSetting("library_shelf_style", nil))
    return gridSetting("library_show_shelves", previous_material ~= nil),
        saved_material or previous_material or default_shelf_material
end

-- Tint only the ledge. The background keeps its own picture.
local function shelfTheme(ledge)
    local ok, theme = pcall(function()
        return package.loaded.kobo_theme or dofile(patch_dir .. "KoboTheme.lua")
    end)
    if not ok or not theme or not theme.get("shelves") then return ledge end
    local tokens = theme.resolved()
    local base = tokens.wood and "shelf-wood" or "shelf-mono"
    local tone = not tokens.wood and tokens.shelf or nil
    if tone and not (Screen.isColorEnabled and Screen:isColorEnabled()) then
        local gray = theme.luma(tone)
        tone = { gray, gray, gray }
    end
    return base, tone
end

local function refreshGrid(ui)
    ui.file_chooser:updateItems()
    require("ui/uimanager"):setDirty(ui, "full")
end

local function shelfControls(ui, items)
    items.library_show_shelves = {
        text = _("Show shelves"),
        checked_func = function() return (shelves()) end,
        callback = function()
            G_reader_settings:saveSetting("library_show_shelves", not shelves())
            refreshGrid(ui)
        end,
    }
    local labels = {}
    local function style(key, label)
        labels[key] = label
        return {
            text = label, radio = true,
            checked_func = function() local _, current = shelves(); return key == current end,
            callback = function()
                G_reader_settings:saveSetting("library_shelf_style", key)
                refreshGrid(ui)
            end,
        }
    end
    local function picker(text, icon, key, default, enabled, choices)
        local entries, names = {}, {}
        local function current()
            local value = gridSetting(key, default)
            return names[value] and value or default
        end
        for i, choice in ipairs(choices) do
            local value, label = choice[1], choice[2]
            names[value] = label
            entries[i] = {
                text = label, radio = true,
                checked_func = function() return current() == value end,
                callback = function()
                    G_reader_settings:saveSetting(key, value)
                    refreshGrid(ui)
                end,
            }
        end
        return {
            text = text, kobo_icon = icon, enabled_func = enabled,
            mandatory_func = function() return names[current()] end,
            sub_item_table = entries,
        }
    end
    local function wood()
        local enabled, material = shelves()
        if not enabled then return false end
        local effective = shelfTheme(material)
        return effective == "shelf-wood"
    end
    local function angled()
        return shelves() and Hardcover and G_reader_settings:nilOrTrue("library_hardcover")
    end
    items.library_shelf_style = {
        text = _("Shelf style"),
        enabled_func = function() return (shelves()) end,
        mandatory_func = function() local _, current = shelves(); return labels[current] end,
        sub_item_table = {
            style("shelf-wood", _("Wood")), style("shelf-mono", _("Grayscale")),
            picker(_("Wood color"), "palette", wood_setting, default_wood, wood, {
                { "honey", _("Honey oak") }, { "ash", _("Pale ash") },
                { "oak", _("Muted oak") }, { "walnut", _("Soft walnut") },
            }),
            picker(_("Grain visibility"), "layers", grain_setting, "clear", wood, {
                { "faint", _("Faint") }, { "light", _("Light") }, { "clear", _("Clear") },
            }),
            picker(_("Shelf angle"), "book", angle_setting, "deeper", angled, {
                { "flatter", _("Flatter") }, { "current", _("Current") }, { "deeper", _("Deeper") },
            }),
        },
    }
end

local function homeBackgroundMenu(ui)
    local translate = _
    local labels = {}
    local function selected()
        local saved = gridSetting(background_setting, default_shelf_material)
        return shelfAsset(saved) or saved
    end
    local function choice(key, label)
        labels[key] = translate(label)
        return {
            text = labels[key],
            radio = true,
            checked_func = function() return selected() == key end,
            callback = function()
                local enabled, style = shelves()
                if gridSetting("library_show_shelves", nil) == nil then
                    G_reader_settings:saveSetting("library_show_shelves", enabled)
                end
                if not shelfAsset(gridSetting("library_shelf_style", nil)) then
                    G_reader_settings:saveSetting("library_shelf_style", style)
                end
                G_reader_settings:saveSetting(background_setting, key)
                refreshGrid(ui)
            end,
        }
    end

    local entries = { choice("off", "Off") }
    local lfs = require("libs/libkoreader-lfs")
    local function installed(key)
        return lfs.attributes(background_dir .. key .. ".jpg", "mode") == "file"
    end
    for _, group in ipairs(background_catalog) do
        local styles = {}
        for _, definition in ipairs(group[2]) do
            local options = {}
            for number, label in ipairs(definition[3]) do
                local key = definition[1] .. "-" .. number
                if installed(key) then
                    options[#options + 1] = choice(key, label)
                end
            end
            if #options > 0 then
                styles[#styles + 1] = {text = translate(definition[2]), sub_item_table = options}
            end
        end
        if #styles > 0 then
            entries[#entries + 1] = {text = translate(group[1]), sub_item_table = styles}
        end
    end
    local surfaces = {}
    for _, surface in ipairs{
        { "shelf-wood", "Wood" }, { "shelf-wood-grain", "Wood grain" },
        { "shelf-mono", "Grayscale" }, { "shelf-mono-grain", "Grayscale grain" },
        { "shelf-wood-white", "White" },
    } do
        if installed(surface[1]) then surfaces[#surfaces + 1] = choice(surface[1], surface[2]) end
    end
    if #surfaces > 0 then
        entries[#entries + 1] = { text = _("Solid colors & grain"), sub_item_table = surfaces }
    end
    return {
        text = _("Home background"),
        mandatory_func = function() return labels[selected()] end,
        sub_item_table = entries,
    }
end

local function clearBackground(chooser)
    local layer = chooser._library_background
    if not layer then return end
    if layer.color_ledges then BackgroundColors.clear(layer) end
    if layer.image then layer.image:free() end
    if layer.boards then
        for _, board in ipairs(layer.boards) do board.image:free() end
    elseif layer.ledge then
        layer.ledge:free()
    end
    chooser._library_background = nil
end

local function copyBackground(layer, bb, x, y, width, height)
    if not layer.x or not layer.image then return end
    local left, top = x - layer.x, y - layer.y
    if left < 0 or top < 0 or left + width > layer.w or top + height > layer.h then return end
    bb:blitFrom(layer.image, x, y, left, top, width, height)
    return true
end

-- Menu infers every row's column count from the first row. Translate
-- its one-column focus coordinates only while it updates the page.
local moveFocusTo = FileChooser.moveFocusTo
if moveFocusTo then
    function FileChooser:moveFocusTo(x, y, ...)
        if self._fern_focus_current and y > 1 then
            x, y = (y - 2) % self.nb_cols + 1, math.floor((y - 2) / self.nb_cols) + 2
        end
        return moveFocusTo(self, x, y, ...)
    end
end

-- Reuse the footer's otherwise empty left slot when "Show parent folder" is off.
-- FolderUp respects the locked Home folder and focuses the child on return.
local original_page_info = FileChooser.updatePageInfo
function FileChooser:updatePageInfo(...)
    original_page_info(self, ...)
    self._fern_focus_current = nil
    if self.name ~= "filemanager" or self.onReturn or not self.return_button then return end
    local can_ascend = G_reader_settings:isFalse("show_parent_folder") and self.path ~= "/"
        and not (G_reader_settings:isTrue("lock_home_folder") and self.path == G_reader_settings:readSetting("home_dir"))
    if can_ascend and not self._library_up then
        self._library_up = Button:new{
            icon = "chevron.up",
            bordersize = 0,
            show_parent = self.show_parent,
            callback = function() self:onFolderUp() end,
        }
    end
    local button = can_ascend and self._library_up or self.page_return_arrow
    if button ~= self.return_button[2] then
        self.return_button[2] = button
        self.return_button:resetLayout()
    end
end

local function isLibraryGrid(menu)
    return menu.name == "filemanager" and menu.display_mode_type == "mosaic" and menu._do_cover_images
end

local function isHomeGrid(chooser)
    if not isLibraryGrid(chooser) or not chooser.path then return false end
    local home = require("apps/filemanager/filemanagerutil").getHomeFolder()
    return chooser.path:gsub("/+$", "") == home:gsub("/+$", "")
end

local loaded, FernCurrentBook = pcall(dofile, patch_dir .. "FernCurrentBook.lua")
if not loaded or type(FernCurrentBook) ~= "table" or type(FernCurrentBook.paint) ~= "function" then
    FernCurrentBook = nil
end

local function currentIndex(chooser)
    if not FernCurrentBook or not isHomeGrid(chooser) or chooser.ui and chooser.ui.selected_files
            or not G_reader_settings:nilOrTrue("library_show_current_book") then return end
    local home = chooser._storyteller_home
    if home and (home.search_open or home.search or (home.query or "") ~= "") then return end
    local path = G_reader_settings:readSetting("lastfile")
    if type(path) ~= "string" or path == "" then return end
    for i, entry in ipairs(chooser.item_table) do
        if entry.path == path and entry.is_file and (not entry.storyteller_book or entry.storyteller_local)
                and require("libs/libkoreader-lfs").attributes(path, "mode") == "file" then
            return i
        end
    end
end

-- CoverBrowser saves a position in a rectangular grid. Keep it before
-- switchItemTable limits it to the book count (page two can start at slot
-- 13 with only ten books). An explicit focus still takes precedence.
local switchItemTable = FileChooser.switchItemTable
if FernCurrentBook and switchItemTable then
    function FileChooser:switchItemTable(title, items, number, ...)
        if items and number and number > 0 then self._fern_saved_slot = number end
        local result = switchItemTable(self, title, items, number, ...)
        self._fern_saved_slot = nil
        return result
    end
end

local function currentPage(chooser, page)
    local current = currentIndex(chooser)
    -- Leave stock paging alone unless the current book was or is shown.
    if not current and not chooser._fern_current_index then return end
    chooser._fern_current_index = current
    local cols, capacity = chooser.nb_cols, chooser.perpage
    local count = #chooser.item_table
    if current then
        count = count + cols - 1
        local focus = chooser.itemnumber
        if focus and focus > 0 then
            local slot = focus == current and 1 or focus + cols - (focus > current and 1 or 0)
            page = math.ceil(slot / capacity)
        elseif chooser._fern_saved_slot then
            page = math.ceil(chooser._fern_saved_slot / capacity)
        end
    end
    chooser.page_num = math.ceil(count / capacity)
    chooser.page = math.min(page, math.max(1, chooser.page_num))
    chooser._fern_current_entry = current and chooser.page == 1 and chooser.item_table[current] or nil
    return current
end

local function visibleWindow(skip)
    for window in require("ui/uimanager"):topdown_widgets_iter() do
        if not window.invisible and not window.toast and not (skip and skip(window)) then return window end
    end
end

-- ── Memory cleanup ─────────────────────────────────────────────────────
-- Cover browser collects all garbage 0.2 s after every fifth page it builds.
-- A Home page takes longer than that to build, so the cleanup ran before its
-- paint and held the page back. On Home it is due just as often, but waits
-- until the page is painted and nothing was touched for a second. The tenth
-- page doesn't wait for that second. Any paint of Home sets the timer again,
-- so a cleanup that found a window over Home or narration playing isn't lost.
local collector = { DUE = 5, LATEST = 10, IDLE = 1, builds = 0, touched = 0 }

function collector.install(UIManager)
    local update = require("covermenu").updateItems
    local _, index = userpatch.getUpValue(update, "nb_drawings_since_last_collectgarbage")
    if not debug.getupvalue(update, index) then return end -- KOReader changed: leave its cleanup alone
    local time = require("ui/time")

    local function narrating(player)
        for _, name in ipairs{ "media_sync", "media_engine", "sync_controller" } do
            if player and player[name] and player[name]:isPlaying() then return true end
        end
        return player and player.isNarrationStartPending and player:isNarrationStartPending(true)
    end
    local function idleHome()
        local window = collector.chooser and collector.chooser.ui
        -- Audiobook Read-Along's docked player covers only a strip of Home.
        local function docked(other) return other._plugin_chrome and other._minimized end
        return window and not Device.screen_saver_mode and visibleWindow(docked) == window
            and not narrating(window.audiobook)
    end
    -- Prepare at most one missing cover per callback. Give input a turn
    -- between books and abandon the rest on a touch, close or page change.
    local function prepare()
        local slot = collector.slot
        if not slot or not idleHome() then return end
        local ok, more = pcall(collector.prepare, collector.chooser, slot)
        if ok and more and slot < collector.chooser.perpage then
            collector.slot = slot + 1
            UIManager:scheduleIn(0.05, prepare)
        end
    end
    local function cancel()
        if collector.slot then UIManager:unschedule(prepare) end
        collector.slot, collector.missing = nil, nil
    end
    local function run()
        if not idleHome() then return end
        local wait = collector.IDLE - time.to_s(time.now() - collector.touched)
        if wait > 0 and collector.builds < collector.LATEST then return UIManager:scheduleIn(wait, run) end
        collector.builds = 0
        collectgarbage()
        collectgarbage()
    end
    function collector.stop()
        cancel()
        UIManager:unschedule(run)
        collector.chooser = nil
    end
    function collector.built(chooser)
        collector.stop() -- it would run before this page's paint
        collector.chooser, collector.builds = chooser, collector.builds + 1
        debug.setupvalue(update, index, 0) -- stock's own count never gets to five on Home
    end
    function collector.painted(chooser)
        if chooser ~= collector.chooser or Device.screen_saver_mode then return end
        if collector.missing and not collector.slot then
            collector.slot = 1
            UIManager:scheduleIn(collector.IDLE, prepare)
        end
        if collector.builds < collector.DUE then return end
        UIManager:unschedule(run)
        UIManager:scheduleIn(collector.builds < collector.LATEST and collector.IDLE or 0, run)
    end
    UIManager.event_hook:register("InputEvent", function()
        cancel()
        collector.touched = time.now()
    end)

    local FileManager = require("apps/filemanager/filemanager")
    local onSuspend = FileManager.onSuspend
    function FileManager:onSuspend(...)
        cancel()
        UIManager:unschedule(run)
        if onSuspend then return onSuspend(self, ...) end
    end
end

local function setupStorytellerHome(BookInfoManager, CoverBrowser)
    local patches = require("datastorage"):getDataDir() .. "/patches"
    local root = patches .. "/storyteller-home"
    local load = loadfile(root .. "/StorytellerHome.lua")
    if not load then return end
    local ok, Home, Tile, BookActions = pcall(function()
        local actions_path = root .. "/StorytellerBookActions.lua"
        local _, _, actions_errno = require("libs/libkoreader-lfs").attributes(actions_path, "mode")
        if actions_errno == 2 then -- ENOENT
            actions_path = patches .. "/STHOME/BOOKACT.LUA"
        end
        return load(root), dofile(root .. "/StorytellerHomeTile.lua"),
            assert(loadfile(actions_path))(root)
    end)
    if not ok then
        logger.warn("Storyteller Home: could not load the library integration")
        return
    end

    local FileManager = require("apps/filemanager/filemanager")
    local PluginLoader = require("pluginloader")
    local UIManager = require("ui/uimanager")
    local refreshPath = FileChooser.refreshPath
    function FileChooser:refreshPath(...)
        local controller = self._storyteller_home
        local active = isHomeGrid(self)
        if active and not controller then
            local chooser = self
            controller = Home.new(self, function()
                return chooser._storyteller_home ~= nil and isHomeGrid(chooser)
                    and chooser.ui.file_chooser == chooser
                    and UIManager:isWidgetShown(chooser.ui)
            end, function()
                local audio = PluginLoader:getPluginInstance("audiobook")
                if audio and audio._playAudioFile then return audio end
            end)
            self._storyteller_home = controller
            controller.search_refresh = SearchRefresh
            local search = self.ui._home_search_handoff
            if search then
                controller.query, controller.search_open = search.query, search.open
                controller.show_search_keyboard = search.keyboard
                controller.folder_books = search.folder_books
            end
        elseif not active and controller then
            BookActions.close(controller)
            controller:dispose()
            if Tile.release then Tile.release() end
            if collector.stop then collector.stop() end
            self._storyteller_home, controller = nil, nil
        end
        if controller then controller:useCurrentAccount() end
        self._storyteller_building_items = controller
        local result = refreshPath(self, ...)
        self._storyteller_building_items = nil
        if controller and not controller.rebuilding then
            UIManager:nextTick(function()
                if controller.visible() then controller:refresh(false) end
            end)
        end
        return result
    end

    if CoverBrowser and CoverBrowser.refreshFileManagerInstance then
        local refreshInstance = CoverBrowser.refreshFileManagerInstance
        function CoverBrowser:refreshFileManagerInstance(...)
            local chooser = self.ui.file_chooser
            -- The native display-mode change reuses the old item table.
            if chooser and isHomeGrid(chooser) ~= (chooser._storyteller_home ~= nil) then
                chooser:_recalculateDimen()
                return chooser:refreshPath()
            end
            return refreshInstance(self, ...)
        end
    end

    local genItems = FileChooser.genItemTableFromPath
    function FileChooser:genItemTableFromPath(...)
        local items = genItems(self, ...)
        local controller = self._storyteller_building_items
        if controller then return controller:items(items, BookInfoManager) end
        return items
    end

    local selectItem, holdItem = FileChooser.onMenuSelect, FileChooser.onMenuHold
    function FileChooser:onMenuSelect(entry, ...)
        local controller = self._storyteller_home
        if controller and BookActions.tap(self, entry, controller) then return true end
        return selectItem(self, entry, ...)
    end
    function FileChooser:onMenuHold(entry, ...)
        local controller = self._storyteller_home
        if controller then
            if self.ui.selected_files then return true end
            if BookActions.open(self, entry, controller) then return true end
        end
        return holdItem(self, entry, ...)
    end

    local selectAll = FileChooser.selectAllFilesInFolder
    function FileChooser:selectAllFilesInFolder(do_select)
        if not self._storyteller_home then return selectAll(self, do_select) end
        local selected = self.ui.selected_files
        if do_select and selected then
            for _, entry in ipairs(genItems(self, self.path)) do
                local path = BookActions.localPath(entry)
                local folder = path and path:match("^(.*)/[^/]+$")
                if folder and folder:gsub("/+$", "") == self.path:gsub("/+$", "") then
                    selected[path] = true
                end
            end
        end
        for _, entry in ipairs(self.item_table) do
            local path = BookActions.localPath(entry)
            entry.dim = path and selected and selected[path] or nil
        end
        self:updateItems(1, true)
    end

    local toggleSelect = FileManager.onToggleSelectMode
    function FileManager:onToggleSelectMode(...)
        local entering = not self.selected_files
        local result = toggleSelect(self, ...)
        local chooser = self.file_chooser
        if entering and chooser and chooser._storyteller_home then chooser:updateItems(1, true) end
        return result
    end

    local function disposeChooser(manager)
        -- Home sheets go with the FileManager even when Home's controller is gone.
        local sheets = package.loaded.kobo_home_sheets
        if sheets and sheets.closeAll then sheets.closeAll(manager) end
        local chooser = manager.file_chooser
        if chooser and chooser._storyteller_home then
            local controller = chooser._storyteller_home
            BookActions.close(controller)
            controller:dispose()
            if Tile.release then Tile.release() end
            if collector.stop then collector.stop() end
            collector.builds = 0 -- stock cleans up after a close; a rotation starts the count again
            chooser._storyteller_home = nil
        end
    end

    if SearchRefresh then
        local suspend = FileManager.onSuspend
        function FileManager:onSuspend(...)
            SearchRefresh.cancel(self.file_chooser)
            if suspend then return suspend(self, ...) end
        end
    end
    local closeWidget, setupLayout = FileManager.onCloseWidget, FileManager.setupLayout
    function FileManager:onCloseWidget(...)
        disposeChooser(self)
        -- Opening a book closes Home: its catalog request and retry end here (R80).
        if Home.stopCatalog then Home.stopCatalog() end
        return closeWidget(self, ...)
    end
    function FileManager:setupLayout(...)
        local controller = self.file_chooser and self.file_chooser._storyteller_home
        if controller then self._home_search_handoff = controller:searchSnapshot() end
        disposeChooser(self)
        local result = setupLayout(self, ...)
        self._home_search_handoff = nil
        return result
    end

    local function homeCovers(window)
        local chooser = window.file_chooser
        if chooser and chooser.ui == window and isHomeGrid(chooser) then
            return chooser
        end
    end

    -- Keep the cleanup pending through nested dialogs and close-and-replace actions.
    local pending = setmetatable({}, { __mode = "k" })
    local closeWindow = UIManager.close
    function UIManager:close(widget, ...)
        local home, chooser
        local bounds = widget and widget.dimen
        if widget and not widget.invisible and not widget.toast then
            local found
            for window in self:topdown_widgets_iter() do
                if found and window.covers_fullscreen then
                    chooser = homeCovers(window)
                    if chooser then home = window end
                    break
                end
                found = found or window == widget
            end
        end
        if widget then pending[widget] = nil end
        local result = closeWindow(self, widget, ...)
        if not home or not self:isWidgetShown(home) then return result end

        local cleanup = pending[home]
        if cleanup and cleanup.chooser ~= chooser then cleanup = nil end
        -- The inline Home search keyboard and timed notices keep their native refreshes.
        local title = chooser.title_bar and chooser.title_bar.dimen
        local overlaps_grid = not bounds or not title
            or (bounds.y or 0) + (bounds.h or Screen:getHeight()) > title.h
        if not cleanup and overlaps_grid and widget.name ~= "VirtualKeyboard" and not widget.timeout then
            cleanup = { chooser = chooser }
        end
        pending[home] = cleanup
        if not cleanup or cleanup.queued or visibleWindow() ~= home then return result end

        cleanup.queued = true
        self:setDirty(home, function()
            cleanup.queued = false
            if pending[home] ~= cleanup then return end
            if homeCovers(home) ~= chooser or not self:isWidgetShown(home) then
                pending[home] = nil
            elseif visibleWindow() == home then
                pending[home] = nil
                -- This runs after paint and joins any refresh already queued for this frame.
                return "full"
            end
        end)
        return result
    end

    local quit = UIManager.quit
    function UIManager:quit(...)
        Home.stopWorkers()
        return quit(self, ...)
    end
    return Tile
end

-- A copy of `source` in 32 bpp multiplied by the tone; frees `source`.
local function toned(source, tone)
    if not source or not tone then return source end
    local w, h = source:getWidth(), source:getHeight()
    local image = source
    if source:getType() ~= Blitbuffer.TYPE_BBRGB32 then
        image = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        image:blitFrom(source, 0, 0, 0, 0, w, h)
        source:free()
    end
    image:multiplyRectRGB(0, 0, w, h, Blitbuffer.ColorRGB32(tone[1], tone[2], tone[3], 0xFF))
    return image
end

local function renderBackground(renderer, path, width, height)
    local source = renderer:renderImageFile(path)
    if not source then return end
    local w, h = source:getWidth(), source:getHeight()
    local crop_w = math.max(1, math.min(w, math.floor(h * width / height + 0.5)))
    local crop_h = math.max(1, math.min(h, math.floor(w * height / width + 0.5)))
    if w == width and h == height then return source end
    local x, y = math.floor((w - crop_w) / 2), math.floor((h - crop_h) / 2)
    local ok, result = pcall(function()
        if crop_w == width and crop_h == height then
            local cropped = Blitbuffer.new(width, height, source:getType())
            cropped:blitFrom(source, 0, 0, x, y, width, height)
            return cropped
        end
        return renderer:scaleBlitBuffer(source:viewport(x, y, crop_w, crop_h), width, height, false)
    end)
    source:free()
    if not ok then logger.warn("Home background:", result); return end
    return result
end

-- The status bar paints first. All three parts of Home share one centered
-- crop, even when only one of the bars is being repainted.
local function homeLayer(chooser)
    local key = gridSetting(background_setting, default_shelf_material)
    local enabled, style = shelves()
    local night = Screen.night_mode
    if (not enabled and (night or key == "off")) or not isHomeGrid(chooser) then
        clearBackground(chooser)
        return
    end

    local width, height = chooser.inner_dimen.w, chooser.inner_dimen.h
    if width <= 0 or height <= 0 then return end
    local ledge_height, ledge_inset
    local shelf = shelfAsset(key)
    if night then
        shelf = nil
    elseif key == "off" then
        shelf = "shelf-wood-white"
    elseif type(key) == "string" and key:match("^[mc][1-9]%-[1-4]$") then
        shelf = key
    end
    local shelf_ledge, ledge_tone, wood, grain
    local geometry = chooser._library_shelf_geometry
    if enabled and (chooser._library_shelf_ledge_height or 0) > 0 then
        local material, tint = shelfTheme(style)
        shelf_ledge, ledge_tone = material, tint
        ledge_height = chooser._library_shelf_ledge_height
        local preferred_inset = Screen:scaleBySize(17)
        -- The sloping ends take space out of the back edge. Leave a lip
        -- even beside the last page of the rightmost book.
        local lip = Screen:scaleBySize(3)
        if geometry then lip = lip + math.floor(geometry.scale * shelf_slope + 0.5) end
        local available_inset = math.max(0, chooser._library_grid_left - lip)
        ledge_inset = math.min(preferred_inset, available_inset)
        if shelf_ledge == "shelf-wood" then
            wood = gridSetting(wood_setting, default_wood)
            grain = gridSetting(grain_setting, "clear")
        end
    end

    local use_panel_colors = BackgroundColors ~= nil and BackgroundColors.enabled(Screen, chooser)
    local look = table.concat({ shelf or "", shelf_ledge or "",
        table.concat(ledge_tone or {}, ","), wood or "", grain or "",
        geometry and geometry.top or "", chooser.nb_rows or 1, night and "night" or "day",
        night and Screen.isColorEnabled and Screen:isColorEnabled() and "color" or "" }, "/")
    local layer = chooser._library_background
    if not layer or layer.panel_colors ~= use_panel_colors or layer.key ~= key
            or layer.look ~= look or layer.w ~= width or layer.h ~= height
            or layer.ledge_height ~= ledge_height or layer.ledge_inset ~= ledge_inset then
        clearBackground(chooser)
        layer = { key = key, look = look, w = width, h = height, ledge_height = ledge_height,
            ledge_inset = ledge_inset, copy = copyBackground, panel_colors = use_panel_colors }
        chooser._library_background = layer
        local renderer = require("ui/renderimage")
        if shelf then
            local ok, image = pcall(renderBackground, renderer, background_dir .. shelf .. ".jpg", width, height)
            if ok then layer.image = image else logger.warn("Home background:", image) end
        end
        if ledge_height then
            local ledge_width = width - 2 * ledge_inset
            local theme = package.loaded.kobo_theme
            local draw_material = theme and Hardcover and Hardcover.wood
                and (wood and theme.shelfWood or night and not wood and theme.shelfNightGrayscale)
            if draw_material then
                layer.boards = {}
                local top = geometry and geometry.top
                    or math.floor(ledge_height * (night and 32 / 61 or 0.6) + (night and 0.5 or 0))
                for row = 1, chooser.nb_rows or 1 do
                    local colors = draw_material(wood, row, night)
                    local image = Hardcover.wood(ledge_width, ledge_height, top, colors, grain, row)
                    layer.boards[row] = { image = image, colors = colors }
                end
                layer.ledge = layer.boards[1].image
                layer.night = night
            elseif not night then
                local ledge_ok, ledge = pcall(renderer.renderImageFile, renderer,
                    background_dir .. shelf_ledge .. "-ledge.png", false, ledge_width, ledge_height)
                if ledge_ok then layer.ledge = toned(ledge, ledge_tone) else logger.warn("Home shelf:", ledge) end
            end
        end
        if use_panel_colors then BackgroundColors.prepare(layer) end
    end
    if layer.image or layer.ledge then return layer end
end

local function paintStrip(bb, x, y, w, h, bottom)
    local manager = package.loaded["apps/filemanager/filemanager"]
    local chooser = manager and manager.instance and manager.instance.file_chooser
    local size = chooser and chooser.inner_dimen
    if not size or w ~= size.w or h <= 0 or h > size.h then return false end
    local layer = homeLayer(chooser)
    if not layer or not layer.image then return false end
    bb:blitFrom(layer.image, x, y, 0, bottom and layer.h - h or 0, w, h)
    return true
end
package.loaded.kobo_home_background = { paintStrip = paintStrip }

local function paintLibraryBackground(chooser, bb, x, y)
    local layer = homeLayer(chooser)
    if not layer then return end
    -- An empty, mirrored grid has zero width and starts at the right edge.
    -- Anchor its background to the full-width header in either direction.
    local title = not chooser.no_title and chooser.title_bar and chooser.title_bar.dimen
    local top = title and title.h or 0
    x = title and title.x or x
    local footer = chooser._kobo_bottom_panel
    local bottom = footer and footer.height or chooser.page_info and chooser.page_info:getSize().h or 0
    local width, height = layer.w, layer.h - top - bottom
    if height <= 0 then return end
    layer.x, layer.y = x, y - top
    layer:copy(bb, x, y, width, height)
    if layer.ledge then
        local ledge_inset, ledge_height = layer.ledge_inset, layer.ledge_height
        local last, origin = chooser.nb_rows, chooser._library_grid_top
        if chooser._fern_current_entry then
            last = math.min(last, 1 + math.ceil((#chooser.item_table - 1) / chooser.nb_cols))
            origin = (chooser._fern_current_top or origin)
                + (chooser._fern_current_height or chooser.item_height) - chooser.item_height
        end
        origin = origin - (chooser._library_shelf_seat or 0)
        local first = chooser._fern_current_entry and 2 or 1
        for row = first, last do
            local top = origin + row * chooser.item_height + (row - 1) * chooser._library_row_gap
            if top >= 0 and top < height then
                local w, h = width - 2 * ledge_inset, math.min(ledge_height, height - top)
                local board = layer.boards and layer.boards[row - first + 1]
                local source = board and board.image or layer.ledge
                local binding = chooser._fern_hardcover or layer.night and Hardcover
                local geometry, tones = chooser._library_shelf_geometry, board and board.colors
                -- The card shifts the ledges. Keep both arrangements across page turns.
                local ledge_slot = first == 2 and -row or row
                if layer.color_ledges and BackgroundColors.paintLedge(layer, ledge_slot, bb, x + ledge_inset, y + top,
                        w, h, source, binding, geometry, tones) then
                    -- The prepared ledge includes the background under its edges.
                elseif binding then
                    binding.ledge(bb, x + ledge_inset, y + top, w, h, source,
                        geometry, tones)
                else
                    bb:pmulalphablitFrom(source, x + ledge_inset, y + top, 0, 0, w, h)
                end
            end
        end
    end
end

-- The shelf painter, for the render harness (tests/menu-render/scene-theme.lua).
package.loaded.kobo_library_shelves = { paint = paintLibraryBackground }

-- The file browser always uses covers. Keep stock list controls together for
-- History, Collections and other screens that still use lists.
local function relocateListSettings(menu_items, chooser)
    local sections = menu_items.filebrowser_settings and menu_items.filebrowser_settings.sub_item_table
    local list_pages = {}
    local function matches(row, label)
        if not row or type(row.text_func) ~= "function" or type(row.callback) ~= "function" then return false end
        local ok, actual = pcall(row.text_func)
        return ok and actual == label
    end
    local function shrinkRow(row)
        return row and row.text == _("Shrink item font size to fit more text")
            and type(row.checked_func) == "function" and type(row.callback) == "function"
    end
    local function moveRows(label, rows, count)
        local moved = {}
        for i = 1, count do moved[i] = table.remove(rows, 1) end
        list_pages[#list_pages + 1] = { text = label, sub_item_table = moved }
    end
    for _index, section in ipairs(sections or {}) do
        local rows = section.sub_item_table
        if rows and section.text == _("Mosaic and detailed list settings") then
            local portrait = T(_("Items per page in portrait mosaic mode: %1 × %2"),
                chooser.nb_cols_portrait, chooser.nb_rows_portrait)
            local landscape = T(_("Items per page in landscape mosaic mode: %1 × %2"),
                chooser.nb_cols_landscape, chooser.nb_rows_landscape)
            if matches(rows[1], portrait) and matches(rows[2], landscape) then
                table.remove(rows, 2)
                table.remove(rows, 1)
                if matches(rows[1], T(_("Items per page in portrait list mode: %1"), chooser.files_per_page or 10))
                        and shrinkRow(rows[2]) then
                    moveRows(_("Detailed list"), rows, 2)
                end
            end
        elseif rows and section.text == _("Classic mode settings") and FileChooser.getItemFontSize then
            local count = G_reader_settings:readSetting("items_per_page") or FileChooser.items_per_page_default
            local font = FileChooser.font_size or FileChooser.getItemFontSize(count)
            if matches(rows[1], T(_("Items per page: %1"), count))
                    and matches(rows[2], T(_("Item font size: %1"), font)) and shrinkRow(rows[3]) then
                moveRows(_("Classic list"), rows, 3)
            end
        end
    end
    if #list_pages > 0 then
        menu_items.library_list_settings = {
            text = _("List settings"), sorting_hint = "filemanager_settings", sub_item_table = list_pages,
            kobo_icon = "list",
        }
    end
end

local function coverSize(width, height, scale)
    local h = math.max(1, math.floor(height * scale))
    return math.min(width, math.max(1, math.floor(h * 2 / 3))), h
end

local installed = false
userpatch.registerPatchPluginFunc("coverbrowser", function(coverbrowser)
    if installed then return end
    -- The hook receives the class after init. Use the live instance before
    -- Home builds its chooser. The file-manager setter skips an unchanged
    -- mode and leaves History and Collections alone even in unified mode.
    if coverbrowser and coverbrowser.setupFileManagerDisplayMode then
        local browser = require("pluginloader"):getPluginInstance("coverbrowser")
        browser:setupFileManagerDisplayMode("mosaic_image")
        -- Keep old gesture assignments readable without offering or running them.
        local dispatcher = require("dispatcher")
        dispatcher:removeAction("set_display_mode")
        dispatcher:registerAction("set_display_mode", {
            category = "none", title = _("Cover grid (automatic)"), condition = false,
        })
    end
    local mosaic = require("mosaicmenu")
    local item = userpatch.getUpValue(mosaic._updateItemsBuildUI, "MosaicMenuItem")
    if not item then return end
    installed = true
    local InputContainer = require("ui/widget/container/inputcontainer")
    local ImageWidget = require("ui/widget/imagewidget")
    local BookInfoManager = require("bookinfomanager")
    local StorytellerTile = setupStorytellerHome(BookInfoManager, coverbrowser)
    if StorytellerTile then collector.install(require("ui/uimanager")) end

    -- FileChooser has its own grid defaults. Honor any density explicitly saved in Cover browser.
    if not BookInfoManager:getSetting("nb_cols_portrait") then FileChooser.nb_cols_portrait = 4 end
    if not BookInfoManager:getSetting("nb_rows_portrait") then FileChooser.nb_rows_portrait = 3 end
    if not BookInfoManager:getSetting("nb_cols_landscape") then FileChooser.nb_cols_landscape = 5 end
    if not BookInfoManager:getSetting("nb_rows_landscape") then FileChooser.nb_rows_landscape = 2 end

    if coverbrowser then
        local addToMainMenu = coverbrowser.addToMainMenu
        function coverbrowser:addToMainMenu(menu_items)
            addToMainMenu(self, menu_items)
            menu_items.filemanager_display_mode = nil -- also keeps it out of Menu search
            local chooser = self.ui.file_chooser
            if chooser then
                if catalog_ok then
                    menu_items.library_home_background = homeBackgroundMenu(self.ui)
                    shelfControls(self.ui, menu_items)
                end
                menu_items.library_grid_layout = gridMenu(self.ui, BookInfoManager)
                relocateListSettings(menu_items, chooser)
            end
        end
    end

    local recalc = mosaic._recalculateDimen
    function mosaic:_recalculateDimen(...)
        local page = self.page
        recalc(self, ...)
        if not isLibraryGrid(self) then return end
        currentPage(self, page)
        local home = isHomeGrid(self)
        self._fern_hardcover = G_reader_settings:nilOrTrue("library_hardcover") and Hardcover or nil
        local gap = Screen:scaleBySize(orientedGridSetting("library_grid_gap", default_gap))
        local margin = Screen:scaleBySize(orientedGridSetting("library_grid_side_margin", default_side_margin))
        local bar_clearance = Screen:scaleBySize(12)
        local width = self.inner_dimen.w
        local height = self.inner_dimen.h - self.others_height
        gap = math.min(gap, math.floor((width - self.nb_cols) / math.max(1, self.nb_cols - 1)),
            math.floor((height - self.nb_rows) / math.max(1, self.nb_rows - 1)))
        gap = math.max(0, gap)
        self.item_margin = gap
        local rows = self.nb_rows
        local unit = math.min(Screen:getWidth(), Screen:getHeight()) / 1264
        local ledge_height, depth = 0, 0
        self._library_shelf_geometry = nil
        if home and shelves() then
            local reference_depth = shelf_angles[gridSetting(angle_setting, "deeper")] or shelf_angles.deeper
            local reference_height = self._fern_hardcover and reference_depth + shelf_face + shelf_shadow
                or shelf_angles.current
            local available = math.floor((height - 2 * bar_clearance - (rows - 1) * gap - rows) / rows)
            ledge_height = math.max(0, math.min(available, math.floor(reference_height * unit + 0.5)))
            if self._fern_hardcover and ledge_height > 0 then
                local scale = ledge_height / reference_height
                depth = math.max(1, math.floor(reference_depth * scale + 0.5))
                self._library_shelf_geometry = {
                    top = depth, base = math.floor((reference_depth + shelf_face) * scale + 0.5),
                    height = ledge_height, scale = scale,
                }
                margin = math.max(margin, math.floor(shelf_slope * scale + 0.5)
                    + Screen:scaleBySize(3))
            end
        end
        self._library_shelf_ledge_height = ledge_height > 0 and ledge_height or nil
        self.item_width = math.max(1, math.floor((width - 2 * margin - (self.nb_cols - 1) * gap) / self.nb_cols))
        local reserved = ledge_height - math.floor(depth / 2)
        local max_height = math.floor((height - 2 * bar_clearance - (rows - 1) * gap) / rows) - reserved
        self.item_height = math.max(1, math.min(max_height, math.floor(self.item_width * 3 / 2)))
        if home then self.item_width = math.max(1, math.floor(self.item_width * home_cover_scale)) end
        local rise = 0
        if depth > 0 then
            local cover_w, cover_h = coverSize(self.item_width, self.item_height, home_cover_scale)
            local _, cover_rise = self._fern_hardcover.depth(cover_w, cover_h)
            rise = math.min(depth, cover_rise)
        end
        -- The center of the binding depth rests at the center of the shelf top.
        local seat = math.floor((depth + rise) / 2 + 0.5)
        local tail = ledge_height - seat
        self._library_shelf_seat, self._library_shelf_tail = seat, tail
        self._library_row_gap = tail + gap
        self.item_dimen.w, self.item_dimen.h = self.item_width, self.item_height
        self._library_grid_left = math.floor((width - self.nb_cols * self.item_width - (self.nb_cols - 1) * gap) / 2)
        local free = height - rows * self.item_height - (rows - 1) * self._library_row_gap - tail
        self._library_grid_top = math.max(0, math.floor(free / 2))
        self._fern_current_left = math.min(math.floor(52 * unit + 0.5), math.floor((width - 1) / 2))
        self._fern_current_height = math.max(1,
            math.min(math.floor(402 * unit + 0.5), self.item_height + free - 2 * bar_clearance))
        self._fern_current_top = math.max(0, math.floor((free + self.item_height - self._fern_current_height) / 2))
    end
    -- The plugin copies methods into FileChooser before registered user patches run.
    if FileChooser._recalculateDimen == recalc then
        FileChooser._recalculateDimen = mosaic._recalculateDimen
    end

    -- Stock sets the dithering flag on Home's window from the page it built
    -- (covermenu.lua): on while the page shows a cover, which the current
    -- book's card always does. Two things turn it off while the covers still
    -- show: the Search field's text box at every render (stock
    -- textboxwidget.lua, _renderImage) and a late tile that has no cover.
    -- Every paint of Home's page puts the page's own answer back, before
    -- UIManager reads the flag for that frame's refreshes. A page without a
    -- cover stays undithered, and a Home closing for a book keeps stock's
    -- cleared flag.
    local function keepDithering(chooser)
        local window, covers = chooser.show_parent, chooser._has_cover_images
        if window and covers ~= nil and not window.tearing_down and isHomeGrid(chooser) then
            window.dithered = covers
        end
    end

    local build = mosaic._updateItemsBuildUI
    -- Ask the stock builder for one wide item, then for the regular rows.
    -- Only the visible entries need a new index. Keep the sorted table and
    -- original entries for taps, holds, selection and subsequent refreshes.
    local function buildCurrentPage(self, current)
        local items, capacity, cols = self.item_table, self.perpage, self.nb_cols
        local offset = (self.page - 1) * capacity
        local first = self.page == 1
        local focus = self.itemnumber
        if first then
            local width, height = self.item_width, self.item_height
            self.item_width = self.inner_dimen.w - 2 * self._fern_current_left
            self.item_height = self._fern_current_height
            self.item_dimen.w, self.item_dimen.h = self.item_width, self.item_height
            self.item_table, self.perpage = { items[current] }, 1
            build(self)
            items[current].idx = current
            self.item_width, self.item_height = width, height
            self.item_dimen.w, self.item_dimen.h = width, height
            self.item_table, self.perpage = items, capacity
            if #items == 1 or capacity == cols then return focus == current and 1 or nil end
            table.remove(self.item_group) -- use the next row's leading space
        end
        local visible, selected = {}, nil
        local start = first and 0 or offset - cols
        for i = 1, first and capacity - cols or capacity do
            local index = start + i
            if index >= current then index = index + 1 end
            if not items[index] then break end
            visible[offset + i] = items[index]
            if index == focus then selected = first and i + 1 or i end
        end
        self.item_table = visible
        build(self)
        self.item_table = items
        for slot, entry in pairs(visible) do
            local index = first and slot or slot - cols
            entry.idx = index >= current and index + 1 or index
        end
        return first and focus == current and 1 or selected
    end

    function mosaic:_updateItemsBuildUI(...)
        local controller = self._storyteller_home
        if controller then
            controller.cover_on_screen, controller.badges = {}, {}
            -- This build draws the page any held turn was waiting for.
            self._fern_turn_pending = nil
            if StorytellerTile and StorytellerTile.beginPage then StorytellerTile.beginPage(self.perpage) end
            if collector.built then collector.built(self) end
        end
        -- Page turns and Select books can skip the dimension calculation.
        local current = isLibraryGrid(self) and currentPage(self, self.page)
        local selected
        if current then
            if FernCurrentBook.prepareAudio and self.ui then
                FernCurrentBook.prepareAudio(self._fern_current_entry, self.ui.audiobook)
            end
            selected = buildCurrentPage(self, current)
            self._fern_focus_current = self._fern_current_entry and selected
        else
            selected = build(self, ...)
        end
        -- Without the regional Search path, let Cover browser's UI refresh
        -- do the work. A color "partial" here would become a full driver update.
        if isHomeGrid(self) and self.ui and not (controller and controller.search_update)
                and not (SearchRefresh and SearchRefresh.capturing(self)) then
            local refreshUI = require("ui/uimanager")
            if refreshUI:isWidgetShown(self.ui) then
                refreshUI:setDirty(self.ui, "full")
            else
                self._fern_arriving = true -- not on screen yet: its first paint asks (below)
            end
        end
        local group = self.item_group
        if isLibraryGrid(self) and group.paintTo and not group._library_background_paint then
            local paint, chooser = group.paintTo, self
            group._library_background_paint = true
            function group:paintTo(bb, x, y)
                keepDithering(chooser)
                -- Home's own full refresh on arrival, in the frame of this paint. It joins the one a closing book asks for.
                if chooser._fern_arriving and chooser.ui then
                    local refreshUI = require("ui/uimanager")
                    if refreshUI:isWidgetShown(chooser.ui) then
                        chooser._fern_arriving = nil
                        if isHomeGrid(chooser) then refreshUI:setDirty(chooser.ui, "full") end
                    end
                end
                paintLibraryBackground(chooser, bb, x, y)
                if collector.painted then collector.painted(chooser) end
                return paint(self, bb, x, y)
            end
        end
        if isLibraryGrid(self) and #self.item_group > 1 then
            -- A fixed origin keeps the grid steady across short final pages.
            self.item_group[1].width = self._fern_current_entry and self._fern_current_top or self._library_grid_top
            if self._library_shelf_ledge_height then
                self.item_group[#self.item_group].width = self._library_shelf_tail
            end
            for i = 2, #self.item_group - 1, 2 do
                if i > 2 then self.item_group[i - 1].width = self._library_row_gap end
                local row = self.item_group[i][1]
                row[1].width = i == 2 and self._fern_current_entry and self._fern_current_left or self._library_grid_left
                row:resetLayout()
            end
        end
        return selected
    end
    if FileChooser._updateItemsBuildUI == build then
        FileChooser._updateItemsBuildUI = mosaic._updateItemsBuildUI
    end
    if SearchRefresh then
        local refreshUI = require("ui/uimanager")
        local updateItems = FileChooser.updateItems
        function FileChooser:updateItems(...)
            if not self._storyteller_home then return updateItems(self, ...) end
            local result = SearchRefresh.draw(self, updateItems, self, ...)
            local late = self.items_update_action
            if late then
                -- Search can open without a grid build. Keep the stock deadline and
                -- the action used for cancellation and later polls.
                for _, task in ipairs(refreshUI._task_queue) do
                    if task.action == late then
                        self.items_update_action = function() return SearchRefresh.draw(self, late) end
                        task.action = self.items_update_action
                        break
                    end
                end
            end
            return result
        end
    end
    if coverbrowser then
        local FileManager = require("apps/filemanager/filemanager")
        local swipe = FileManager.onSwipeFM
        function FileManager:onSwipeFM(ges)
            local chooser = self.file_chooser
            if chooser and chooser.page_num > 1 and isLibraryGrid(chooser)
                and G_reader_settings:nilOrTrue("library_grid_vertical_swipe") then
                if ges.direction == "north" then return chooser:onNextPage() end
                if ges.direction == "south" then return chooser:onPrevPage() end
            end
            return swipe(self, ges)
        end
    end

    -- ── Merged Home page-button turns (R69) ──────────────────────────────
    -- A Home page can take about a second to draw, and page-button presses
    -- made meanwhile are read together once it is done. Stock turns and draws
    -- a page for each of them. When the press being handled turns a Home page
    -- and the next input read with it is another page-button press, the turn
    -- only moves the page number; the last press of that run draws the final
    -- page once, with a single turn's refresh. Before any other input (a tap,
    -- a hold, a swipe) is handled, a waiting page is drawn first, so nothing
    -- reaches the previous page's tiles. A lone press, swipes and every turn
    -- off Home are the stock ones.
    local ui_ok, UIManager = pcall(require, "ui/uimanager")
    local Input = Device.input
    if ui_ok and type(UIManager) == "table" and type(UIManager.handleInputEvent) == "function"
            and type(Input) == "table" and type(Input.waitEvent) == "function" then
        local PAGE_KEYS = { LPgBack = true, LPgFwd = true, RPgBack = true, RPgFwd = true }
        local function isPageKey(event)
            if type(event) ~= "table" or (event.handler ~= "onKeyPress" and event.handler ~= "onKeyRelease") then
                return false
            end
            local key = event.args and event.args[1]
            if type(key) ~= "table" or not PAGE_KEYS[key.key] then return false end
            for _, pressed in pairs(key.modifiers or {}) do
                if pressed then return false end
            end
            return true
        end
        local batch, batch_at, depth = nil, 0, 0
        local waitEvent = Input.waitEvent
        Input.waitEvent = function(input, ...)
            local events = waitEvent(input, ...)
            batch, batch_at = type(events) == "table" and events or nil, 0
            return events
        end
        local gotoPage = FileChooser.onGotoPage
        local function turn(chooser, page, ...)
            if SearchRefresh and page ~= chooser.page then SearchRefresh.resume(chooser) end
            return gotoPage(chooser, page, ...)
        end
        local held -- the chooser whose page waits to be drawn
        local function drawHeld()
            local chooser = held
            held = nil
            if chooser and chooser._fern_turn_pending then
                chooser._fern_turn_pending = nil
                if chooser._storyteller_home and isHomeGrid(chooser) then turn(chooser, chooser.page) end
            end
        end
        local handle = UIManager.handleInputEvent
        local function handled(...)
            depth = depth - 1
            -- The page waits only while more page-button input follows in this batch.
            if depth == 0 and held and not isPageKey(batch and batch[batch_at + 1]) then drawHeld() end
            return ...
        end
        function UIManager:handleInputEvent(event, ...)
            if held and not isPageKey(event) then drawHeld() end
            if depth == 0 and batch then
                local found
                for i = batch_at + 1, #batch do
                    if batch[i] == event then
                        found = i
                        break
                    end
                end
                -- Input from elsewhere: no merging for the rest of this batch.
                if found then batch_at = found else batch = nil end
            end
            depth = depth + 1
            return handled(handle(self, event, ...))
        end
        -- A Home page-button press is being handled and another one is read with it.
        local function morePresses()
            return depth > 0 and batch ~= nil and batch_at > 0
                and isPageKey(batch[batch_at]) and isPageKey(batch[batch_at + 1])
        end
        function FileChooser:onGotoPage(page, ...)
            if not (self._storyteller_home and morePresses() and isHomeGrid(self)) then
                return turn(self, page, ...)
            end
            if held and held ~= self then drawHeld() end
            if SearchRefresh then SearchRefresh.resume(self) end
            self.prev_itemnumber = nil
            self.page = page
            if not self._fern_turn_pending then
                local chooser, pending = self, {}
                self._fern_turn_pending, held = pending, self
                -- Only if the input handling above was cut short.
                UIManager:nextTick(function()
                    if chooser._fern_turn_pending == pending and held == chooser then drawHeld() end
                end)
            end
            return true
        end
    end

    -- ── Kept covers: the grid's part (StorytellerHomeTile.lua keeps them) ──
    -- What shapes a tile's finished cover, besides its source. The palette, Night
    -- mode and a selection are painted over it.
    local function coverLook(tile)
        local menu = tile.menu
        return table.concat({ tile.width, tile.height, menu._fern_hardcover and "hardcover" or "flat",
            menu._fern_current_entry == tile.entry and "current"
                or tostring(orientedGridSetting("library_grid_crop_tolerance", default_crop_tolerance)),
            G_reader_settings:isTrue("legacy_image_scaling") and "legacy" or "" }, "|")
    end

    -- A local cover comes from Cover browser's database. Each time a book is
    -- read into it, its row gets a new number, so the number tells whether a
    -- kept cover is still the one in the database.
    local rows = {}
    local function coverRow(manager, path)
        local ok, id = pcall(function()
            manager:openDbConnection()
            if not rawequal(rows.db, manager.db_conn) then
                rows.query = manager.db_conn:prepare("SELECT bcid FROM bookinfo WHERE directory=? AND filename=?;")
                rows.db = manager.db_conn
            end
            local row = rows.query:bind(require("util").splitFilePathName(path)):step()
            local number = row and tonumber(row[1])
            rows.query:clearbind():reset()
            return number
        end)
        return ok and id or nil
    end

    -- A new database numbers its rows from 1 again, so the numbers of the kept
    -- covers mean nothing in it.
    local deleteDb = BookInfoManager.deleteDb
    function BookInfoManager:deleteDb(...)
        if StorytellerTile then StorytellerTile.release() end
        return deleteDb(self, ...)
    end

    -- Stock's tile asks for the book's record with its cover. When the finished
    -- cover is kept, hand it over instead of unpacking and scaling the saved one.
    local building -- stock may ask for its text cover during this update
    local reading -- the local book whose tile is being built
    local getBookInfo = BookInfoManager.getBookInfo
    function BookInfoManager:getBookInfo(path, with_cover, ...)
        local want = with_cover and reading
        if not want or want.path ~= path then return getBookInfo(self, path, with_cover, ...) end
        reading = nil
        want.stamp = want.key and coverRow(self, path)
        local entry = want.stamp and StorytellerTile.find(want.key, want.stamp)
        if entry then
            local info = getBookInfo(self, path, false, ...)
            want.info = info
            if info then
                -- Stock scales the cover it gets to these limits, and may free
                -- it. The full size means no scaling, and a view frees nothing.
                want.entry, want.image = entry, entry.bb:viewport(0, 0, entry.bb:getWidth(), entry.bb:getHeight())
                info.cover_bb = want.image
                info.cover_w, info.cover_h = want.menu.cover_specs.max_cover_w, want.menu.cover_specs.max_cover_h
            end
            return info
        end
        local keep = want.stamp and want.keep and StorytellerTile.reserve()
        local ok, info = pcall(getBookInfo, self, path, with_cover, ...)
        if not ok then
            -- A bad compressed picture can throw before stock resets its query.
            if self.get_stmt then self.get_stmt:clearbind():reset() end
            info = getBookInfo(self, path, false, ...)
        end
        if info and info.has_cover and not info.cover_bb then
            -- Change only the view stock builds, never a shared record.
            info = setmetatable({ has_cover = false }, { __index = info })
        end
        want.info = info
        want.image = keep and info and info.cover_bb or nil
        return info
    end
    -- After stock built the tile: whether its image is the kept cover, or one to keep.
    local function claimCover(tile, want)
        local center = tile._underline_container[1]
        local cover = center and center[1] and center[1][1]
        if not want.image or getmetatable(cover) ~= ImageWidget or not rawequal(cover.image, want.image) then return end
        if want.entry then
            cover.image, cover.image_disposable = want.entry.bb, false
            cover._bb, cover._bb_disposable = want.entry.bb, false
            cover._fern_finished = want.entry.finish
        else
            cover._fern_source = { key = want.key, stamp = want.stamp }
        end
    end

    -- The current book's card fits its cover when it is first painted.
    local function keepCurrentCover(cover)
        local source = cover._fern_source
        if cover._fern_finished then
            cover._fern_current_fit = cover._fern_finished
        elseif source then
            function cover._fern_keep_fit(fit)
                cover._fern_keep_fit = nil
                if not StorytellerTile.reserve() then return end
                fit.kept = true
                if rawequal(fit.bitmap, cover._bb) then cover._bb_disposable = false end
                StorytellerTile.keep(source, fit.bitmap, { source = fit.bitmap, bitmap = fit.bitmap, w = fit.w, h = fit.h,
                    palette = fit.palette, source_w = fit.source_w, source_h = fit.source_h, kept = true })
            end
        end
    end

    local update = item.update
    local FakeCover = userpatch.getUpValue(update, "FakeCover")
    local Hills
    local function missingFace(tile, look, info, ahead)
        Hills = Hills or dofile(patch_dir .. "FernHills.lua")
        local menu, binding = tile.menu, tile.menu._fern_hardcover
        local w, h, spine, dx, dy
        if menu._fern_current_entry == tile.entry then
            -- The card fits a 2:3 face inside its own margins.
            h = tile.height - 2 * math.floor(tile.height * 0.09 + 0.5)
            w = math.floor(tile.width * 0.4 + 0.5)
            local dx, dy = 0, 0
            if binding then dx, dy = binding.depth(w, h) end
            h = math.min(h - dy, math.floor((w - dx) * 1.5))
            w = math.floor(h * 2 / 3 + 0.5)
        else
            w, h = coverSize(tile.width, tile.height, isHomeGrid(menu) and home_cover_scale or 1)
            if binding then
                dx, dy = binding.depth(w, h)
                spine, w, h = binding, w - dx, h - dy
            end
        end
        return Hills.grid(tile.entry, info, w, h, look and StorytellerTile, look, spine, dx, dy, ahead)
    end

    -- Follow buildCurrentPage's indexing without changing item positions.
    -- Read metadata only. Stock still checks the actual cover on the turn.
    function collector.prepare(menu, slot)
        local current = menu._fern_current_index
        local index = menu.page * menu.perpage + slot - (current and menu.nb_cols or 0)
        if current and index >= current then index = index + 1 end
        local entry = menu.item_table[index]
        if not entry then return end
        if not entry.is_file then return true end
        local book = entry.storyteller_cover_book or entry.storyteller_book
        if book and menu._storyteller_home:coverFor(book) then return true end
        local info
        if not entry.storyteller_book or entry.storyteller_local then
            info = BookInfoManager:getBookInfo(entry.path, false)
            if not info or not info.cover_fetched or info.has_cover and not info.ignore_cover then return true end
        end
        local tile = { menu = menu, entry = entry, width = menu.item_width, height = menu.item_height }
        local _, kept = missingFace(tile, coverLook(tile), info, true)
        return kept
    end

    local function missing(tile, look, info)
        local menu = tile.menu
        if look and menu == collector.chooser then collector.missing = true end
        local face, kept = missingFace(tile, look, info)
        local image = ImageWidget:new{ image = face, image_disposable = not kept, _fern_hills = true }
        image:_render()
        menu._has_cover_images, tile._has_cover_image = true, true
        return image
    end

    -- Let stock decide whether extraction is due, including for undersized
    -- pictures. Replace only its text frame, before it lays out any text.
    if FakeCover and FakeCover.new then
        local new = FakeCover.new
        function FakeCover:new(options)
            if not building then return new(self, options) end
            local image = missing(building.tile, building.look, building.info)
            local size = image:getSize()
            return require("ui/widget/container/framecontainer"):new{
                width = size.w, height = size.h, margin = 0, padding = 0, bordersize = 0,
                dim = options.file_deleted, image,
            }
        end
    end
    function item:update(...)
        local controller = self.menu._storyteller_home
        self._storyteller_frame = nil
        self._fern_ribbon_rise = nil
        local current = self.menu._fern_current_entry == self.entry
        local look = StorytellerTile and controller and coverLook(self)
        if not (look and StorytellerTile.update(self, controller, missing, look)) then
            local want = isLibraryGrid(self.menu) and self.entry.is_file and self.do_cover_image and {
                path = self.filepath, menu = self.menu, tile = self, look = look,
                key = look and "local|" .. self.filepath .. "|" .. look,
                -- These two let stock show a saved cover that is too small for the tile.
                keep = not self.entry.dim and not self.menu.no_refresh_covers }
            local previous = self._underline_container[1]
            reading, building = want, want
            local ok, err = pcall(update, self, ...)
            reading, building = nil, nil
            if not ok then error(err, 0) end
            if previous and previous == self._underline_container[1] then return end
            if want then claimCover(self, want) end
            -- A late thumbnail can be the first successful index of a local
            -- book. Get the matching metadata now, never during paint.
            if current and self.filepath and self.bookinfo_found then
                local info = want and want.info or BookInfoManager:getBookInfo(self.filepath, false)
                self._fern_current_info = info and { title = info.title, authors = info.authors,
                    ignore_meta = info.ignore_meta } or nil
            end
        end
        if not isLibraryGrid(self.menu) then return end
        -- Stock onFocus changes the underline color. Its thickness and reserved space
        -- stay zero in this browser, including after focus and thumbnail refresh.
        local underline = self._underline_container
        underline.linesize, underline.padding, underline.dimen.h = 0, 0, self.height
        local container = underline[1]
        local frame = self.is_directory and container or container[1]
        if Hills and look and frame and frame[1] and not frame[1]._fern_hills then
            StorytellerTile.forget(Hills.key(self.entry, look))
        end
        if current then
            if frame and getmetatable(frame[1]) == ImageWidget then keepCurrentCover(frame[1]) end
            return
        end
        if not frame or not frame.bordersize then return end
        frame.bordersize = 0
        if getmetatable(frame[1]) == ImageWidget then
            local cover = frame[1]
            local home = isHomeGrid(self.menu)
            local scale = home and home_cover_scale or 1
            local cover_width, cover_height = coverSize(self.width, self.height, scale)
            local binding = self.menu._fern_hardcover
            local dx, dy
            if binding then dx, dy = binding.depth(cover_width, cover_height) end
            self._fern_ribbon_rise = dx and dx > 0 and dy or nil
            local finish, size = cover._fern_finished, nil
            if finish then
                cover.width, cover.height, cover._offset_x, cover._offset_y = finish.w, finish.h, finish.x, finish.y
                size = cover:getSize()
            else
                size = fitCover(cover, cover_width - (dx or 0), cover_height - (dy or 0), dx, dy, scale)
                if cover._fern_source then
                    StorytellerTile.keep(cover._fern_source, cover._bb,
                        { w = size.w, h = size.h, x = cover._offset_x, y = cover._offset_y })
                    cover._fern_source, cover._bb_disposable = nil, false
                end
            end
            frame.width, frame.height = size.w, size.h
            if binding then
                local draw = cover.paintTo
                local w, h = size.w, size.h
                local menu = self.menu
                function cover:paintTo(bb, x, y)
                    binding.back(bb, x, y, w, h, dx, dy)
                    draw(self, bb, x, y)
                    if not self._fern_hills then binding.front(bb, x, y, w, h, dx, dy) end
                    local layer = menu._library_background
                    if layer and layer.ledge and binding.contact then
                        binding.contact(bb, x, y + h, w, layer.ledge_height,
                            menu._library_shelf_geometry, menu._library_shelf_seat)
                    end
                end
            end
            -- Shelf ledges follow row bottoms. Taller and shorter covers sit on the same ledge.
            container.ignore = "height"
            local paint, chooser = container.paintTo, self.menu
            function container:paintTo(bb, x, y)
                local layer = chooser._library_background
                if layer and layer.ledge then
                    y = y + self.dimen.h - self[1]:getSize().h
                elseif binding then
                    y = y + dy + math.floor((self.dimen.h - size.h - dy) / 2)
                end
                return paint(self, bb, x - math.floor((dx or 0) / 2), y)
            end
        end
    end

    local paint = item.paintTo
    function item:paintTo(bb, x, y)
        if isLibraryGrid(self.menu) then
            self._fern_current_painted = nil
            if FernCurrentBook and self.menu._fern_current_entry == self.entry then
                -- The gesture ranges share dimen. Late thumbnail refreshes
                -- use the underline's bounds even when it was never painted.
                self.dimen.x, self.dimen.y = x, y
                self[1].dimen.x, self[1].dimen.y = x, y
                local ok, painted = pcall(FernCurrentBook.paint, self, bb, x, y)
                if ok and painted == true then
                    self._fern_current_painted = true
                    return
                end
                self._fern_current_painted = nil
            end
            -- The base painter draws the image/label and native multi-select dimming.
            local result = InputContainer.paintTo(self, bb, x, y)
            if StorytellerTile and self.menu._storyteller_home then
                if self.menu.ui.selected_files then
                    if self.entry.dim then StorytellerTile.paintSelection(self, bb) end
                else
                    StorytellerTile.paintBadge(self, self.menu._storyteller_home, bb)
                end
            end
            return result
        end
        return paint(self, bb, x, y)
    end
end)
