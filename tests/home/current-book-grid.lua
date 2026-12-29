-- run-host:
-- covers: assets/home-backgrounds/* patches/2-clean-library-grid.lua patches/FernHardcover.lua
-- covers: patches/KoboTheme.lua
-- covers: patches/FernHills.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Show current book on Home: the last book opened gets the first row of the first page, and every other book
-- keeps its order, page, focus and gestures. The card itself is a stand-in here; current-book.lua draws it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local BB, k, home, settings, chooser, manager
local TOP = 140

local function scene(card)
    k = T.koreader({ ui = "stock", settings = { show_parent_folder = false } })
    BB, home, settings, manager = require("ffi/blitbuffer"), T.use("grid"), k.settings, k.ui.manager
    -- What the card's file gives the grid; false: the file is not there.
    local run = dofile
    function dofile(path) -- luacheck: ignore
        if not path:match("/FernCurrentBook%.lua$") then return run(path) end
        return card or error("no such file")
    end
    local FileChooser = require("ui/widget/filechooser")
    function FileChooser:moveFocusTo(x, y) self.focused = self.layout[y][x] end
    home.start()
    dofile = run -- luacheck: ignore
    local Theme = T.patch("KoboTheme")
    package.loaded.kobo_theme, Theme.shelfWood = Theme, nil -- a wood ledge is one blit here
    chooser = home.show()
    home.bars(TOP, 110)
end
-- Home with this many books, the last one first, so a book's name is not its place.
local function books(count, current)
    local items = {}
    for i = 1, count do
        local path = ("/library/book%d.epub"):format(count + 1 - i)
        items[i] = { path = path, text = path, is_file = true }
        home.files[path] = "file"
    end
    settings.lastfile = current and items[current].path
    chooser:switchItemTable(nil, items, 1)
    return items
end
-- The rows on the page, each a list of tiles, with its left margin.
local function pageRows()
    local rows, margins = {}, {}
    for i = 2, #chooser.item_group, 2 do
        local group, row = chooser.item_group[i][1], {}
        for j = 2, #group, 2 do row[#row + 1] = group[j] end
        rows[#rows + 1], margins[#margins + 1] = row, group[1].width
    end
    return rows, margins
end

for _, card in ipairs({ false, {} }) do -- not installed, or a file that is not the card
    scene(card)
    local items = books(12, 5)
    local name = card and "a broken card: " or "no card: "
    T.eq(chooser.page_num, 1, name .. "stock's pages")
    T.eq(home.tiles()[1].entry, items[1], name .. "stock's order")
    T.eq(chooser._fern_current_entry, nil, name .. "no current book")
end

local painted, answer = {}, true
scene({ paint = function(tile, bb, x, y)
    painted[#painted + 1] = { tile = tile, bb = bb, x = x, y = y }
    if answer == "error" then
        tile._fern_current_painted = true
        error("paint failed")
    end
    return answer
end })

-- Every book is on exactly one page, in order, around the row of the current book.
local function checkPages(count, current)
    local items = books(count, current)
    local columns, capacity = chooser.nb_cols, chooser.perpage
    local first = capacity - columns + 1
    local name = ("%d x %d, %d books, book %d: "):format(columns, chooser.nb_rows, count, current)
    T.eq(chooser.page_num, 1 + math.ceil(math.max(0, count - first) / capacity), name .. "pages")
    local index = 1
    for page = 1, chooser.page_num do
        if page > 1 then chooser:onNextPage() end
        T.check(chooser.page == page and chooser.item_table == items and chooser.perpage == capacity, name .. "page " .. page)
        T.eq(chooser._fern_current_entry, page == 1 and items[current] or nil, name .. "the card is on the first page only")
        local rows, margins = pageRows()
        local total = 0
        for r, row in ipairs(rows) do
            for _, tile in ipairs(row) do
                if page == 1 and r == 1 then
                    T.check(#row == 1 and tile.entry == items[current] and tile.entry.idx == current, name .. "the current book is alone in the first row")
                    T.check(margins[r] == 52 and tile.width == chooser.inner_dimen.w - 2 * 52, name .. "the card is as wide as the page")
                    T.check(tile.height == chooser._fern_current_height and tile.dimen.h == tile.height, name .. "height of the card")
                    T.check(chooser.item_group[1].width == chooser._fern_current_top and tile.height <= 402, name .. "place of the card")
                else
                    if index == current then index = index + 1 end
                    T.check(margins[r] == chooser._library_grid_left and tile.height == chooser.item_height
                        and tile.width == chooser.item_width, name .. "other books keep the grid")
                    T.check(tile.entry == items[index] and tile.entry.idx == index
                        and tile.entry.path == ("/library/book%d.epub"):format(count + 1 - index), name .. "book " .. index .. " follows")
                    index = index + 1
                end
                total = total + 1
            end
        end
        T.eq(total, page == 1 and math.min(first, count) or math.min(capacity, count - first - (page - 2) * capacity), name .. "a full page")
        chooser:updateItems()
        T.eq(chooser.page, page, name .. "drawing again stays on the page")
        chooser:switchItemTable(nil, items, chooser.path_items[chooser.path])
        T.check(chooser.page == page and pageRows()[1][1].entry == rows[1][1].entry, name .. "coming back to Home finds the page")
    end
    T.check(index == count + 1 or index == current and index == count, name .. "no book is left out")
    chooser:onFirstPage()
    T.eq(home.tiles()[1].entry, items[current], name .. "back on the first page")
end
for _, grid in ipairs({ { 4, 3 }, { 3, 2 }, { 8, 8 }, { 5, 2, true } }) do
    local columns, rows, landscape = unpack(grid)
    if landscape then chooser = home.rotate(true); home.bars(TOP, 110) end
    home.layout(columns, rows)
    local first = columns * (rows - 1) + 1
    for _, count in ipairs({ 1, first, first + 1, columns * rows, first + columns * rows, first + columns * rows + 1, columns * rows * 3 + 2 }) do
        for _, current in ipairs({ 1, math.ceil(count / 2), count }) do checkPages(count, current) end
    end
end

chooser = home.rotate(false)
home.bars(TOP, 110)
home.layout(4, 3)
local items = books(12, 11)
local tile = home.tiles()[1]
local canvas = BB.new(1264, 1680, BB.TYPE_BB8)
do -- The card: its size, its painter, a tap and a hold.
    local frame = tile[1][1][1]
    T.eq(frame[1].paintTo, require("ui/widget/imagewidget").paintTo, "the card's cover has no binding")
    T.eq(frame[1]._offset_x or 0, 0, "and is not cropped at its sides")
    T.check(not tile[1][1].ignore and frame.bordersize == require("ui/size").border.thin, "the card is not a tile of the grid")
    T.check(tile.width == 1160 and tile.width == tile.dimen.w and tile.height == 402 and tile.dimen.h == 402, "size of the card")
    T.check(chooser.item_dimen.w == chooser.item_width and chooser.item_dimen.h == chooser.item_height, "the grid gets its tile size back")
    tile:paintTo(canvas, 42, 120)
    T.check(tile._fern_current_painted and #painted == 1 and painted[1].tile == tile and painted[1].bb == canvas, "the card paints itself")
    T.eq(tile._fern_current_info.title, "book2", "it has the title")
    T.eq(tile._fern_current_info.cover_bb, nil, "and no second copy of the cover")
    T.check(tile[1].dimen.x == 42 and tile[1].dimen.y == 120, "it knows where it is")
    for _, event in ipairs({ "TapSelect", "HoldSelect" }) do
        local range = tile.ges_events[event][1].range
        T.eq(("%d %d %d %d"):format(range.x, range.y, range.w, range.h), "42 120 1160 402", event .. " works on the whole card")
    end
    local tapped, held
    function chooser:onMenuSelect(entry) tapped = entry end
    function chooser:onMenuHold(entry) held = entry end
    tile:onTapSelect()
    tile:onHoldSelect()
    T.check(tapped == items[11] and held == items[11], "a tap and a hold reach the current book")
    chooser.onMenuSelect, chooser.onMenuHold = nil, nil
    for _, result in ipairs({ false, "error" }) do -- the card gives up, or fails
        answer, frame.dimen = result, nil
        tile:paintTo(canvas, 42, 120)
        T.check(not tile._fern_current_painted and frame.dimen, "stock's tile is painted instead: " .. tostring(result))
    end
    answer = true
    local regular = pageRows()[2][1]
    regular:paintTo(canvas, 0, 0)
    T.check(not regular._fern_current_painted and #painted == 3 and regular[1][1].ignore == "height", "other books are painted as covers")
end
for _, i in ipairs({ 1, 4, 8, 9, 11, 12 }) do
    chooser:switchItemTable(nil, items, 1, { path = items[i].path })
    T.eq(chooser.focused.entry, items[i], "focus on book " .. i)
    T.eq(chooser.page, (i >= 9 and i ~= 11) and 2 or 1, "and its page: " .. i)
end

do -- When Home shows no current book: the switch, Search, Select books, folders, and books not on the Kobo.
    local function fulls()
        local count = 0
        for _, refresh in ipairs(k.ui.refreshes) do if refresh.mode == "full" then count = count + 1 end end
        return count
    end
    local function ordinary(name)
        T.check(not chooser._fern_current_entry and chooser.page == 1 and chooser.page_num == 1 and chooser.item_table == items,
            name .. ": one ordinary page")
        for i, shown in ipairs(home.tiles()) do T.eq(shown.entry, items[i], name .. ": book " .. i .. " in order") end
        T.eq(#home.tiles(), 12, name .. ": every book")
    end
    chooser:onLastPage()
    local before, toggle = fulls(), home.menu().library_grid_layout.sub_item_table[4]
    T.check(toggle.checked_func() and settings.library_show_current_book == nil, "on by default")
    toggle.callback()
    T.check(not toggle.checked_func(), "switched off")
    T.eq(fulls(), before + 1, "with one full refresh")
    ordinary("off")
    toggle.callback()
    T.check(toggle.checked_func() and chooser.page_num == 2 and chooser._fern_current_entry == items[11], "on again")
    for name, state in pairs({ ["Search open"] = { search_open = true }, ["a query"] = { query = "query" }, ["results"] = { search = {} } }) do
        chooser._storyteller_home = state
        chooser:updateItems(1, true)
        ordinary(name)
    end
    chooser._storyteller_home = nil
    chooser.ui.selected_files = {}
    chooser:updateItems(1, true)
    ordinary("Select books")
    chooser.ui.selected_files = nil
    chooser.path = "/library/sub"
    chooser:updateItems()
    ordinary("a folder")
    chooser.path = "/library"
    home.files[settings.lastfile] = nil
    chooser:updateItems()
    ordinary("the file is gone")
    home.files[settings.lastfile] = "file"
    items[11].storyteller_book = {}
    chooser:updateItems()
    ordinary("a Storyteller book that is not on the Kobo")
    items[11].storyteller_local = true
    chooser:updateItems()
    T.eq(chooser._fern_current_entry, items[11], "a downloaded Storyteller book can be the current book")
    settings.lastfile = "/elsewhere"
    chooser:updateItems()
    ordinary("a book from another folder")
end

do -- A cover that comes later refreshes the card where it was painted.
    settings.lastfile = items[2].path
    home.covers[settings.lastfile] = false
    chooser:updateItems()
    tile = home.tiles()[1]
    T.eq(chooser.items_to_update[1], tile, "the card waits for its cover")
    tile:paintTo(canvas, 21, 77)
    home.covers[settings.lastfile] = nil
    k.ui.advance(1)
    local mode, region
    for _, refresh in ipairs(k.ui.refreshes) do
        if type(refresh.mode) == "function" then mode, region = refresh.mode() end
    end
    T.eq(mode, "ui", "a calm refresh")
    T.eq(("%d %d %d %d"):format(region.x, region.y, region.w, region.h), ("21 77 %d %d"):format(tile.width, tile.height), "of the card only")
    T.check(tile.bookinfo_found and not tile[1][1].ignore, "the late cover does not turn the card into a tile")
    T.eq(tile[1][1][1][1]._offset_x or 0, 0, "nor crop it at its sides")
end

do -- Shelves: none under the card, one under each row that has books.
    settings.library_home_background = "shelf-wood"
    T.check(chooser._fern_hardcover and chooser._fern_hardcover.depth, "Hardcover is on by default")
    settings.library_hardcover = false
    chooser:updateItems()
    local ledges
    local buffer = { blitFrom = function() end, pmulalphablitFrom = function(_, _, _, y) ledges[#ledges + 1] = y end }
    local function shelves() ledges = {}; package.loaded.kobo_library_shelves.paint(chooser, buffer, 0, TOP) end
    shelves()
    T.eq(#ledges, 2, "two rows of books, two ledges")
    T.eq(ledges[1], TOP + chooser._fern_current_top + chooser._fern_current_height + chooser.item_height
        + chooser._library_row_gap, "the first ledge is below the first row of books")
    chooser:onLastPage()
    shelves()
    T.eq(#ledges, 3, "a page without the card has a ledge for each row")
    T.eq(ledges[1], TOP + chooser._library_grid_top + chooser.item_height, "from the first row on")
    for count = 1, 2 do
        books(count, 1)
        shelves()
        T.eq(#ledges, count - 1, "only populated regular rows get a ledge below the current book")
    end
end
T.finish()
