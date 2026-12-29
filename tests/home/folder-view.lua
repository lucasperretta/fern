-- run-host:
-- covers: patches/FernHills.lua
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-clean-library-grid.lua patches/2-fern-library-folder.lua patches/2-kobo-home-sheets.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/storyteller-home/StorytellerHomeTile.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The Home folder view: a folder tapped on Home opens as a floating sheet with Home's cover grid scaled down.
-- It opens with a tap and turns its pages with the page buttons through stock's own window manager, and so go
-- the refreshes: one for opening, one for a page turn, one tile for a late or hidden cover. The area Fern asks
-- for is checked to the pixel; stock then widens it to the screen's blocks of 8 pixels.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader({ ui = "stock", settings = { show_parent_folder = false, library_hardcover = false } })
local home, F = T.use("grid"), T.use("folder")
local BB, manager, books = require("ffi/blitbuffer"), k.ui.manager, require("bookinfomanager")
local Folder, chooser = package.loaded.fern_library_folder, home.chooser()
local function at(area) return area and ("%d %d %d %d"):format(area.x, area.y, area.w, area.h) or "none" end

do -- Opening: one refresh, also when a small refresh of the tapped tile is still waiting.
    for _, feedback in ipairs({ true, false }) do
        home.paint()
        F.sent = {}
        F.asked()
        if feedback then manager:setDirty(nil, "ui", home.tile(F.SEA).dimen) end
        F.open()
        T.eq(#F.sent, 0, "opening leaves refreshes to the existing queue")
        home.paint()
        T.eq(#F.sent, 1, "one refresh for the open folder, a small one waiting: " .. tostring(feedback))
        T.check(F.sent[1].mode == "Full" and F.sent[1].dither and F.sent[1]:contains(F.panel():bounds()),
            "a dithered refresh of the whole panel, for its covers")
        local asked = F.asked()
        T.check(#asked == 1 and asked[1].mode == "full" and asked[1].dither, "asked for once")
        T.eq(at(asked[1]), at(F.panel():bounds()), "the area of the panel, to the pixel")
        T.check(not F.panel().dithered, "the panel is not dithered as a whole")
        if feedback then F.panel():close(); F.extracting = nil end
    end
    T.check(F.extracting and #F.extracting == 1 and F.extracting[1].filepath == F.LATE, "the cover Home has not read yet is read")
end

do -- The tiles.
    local grid = F.view()
    local bounds = F.item(F.TIDES)._fern_bounds
    T.check(grid.has_cover, "the page shows covers")
    local whole = true
    for _, corner in ipairs({ { 0, 0 }, { bounds.w - 1, 0 }, { 0, bounds.h - 1 }, { bounds.w - 1, bounds.h - 1 } }) do
        whole = whole and k.screen.bb:getPixel(bounds.x + corner[1], bounds.y + corner[2]):getColor8().a == 0
    end
    T.check(whole, "a cover keeps its square corners")
    local folder = F.item(F.SEA .. "/Short pieces")
    T.check(F.item(F.TIDES).text == "Atides" and folder.text == "Short pieces", "names come without extension and slash")
    T.check((F.written["Short pieces"] or 0) >= 22, "a folder's name is at least 22 px")
    T.eq(folder.count, "3 folders · 8 books", "a folder says what it holds")
    T.eq(F.written["3 folders · 8 books"], nil, "a count too long for one line at 20 px is left out")
    local Icon, glyphs = require("ui/widget/iconwidget"), {}
    local paint = Icon.paintTo
    function Icon:paintTo(bb, x, y) glyphs[#glyphs + 1] = { x = x, y = y }; return paint(self, bb, x, y) end
    manager:setDirty(F.panel(), "ui")
    home.paint()
    Icon.paintTo = paint
    local tile, drawn = grid:screenTile(select(2, F.item(folder.path))), 0
    for _, glyph in ipairs(glyphs) do
        if tile:contains({ x = glyph.x, y = glyph.y, w = 1, h = 1 }) then drawn = drawn + 1 end
    end
    T.eq(drawn, 1, "and has its glyph")
end

do -- The page buttons turn the folder's pages.
    local grid, bounds = F.view(), F.panel():bounds()
    F.ignored[F.SEA .. "/book22.epub"] = "Y" -- the only book of the last page shows Hills
    T.eq(grid.pages, 3, "25 things take three pages")
    for _, turn in ipairs({ { "RPgFwd", 2 }, { "RPgFwd", 3 }, { "RPgFwd", 1 }, { "RPgBack", 3 }, { "RPgBack", 2 }, { "RPgBack", 1 } }) do
        local key, page = turn[1], turn[2]
        F.sent = {}
        F.asked()
        F.press(key)
        T.eq(#F.sent, 0, key .. " leaves the refresh to the queue")
        home.paint()
        T.eq(grid.page, page, ("%s goes to page %d, round the ends too"):format(key, page))
        T.eq(#F.sent, 1, key .. " sends one refresh")
        T.check(F.sent[1].mode == "Full" and F.sent[1].dither,
            key .. " takes the covers' refresh only for a page with covers")
        local asked, top = F.asked(), grid:gridRect().y
        T.eq(#asked, 1, key .. " asks for one refresh")
        T.eq(at(asked[1]), at({ x = bounds.x, y = top, w = bounds.w, h = bounds.y + bounds.h - top }),
            key .. " refreshes the covers and the pager to the sheet's edge, not the header")
        T.check(top > bounds.y + 50 and top == grid:screenTile(grid:pageItems()).y, "the covers start under the header")
    end
    T.check(chooser.page == 1 and F.panel(), "Home under it stays where it was")
end

do -- A late cover, and Ignore cover from the book's sheet: that tile alone.
    local grid = F.view()
    home.covers[F.LATE], F.extracting = { 600, 900 }, nil
    F.sent = {}
    F.asked()
    k.ui.advance(1.1)
    home.paint()
    local tile = grid:screenTile(select(2, F.item(F.LATE)))
    local function alone(dither, what)
        local asked = F.asked()
        T.check(#F.sent == 1 and F.sent[1].mode == "UI" and F.sent[1].dither == dither and F.sent[1]:contains(tile), what .. ": one refresh")
        T.check(#asked == 1 and asked[1].mode == "ui" and asked[1].dither == dither, what .. ": asked for once")
        T.eq(at(asked[1]), at(tile), what .. ": its own tile alone, to the pixel")
    end
    alone(true, "a late cover")
    T.check(grid.cache[F.LATE].bb, "with the new cover")

    local get = books.getBookInfo
    function books:getBookInfo(path, with_cover)
        local info = get(self, path, with_cover)
        if info and path == F.LATE then info.title = "Hidden Depths" end
        return info
    end
    books:setBookInfoProperties(F.LATE, { ignore_cover = "Y" })
    T.eq(grid.cache[F.LATE], nil, "an ignored cover is dropped")
    F.draw()
    alone(true, "a Hills cover after Ignore cover")
    T.check(grid.cache[F.LATE].none and F.written["Hidden Depths"], "with the title in its place")
    F.written.Blate = nil
    books:setBookInfoProperties(F.LATE, { ignore_meta = "Y" })
    F.draw()
    alone(true, "a Hills cover after Ignore metadata")
    T.check(grid.cache[F.LATE].none and F.written.Blate, "the file name replaces the title on the same page")
    F.written["Hidden Depths"] = nil
    books:setBookInfoProperties(F.LATE, { ignore_meta = false })
    F.draw()
    alone(true, "a Hills cover after Unignore metadata")
    T.check(F.written["Hidden Depths"], "the title returns on the same page")
    books.getBookInfo = get
    books:setBookInfoProperties(F.LATE, { ignore_cover = false })
    F.draw()
    alone(true, "Unignore cover")
    T.check(grid.cache[F.LATE].bb, "and the cover is back")
end

do -- Select all: the folder on screen is the one that counts.
    local instance = home.manager.instance
    instance.selected_files = { ["/library/book02.epub"] = true }
    chooser:selectAllFilesInFolder(true)
    T.check(not instance.selected_files["/library/book01.epub"], "Select all does not select Home's books")
    T.check(instance.selected_files["/library/book02.epub"], "and keeps what was selected")
    local right = true
    for _, item in ipairs(F.view().items) do right = right and instance.selected_files[item.path] == (item.is_file or nil) end
    T.check(right and #F.view().items == 25, "every page's books are selected, and no folder")
    local bounds = F.item(F.TIDES)._fern_bounds
    local function corner() -- the lower right of its cover, where the check goes
        local sum = {}
        for y = bounds.y + math.floor(bounds.h * 0.6), bounds.y + bounds.h - 1 do
            for x = bounds.x + math.floor(bounds.w * 0.6), bounds.x + bounds.w - 1 do
                sum[#sum + 1] = k.screen.bb:getPixel(x, y):getColor8().a
            end
        end
        return table.concat(sum, " ")
    end
    local plain = corner()
    manager:setDirty(F.panel(), "ui")
    home.paint()
    T.check(corner() ~= plain, "a selected book has a check on its cover")
    F.panel():close()
    chooser:selectAllFilesInFolder(true)
    T.check(instance.selected_files["/library/book01.epub"], "with the folder closed, Select all is Home's again")
    instance.selected_files = nil
    home.paint()
end

do -- Nothing is watched any more once it is closed.
    books:setBookInfoProperties(F.TIDES, { ignore_cover = false })
    F.draw()
    T.eq(#F.sent, 0, "a cover setting refreshes nothing for a closed folder")
end

do -- Turned to landscape: covers stay square there, whatever an older version saved.
    k.settings.library_grid_radius, k.settings.library_grid_radius_landscape = 11, 6
    chooser = home.rotate(true)
    T.eq(Folder.homeGrid(chooser).radius, 0, "no rounded covers")
    F.ignored[F.TIDES] = "Y"
    F.open()
    local radii = {}
    local canvas = BB.new(k.screen:getWidth(), k.screen:getHeight(), BB.TYPE_BBRGB32)
    home.paint()
    local painter = setmetatable({}, { __index = function(_, name)
        return function(_, ...)
            if name == "paintBorder" then
                local x, y, _, _, _, _, radius = ...
                radii[x .. ":" .. y] = radius
            end
            return canvas[name](canvas, ...)
        end
    end })
    local grid = F.view()
    grid:paintTo(painter, grid.dimen.x, grid.dimen.y)
    local book, folder
    for i, item in ipairs(grid.items) do
        local tile = grid:screenTile(i)
        if item.path == F.TIDES then book = radii[tile.x .. ":" .. tile.y] end
        if not item.is_file then folder = radii[tile.x .. ":" .. tile.y] end
    end
    T.check(not book and grid.cache[F.TIDES].none and grid.cache[F.TIDES].bb, "Hills replaces the hidden cover without a border")
    T.check(folder == grid.radius and folder > 0, "a folder keeps its rounded corners")
    F.ignored[F.TIDES] = nil
    F.panel():close()
    canvas:free()
end

do -- With Hardcover: the binding takes room from the cover, inside the same tile.
    k.settings.library_hardcover = true
    F.open()
    home.paint()
    local grid = F.view()
    for i, item in ipairs(grid.items) do
        if item.is_file and item._fern_bounds then -- on the first page
            local tile, face = grid:screenTile(i), item._fern_bounds
            T.check(tile:contains(face) and face.h < tile.h and face.w < tile.w, "the cover leaves room above and beside it")
            T.eq(face.y + face.h, tile.y + tile.h, "and stands on the tile's foot")
            local paper = k.screen.bb:getPixel(tile.x + tile.w + 3, tile.y + 3)
            T.check(k.screen.bb:getPixel(face.x + face.w + 1, face.y + 20) ~= paper, "the binding is drawn beside it")
            T.check(k.screen.bb:getPixel(face.x + math.floor(face.w / 2), face.y - 1) ~= paper, "and above it")
            T.check(k.screen.bb:getPixel(face.x + face.w + 1, tile.y + tile.h) == paper, "and not below it")
        end
    end
    F.panel():close()
end

do -- A late cover whose page was left: it waits there, and nothing is refreshed.
    home.covers[F.LATE], F.extracting = false, nil
    F.open()
    home.paint()
    F.press("RPgFwd")
    home.paint()
    F.asked()
    home.covers[F.LATE], F.extracting = { 600, 900 }, nil
    F.sent = {}
    k.ui.advance(1.1)
    home.paint()
    T.check(F.view().page == 2 and #F.asked() == 0 and #F.sent == 0, "a cover of another page refreshes nothing")
    F.press("RPgBack")
    home.paint()
    T.check(F.view().cache[F.LATE].bb, "and is there when its page returns")
    F.panel():close()
end

do -- Home still reads covers when the folder opens: one job at a time.
    local homes = {}
    home.covers[F.LATE], F.extracting = false, homes
    F.open()
    home.paint()
    k.ui.advance(3)
    T.eq(F.extracting, homes, "the folder starts no job over Home's")
    F.extracting = nil
    k.ui.advance(1.1)
    T.check(F.extracting and F.extracting ~= homes and F.extracting[1].filepath == F.LATE, "and starts its own once that one ends")
    F.panel():close()
end

do -- Night mode inverts the whole screen: a cover drawn as in Light mode looks like a photo negative.
    -- Hills covers keep their colors too.
    local hardcover = k.settings.library_hardcover
    home.covers[F.LATE], F.extracting = false, nil
    for _, binding in ipairs({ false, true }) do
        for _, night in ipairs({ true, false }) do
            local how = (night and "Night mode" or "Light mode") .. (binding and ", Hardcover on: " or ", Hardcover off: ")
            k.settings.library_hardcover, k.screen.night_mode = binding, night or nil
            F.open()
            home.paint()
            local grid = F.view()
            T.eq(grid.binding ~= nil and grid.binding ~= false, binding, how .. "its covers' binding")
            local function pixels(area, inverted)
                local list = {}
                for y = area.y, area.y + area.h - 1, 3 do
                    for x = area.x, area.x + area.w - 1, 3 do
                        local value = k.screen.bb:getPixel(x, y):getColorRGB32().r
                        list[#list + 1] = inverted and 255 - value or value
                    end
                end
                return table.concat(list, " ")
            end
            local function look(inverted)
                local face, seen = F.item(F.TIDES)._fern_bounds, {}
                seen.cover = pixels({ x = face.x + math.floor(face.w / 4), y = face.y + math.floor(face.h / 4),
                    w = math.floor(face.w / 2), h = math.floor(face.h / 2) }, inverted)
                local hills = F.item(F.LATE)._fern_bounds
                seen.book = pixels({ x = hills.x + math.floor(hills.w / 3), y = hills.y + math.floor(hills.h / 3),
                    w = math.floor(hills.w / 3), h = math.floor(hills.h / 3) }, inverted)
                seen.folder = pixels(F.item(F.SEA .. "/Short pieces")._fern_bounds)
                return seen
            end
            local shown = look(night)
            -- The same page as Light mode draws it, in the colors this sheet opened with.
            k.screen.night_mode = nil
            manager:setDirty(F.panel(), "ui")
            home.paint()
            local plain = look()
            T.check(shown.cover == plain.cover, how .. "a cover in an opened folder "
                .. (night and "keeps its colors (it looks like a negative)" or "is drawn as it is"))
            T.check(shown.folder == plain.folder and shown.book == plain.book,
                how .. "a subfolder and a book without a cover keep their colors")
            F.panel():close()
            home.paint()
        end
    end
    k.settings.library_hardcover, F.extracting = hardcover, nil
end

do -- The same grid on another sheet's page: More in this series on the Home book sheet.
    local freed, asked, ribbon = 0, {}, nil
    local remote = { text = "Tides of Ember", path = "/cache/remote", is_file = true, storyteller_uuid = "ember",
        storyteller_book = { title = "Tides of Ember" } }
    local shown = { { text = "Tides", path = F.TIDES, is_file = true }, remote }
    local Sheet, grid = package.loaded.kobo_home_sheets.Sheet, nil
    local host = Sheet:new{ build = function(sheet)
        grid = Folder.addGrid(sheet, { title = "The Tidewater Letters", items = shown, page = 5, back = true, manager = chooser.ui,
            grid = Folder.homeGrid(chooser),
            badges = { downloadBadge = function(_, id) asked[#asked + 1] = id end, recordBadge = function(_, _, box) ribbon = box end },
            cover_of = function(item)
                if item ~= remote then return end
                local image = BB.new(300, 450, BB.TYPE_BBRGB32) -- counted when it is freed
                return setmetatable({ free = function() freed = freed + 1; image:free() end }, { __index = function(_, name)
                    return function(_, ...) return image[name](image, ...) end
                end }), true
            end })
    end }
    T.check(grid.page == 1 and grid.pages == 1, "a page past the last is the last")
    local function paint(night)
        grid.binding, k.screen.night_mode = nil, night
        grid:paintTo(k.screen.bb, 132, 200)
        k.screen.night_mode = nil
        local pixels, whole = {}, shown[1]._fern_bounds
        for name, x in pairs({ local_cover = whole.x + 40, server_cover = remote._fern_bounds.x + 40, gap = whole.x + whole.w + 3 }) do
            pixels[name] = k.screen.bb:getPixel(x, whole.y + 40):getColor8().a
        end
        return pixels
    end
    paint()
    T.check(grid.cache["/cache/remote"].bb and grid.cache[F.TIDES].bb, "a server cover beside a local one")
    T.eq(freed, 1, "the server cover is freed once it is scaled")
    T.eq(table.concat(asked, " "), "ember", "only the book that is not here asks for a download badge")
    local cover = remote._fern_bounds
    T.check(ribbon.x >= cover.x and ribbon.x + ribbon.w <= cover.x + cover.w and ribbon.y >= cover.y and ribbon.y + ribbon.h <= cover.y + cover.h,
        "the badge sits on its cover")
    paint()
    T.eq(freed, 1, "the next paint uses the scaled cover")
    -- Night mode inverts the screen, so each cover is inverted once more and nothing else is.
    local day, night = paint(), paint(true)
    T.check(night.local_cover == day.local_cover and night.server_cover == day.server_cover, "Night mode covers are left to the caller")
    grid.night_covers = true
    night = paint(true)
    T.eq(night.local_cover, 255 - day.local_cover, "or keep their colors: a local cover is inverted once more")
    T.eq(night.server_cover, 255 - day.server_cover, "a server cover too")
    T.eq(night.gap, day.gap, "and nothing beside them")
    host:free()
end
do -- A hundred missing covers, ten ready every second. Only metadata probes count.
    F.extracting = nil
    home.rotate(false)
    home.layout(4, 3)
    home.paint()
    home.files[F.SEA .. "/Short pieces"] = nil
    home.addBooks(98, F.SEA)
    local original, count = books.getBookInfo, 0
    function books:getBookInfo(path, with_cover)
        if with_cover == false then count = count + 1 end
        return original(self, path, with_cover)
    end
    for path, kind in pairs(home.files) do
        if kind == "file" and path:match("^" .. F.SEA .. "/[^/]+$") then home.covers[path] = false end
    end
    F.open()
    home.paint()
    local job = F.extracting
    T.eq(#job, 100, "one job for all missing covers")
    T.eq(count, 100, "one opening pass")
    local next_book = 1
    for _, item in ipairs(F.view().items) do
        if item.is_file then
            T.eq(job[next_book].filepath, item.path, "folder order " .. next_book)
            next_book = next_book + 1
        end
    end
    for second = 1, 10 do
        for i = second * 10 - 9, second * 10 do home.covers[job[i].filepath] = { 600, 900 } end
        if second == 10 then F.extracting = nil end
        k.ui.advance(1.1)
        home.paint()
        T.check(F.view().cache[job[1].filepath].bb, "the first ready tile appears on time")
    end
    T.eq(select(2, F.view():pageItems()), 12, "twelve visible tiles")
    T.eq(count, 202, "opening, twelve visible files, two still waiting, then 88 at completion")
    local done = count
    F.press("RPgFwd")
    home.paint()
    T.check(F.view().cache[job[14].filepath].bb, "another page has its ready covers")
    k.ui.advance(2)
    T.eq(count, done, "no more probes after completion")
    F.panel():close()
    books.getBookInfo = original

    -- Page two is ready while page one is still open. Its first paint
    -- reads the covers directly, before the next extraction check.
    F.ignored = {}
    for _, entry in ipairs(job) do home.covers[entry.filepath] = false end
    F.open()
    home.paint()
    for i = 1, 24 do home.covers[job[i].filepath] = { 600, 900 } end
    k.ui.advance(1.1)
    home.paint()
    F.press("RPgFwd")
    F.draw()
    local grid, drawn = F.view(), {}
    T.eq(grid.page, 2, "page two is open during extraction")
    for i = 13, 24 do
        drawn[i] = grid.cache[job[i].filepath].bb
        T.check(drawn[i], "ready on the first paint of tile " .. i)
    end
    F.asked()
    k.ui.advance(1.1)
    F.draw()
    T.eq(#F.asked(), 0, "no second request for the twelve ready covers")
    T.eq(#F.sent, 0, "no screen refresh after the first paint")
    for i = 13, 24 do
        T.eq(grid.cache[job[i].filepath].bb, drawn[i], "keep the cover drawn for tile " .. i)
    end

    F.press("RPgFwd")
    home.paint()
    local late = job[25].filepath
    T.check(grid.cache[late].none, "a missing cover starts with a placeholder")
    F.asked()
    home.covers[late] = { 600, 900 }
    k.ui.advance(1.1)
    F.draw()
    local asked = F.asked()
    T.eq(#asked, 1, "only the placeholder needs a refresh")
    T.eq(at(asked[1]), at(grid:screenTile(25)), "the exact tile of the late cover")
    T.check(grid.cache[late].bb, "the late cover replaces its placeholder")
    F.panel():close()
    F.extracting = nil
end
T.finish()
