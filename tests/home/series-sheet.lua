-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/2-kobo-home-sheets.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernScrollBar.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-menu-icons/green/*.svg
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/arrow.svg
-- tier: everyday
-- More in this series: the last row of Book details on the Home book sheet, and its page of Home's cover grid.
-- The row is there for a local and a server book, only when the series has other books, and Back returns to it.
-- On the page a tap acts as on Home. It takes one screen update for the page and one for a page turn; a
-- download that starts or ends repaints its own tile; every grid is freed. Without the Home folder view the
-- page has one row per book. The grid is a stand-in here: folder-view.lua draws the real one on such a page.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { kobo_theme_intensity = "medium" } })
local S, B = T.use("sheets"), T.use("book-sheet")
local top, labels, row, tap, back = S.top, S.labels, S.row, S.tap, S.back
local controller, SERIES = B.controller, "The Tidewater Letters"
local series
local resolutions = 0
function controller.seriesBooks(_, _uuid, _path, name, _folder_items, availability_only)
    check(name == nil or name == SERIES, "the book's own series is asked for")
    if availability_only then return series ~= nil end
    resolutions = resolutions + 1
    return series, series and SERIES
end

do -- The row, and one row per book without the Home folder view.
    local slate = { is_file = true, path = "/Books/Tides of Slate.epub", text = "Tides of Slate" }
    local ember = { is_file = true, storyteller_book = B.catalog, storyteller_uuid = "ember", text = "Tides of Ember", path = "/cache/remote-ember" }
    B.files[slate.path] = "opened"
    series = { slate, ember }
    local sheet = B.openLocal()
    tap("Book details")
    eq(labels(), "Book information | Book cover | Book description | More in this series", "it is the last row of Book details")
    check(row("More in this series").icon == "library" and row("More in this series").arrow, "with its glyph and an arrow")
    eq(resolutions, 0, "Book details does not resolve the volumes")
    tap("More in this series")
    eq(resolutions, 1, "the row resolves the volumes when tapped")
    eq(sheet.title, SERIES, "the page is named after the series")
    eq(labels(), "Tides of Slate | Tides of Ember", "with its other books")
    back()
    check(sheet.title == "Book details" and sheet.focus_id == "More in this series", "Back returns to Book details, on its row")
    back()
    check(sheet.title == "Tides of Verdance" and not sheet.back and sheet.focus_id == "Book details", "and then to the first page")
    tap("Book details"); tap("More in this series")
    tap("Tides of Ember")
    check(B.starts == 1 and top() == sheet, "a tap on a server book downloads it, and the series stays")
    B.ran = {}
    tap("Tides of Slate")
    check(top() == nil and B.ran[1] == "open " .. slate.path, "a tap on a local book opens it")
    B.catalog.series = SERIES
    B.openCloud()
    tap("Book details")
    eq(labels(), "More in this series", "a server book has the row too")
    S.close()
    series = nil
    B.openLocal()
    tap("Book details")
    eq(labels(), "Book information | Book cover | Book description", "a book without others in its series has no such row")
    S.close()
end

do -- The page on Home's cover grid.
    local freed, added, updates, view = 0, {}, {}, nil
    package.loaded.fern_library_folder = {
        homeGrid = function(chooser) check(chooser == B.chooser, "Home's own grid is asked for"); return "home grid" end,
        addGrid = function(sheet, spec)
            added[#added + 1] = spec
            view = { items = spec.items, page = spec.page, pages = 2, cache = {}, has_cover = true,
                pageItems = function(v) return v.page * 2 - 1, v.page * 2 end,
                screenTile = function(_, index) return { tile = index } end,
                free = function() freed = freed + 1 end }
            sheet:row("grid", "")
            return view
        end,
        refreshGrid = function(panel, grid, grid_only, old)
            check(grid == view and panel == top(), "the update is for the open page")
            updates[#updates + 1] = grid_only and "turn" or old and "page"
        end,
    }
    -- What the sheet asked the screen for since the last call.
    local seen = #k.ui.refreshes
    local function asked()
        local list = {}
        for i = seen + 1, #k.ui.refreshes do list[#list + 1] = k.ui.refreshes[i] end
        seen = #k.ui.refreshes
        return list
    end
    local books = {
        { is_file = true, path = "/Books/One.epub", text = "One" },
        { is_file = true, path = "/cache/remote-ember", text = "Two", storyteller_book = B.catalog, storyteller_uuid = "ember" },
        { is_file = true, path = "/Books/Three.epub", text = "Three" },
    }
    series = books
    local sheet = B.openCloud()
    tap("Book details")
    asked()
    tap("More in this series")
    check(sheet.title == SERIES and #added == 1 and added[1].items == books and added[1].back and added[1].grid == "home grid",
        "the page has Home's grid, with Back in its header")
    eq(table.concat(updates, " "), "page", "one update for the page")
    for _, update in ipairs(asked()) do
        check(update.widget == "all" and not update.mode and not update.region, "and no other screen update")
    end
    sheet:turn(1)
    check(view.page == 2 and #added == 1 and updates[2] == "turn", "a page turn keeps the grid")
    sheet:turn(1)
    eq(view.page, 1, "the last page turns to the first")
    local before = B.starts
    asked()
    sheet:select(books[2])
    check(B.starts == before + 1 and top() == sheet and #added == 1, "a tap on a server book starts its download on the page")
    local dirty = asked()
    check(#dirty == 1 and dirty[1].widget == sheet, "one update")
    local mode, region, dither = dirty[1].mode()
    check(mode == "ui" and region.tile == 2 and dither, "for the tile of the book alone, dithered with its cover")
    sheet:turn(1)
    asked()
    controller.book_changed("ember")
    eq(#asked(), 0, "a book on another page repaints nothing")
    sheet:turn(1)
    asked()
    B.local_path = "/Books/Two.epub"
    view.cache["/cache/remote-ember"] = "cover"
    controller.book_changed("ember")
    check(#asked() == 1 and books[2].path == "/Books/Two.epub" and books[2].storyteller_local, "a finished download is on the Kobo")
    eq(view.cache["/Books/Two.epub"], "cover", "and keeps the cover it showed")
    B.local_path = nil
    sheet:turn(1)
    back()
    check(sheet.title == "Book details" and sheet.focus_id == "More in this series", "Back returns to the row")
    tap("More in this series")
    check(#added == 2 and added[2].page == 2 and freed == 1, "and again: the page it was on, with the earlier grid freed")
    sheet:close()
    eq(freed, 2, "every grid is freed")
    package.loaded.fern_library_folder = nil
end
T.finish()
