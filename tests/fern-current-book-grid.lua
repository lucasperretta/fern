-- run-host: {patches}/2-clean-library-grid.lua {stock} {tmp}
-- Exercise the pinned grid builder, page navigation and late image updates.
-- A stand-in for the removable renderer checks its contract independently
-- of typography and artwork.
local patch, stock = assert(arg[1]), assert(arg[2])
local root = assert(patch:match("^(.*)/patches/"))
local mods = package.loaded
local function noop() end
local function no() return false end
local function yes() return true end

local function setup(renderer)
    local fixture = assert(loadfile(root .. "/tests/clean-library-grid.lua"))
    local fc, class, screen, prefs, plugin, install, missing = fixture("fixture")
    local ui, present = plugin.ui, {}
    local manager = { isWidgetShown = yes, scheduleIn = noop, unschedule = noop, nextTick = noop }
    function manager:setDirty(_, mode)
        if mode == "full" then self.full = (self.full or 0) + 1 end
        if type(mode) == "function" then self.region = mode end
    end
    mods["ui/uimanager"] = manager
    mods.logger.dbg, mods.logger.warn = noop, error
    mods["libs/libkoreader-lfs"].attributes = function(path) return present[path] and "file" end
    mods.bookinfomanager.isExtractingInBackground = no
    mods["ui/bidi"].rtlUIText, mods["ui/bidi"].ltr = no, mods.gettext
    mods.device.hasKeyboard, mods.device.hasDPad, mods.device.hasSymKey = no, no, yes
    for _, name in ipairs{ "optmath", "ui/widget/focusmanager", "ui/widget/container/widgetcontainer",
            "ui/widget/container/rightcontainer", "ui/widget/textwidget", "ui/widget/titlebar", "ui/widget/infomessage" } do
        mods[name] = class
    end
    local menu = dofile(stock .. "/frontend/ui/widget/menu.lua")
    mods["ui/widget/menu"] = menu
    for _, name in ipairs{ "switchItemTable", "getPageNumber", "onGotoPage", "onNextPage", "onLastPage",
            "onFirstPage", "updatePageInfo" } do fc[name] = menu[name] end
    fc.updateItems = dofile(stock .. "/plugins/coverbrowser.koplugin/covermenu.lua").updateItems
    function fc:moveFocusTo(x, y) self.focus = self.layout[y][x] end
    function fc:onMenuSelect(entry) self.tapped = entry end
    function fc:onMenuHold(entry) self.held = entry end
    function G_reader_settings:flipNilOrTrue(key) prefs[key] = not self:nilOrTrue(key) end
    local run = dofile
    dofile = function(path)
        if path == root .. "/patches/FernCurrentBook.lua" then
            if not renderer then error("removed") end
            return renderer
        end
        return run(path)
    end
    install()
    dofile = run
    local button = { setText = noop, enable = noop, disableWithoutDimming = noop, show = noop,
        hide = noop, enableDisable = noop, showHide = noop }
    local grid = fc:extend{
        ui = ui, show_parent = ui, name = "filemanager", path = "/home", paths = {}, path_items = {},
        _storyteller_home = {}, page = 1, item_table = {}, is_borderless = true,
        inner_dimen = { w = screen.w, h = screen.h }, title_bar = { dimen = { h = 140 } },
        page_info = class:new{height = 110}, return_button = class:new{}, content_group = class:new{},
        page_info_text = button, page_return_arrow = button, page_info_first_chev = button,
        page_info_left_chev = button, page_info_right_chev = button, page_info_last_chev = button,
        getBookInfo = function() return {been_opened = true, status = "reading"} end,
        item_group = { paintTo = noop, clear = function(t) for i = #t, 1, -1 do t[i] = nil end end },
    }
    ui.file_chooser = grid
    local menu_items = {}
    plugin:addToMainMenu(menu_items)
    -- This fixture counts ledge blits. The real grain painter has its own test.
    local theme = mods.kobo_theme or dofile(root .. "/patches/KoboTheme.lua")
    theme.shelfWood = nil
    local toggle = menu_items.library_grid_layout.sub_item_table[4]
    grid:_recalculateDimen()
    local function books(count, current)
        local items = {}
        for i = 1, count do
            local path = "/book" .. (count + 1 - i)
            items[i] = { path = path, text = path, is_file = true }
            present[path] = true
        end
        prefs.lastfile = current and items[current].path
        grid:switchItemTable(nil, items, 1)
        return items
    end
    return grid, books, prefs, toggle, present, manager, missing, screen
end

for _, renderer in ipairs{ false, {} } do
    local grid, books = setup(renderer)
    local items = books(12, 5)
    assert(grid.page_num == 1 and grid.layout[1][1].entry == items[1] and not grid._fern_current_entry)
end

local painted, success = {}, true
local grid, books, prefs, toggle, present, manager, missing, screen = setup({
    paint = function(item, bb, x, y)
        painted[#painted + 1] = {item, bb, x, y}
        if success == "error" then
            item._fern_current_painted = true
            error("paint failed")
        end
        return success
    end,
})
local function checkPages(n, current)
    local items = books(n, current)
    local cols, capacity = grid.nb_cols, grid.perpage
    local first = capacity - cols + 1
    assert(grid.page_num == 1 + math.ceil(math.max(0, n - first) / capacity))
    local index = 1
    for page = 1, grid.page_num do
        if page > 1 then grid:onNextPage() end
        local rows = grid.layout
        assert(grid.page == page and grid.item_table == items and grid.perpage == capacity)
        assert(grid._fern_current_entry == (page == 1 and items[current] or nil))
        local total = 0
        for r, row in ipairs(rows) do
            local inset = grid.item_group[2*r][1][1].width
            for _, item in ipairs(row) do
                if page == 1 and r == 1 then
                    assert(#row == 1 and item.entry == items[current] and item.entry.idx == current)
                    assert(inset == 52 and item.width == grid.inner_dimen.w - 2 * inset)
                    assert(item.height == grid._fern_current_height and item.dimen.h == item.height)
                    assert(grid.item_group[1].width == grid._fern_current_top and item.height <= 402)
                else
                    if index == current then index = index + 1 end
                    assert(inset == grid._library_grid_left and item.height == grid.item_height)
                    assert(item.entry == items[index] and item.entry.idx == index)
                    assert(item.entry.path == "/book" .. (n + 1 - index) and item.width == grid.item_width)
                    index = index + 1
                end
                total = total + 1
            end
        end
        assert(total == (page == 1 and math.min(first, n) or math.min(capacity, n - first - (page-2)*capacity)))
        grid:updateItems()
        assert(grid.page == page)
        grid:switchItemTable(nil, items, grid.path_items[grid.path])
        assert(grid.page == page and grid.layout[1][1].entry == rows[1][1].entry)
    end
    assert(index == n + 1 or index == current and index == n)
    grid:onFirstPage()
    assert(grid.layout[1][1].entry == items[current])
end
for _, dims in ipairs{ {4,3}, {3,2}, {8,8}, {5,2,true} } do
    local cols, rows, landscape = unpack(dims)
    if landscape then
        screen.w, screen.h = 1680, 1264
        grid.inner_dimen.w, grid.inner_dimen.h = screen.w, screen.h
        grid.nb_cols_landscape, grid.nb_rows_landscape = cols, rows
    else
        grid.nb_cols_portrait, grid.nb_rows_portrait = cols, rows
    end
    local first = cols * (rows - 1) + 1
    for _, n in ipairs{1, first, first+1, cols*rows, first+cols*rows, first+cols*rows+1, cols*rows*3+2} do
        for _, current in ipairs{1, math.ceil(n/2), n} do checkPages(n, current) end
    end
end
screen.w, screen.h = 1264, 1680
grid.inner_dimen.w, grid.inner_dimen.h = screen.w, screen.h
grid.nb_cols_portrait, grid.nb_rows_portrait = 4, 3
local items = books(12, 11)
local item = grid.layout[1][1]
local frame = item[1][1][1]
assert(not frame[1]._offset_x and frame[1].paintTo == mods["ui/widget/imagewidget"].paintTo)
assert(not item[1][1].ignore and frame.bordersize == 1)
assert(item.width == 1160 and item.width == item.dimen.w and item.height == 402 and item.dimen.h == 402)
assert(grid.item_dimen.w == grid.item_width and grid.item_dimen.h == grid.item_height)
local bb = {}
item:paintTo(bb, 42, 120)
assert(item._fern_current_painted and #painted == 1 and painted[1][1] == item and painted[1][2] == bb)
assert(item._fern_current_info.title == "Test title" and not item._fern_current_info.cover_bb)
assert(item[1].dimen.x == 42 and item[1].dimen.y == 120)
for _, event in ipairs{ "TapSelect", "HoldSelect" } do
    local rect = item.ges_events[event][1].range
    assert(rect.x == 42 and rect.y == 120 and rect.w == item.width and rect.h == item.height)
end
item:onTapSelect()
item:onHoldSelect()
assert(grid.tapped == items[11] and grid.held == items[11])
for _, result in ipairs{ false, "error" } do
    success = result
    item:paintTo(bb, 42, 120)
    assert(not item._fern_current_painted and frame.dimen.w == 10)
end
success = true
local regular = grid.layout[2][1]
regular:paintTo(bb, 0, 0)
assert(not regular._fern_current_painted and #painted == 3 and regular[1][1].ignore == "height")

for _, i in ipairs{1, 4, 8, 9, 11, 12} do
    grid:switchItemTable(nil, items, 1, {path = items[i].path})
    assert(grid.focus.entry == items[i] and grid.page == ((i >= 9 and i ~= 11) and 2 or 1))
end
grid:onLastPage()
local full = manager.full
assert(toggle.checked_func() and prefs.library_show_current_book == nil)
toggle.callback()
assert(not toggle.checked_func() and manager.full == full + 1)
local function ordinary()
    assert(not grid._fern_current_entry and grid.page == 1 and grid.page_num == 1 and grid.item_table == items)
    for i, entry in ipairs(items) do assert(grid.layout[math.ceil(i/4)][(i-1)%4+1].entry == entry) end
end
ordinary()
toggle.callback()
assert(toggle.checked_func() and grid.page_num == 2 and grid._fern_current_entry == items[11])
for _, state in ipairs{ {search_open=true}, {query="query"}, {search={}} } do
    grid._storyteller_home = state
    grid:updateItems(1, true)
    ordinary()
end
grid._storyteller_home = {}
grid.ui.selected_files = {}
grid:updateItems(1, true)
ordinary()
grid.ui.selected_files = nil
grid.path = "/home/sub"
grid:updateItems()
ordinary()
grid.path = "/home"
present[prefs.lastfile] = nil
grid:updateItems()
ordinary()
present[prefs.lastfile] = true
items[11].storyteller_book = {}
grid:updateItems()
ordinary()
items[11].storyteller_local = true
grid:updateItems()
assert(grid._fern_current_entry == items[11])
prefs.lastfile = "/elsewhere"
grid:updateItems()
ordinary()

-- Let the stock scheduled update replace its temporary cover.
prefs.lastfile = items[2].path
missing[prefs.lastfile] = true
grid:updateItems()
item = grid.layout[1][1]
assert(grid.items_to_update[1] == item)
item:paintTo(bb, 21, 77)
missing[prefs.lastfile] = nil
grid.items_update_action()
local _, region = manager.region()
assert(region.x == 21 and region.y == 77 and region.w == item.width and region.h == item.height)
assert(item.bookinfo_found and not item[1][1].ignore and not item[1][1][1][1]._offset_x)

prefs.library_home_background = "shelf-wood"
assert(grid._fern_hardcover and grid._fern_hardcover.depth)
prefs.library_hardcover = false -- count original ledges as one blit each
mods["ui/renderimage"].renderImageFile = function()
    return { getWidth = function() return screen.w end, getHeight = function() return screen.h end, free = noop }
end
local ledges = {}
bb.blitFrom = noop
bb.pmulalphablitFrom = function(_, _, _, y) ledges[#ledges+1] = y end
grid:updateItems()
grid.item_group:paintTo(bb, 0, 140)
assert(#ledges == 2 and ledges[1] == 140 + grid._fern_current_top + grid._fern_current_height
    + grid.item_height + grid._library_row_gap)
grid:onLastPage()
ledges = {}
grid.item_group:paintTo(bb, 0, 140)
assert(#ledges == 3 and ledges[1] == 140 + grid._library_grid_top + grid.item_height)
for n = 1, 2 do
    books(n, 1)
    ledges = {}
    grid.item_group:paintTo(bb, 0, 140)
    assert(#ledges == n-1, "only populated regular rows get a ledge below the current book")
end
print("Verified Home page boundaries, refresh, focus, selection, Search, toggle, shelves, gestures and delayed covers")
