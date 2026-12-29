-- run-host:
-- covers: assets/home-backgrounds/catalog.lua patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHills.lua patches/KoboTheme.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The cover grid on Home and in folders, on stock's own FileManager and Cover browser: size and place of
-- every cover, cropping, late covers, page turns and the up arrow. Its settings are in grid-settings.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local BB

-- A new Fern with 14 books on Home, 14 in a folder and flat covers, which are simpler to measure.
local function scene(settings)
    settings = settings or {}
    if settings.library_hardcover == nil then settings.library_hardcover = false end
    settings.show_parent_folder = false
    local k = T.koreader({ ui = "stock", settings = settings })
    BB = require("ffi/blitbuffer")
    local home = T.use("grid")
    home.addBooks(14)
    home.addBooks(14, "/library/child")
    return k, home
end
local function cover(tile) return tile._underline_container[1][1][1] end
local function near(a, b, slack) return math.abs(a - b) <= (slack or 1) end

do -- Every number of columns, in a folder: one gap between covers, equal margins, centered rows.
    local k, home = scene()
    home.start()
    local chooser = home.show("/library/child")
    T.eq(chooser.nb_cols_portrait .. " x " .. chooser.nb_rows_portrait, "4 x 3", "portrait grid defaults to four by three")
    for columns = 3, 8 do
        local grid, name = home.layout(columns, 2), columns .. " columns: "
        T.eq(grid.item_margin, k.screen:scaleBySize(8), name .. "default Cover spacing")
        T.eq(grid.perpage, columns * 2, name .. "books per page")
        T.eq(grid.page_num, math.ceil(#grid.item_table / (columns * 2)), name .. "pages")
        T.eq(#grid.item_group[2][1], 2 * columns + 1, name .. "books in the first row, with a space around each")
        T.check(grid.item_width * columns + grid.item_margin * (columns + 1) <= grid.inner_dimen.w, name .. "the row fits")
        local rail = grid.inner_dimen.w - grid.item_width * columns - grid.item_margin * (columns - 1)
        T.check(near(rail, 2 * grid._library_grid_left), name .. "equal side margins")
        T.eq(grid.item_group[2][1][1].width, grid._library_grid_left, name .. "the row starts at the margin")
        local free = grid.inner_dimen.h - grid.others_height - grid.item_height * 2 - grid.item_margin
        T.check(near(free, 2 * grid.item_group[1].width), name .. "rows are centered between the bars")
    end
    local grid = home.layout(3, 2)
    -- (1264 - 2 x 34 for Side margins - 2 x 17 for Cover spacing) / 3, and 3:2 of it.
    T.eq(("%d %d %d"):format(grid.item_margin, grid.item_width, grid.item_height), "17 387 580", "tile size at 3 x 2")

    local tile = home.tiles()[1]
    local container = tile._underline_container
    T.eq(container[1][1].bordersize, 0, "no border around a cover")
    T.eq(container[1][1].width, cover(tile).width, "the frame is as wide as the cover")
    T.eq(container[1].dimen.h, grid.item_height, "a cover keeps the full row height")
    T.eq(container[1].ignore, "height", "covers line up at the top of the row")

    -- Reading a page never asks whether a book is in a collection: folders show no star.
    local lookups, collections = 0, require("readcollection")
    local isFileInCollections = collections.isFileInCollections
    function collections.isFileInCollections(...) lookups = lookups + 1; return isFileInCollections(...) end
    local canvas = BB.new(1264, 1680, BB.TYPE_BB8)
    tile:paintTo(canvas, 12, 22)
    T.eq(lookups, 0, "painting a cover does not look at collections")
    tile:update()
    T.eq(container[1][1].bordersize, 0, "an updated cover still has no border")
end

do -- Covers of six shapes: near 2:3 fills the space, others keep their shape. No cover is ever stretched.
    local k, home = scene()
    local shapes = { { 625, 1000 }, { 600, 900 }, { 700, 1000 }, { 750, 1000 }, { 900, 900 }, { 1200, 600 } }
    home.addBooks(6, "/library/shapes")
    for i, shape in ipairs(shapes) do home.covers["/library/shapes/book0" .. i .. ".epub"] = shape end
    home.start()
    home.show("/library/shapes")
    local grid = home.layout(3, 2)
    for i, tile in ipairs(home.tiles()) do
        local shape = shapes[i]
        local name, art = shape[1] .. " x " .. shape[2] .. ": ", cover(tile)
        local size = art:getSize()
        T.check(size.w <= grid.item_width and size.h <= grid.item_height, name .. "the cover fits its space")
        if i <= 4 then
            T.eq(size.w, math.floor(grid.item_height * 2 / 3), name .. "nearby portrait ratio fills the width")
            T.eq(size.h, grid.item_height, name .. "nearby portrait ratio fills the height")
            T.check(art._offset_x >= 0 and art._offset_y >= 0, name .. "cropped from the middle")
            T.check(near(art._bb:getWidth(), art._bb:getHeight() * shape[1] / shape[2], 3), name .. "cover was not stretched")
        else
            T.check(near(size.w, size.h * shape[1] / shape[2], 2), name .. "outlier cover keeps its shape")
            T.check(art._bb:getWidth() == size.w and art._bb:getHeight() == size.h, name .. "outlier cover is not cropped")
        end
        -- Focus changes nothing that is drawn: no bar under the cover, not even one pixel.
        tile:onFocus()
        local underline = tile._underline_container
        T.check(underline.linesize == 0 and underline.padding == 0, name .. "focused cover has no bar")
        local canvas = BB.new(grid.item_width + 20, grid.item_height + 40, BB.TYPE_BB8)
        canvas:fill(BB.COLOR_WHITE)
        tile:paintTo(canvas, 9, 17) -- the cover itself is black
        local left = 9 + math.floor((grid.item_width - size.w) / 2)
        local function black(x, y) return canvas:getPixel(x, y):getColor8().a == 0 end
        T.check(black(left, 17) and not black(left - 1, 17) and not black(left, 16), name .. "top left corner is square and in place")
        T.check(black(left + size.w - 1, 17) and not black(left + size.w, 17), name .. "top right corner is square")
        T.check(black(left, 16 + size.h) and not black(left, 17 + size.h), name .. "bottom left corner is square, no bar below")
        T.check(black(left + size.w - 1, 16 + size.h), name .. "bottom right corner is square")
        tile:onUnfocus()
        canvas:free()
    end
end

do -- A cover Fern reads later appears in place, and a selected book is dimmed.
    local k, home = scene()
    home.addBooks(1, "/library/late")
    local path = "/library/late/book01.epub"
    home.covers[path] = false
    home.start()
    home.show("/library/late")
    local tile = home.tiles()[1]
    T.check(not tile.bookinfo_found, "the cover is not there yet")
    T.eq(tile._underline_container.linesize, 0, "loading cover has no bar")
    home.covers[path] = nil
    k.ui.advance(1)
    T.check(tile.bookinfo_found, "the cover arrives with stock's update")
    T.eq(tile._underline_container.linesize, 0, "a late cover has no bar")
    T.eq(tile._underline_container[1].ignore, "height", "a late cover keeps the layout")
    tile.entry.dim = true
    tile:update()
    T.check(tile._underline_container[1][1].dim, "a selected book is dimmed")

    home.files["/library/late/sub"] = "directory"
    home.show("/library"); home.show("/library/late")
    local folder = home.tiles()[1]
    T.check(folder.is_directory, "a folder comes first")
    T.eq(folder._underline_container[1].bordersize, 0, "a folder has no border")
end

do -- Tap a cover, then up from a folder.
    local k, home = scene()
    home.start()
    local chooser = home.show("/library/child")
    local opened
    function chooser:onFileSelect(item) opened = item.path end
    home.tiles()[1]:onTapSelect()
    T.eq(opened, "/library/child/book01.epub", "a tap opens that book")

    local function arrow() return chooser.return_button[2] end
    T.eq(arrow().icon, "chevron.up", "a folder has an up arrow in the pager")
    arrow().callback()
    T.eq(chooser.path, "/library", "the up arrow goes to the folder above")
    chooser:changeToPath("/")
    T.eq(arrow(), chooser.page_return_arrow, "no up arrow at the top")
    k.settings.lock_home_folder = true
    chooser:changeToPath("/library")
    T.eq(arrow(), chooser.page_return_arrow, "no up arrow in a locked Home folder")
    chooser:changeToPath("/library/child")
    T.eq(arrow().icon, "chevron.up", "up arrow below a locked Home folder")
    k.settings.show_parent_folder = true
    chooser:updatePageInfo()
    T.eq(arrow(), chooser.page_return_arrow, "no up arrow when the folder above is in the list")
end

do -- Swipe up and down turn pages, unless the setting is off. Sideways stays stock's.
    local k, home = scene()
    home.start()
    local chooser = home.show()
    local swipe = function(direction) home.manager.instance:onSwipeFM({ direction = direction }) return chooser.page end
    T.eq(chooser.page_num, 2, "Home has two pages")
    T.eq(swipe("north"), 2, "swipe up: next page")
    T.eq(swipe("south"), 1, "swipe down: previous page")
    T.eq(swipe("west"), 2, "swipe left: stock's next page")
    swipe("east")
    k.settings.library_grid_vertical_swipe = false
    T.eq(swipe("north"), 1, "switched off: swipe up does nothing")
    k.settings.library_grid_vertical_swipe = nil
    home.files["/library/empty"] = "directory"
    chooser:changeToPath("/library/empty")
    T.eq(swipe("south"), 1, "an empty folder stays where it is")
end

do -- History keeps stock's own tiles.
    local k, home = scene()
    home.cover_settings.history_display_mode = "mosaic_image"
    home.start()
    home.show()
    require("readhistory").hist = { { file = "/library/book01.epub", text = "book1", mandatory = "", time = 1 } }
    local history = home.manager.instance.history
    history:onShowHist()
    local menu = history.booklist_menu
    T.eq(menu.item_margin, k.screen:scaleBySize(10), "History keeps stock's spacing")
    local tile = menu.layout[#menu.layout][1]
    T.eq(tile._underline_container[1][1].bordersize, require("ui/size").border.thin, "History keeps the border")
    local lookups, collections = 0, require("readcollection")
    function collections.isFileInCollections() lookups = lookups + 1; return false end
    tile:paintTo(BB.new(1264, 1680, BB.TYPE_BB8), 0, 0)
    T.eq(lookups, 1, "and the star of a book in a collection")
end

-- The artwork reaches all four corners, with old corner settings still in the file and with Hardcover on.
do
    local k, home = scene({ library_grid_radius = 18, library_grid_radius_landscape = 12 })
    home.start()
    home.show()
    for _, case in ipairs({ { true, false }, { false, false }, { false, true }, { true, true } }) do
        for _, path in ipairs({ "/library", "/library/child" }) do
            local hardcover, landscape = case[1], case[2]
            k.settings.library_hardcover = hardcover
            local name = ("%s, %s, %s: "):format(hardcover and "Hardcover" or "flat", landscape and "landscape" or "portrait", path)
            local chooser = home.rotate(landscape)
            chooser:changeToPath(path)
            chooser:updateItems()
            local binding = chooser._fern_hardcover
            T.eq(binding ~= nil, hardcover, name .. "the binding follows the setting")
            local back, front
            if binding then -- only the artwork
                back, front = binding.back, binding.front
                binding.back, binding.front = function() end, function() end
            end
            local art = cover(home.tile(path .. "/book01.epub"))
            local size = art:getSize()
            local canvas = BB.new(size.w + 2, size.h + 2, BB.TYPE_BB8)
            canvas:fill(BB.COLOR_WHITE)
            art:paintTo(canvas, 1, 1)
            local black = 0
            for _, x in ipairs({ 1, size.w }) do
                for _, y in ipairs({ 1, size.h }) do
                    if canvas:getPixel(x, y):getColor8().a == 0 then black = black + 1 end
                end
            end
            T.eq(black, 4, name .. "the artwork reaches all four corners")
            T.eq(canvas:getPixel(0, 0):getColor8().a, 255, name .. "nothing outside the cover")
            canvas:free()
            if binding then binding.back, binding.front = back, front end
        end
    end
end
T.finish()
