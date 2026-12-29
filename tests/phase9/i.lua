-- run-host:
-- covers: patches/2-fern-recents.lua patches/2-fern-collections.lua patches/fern-shelf-icons/*.svg
-- covers: patches/2-kobo-home-sheets.lua patches/FernWindow.lua patches/storyteller-home/*.lua
-- covers: patches/2-clean-library-grid.lua
-- covers: patches/*.lua patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg patches/kobo-menu-icons/muted/download-off.svg
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: assets/home-backgrounds/shelf-mono-ledge.png patches/kobo-menu-icons/muted/*.svg
-- covers: tests/home/s*/server.lua tests/home/s*/sheets.lua tests/home/s*/shelf.lua
-- covers: tests/support/grid.lua tests/support/registry.lua tests/support/stock-plugin.lua
-- covers: icons/lucide-fine/arrow-down-wide-narrow.svg
-- tier: everyday
--[[
Recently opened on Home's shelves, as the reader uses it: filters, search, books that are gone or only on the
server, the book sheet, Select books and Undo. Every change is compared with what KOReader's history holds and with
the file it is saved in.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local lists = T.use("lists")
local AWAY = "77777777-0000-0000-0000-000000000000"

local function file(L, n) return ("%s/book%02d.epub"):format(L.path, n) end
local function names(list)
    local found = {}
    for i, entry in ipairs(list) do found[i] = entry.file:match("([^/]+)%.%w+$") end
    return table.concat(found, " ")
end
local function held() return names(require("readhistory").hist) end
local function savedList() return names(dofile(require("datastorage"):getDataDir() .. "/history.lua")) end
-- The history, first book first: { path, time }.
local function history(L, ...)
    local ReadHistory = require("readhistory")
    ReadHistory.hist = {}
    for i, entry in ipairs({ ... }) do
        ReadHistory.hist[i] = { file = entry[1], time = entry[2], text = entry[1]:match("[^/]+$"),
            dim = L.home.files[entry[1]] == nil, select_enabled = true, mandatory = "" }
    end
    ReadHistory:_flush()
end
local function away(L, opened, collections)
    local path = L.path .. "/away.epub"
    package.loaded.fern_shelf_list.removedBooks()[AWAY] = { path = path, real = path, opened = opened, collections = collections or {} }
    return path
end

do
    local L = lists{ before = function(scene)
        scene.k.settings.library_home_background = "shelf-wood"
        scene.k.screen.waveform_color = 1
    end }
    history(L, { file(L, 1), 100 })
    L.manager().history:onShowHist()
    L.paint()
    local home = L.home.chooser()._library_background
    local shelf = L.win().grid.proxy._library_background
    local pixel = shelf.image:getPixel(0, 0):getColorRGB32()
    local expected = home.image:getPixel(0, 0):getColorRGB32()
    check(shelf.color_ledges and next(shelf.color_ledges) and pixel.r == 221 and pixel.g == 204 and pixel.b == 170
        and pixel.r == expected.r and pixel.g == expected.g and pixel.b == expected.b,
        "Recently opened uses the same prepared Wood background and shelves as Home")
end

do -- None, one, several; the star; the filters.
    local L = lists()
    local BookList, ReadCollection = require("ui/widget/booklist"), require("readcollection")
    history(L)
    L.manager().history:onShowHist()
    eq(L.texts(), "Empty | Recently opened | No books yet | Books you open appear here, newest first.", "without books it says what it is for")
    L.paint()
    L.tap("back")
    eq(L.win(), nil, "Back closes it")

    ReadCollection:addItem(file(L, 2), "favorites")
    ReadCollection:addCollection("Sea")
    ReadCollection:addItem(file(L, 3), "Sea")
    BookList.setBookInfoCacheProperty(file(L, 1), "been_opened", true)
    BookList.setBookInfoCacheProperty(file(L, 1), "status", "reading")
    history(L, { file(L, 3), 300 }, { file(L, 1), 200 }, { file(L, 2), 100 })
    L.home.covers[file(L, 3)] = false
    L.manager().history:onShowHist()
    eq(L.shown() .. " / " .. L.texts(), "book03 | book01 | book02 / 3 books | Recently opened", "the last one read is first")
    L.paint()
    local win = L.win()
    check(win:cover(win.view.items[1], 100, 150), "the shared shelf list shows Hills while a picture loads")
    L.home.covers[file(L, 3)] = nil
    check(win:inCollections(win.view.items[1]) and not win:inCollections(win.view.items[2]), "a star marks a book of a collection")
    L.tap("filter")
    eq(L.rows(), "All 3 ✓ | New 2 | Reading 1 | On hold 0 | Finished 0 | Deleted 0 | Collection Any | Remove deleted files… (off)")
    L.row("Reading")
    eq(L.shown() .. " / " .. L.texts(), "book01 / Show all | Reading · 1 of 3 | Recently opened")
    L.tap("filter")
    L.row("Collection")
    eq(L.rows(), "Favorites [ ] | Sea [ ] | Select all | Deselect all | Apply", "a collection is a filter too")
    L.row("Sea")
    L.row("Apply")
    eq(L.texts(), "Show all | 2 filters · 0 of 3 | Recently opened | No books here | Nothing in this list matches the filter.")
    L.tap("clear")
    eq(L.shown(), "book03 | book01 | book02", "Show all clears both")
    L.tap("filter")
    L.row("Collection")
    L.row("Sea")
    L.row("Apply")
    eq(L.shown() .. " / " .. L.texts(), "book03 / Show all | Sea · 1 of 3 | Recently opened")
    L.tap("filter")
    check(L.rows():match("^All 3 | "), "All has no check under a collection")
    L.row("All")
    eq(L.shown() .. " / " .. L.texts(), "book03 | book01 | book02 / 3 books | Recently opened", "and All clears the collection too")
    L.tap("filter")
    L.row("Collection")
    L.row("Favorites")
    L.row("Sea")
    L.row("Apply")
    eq(L.texts():match("^Show all | [^|]+"), "Show all | 2 filters · 0 of 3 ", "each collection counts as a filter")
    L.win():leave()
    L.manager().history:onShowHist()
    eq(L.shown(), "book03 | book01 | book02", "the collection is forgotten when the list closes")
    L.tap("filter")
    L.row("Reading")
    L.win():leave()
    L.manager().history:onShowHist()
    eq(L.shown(), "book01", "the status is kept, as before")
end

do -- Gone and away are two things.
    local L = lists()
    local GONE, TWO = L.path .. "/gone.epub", L.path .. "/two.epub"
    history(L, { file(L, 1), 400 }, { GONE, 300 }, { TWO, 100 })
    local path = away(L, 200)
    L.manager().history:onShowHist()
    eq(L.shown(), "book01 | gone | away | two", "a book whose download was removed keeps its place")
    local items = L.win().view.items
    check(items[2].missing and not items[2].remote and items[3].remote and not items[3].missing, "and is never a deleted file")
    L.paint()
    L.tap("filter")
    check(L.rows():match("New 2 .- Deleted 2 "), "Deleted counts the two files that are gone: " .. L.rows())
    L.sheet():close()

    L.hold("gone")
    eq(L.rows(), "Remove from Recently opened", "a hold on a deleted book offers the one thing left")
    L.row("Remove from Recently opened")
    eq(held() .. " / " .. savedList(), "book01 two / book01 two", "it leaves the list at once")
    eq(L.undo.text, "Removed from Recently opened")
    L.undo.undo()
    eq(held() .. " / " .. savedList(), "book01 gone two / book01 gone two", "Undo brings back even a book whose file is gone")
    eq(L.shown(), "book01 | gone | away | two", "at its own time")

    L.tap("filter")
    L.row("Remove deleted files…")
    eq(L.sheet().spec.title, "Remove 2 books whose files are gone?")
    L.sheet():onBack()
    eq(held(), "book01 gone two", "Cancel removes nothing")
    L.k.ui.tick()
    L.tap("filter")
    L.row("Remove deleted files…")
    L.sheet():activate("primary")
    eq(L.shown(), "book01 | away", "Remove takes out the deleted ones only")
    eq(package.loaded.fern_shelf_list.removedBooks()[AWAY].opened, 200, "never the book of the server")
    L.undo.undo()
    eq(held(), "book01 gone two")

    -- From the filter Deleted, there is nothing left to filter.
    L.tap("filter")
    L.row("Deleted")
    eq(L.shown() .. " / " .. L.texts(), "gone | two / Show all | Deleted · 2 of 4 | Recently opened")
    L.tap("filter")
    L.row("Remove deleted files…")
    L.sheet():activate("primary")
    eq(L.shown() .. " / " .. L.texts(), "book01 | away / 2 books | Recently opened", "the list goes back to All")
    eq(G_reader_settings:readSetting("history_filter"), "all", "and no empty filter stays saved")
    L.undo.undo()
    L.tap("filter")
    L.row("Deleted")
    for _, name in ipairs({ "gone", "two" }) do
        L.hold(name)
        L.row("Remove from Recently opened")
    end
    eq(L.shown(), "book01 | away", "one by one too")
    L.manager().history.booklist_menu:leave()
    history(L, { file(L, 1), 400 }, { GONE, 300 }, { TWO, 100 })
    L.manager().history:onShowHist()

    -- Several at once, deleted ones among them.
    L.win():startSelection()
    L.tap("actions")
    eq(L.rows(), "Add to collection (off) | Reading status (off) | View selected books (off) | Selection & file options"
        .. " | Remove from Recently opened (off)", "without a book, only the way to Select all is on")
    L.row("Selection & file options")
    eq(L.rows(), "Select all | Deselect all (off) | Select in file browser (off) | Browse bookmarks (off) | Export highlights (off)")
    L.row("Select all")
    eq(L.texts():match("%d selected"), "3 selected", "all but the book of the server")
    L.tap("book01")
    L.tap("actions")
    check(L.rows():match("^Add to collection %(off%) | Reading status %(off%) | View selected books | "), "deleted books have no status")
    L.row("Remove from Recently opened")
    eq(held() .. " " .. L.undo.text, "book01 2 books removed", "deleted books go together")
    L.undo.undo()

    -- An emptied list keeps no filter.
    L.tap("filter")
    L.row("New")
    for path in pairs(package.loaded.fern_shelf_list.removedBooks()) do package.loaded.fern_shelf_list.removedBooks()[path].opened = nil end
    history(L)
    L.win():reload()
    eq(L.texts() .. " / " .. G_reader_settings:readSetting("history_filter"),
        "Empty | Recently opened | No books yet | Books you open appear here, newest first. / all", "an empty list has no filter")
    away(L, 200)
    history(L, { file(L, 1), 400 }, { GONE, 300 }, { TWO, 100 })
    L.win():reload()

    L.hold("away")
    L.row("Remove from Recently opened")
    eq(package.loaded.fern_shelf_list.removedBooks()[AWAY].opened, nil, "a book of the server can be taken out by hand")
    check(package.loaded.fern_shelf_list.removedBooks()[AWAY].path == path, "and its note stays")
    L.undo.undo()
    eq(L.shown(), "book01 | gone | away | two")
end

do -- When the note of the removed downloads can't be read, no book is cleared as deleted: it may be the server's.
    local L = lists({ before = function(L)
        L.write(L.home.data .. "/settings/fern-removed-downloads.json", "{ not a note")
    end })
    history(L, { file(L, 1), 400 }, { L.path .. "/gone.epub", 300 })
    L.manager().history:onShowHist()
    L.tap("filter")
    check(L.rows():match("Remove deleted files… %(off%)$"), "the row is off: " .. L.rows())
    L.sheet():close()
    L.hold("gone")
    L.row("Remove from Recently opened")
    eq(held(), "book01", "one book can still be taken out by hand")
end

do -- The book sheet: Home's own, as a tap on its three dots would give.
    local L = lists()
    history(L, { file(L, 1), 300 }, { file(L, 2), 200 }, { file(L, 3), 100 })
    L.manager().history:onShowHist()
    L.hold("book02")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions | Remove from Recently opened")
    L.sheets.tap("Add to collection")
    eq(L.rows(), "New collection | Favorites [ ] | Select all | Deselect all | Save", "Add to collection asks on a sheet")
    L.row("Favorites")
    L.row("Save")
    check(require("readcollection"):isFileInCollection(file(L, 2), "favorites"), "and keeps the choice")

    L.tap("book03")
    L.k.ui.tick()
    eq(L.opened[1], file(L, 3), "a tap opens a book")
end

do -- More in this series: a book that was opened has the list's last row, one that wasn't has none.
    local L = lists()
    history(L, { file(L, 1), 300 }, { file(L, 2), 200 })
    local function entry(n) return { is_file = true, path = file(L, n), text = ("book%02d"):format(n) } end
    L.controller().seriesBooks = function() return { entry(2), entry(3) }, "Tides" end
    local function sibling(n)
        L.hold("book01")
        L.sheets.tap("Book details")
        L.sheets.tap("More in this series")
        L.sheet():hold(entry(n))
        L.k.ui.tick()
        return L.sheets.labels()
    end
    L.manager().history:onShowHist()
    eq(sibling(3), "Open book | Add to collection | Book details | Reading status | More actions")
    L.sheets.close()
    eq(sibling(2), "Open book | Add to collection | Book details | Reading status | More actions | Remove from Recently opened")
    L.sheets.tap("Remove from Recently opened")
    eq(held(), "book01", "and the row takes out that book")
    L.undo.undo()
end

do -- Select books: from the sheet of a held book, across pages, with every action.
    local L = lists({ books = 20 })
    local ReadHistory = require("readhistory")
    local entries = {}
    for i = 1, 20 do entries[i] = { file(L, i), 1000 - i } end
    history(L, unpack(entries))
    L.manager().history:onShowHist()
    L.paint()
    eq(L.win():pages(), 2)
    L.hold("book02")
    L.sheets.tap("More actions")
    L.sheets.tap("Select books")
    L.tap("book03")
    L.tap("book02")
    L.tap("book02")
    L.win():onNextPage()
    L.tap("book13")
    eq(L.texts():match("%d+ selected"), "3 selected", "the count goes on over the pages")
    L.win():onPrevPage()
    L.tap("actions")
    eq(L.rows(), "Add to collection | Reading status | View selected books | Selection & file options | Remove from Recently opened")
    L.row("View selected books")
    eq(L.rows(), "book02 | book03 | book13")
    L.sheet().back()
    L.row("Selection & file options")
    eq(L.rows(), "Select all | Deselect all | Select in file browser | Browse bookmarks | Export highlights (off)")
    L.sheet().back()
    L.row("Remove from Recently opened")
    eq(#ReadHistory.hist .. " " .. L.undo.text, "17 3 books removed")
    L.undo.undo()
    eq(ReadHistory.hist[2].file .. ReadHistory.hist[13].file, file(L, 2) .. file(L, 13), "Undo puts each in its place")

    L.win():startSelection({ [file(L, 1)] = true })
    L.tap("cancel")
    check(not L.win().selected and #ReadHistory.hist == 20, "Cancel ends the selection and changes nothing")

    -- What Home can do with them stays Home's.
    L.win():startSelection({ [file(L, 1)] = true, [file(L, 4)] = true })
    L.tap("actions")
    L.row("Selection & file options")
    L.row("Select in file browser")
    eq(L.win(), nil)
    check(L.manager().selected_files[file(L, 1)] and L.manager().selected_files[file(L, 4)], "Select in file browser hands them to Home")
end

-- The field and the count can change without painting a visible cover.
for _, recent in ipairs{ true, false } do
    local L = lists{ books = 21 }
    if recent then
        local items = {}
        for i = 1, 21 do items[i] = { file(L, i), 100-i } end
        history(L, unpack(items))
        L.manager().history:onShowHist()
    else
        local collections = require("readcollection")
        collections:addCollection("Sea")
        for i = 1, 21 do collections:addItem(file(L, i), "Sea") end
        L.manager().collections:onShowColl("Sea")
    end
    local win = L.win()
    win:startSearch()
    L.run()
    local painted, paint = 0, win.paintBookTile
    function win:paintBookTile(...) painted = painted + 1; return paint(self, ...) end
    local input = win.view.finder.row.input
    -- Mirror stock InputText:initTextBox before its edit callback.
    L.k.ui.manager:setDirty(input.parent, "ui", input.dimen)
    input:setText("b")
    L.run()
    eq(painted, 0, "typing the first letter paints no covers")
    eq(win.view.finder.text, "b")
    painted = 0
    win:setQuery(win.view.finder, "book0")
    L.paint()
    eq(#win.view.items, 9)
    eq(painted, 0, "dropping hidden matches only paints the count and pager")
    win:setQuery(win.view.finder, "book02")
    L.paint()
    check(painted > 0, "a different result paints the book")
    input:setText("book03")
    check(win.view.finder.row.pending, "the field is ahead of the list")
    win:onSetRotationMode(1)
    L.run()
    eq(win.view.finder.row.input:getText(), "book03")
    eq(L.shown(), "book03", "rotation applies the pending search")
end

-- Compare the actual ink, including the end of the ledge beside the keyboard.
for _, mode in ipairs{0, 1} do
    local L, items = lists{books=21}, {}
    for i = 1, 21 do items[i] = { file(L, i), 100-i } end
    history(L, unpack(items))
    G_reader_settings:saveSetting("library_show_shelves", true)
    G_reader_settings:saveSetting("library_shelf_style", "shelf-wood")
    L.manager().history:onShowHist()
    local win = L.win()
    if mode == 1 then win:onSetRotationMode(mode) end
    win:startSearch()
    L.run()
    local g, bb = win.grid, L.k.screen.bb
    check(g.proxy._library_background.ledge, "the ledge is present")
    local x = g.side and g.last - g.cw or 0
    local w = g.w - x
    local h = (g.side and g.h - win:keyboardHeight() or g.top + g.ih - g.ch) - g.bar
    local function strip()
        local region = require("ffi/blitbuffer").new(w, h, bb:getType())
        region:blitFrom(bb, 0, 0, x, g.bar, w, h)
        local data = require("ffi").string(region.data, region.stride*h)
        region:free()
        return data
    end
    local paint, count = win.paintBookTile, 0
    function win:paintBookTile(...) count = count+1; return paint(self, ...) end
    win:setQuery(win.view.finder, "book0")
    L.paint()
    eq(count, 0, "a new count draws no covers")
    local partial = strip()
    win:paintTo(bb, 0, 0)
    check(count > 0 and partial == strip(), "same strip as a full redraw in orientation " .. mode)
end

do -- Search looks in the books the list shows, and nothing of it stays.
    local L = lists()
    L.props[file(L, 2)] = { title = "Harbor lights", authors = "Ada Example" }
    require("ui/widget/booklist").setBookInfoCacheProperty(file(L, 2), "been_opened", true)
    require("ui/widget/booklist").setBookInfoCacheProperty(file(L, 2), "status", "complete")
    history(L, { file(L, 1), 300 }, { file(L, 2), 200 }, { L.path .. "/harbor walk.epub", 100 })
    L.manager().history:onShowHist()
    local function search(text)
        L.win():startSearch()
        L.k.ui.tick()
        L.win():setQuery(L.win().view.finder, text)
    end
    search("harbor")
    eq(L.shown(), "book02 | harbor walk", "name of the file and book information, also of a deleted book")
    check(not L.win():control("content") and not L.win():control("word"), "a list of what was read makes no collection")
    check(L.texts():match("2 found$"), "with the count: " .. L.texts())
    local win, pages = L.win(), 0
    local refresh = win.refreshPage
    function win:refreshPage(...) pages = pages + 1; return refresh(self, ...) end
    win:setQuery(win.view.finder, "harb")
    eq(pages, 0, "the same two books need no cover refresh")
    win:setQuery(win.view.finder, "harbor l")
    eq(pages, 1, "a different count changes the page")
    win:setQuery(win.view.finder, "walk")
    eq(pages, 2, "one different book with the same count changes the page")
    win:setQuery(win.view.finder, "harbor")
    win.refreshPage = refresh
    L.win():back()
    L.tap("filter")
    L.row("Finished")
    search("harbor")
    eq(L.shown(), "book02", "a filtered list is searched as it is")
    check(L.texts():match("1 found · Finished$"), "and the count names the filter: " .. L.texts())
    L.win():reload()
    eq(L.shown(), "book02", "also when the list is read again")
    L.win():back()
    eq(L.texts(), "Show all | Finished · 1 of 3 | Recently opened", "Back returns to the filter")
    L.tap("clear")
    search("harbor")
    eq(L.shown(), "book02 | harbor walk", "after Show all, the whole list again")
    L.win():back()
    eq(held(), "book01 book02 harbor walk")
end

do -- From an open book: over its page, with the way back to it.
    local L = lists()
    history(L, { file(L, 1), 300 }, { file(L, 2), 200 }, { L.path .. "/gone.epub", 100 })
    L.read_book(file(L, 1))
    L.manager().history:onShowHist()
    check(L.win() and L.win().view, "the list on the shelves opens over a book")
    eq(L.shown() .. " / " .. L.texts(), "book01 | book02 | gone / 3 books | Recently opened")
    L.paint()
    eq(L.win().bar.slots[1].icon_name, "fern-return")
    L.tap("filter")
    check(L.rows():match("Reading 1 "), "the open book counts as Reading: " .. L.rows())
    L.sheet():close()
    L.win():onSetRotationMode(1)
    L.paint()
    eq(L.win():perPage() .. " " .. L.win().dimen.w, "10 1680", "sideways too")
    L.hold("book01")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions | Remove from Recently opened")
    L.sheets.tap("More actions")
    L.sheets.tap("Files & folders")
    eq(L.sheets.labels(), "Show folder | Reset document settings… | Delete local book…", "what moves a file is left out")
    check(not L.sheets.row("Delete local book…").enabled, "and the open book can't be deleted")
    L.sheets.close()
    L.tap("back")
    check(not L.win() and L.manager().document, "Back closes the list over the page")
end

do -- Landscape: ten books a page, and the page stays when the list comes back from a sheet.
    local L = lists({ books = 14 })
    local entries = {}
    for i = 1, 14 do entries[i] = { file(L, i), 1000 - i } end
    history(L, unpack(entries))
    L.manager().history:onShowHist()
    eq(L.win():perPage(), 12, "twelve books upright")
    L.win():onSetRotationMode(1)
    L.paint()
    eq(L.win():perPage() .. " " .. L.win().dimen.w, "10 1680", "ten sideways")
    L.win():onNextPage()
    L.hold("book12")
    L.sheets.tap("Remove from Recently opened")
    eq(L.win().view.page .. " " .. L.shown(), "2 book11 | book13 | book14", "the page stays")
end
T.finish()
