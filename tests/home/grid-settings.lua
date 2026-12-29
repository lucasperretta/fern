-- run-host:
-- covers: assets/home-backgrounds/* patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Cover grid layout: its rows and number pickers, its page in the panel, and how
-- Landscape follows Portrait. Also List settings, which takes over stock's rows for lists.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")

local function scene()
    local k = T.koreader({ ui = "stock", settings = { library_hardcover = false, show_parent_folder = false } })
    local home = T.use("grid")
    home.addBooks(14)
    home.start()
    return k, home, home.show()
end
local function near(a, b, slack) return math.abs(a - b) <= (slack or 1) end

-- The settings. Values are set the way a reader does, with the number picker.
do
    local k, home, chooser = scene()
    local stored = home.cover_settings
    local function cover(path) return home.tile(path)._underline_container[1][1][1] end
    local UIManager = k.ui.manager
    local menu = home.menu().library_grid_layout
    local rows = menu.sub_item_table
    T.eq(menu.text, "Cover grid layout", "title")
    T.eq(#rows, 5, "five rows")
    T.eq(rows[3].text, "Swipe vertically to turn pages", "third row")
    T.eq(rows[4].text, "Show current book", "fourth row")
    T.check(rows[4].checked_func(), "Show current book is on by default")
    T.eq(rows[5].text, "Hardcover", "fifth row")
    k.settings.library_hardcover = nil
    T.check(rows[5].checked_func(), "Hardcover is on by default")
    k.settings.library_hardcover = false
    local portrait, landscape = rows[1], rows[2]
    T.eq(portrait.text .. " " .. landscape.text, "Portrait Landscape", "one group for each orientation")
    for _, group in ipairs({ portrait, landscape }) do
        T.eq(#group.sub_item_table, 5, group.text .. ": five settings")
        for _, row in ipairs(group.sub_item_table) do
            T.check(not row.text_func():find("Corner rounding", 1, true), group.text .. ": corner rounding is gone")
        end
    end
    local function pick(group, row, value)
        group.sub_item_table[row].callback()
        local picker = table.remove(k.ui.windows())
        T.check(picker.value_min and picker.value_max, "a number picker opens")
        if value then picker.value = value; picker:callback() end
        UIManager:close(picker)
        return picker
    end
    local picker = pick(portrait, 1, 5)
    T.eq(picker.value_min .. "-" .. picker.value_max, "2-8", "Columns go from 2 to 8")
    T.eq(stored.nb_cols_portrait, 5, "Columns are saved")
    T.eq(chooser.nb_cols, 5, "Columns apply at once")
    pick(portrait, 1, 3)
    pick(portrait, 3, 6)
    T.eq(chooser.item_margin, k.screen:scaleBySize(6), "Cover spacing applies")
    k.settings.library_grid_gap = nil
    pick(portrait, 4, 32)
    T.check(chooser._library_grid_left >= k.screen:scaleBySize(32), "Side margins apply")
    T.eq(chooser.item_margin, k.screen:scaleBySize(8), "Side margins leave Cover spacing alone")
    k.settings.library_grid_side_margin = nil
    home.covers["/library/book04.epub"] = { 750, 1000 }
    picker = pick(portrait, 5)
    T.eq(("%d %d-%d"):format(picker.value, picker.value_min, picker.value_max), "12 0-30", "Crop tolerance picker")
    T.check(near(cover("/library/book04.epub").width / cover("/library/book04.epub").height, 2 / 3, 0.01), "3:4 is cropped at the default tolerance")
    pick(portrait, 5, 8)
    local art = cover("/library/book04.epub")
    local size = art:getSize()
    T.check(art._bb:getWidth() == size.w and near(size.w / size.h, 0.75, 0.01), "3:4 is not cropped at 8%")
end

-- Landscape follows Portrait until it has a value of its own, because reading a setting never saves it.
do
    local k, home, chooser = scene()
    local rows = home.menu().library_grid_layout.sub_item_table
    local function spacing(group, value)
        rows[group].sub_item_table[3].callback()
        local picker = table.remove(k.ui.windows())
        picker.value = value
        picker:callback()
        k.ui.manager:close(picker)
    end
    T.eq(chooser.item_margin, k.screen:scaleBySize(8), "portrait starts with the default")
    chooser = home.rotate(true)
    T.eq(chooser.nb_cols .. " x " .. chooser.nb_rows, "5 x 2", "landscape grid defaults to five by two")
    T.eq(chooser.page_num, 2, "14 books are two landscape pages")
    T.eq(chooser.item_margin, k.screen:scaleBySize(8), "landscape starts with the default")
    home.rotate(false)
    for _, key in ipairs({ "gap", "side_margin", "crop_tolerance" }) do
        T.eq(k.settings["library_grid_" .. key], nil, "a default is returned, not saved: " .. key)
        T.eq(k.settings["library_grid_" .. key .. "_landscape"], nil, "no landscape value was saved by reading: " .. key)
    end
    rows = home.menu().library_grid_layout.sub_item_table
    spacing(1, 20)
    chooser = home.rotate(true)
    T.eq(chooser.item_margin, k.screen:scaleBySize(20), "landscape spacing follows the portrait value")
    spacing(2, 12) -- from rows made before Home was laid out again
    T.eq(chooser.item_margin, k.screen:scaleBySize(12), "a landscape value set by the user wins")
    T.eq(k.settings.library_grid_gap_landscape, 12, "it is saved for landscape")
    T.eq(home.rotate(false).item_margin, k.screen:scaleBySize(20), "portrait keeps its own value")
end

-- The same settings as a page of the panel, with Portrait and Landscape on top.
do
    local k, home, chooser = scene()
    local stored, settings = home.cover_settings, k.settings
    local W = T.use("widgets")
    local BB = require("ffi/blitbuffer")
    local canvas = BB.new(420, 140, BB.TYPE_BB8) -- for the labels
    local boxes = {} -- the two halves of the control, as painted
    local palette = { ink = BB.COLOR_BLACK, paper = "paper", rail_active = "selected", mark = "mark", rail_line = "rule" }
    local function fillRound(_, x, y, width, height, color)
        T.check(x >= 10 and y >= 20 and x + width <= 410 and y + height <= 64, "the control stays inside its row")
        boxes[#boxes + 1] = color
    end
    local kit = {
        u = function(value) return math.floor(value + 0.5) end,
        rect = function(x, y, w, h) return { x = x, y = y, w = w, h = h } end,
        fillRound = fillRound, outline = function() end,
        rowGestures = function(widget) widget.dimen = { w = widget.width, h = widget.height } end,
        TextWidget = W.TextWidget, face = function(size) return W.Font:getFace("cfont", size) end,
        palette = function() return palette end, MEDIUM = true,
    }
    local panel = { row_h = 48, updated = 0, configChanged = function(self)
        self.items = self.items.refresh_func()
        self.updated = self.updated + 1
    end }
    local function show()
        boxes = {}
        local control = panel.items[1].kobo_widget(panel, 400)
        control:paintTo(canvas, 10, 20)
        return control
    end
    local function step(row, direction) panel.items[row].kobo_widget(panel, 400).item.kobo_stepper.step(direction) end

    chooser.nb_cols_portrait, chooser.nb_rows_portrait = 4, 3
    chooser.nb_cols_landscape, chooser.nb_rows_landscape = 5, 2
    panel.items = home.menu().library_grid_layout.kobo_panel_sub_item_table_func({ kit = kit, Row = W.class() })
    T.eq(panel.items.kobo_title, "Cover grid layout", "page title")
    T.eq(#panel.items, 9, "Portrait and Landscape, five values and three switches")
    T.eq(panel.items[7].text, "Show current book", "first switch")
    T.eq(panel.items[8].text, "Hardcover", "second switch")
    local control = show()
    T.eq(control.height, 44, "Portrait and Landscape take one row, with no picture of the grid under it")
    T.eq(table.concat(boxes, " "), "selected paper", "Portrait is selected")
    control:onTapSelect(nil, { pos = { x = 305, y = 40 } })
    T.eq(panel.updated, 1, "a tap on Landscape shows its values")
    T.eq(#boxes, 2, "and nothing is drawn before the panel asks")
    control:free()
    control = show()
    T.eq(table.concat(boxes, " "), "paper selected", "Landscape is selected")
    T.eq(control.labels[2].bold, kit.MEDIUM, "Landscape is the bold label")
    control:onTapSelect(nil, { pos = { x = 305, y = 40 } })
    T.eq(panel.updated, 1, "a tap on the selected one changes nothing")
    step(2, "+")
    T.eq(stored.nb_cols_landscape, 6, "one more landscape column")
    T.eq(chooser.nb_cols_portrait, 4, "portrait keeps its columns")
    step(4, "+")
    T.eq(settings.library_grid_gap_landscape, 10, "landscape Cover spacing goes up by two")
    T.eq(settings.library_grid_gap, nil, "portrait Cover spacing stays unset")
    control:onTapSelect(nil, { pos = { x = 115, y = 40 } })
    step(2, "-")
    T.eq(stored.nb_cols_portrait, 3, "one portrait column less")
    T.eq(stored.nb_cols_landscape, 6, "landscape keeps its columns")
    step(5, "+")
    T.eq(settings.library_grid_side_margin, 18, "portrait Side margins go up by two")
    T.eq(settings.library_grid_side_margin_landscape, 16,
        "changing portrait does not change the previously inherited landscape setting")
    T.eq(panel.items[6].text, "Crop tolerance", "last value")
    control:free()
end

-- List settings: stock's rows for lists leave the file browser's section, each only when it is recognized.
do
    local _, home, chooser = scene()
    local count = chooser.items_per_page_default
    local function classicRows() -- the rows of stock's own file browser menu
        return {
            { text_func = function() return "Items per page: " .. count end, callback = function() end },
            { text_func = function() return "Item font size: " .. chooser.getItemFontSize(count) end, callback = function() end },
            { text = "Shrink item font size to fit more text", checked_func = function() return true end, callback = function() end },
            { text = "Show opened files in bold", callback = function() end },
        }
    end
    -- What Cover browser itself adds is kept aside, to compare with what is left of it.
    local browser, stock_rows, change = home.browser, nil, nil
    local addToMainMenu = T.upvalue(browser.addToMainMenu, "addToMainMenu")
    T.upvalue(browser.addToMainMenu, "addToMainMenu", function(self, items)
        addToMainMenu(self, items)
        if items.filebrowser_settings then
            local section = items.filebrowser_settings.sub_item_table[4]
            if change then section.sub_item_table[2].text_func = function() return "Different control" end end
            stock_rows = { unpack(section.sub_item_table) }
        end
    end)
    local function menu()
        local classic = classicRows()
        local items = { filebrowser_settings = { sub_item_table = {
            { text = "Classic mode settings", sub_item_table = { unpack(classic) } }, {}, {} } } }
        browser:addToMainMenu(items)
        return items, items.filebrowser_settings.sub_item_table, classic
    end
    local items, sections, classic = menu()
    T.eq(items.filemanager_display_mode, nil, "Menu search must not offer Display mode")
    T.eq(#sections[4].sub_item_table, #stock_rows - 4, "four rows leave stock's cover section")
    for i, row in ipairs(sections[4].sub_item_table) do T.eq(row, stock_rows[i + 4], "the others stay in order: " .. i) end
    T.eq(#sections[1].sub_item_table, 1, "one classic row stays")
    T.eq(sections[1].sub_item_table[1], classic[4], "it is Show opened files in bold")
    local lists = items.library_list_settings
    T.eq(lists.text, "List settings", "page title")
    T.eq(lists.sub_item_table[1].text, "Classic list", "first group")
    T.eq(#lists.sub_item_table[1].sub_item_table, 3, "three classic rows moved")
    for i, row in ipairs(lists.sub_item_table[1].sub_item_table) do T.eq(row, classic[i], "Classic list row " .. i) end
    T.eq(lists.sub_item_table[2].text, "Detailed list", "second group")
    T.eq(#lists.sub_item_table[2].sub_item_table, 2, "two detailed rows moved")
    for i = 1, 2 do T.eq(lists.sub_item_table[2].sub_item_table[i], stock_rows[i + 2], "Detailed list row " .. i) end
    change = true
    items, sections = menu()
    T.eq(#sections[4].sub_item_table, #stock_rows, "leave the stock section if the pair cannot be identified")
    T.eq(#items.library_list_settings.sub_item_table, 1, "the recognized Classic list settings still move independently")
end
T.finish()
