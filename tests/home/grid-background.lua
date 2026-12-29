-- run-host:
-- covers: assets/home-backgrounds/* patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/KoboTheme.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Home background and Show shelves: the choices, one shared crop behind status bar, covers and Home footer,
-- the place of every ledge in every grid, Hardcover on its ledge, and shelves that follow the palette.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local BB, k, home, settings, chooser, Theme
local paintShelves, paintStrip -- the painters of Home, without the covers on top
local decoded, freed, crops, tones, commands

-- Images as tables, so the test sees which file they came from, how they were cut and who freed them.
local function image(file, w, h)
    local self = { file = file, w = w, h = h }
    function self.getWidth() return w end
    function self.getHeight() return h end
    function self.getType() return BB.TYPE_BBRGB32 end
    function self.free() freed = freed + 1 end
    function self.viewport(_, x, y, vw, vh)
        T.check(x >= 0 and y >= 0 and x + vw <= w and y + vh <= h, "the crop is inside the picture")
        T.check(math.abs(x - (w - vw) / 2) < 1 and math.abs(y - (h - vh) / 2) < 1, "the crop is in the middle")
        return { crop_of = file, w = vw, h = vh }
    end
    function self.multiplyRectRGB(_, x, y, tw, th, color)
        T.check(x == 0 and y == 0 and tw == w and th == h, "the whole image is toned")
        tones[#tones + 1] = ("%02x%02x%02x"):format(color.r, color.g, color.b)
    end
    return self
end
-- What the painters blit, in order.
local buffer = {}
function buffer:blitFrom(source, x, y, from_x, from_y, w, h)
    T.check(source and from_x >= 0 and from_y >= 0, "a blit has a source")
    commands[#commands + 1] = { x = x, y = y, w = w, h = h, from_x = from_x, from_y = from_y, source = source }
end
buffer.pmulalphablitFrom = buffer.blitFrom

local function scene(options)
    options = options or {}
    k = T.koreader({ ui = "stock", settings = { kobo_theme_shelves = false, library_hardcover = options.hardcover or false, show_parent_folder = false } })
    BB, home, settings = require("ffi/blitbuffer"), T.use("grid"), k.settings
    decoded, freed, crops, tones, commands = {}, 0, {}, {}, {}
    home.addBooks(options.books or 8)
    if options.folder then home.addBooks(8, "/library/child") end
    home.start()
    local images = require("ui/renderimage")
    if not options.real_images then
        local scale, read = images.scaleBlitBuffer, images.renderImageFile
        function images:scaleBlitBuffer(bb, width, height, ...)
            if type(bb) ~= "table" then return scale(self, bb, width, height, ...) end
            T.check(math.abs(bb.w - bb.h * width / height) < 2, "the picture is not stretched")
            crops[#crops + 1] = bb
            return image(bb.crop_of, width, height)
        end
        function images:renderImageFile(path, _, width, height)
            local name, found = path:match("([^/]+)$"), read(self, path, _, 1, 1)
            decoded[#decoded + 1] = name
            return found and image(name, width or 768, height or 912)
        end
    end
    Theme = T.patch("KoboTheme")
    package.loaded.kobo_theme = Theme
    Theme.shelfWood = nil -- the picture of a wood ledge; the drawn one is in hardcover.lua
    chooser = home.show()
    paintShelves, paintStrip = package.loaded.kobo_library_shelves.paint, package.loaded.kobo_home_background.paintStrip
end
local TOP = 140 -- where the covers start on the buffer
local function paint(grid) paintShelves(grid or chooser, buffer, 0, TOP); return commands end
local function repaint(grid) commands = {}; return paint(grid) end
-- An earlier choice stored the material and the ledge in one setting.
local function preset(key)
    settings.library_show_shelves, settings.library_shelf_style = nil, nil
    settings.library_home_background = key
    chooser:updateItems()
end
do -- The choices, and what a new install has.
    scene()
    local menu = home.menu()
    local background, show, style = menu.library_home_background, menu.library_show_shelves, menu.library_shelf_style
    T.eq(background.text, "Home background", "title")
    local groups = background.sub_item_table
    T.eq(#groups, 4, "four groups")
    T.eq(groups[1].text, "Off", "first choice")
    T.check(not groups[1].checked_func(), "Off is not the default")
    T.eq(#groups[2].sub_item_table, 9, "nine styles in the first group")
    T.eq(#groups[3].sub_item_table, 9, "nine styles in the second group")
    for i = 2, 3 do
        for _, choice in ipairs(groups[i].sub_item_table) do T.eq(#choice.sub_item_table, 4, choice.text .. ": four pictures") end
    end
    T.eq(groups[4].text, "Solid colors & grain", "last group")
    T.eq(#groups[4].sub_item_table, 5, "five surfaces")
    T.check(groups[4].sub_item_table[1].checked_func(), "Wood is the default")
    T.eq(background.mandatory_func(), "Wood", "the row names the choice")
    T.check(show.checked_func() and style.enabled_func(), "Show shelves is on by default")
    T.eq(#style.sub_item_table, 5, "two styles and three finishes")
    T.eq(style.mandatory_func(), "Wood", "Shelf style names the choice")
    T.check(style.sub_item_table[1].checked_func(), "Wood ledges by default")
    local wood_color, grain, angle = unpack(style.sub_item_table, 3, 5)
    T.check(wood_color.enabled_func() and grain.enabled_func(), "wood has a color and a grain")
    T.eq(wood_color.mandatory_func(), "Soft walnut", "default Wood color")
    T.eq(wood_color.sub_item_table[1].text, "Honey oak", "first Wood color")
    T.eq(grain.mandatory_func(), "Clear", "default Grain visibility")
    T.eq(angle.mandatory_func(), "Deeper", "default Shelf angle")
    for _, key in ipairs({ "library_home_background", "library_show_shelves", "library_shelf_style" }) do
        T.eq(settings[key], nil, "looking at the menu saves nothing: " .. key)
    end
end

do -- A palette changes ledges, never the picture behind them.
    scene()
    Theme.set("shelves", true)
    local choices = home.menu().library_home_background.sub_item_table[4].sub_item_table
    for _, show in ipairs{ false, true } do
        settings.library_show_shelves = show
        for _, item in ipairs(choices) do
            item.callback()
            tones = {}
            repaint()
            local key = settings.library_home_background
            T.eq(commands[1].source.file, key .. ".jpg", "keep " .. key .. " with shelves " .. tostring(show))
            T.eq(#tones, show and 1 or 0, "tone only the ledge")
        end
    end
end

do -- Every picture offered is there, and is a whole JPEG or PNG file.
    scene({ books = 0 })
    local menu, choices = home.menu(), {}
    local groups = menu.library_home_background.sub_item_table
    for i = 2, 3 do
        for _, style in ipairs(groups[i].sub_item_table) do
            for _, picture in ipairs(style.sub_item_table) do choices[#choices + 1] = picture end
        end
    end
    for _, surface in ipairs(groups[4].sub_item_table) do choices[#choices + 1] = surface end
    for _, ledges in ipairs({ 1, 2 }) do choices[#choices + 1] = menu.library_shelf_style.sub_item_table[ledges] end
    local seen = {}
    for i, choice in ipairs(choices) do
        choice.callback()
        repaint()
        T.eq(#commands, 1 + chooser.nb_rows, ("choice %d, %s: a picture and its ledges"):format(i, choice.text))
        for _, path in ipairs(home.decoded) do seen[path] = true end
    end
    local count = 0
    for path in pairs(seen) do
        count = count + 1
        local file = assert(io.open(path, "rb"))
        local bytes = file:read("*a")
        file:close()
        local png = path:match("%.png$")
        T.check(bytes:sub(1, png and 8 or 3) == (png and "\137PNG\r\n\26\n" or "\255\216\255"), path:match("[^/]+$") .. " starts as such a file does")
        T.check(bytes:sub(png and -8 or -2) == (png and "IEND\174B`\130" or "\255\217"), path:match("[^/]+$") .. " is not cut off")
    end
    T.eq(count, #choices, "each choice has its own picture")
end

do -- Every page of Home is drawn with one full refresh.
    scene({ books = 14 })
    local function fulls()
        local count = 0
        for _, refresh in ipairs(k.ui.refreshes) do
            if refresh.widget == home.manager.instance and refresh.mode == "full" then count = count + 1 end
        end
        return count
    end
    local before = fulls()
    chooser:updateItems()
    T.eq(fulls(), before + 1, "first page: one full refresh")
    chooser.page = 2
    chooser:updateItems()
    T.eq(fulls(), before + 2, "second page: one full refresh")
end

do -- One picture behind status bar, covers and Home footer, read and cropped once. Only on Home.
    scene({ folder = true })
    home.bars(140, 110)
    local w, h = 1264, 1680
    local groups = home.menu().library_home_background.sub_item_table
    local paper = groups[2].sub_item_table[1].sub_item_table[1]
    settings.library_show_shelves = false
    chooser:changeToPath("/library/child")
    decoded = {}
    paper.callback()
    T.check(paper.checked_func(), "the choice is checked")
    T.check(not paintStrip(buffer, 0, 0, w, 140, false), "no picture behind the status bar of a folder")
    paint()
    T.check(#commands == 0 and #decoded == 0, "no picture in folders")
    chooser:changeToPath("/library")
    home.bars(140, 110)
    local refreshes = #k.ui.refreshes
    T.check(paintStrip(buffer, 0, 0, w, 140, false), "Home: behind the status bar")
    paint()
    T.check(paintStrip(buffer, 0, h - 110, w, 110, true), "Home: behind the Home footer")
    for i, part in ipairs({ { 0, 140, "status bar" }, { 140, h - 250, "covers" }, { h - 110, 110, "Home footer" } }) do
        local blit, name = commands[i], part[3] .. ": "
        T.eq(("%d %d %d %d"):format(blit.x, blit.y, blit.w, blit.h), ("0 %d %d %d"):format(part[1], w, part[2]), name .. "place")
        T.eq(blit.from_x .. " " .. blit.from_y, "0 " .. part[1], name .. "the same place in the picture")
        T.eq(blit.source, chooser._library_background.image, name .. "one shared picture")
        T.check(blit.source.w == w and blit.source.h == h, name .. "as large as the screen")
    end
    T.check(not paintStrip(buffer, 0, 0, w - 1, 140, false), "a bar of another width gets no picture")
    T.check(paintStrip(buffer, 5, 9, w, 140, false), "the status bar can be painted elsewhere")
    T.eq(commands[4].from_y, 0, "and still starts at the top of the picture")
    paint()
    T.eq(#commands, 5, "every paint is one blit")
    T.eq(#decoded, 1, "the picture is read once")
    T.eq(#k.ui.refreshes, refreshes, "painting asks for no refresh")
    home.tile("/library/book01.epub")._underline_container[1][1][1]:paintTo(buffer, 40, 180)
    T.eq(#commands, 6, "a square cover is one blit")
    T.check(commands[6].source ~= chooser._library_background.image, "and leaves the Home background alone")

    preset("shelf-wood") -- an earlier choice, with shelves
    repaint()
    T.eq(#decoded, 3, "the surface and its ledge are read")
    T.eq(freed, 3, "the old picture and both sources are freed")
    T.eq(#commands, 1 + chooser.nb_rows, "the surface and a ledge for each row")
    for row = 1, chooser.nb_rows do
        T.eq(commands[row + 1].y, TOP + chooser._library_grid_top + row * chooser.item_height
            + (row - 1) * chooser._library_row_gap, "ledge " .. row .. " is below its row")
    end
    k.screen.night_mode = true
    commands = {}
    T.check(not paintStrip(buffer, 0, 0, w, 140, false), "Night mode: no picture behind the status bar")
    paint()
    T.eq(#commands, 0, "Night mode keeps the default background")
    T.eq(freed, 5, "Night mode frees the surface and the ledge")
    k.screen.night_mode = false

    home.corrupt["m9-4.jpg"] = true
    settings.library_home_background = "m9-4"
    T.check(not paintStrip(buffer, 0, 0, w, 140, false), "an unreadable picture paints nothing")
    paint(); paint()
    T.eq(#commands, 0, "an unreadable picture leaves the plain background")
    T.eq(#decoded, 4, "an unreadable picture is tried once")
    groups[1].callback()
    T.check(groups[1].checked_func(), "Off is checked")
    T.check(not paintStrip(buffer, 0, h - 110, w, 110, true), "Off: nothing behind the Home footer")
    T.eq(#crops, 2, "both pictures were cropped, none stretched")
    settings.library_show_shelves = true
    settings.library_home_background = "m9-4"
    chooser:updateItems()
    commands = {}
    T.check(not paintStrip(buffer, 0, 0, w, 140, false), "still no picture")
    paint()
    T.eq(#commands, chooser.nb_rows, "shelves still paint when the background picture is unavailable")
end

do -- 84 cover grids: ledges have even space above and below, and short covers stand on them.
    scene({ books = 6 })
    home.covers["/library/book06.epub"] = { 6000, 600 }
    for _, orientation in ipairs({ "portrait", "landscape" }) do
        chooser = home.rotate(orientation == "landscape")
        home.bars(140, 110)
        local w, h = k.screen:getWidth(), k.screen:getHeight()
        for columns = 3, 8 do
            for rows = 2, 8 do
                local name = ("%s %d x %d: "):format(orientation, columns, rows)
                chooser["nb_cols_" .. orientation], chooser["nb_rows_" .. orientation] = columns, rows
                preset("shelf-wood")
                repaint()
                local standard = assert(commands[2])
                local left, width = chooser._library_grid_left, chooser.item_width
                local after = h - chooser.others_height - (commands[#commands].y - TOP) - standard.h
                T.check(math.abs(after - chooser._library_grid_top) <= 1 and after >= k.screen:scaleBySize(12),
                    name .. "the last ledge clears the Home footer by the same amount as the status bar")
                local before, surface = #decoded, commands[1].source
                T.check(paintStrip(buffer, 0, h - 110, w, 110, true), name .. "the Home footer has the surface")
                T.check(commands[#commands].from_y == h - 110 and commands[#commands].source == surface, name .. "the same surface")
                T.check(paintStrip(buffer, 0, 0, w, 140, false) and #decoded == before, name .. "nothing is read again")

                preset("shelf-wood-roomy")
                T.check(chooser._library_grid_left == left and chooser.item_width == width, name .. "both old presets have one grid")
                local tile = home.tile("/library/book06.epub")
                local box = tile._underline_container[1]
                local art = box[1][1]:getSize()
                T.check(art.h < chooser.item_height, name .. "the wide cover is short")
                local bottom
                box[1].paintTo = function(_, _, _, y) bottom = y + art.h end
                repaint()
                T.eq(#commands, 1 + rows, name .. "a ledge for each row")
                local ledge, last = commands[2], commands[#commands]
                T.eq(chooser._library_row_gap, ledge.h + chooser.item_margin, name .. "rows are a ledge and a gap apart")
                T.eq(chooser.item_height + chooser._library_row_gap, commands[3].y - ledge.y, name .. "ledges are a row apart")
                if #chooser.item_group >= 5 then
                    T.eq(chooser.item_group[3].width, chooser._library_row_gap, name .. "stock row span must match the painted ledges")
                end
                local below = TOP + chooser.inner_dimen.h - chooser.others_height - last.y - last.h
                T.check(below >= 0 and math.abs(below - chooser._library_grid_top) <= 1, name .. "even space above and below")
                T.check(ledge.x == standard.x and ledge.w == standard.w, name .. "both old presets use the same inset ledge")
                T.check(ledge.x < chooser._library_grid_left and ledge.x * 2 + ledge.w == w,
                    name .. "ledge must remain centered and reach the outer covers")
                local book_row = math.floor(5 / columns) + 1
                local top = TOP + chooser._library_grid_top + (book_row - 1) * (chooser.item_height + chooser._library_row_gap)
                box:paintTo(buffer, 45, top)
                T.eq(bottom, commands[book_row + 1].y, name .. "short book must sit on its ledge")

                local row_width = chooser.item_width
                chooser.path = "/library/child" -- the same page as a folder
                repaint()
                box:paintTo(buffer, 45, top)
                T.eq(bottom, top + art.h, name .. "folders keep standard book alignment")
                chooser:updateItems()
                T.eq(chooser._library_row_gap, chooser.item_margin, name .. "folders have no ledges")
                T.eq(row_width, math.floor(chooser.item_width * 0.96), name .. "Home covers are a little smaller")
                chooser.path = "/library"
            end
        end
    end

    settings.library_grid_side_margin = 0
    preset("shelf-wood-roomy")
    repaint()
    T.check(commands[2].x <= chooser._library_grid_left, "inset reduces safely when side margins are narrow")
    home.corrupt["shelf-mono-ledge.png"] = true
    preset("shelf-mono")
    repaint()
    T.check(#commands == 1 and chooser._library_background.image and not chooser._library_background.ledge,
        "an unavailable ledge leaves the Home background visible")
    home.corrupt["shelf-mono-ledge.png"] = nil
    settings.library_grid_side_margin = 16
    preset("shelf-wood-roomy")
    local wood, wood_top, wood_height = repaint()[2], chooser._library_grid_top, chooser.item_height
    preset("shelf-wood-white-roomy")
    local white = repaint()[2]
    T.check(chooser._library_grid_top == wood_top and chooser.item_height == wood_height, "White has the grid of Wood")
    T.eq(("%d %d %d %d"):format(white.x, white.y, white.w, white.h), ("%d %d %d %d"):format(wood.x, wood.y, wood.w, wood.h),
        "White has the ledges of Wood")
    T.eq(decoded[#decoded - 1], "shelf-wood-white.jpg", "White surface")
    T.eq(decoded[#decoded], "shelf-wood-ledge.png", "with a wood ledge")
end

do -- Background and shelves are separate choices, also after an earlier choice that joined them.
    scene()
    local menu = home.menu()
    local groups, show, style = menu.library_home_background.sub_item_table, menu.library_show_shelves, menu.library_shelf_style
    local paper = groups[2].sub_item_table[1].sub_item_table[1]
    preset("shelf-wood-white-roomy")
    T.check(groups[4].sub_item_table[5].checked_func() and show.checked_func(), "an old White preset has shelves")
    T.eq(style.mandatory_func(), "Wood", "and wood ledges")
    for _, surface in ipairs(groups[4].sub_item_table) do
        surface.callback()
        T.eq(chooser._library_row_gap, chooser._library_shelf_ledge_height + chooser.item_margin, surface.text .. ": room for ledges")
    end
    groups[1].callback()
    T.check(show.checked_func() and chooser._library_shelf_ledge_height, "white paper can have shelves")
    paper.callback()
    T.check(show.checked_func() and paper.checked_func(), "a picture can have shelves")
    T.eq(style.mandatory_func(), "Wood", "a new background keeps the ledges")
    style.sub_item_table[2].callback()
    T.eq(style.mandatory_func(), "Grayscale", "Grayscale ledges")
    T.check(paper.checked_func(), "new ledges keep the background")
    settings.library_shelf_style = "shelf-mono-roomy"
    T.eq(style.mandatory_func(), "Grayscale", "an old name of the style still works")
    T.check(style.sub_item_table[2].checked_func(), "and is checked")
    show.callback()
    T.check(not style.enabled_func(), "without shelves Shelf style is off")
    T.check(paper.checked_func() and style.mandatory_func() == "Grayscale", "both choices stay")
    show.callback()
    T.check(show.checked_func() and paper.checked_func() and style.mandatory_func() == "Grayscale", "and come back")
    show.callback()
    T.check(chooser._library_row_gap == chooser.item_margin and not chooser._library_shelf_ledge_height, "no shelves, no room for them")
end

do -- 252 cover grids with Hardcover: the full depth of every book stays within its ledge.
    scene({ hardcover = true })
    settings.library_show_shelves, settings.library_shelf_style = true, "shelf-wood-roomy"
    for _, orientation in ipairs({ "portrait", "landscape" }) do
        chooser = home.rotate(orientation == "landscape")
        home.bars(117, 117) -- the status bar and the Home footer on the Kobo
        local w, h = k.screen:getWidth(), k.screen:getHeight()
        for columns = 3, 8 do for rows = 2, 8 do for _, margin in ipairs({ 0, 16, 48 }) do
            local name = ("%s %d x %d, margin %d: "):format(orientation, columns, rows, margin)
            settings.library_grid_side_margin = margin
            chooser["nb_cols_" .. orientation], chooser["nb_rows_" .. orientation] = columns, rows
            chooser:updateItems()
            local binding, ledge = assert(chooser._fern_hardcover), nil
            local draw = binding.ledge
            binding.ledge = function(_, x, y, lw, lh) ledge = { x = x, y = y, w = lw, h = lh } end
            paintShelves(chooser, buffer, 0, 117)
            binding.ledge = draw
            local geometry = assert(chooser._library_shelf_geometry)
            local back = ledge.x + math.floor(geometry.scale * 13 + 0.5) -- the narrow back edge
            local right = chooser._library_grid_left + columns * chooser.item_width + (columns - 1) * chooser.item_margin
            T.check(right <= w - back and chooser._library_grid_left >= back, name .. "books end before the back edge does")
            local free = h - 117 - ledge.y - ledge.h
            T.check(free >= k.screen:scaleBySize(12) and math.abs(free - chooser._library_grid_top) <= 1,
                name .. "the ledges are centered above the Home footer")
            local height = math.floor(chooser.item_height * 0.96)
            local dx, dy = binding.depth(math.min(chooser.item_width, math.floor(height * 2 / 3)), height)
            local seat = chooser._library_shelf_seat
            T.check(seat <= geometry.top and math.abs((seat - dy) - (geometry.top - seat)) <= 1,
                name .. "the binding has equal space in front of and behind it on the ledge")
            if orientation == "portrait" and columns == 4 and rows == 3 and margin == 16 then
                T.eq(("%d %d %d"):format(ledge.h, ledge.x, geometry.top), "70 36 39", "the approved ledge at the default grid")
            end
            local tiles = home.tiles()
            for column = 1, columns do
                local tile = tiles[column]
                local face = tile._underline_container[1][1]
                T.check(face.width + dx <= tile.width and face.height + dy <= height, name .. "the book fits its space")
            end
        end end end
    end
end

do -- Shelves follow the palette: tone, cache, wood palettes, screens without color, Night mode and reset.
    scene()
    home.bars(140, 110)
    local menu = home.menu()
    local groups, show = menu.library_home_background.sub_item_table, menu.library_show_shelves
    -- Draws Home again and returns the files it read.
    local function shelves(choice)
        if choice then preset(choice) end
        local before = #decoded
        tones = {}
        repaint()
        return table.concat(decoded, " ", before + 1)
    end
    local function tone()
        local color = Theme.resolved().shelf
        return ("%02x%02x%02x"):format(color[1], color[2], color[3])
    end
    local MONO, WHITE = "shelf-mono", "shelf-wood-white"
    local mono_files = "shelf-mono.jpg shelf-mono-ledge.png"
    T.eq(shelves(MONO), mono_files, "option off: the chosen shelf")
    T.eq(#tones, 0, "option off: untouched")
    T.check(Theme.set("palette", "rose"), "Rose is a palette")
    T.check(shelves() == "" and #tones == 0, "option off: a palette change leaves the shelves alone")
    T.check(Theme.set("shelves", true), "Shelves follow the palette is an option")
    T.eq(shelves(), mono_files, "a palette tones the grayscale shelf")
    local rose = tone()
    T.eq(table.concat(tones, " "), rose, "only the ledge takes the palette tone")
    T.eq(#commands, 1 + chooser.nb_rows, "the toned shelf paints like any shelf")
    T.check(shelves() == "" and #tones == 0, "the toned shelf is cached")
    T.eq(shelves("shelf-wood"), "shelf-wood.jpg shelf-mono-ledge.png", "only the wood ledge changes")
    T.eq(#tones, 1, "with its own tone")
    T.check(Theme.set("palette", "sky"), "Sky is a palette")
    T.eq(shelves(), "shelf-wood.jpg shelf-mono-ledge.png", "a palette change repaints the ledges")
    T.check(tones[1] == tone() and tones[1] ~= rose, "in the new tone")
    T.check(Theme.set("intensity", "vivid"), "Vivid is an intensity")
    T.check(shelves() ~= "" and tones[1] == tone(), "the intensity changes the tone")
    for _, id in ipairs({ "oak", "walnut", "cherry", "birch" }) do
        T.check(Theme.set("palette", id), id .. " is a palette")
        T.eq(shelves(id == "oak" and MONO or nil), id == "oak" and "shelf-mono.jpg shelf-wood-ledge.png" or "",
            "wood palettes share the one real wood shelf: " .. id)
        T.eq(#tones, 0, "wood palettes keep the real wood colors: " .. id)
    end
    T.eq(shelves(WHITE), "shelf-wood-white.jpg shelf-wood-ledge.png", "the chosen wood variant is kept")
    T.eq(#tones, 0, "White is not toned")
    T.check(Theme.set("palette", "teal"), "Teal is a palette")
    local isColorEnabled = k.screen.isColorEnabled
    k.screen.isColorEnabled = function() return false end
    T.eq(shelves(MONO), mono_files, "no color: the shelves are drawn again")
    T.check(tones[1]:sub(1, 2) == tones[1]:sub(3, 4) and tones[1]:sub(3, 4) == tones[1]:sub(5, 6), "without color the tone is a gray")
    k.screen.isColorEnabled = isColorEnabled
    groups[1].callback()
    show.callback()
    T.check(shelves() == "" and #tones == 0 and #commands == 0, "no shelves chosen: nothing to tone")

    -- Night mode draws charcoal ledges, one board for each row.
    local layerFor = T.upvalue(paintShelves, "homeLayer")
    local painter = T.upvalue(paintShelves, "Hardcover")
    local boards = 0
    function painter.wood(_, height, top, colors, grain)
        T.check(top <= height and colors[1][1] < 120, "a charcoal board")
        boards = boards + 1
        return { free = function() boards = boards - 1 end, grain = grain }
    end
    function painter.ledge(_, x, y, w, h, source) commands[#commands + 1] = { x = x, y = y, w = w, h = h, source = source } end
    k.screen.night_mode = true
    T.eq(shelves(MONO), "", "Night mode reads no picture")
    T.eq(#commands, chooser.nb_rows, "charcoal shelves paint without a background picture")
    local dark = layerFor(chooser)
    T.check(not dark.image and dark.ledge and dark.ledge.grain == nil, "charcoal has no grain")
    T.check(boards == chooser.nb_rows and layerFor(chooser) == dark, "Night mode shelves are cached")
    show.callback()
    T.check(shelves() == "" and boards == 0 and #commands == 0, "Show shelves also controls Night mode")
    show.callback()
    T.check(shelves() == "" and #commands == chooser.nb_rows, "and brings them back")
    k.screen.night_mode = false
    T.check(layerFor(chooser) ~= dark and boards == 0, "switching modes frees the dark boards")
    Theme.reset()
    T.eq(shelves(MONO), mono_files, "reset: the grayscale shelf again")
    T.eq(#tones, 1, "reset: palette tone on ledges")
end

-- The first Home paint with the stock blitter. Every row of the picture has its own gray, so a seam, a
-- repeated row or a missing edge pixel shows.
for _, landscape in ipairs({ false, true }) do
    scene({ books = 0, real_images = true })
    chooser = home.rotate(landscape)
    local w, h, name = k.screen:getWidth(), k.screen:getHeight(), landscape and "landscape: " or "portrait: "
    T.eq(#chooser.item_table, 0, name .. "an empty Home")
    settings.library_show_shelves = false
    home.menu().library_home_background.sub_item_table[2].sub_item_table[1].sub_item_table[1].callback()
    -- The initial size of the stock title can differ from the status bar.
    chooser.title_bar.dimen.x, chooser.title_bar.dimen.h = 0, 117
    chooser._kobo_bottom_panel = { height = 117 }
    local canvas, source, reads = BB.new(w, h, BB.TYPE_BB8), BB.new(w, h, BB.TYPE_BB8), 0
    for y = 0, h - 1 do source:paintRect(0, y, w, 1, BB.Color8(1 + y % 250)) end
    source:paintRect(0, 0, 1, h, BB.Color8(251))
    source:paintRect(w - 1, 0, 1, h, BB.Color8(252))
    require("ui/renderimage").renderImageFile = function() reads = reads + 1; return source end
    T.check(paintStrip(canvas, 0, 0, w, 117, false), name .. "status bar")
    -- An empty mirrored group starts at the right edge.
    chooser.item_group:paintTo(canvas, landscape and w or 0, 117)
    T.check(paintStrip(canvas, 0, h - 117, w, 117, true), name .. "Home footer")
    T.check(BB.tostring(canvas) == BB.tostring(source), name .. "all four edges and both seams match")
    canvas:paintRect(0, 0, w, 117, BB.COLOR_WHITE)
    T.check(paintStrip(canvas, 0, 0, w, 117, false), name .. "status bar again")
    T.check(reads == 1 and BB.tostring(canvas) == BB.tostring(source), name .. "restore the status bar from the same crop")
    chooser.path = "/library/child"
    T.check(not paintStrip(canvas, 0, 0, w, 117, false) and not chooser._library_background, name .. "no picture in a folder")
    canvas:free()
end
T.finish()
