-- run-host:
-- covers: patches/2-fern-collections.lua patches/fern-shelf-icons/*.svg patches/2-kobo-home-sheets.lua
-- covers: patches/FernWindow.lua patches/storyteller-home/*.lua patches/2-clean-library-grid.lua
-- covers: patches/fern-shelf-icons/SOURCE.txt patches/*.lua patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/arrow-down-wide-narrow.svg icons/lucide-fine/arrow_upward.svg
-- covers: assets/home-backgrounds/shelf-mono-ledge.png patches/kobo-menu-icons/muted/*.svg
-- covers: tests/home/s*/server.lua tests/home/s*/sheets.lua tests/home/s*/shelf.lua
-- covers: tests/support/grid.lua tests/support/registry.lua tests/support/stock-plugin.lua
-- tier: everyday
--[[
Collections & favorites on Home's shelves, as the reader uses it: the list, one collection, its filters, sorts and
selection, Add a book, connected folders and search. Every change is compared with what KOReader's collections hold
and with the file they are saved in.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local lists = T.use("lists")

local function file(L, n) return ("%s/book%02d.epub"):format(L.path, n) end
local function names(books)
    local found = {}
    for path in pairs(books or {}) do found[#found + 1] = path:match("([^/]+)%.%w+$") end
    table.sort(found)
    return table.concat(found, " ")
end
local function held(name) return names(require("readcollection").coll[name]) end
local function saved(L)
    return dofile(require("datastorage"):getSettingsDir() .. "/collection.lua")
end
local function savedBooks(L, name)
    local books = {}
    for _, book in ipairs(saved(L)[name] or {}) do books[book.file] = true end
    return names(books)
end
-- Makes a collection straight in KOReader's own table, books in this order.
local function make(name, ...)
    local ReadCollection = require("readcollection")
    if not ReadCollection.coll[name] then ReadCollection:addCollection(name) end
    for _, path in ipairs({ ... }) do ReadCollection:addItem(path, name) end
    ReadCollection:write()
end
local function type_(L, text) -- in the window for a name, then Save
    local window = L.sheet()
    window.input():setText(text)
    window:activate("primary")
    L.k.ui.tick()
end

do
    local L = lists{ before = function(scene)
        scene.k.settings.library_home_background = "shelf-wood"
        scene.k.screen.waveform_color = 1
    end }
    require("readcollection"):addItem(file(L, 1), "favorites")
    L.manager().collections:onShowCollList()
    L.tap("Favorites")
    L.paint()
    local home = L.home.chooser()._library_background
    local shelf = L.win().grid.proxy._library_background
    local pixel = shelf.image:getPixel(0, 0):getColorRGB32()
    local expected = home.image:getPixel(0, 0):getColorRGB32()
    check(shelf.color_ledges and next(shelf.color_ledges) and pixel.r == 221 and pixel.g == 204 and pixel.b == 170
        and pixel.r == expected.r and pixel.g == expected.g and pixel.b == expected.b,
        "Collections & favorites uses the same prepared Wood background and shelves as Home")
end

do -- The list: names, counts, marks, both sorts, manual order, a new collection.
    local L = lists()
    local collections, ReadCollection = L.manager().collections, require("readcollection")
    make("Winter 10", file(L, 1))
    make("Winter 9", file(L, 2), file(L, 3))
    make("autumn")
    collections:onShowCollList()
    eq(L.shown(), "Favorites | Winter 10 | Winter 9 | autumn", "the list has every collection in the reader's order")
    eq(L.texts(), "4 collections | Collections & favorites", "with one title and the count")
    eq(L.win().view.items[3].detail, "2 books", "each says how many books it has")
    eq(L.win().view.items[4].detail, "Empty", "or that it has none")
    L.paint()

    L.tap("sort")
    eq(L.rows(), "Sort A to Z | Sort Z to A | Manual sorting ✓", "there is one order each way, and the manual one, which is in force")
    L.row("Sort A to Z")
    eq(L.shown(), "autumn | Favorites | Winter 9 | Winter 10", "A to Z counts numbers: 9 comes before 10")
    eq(saved(L)["Winter 10"].settings.order, 4, "and the order is saved at once")
    L.tap("sort")
    eq(L.rows(), "Sort A to Z ✓ | Sort Z to A | Manual sorting", "the order in force has the check")
    L.row("Sort Z to A")
    eq(L.shown(), "Winter 10 | Winter 9 | Favorites | autumn", "Z to A is exactly the other way: 10 before 9")

    L.tap("sort")
    eq(L.rows(), "Sort A to Z | Sort Z to A ✓ | Manual sorting")
    L.row("Manual sorting")
    eq(L.rows(), "Winter 10 | Winter 9 | Favorites | autumn | Cancel | up (off) | down (off) | Done", "manual sorting lists them")
    L.row("autumn")
    L.row("up")
    eq(L.rows(), "Winter 10 | Winter 9 | autumn Moving | Favorites | Cancel | up | down | Done", "a tapped row moves with the arrows")
    L.lift("up")
    L.row("Cancel")
    eq(L.shown(), "Winter 10 | Winter 9 | Favorites | autumn", "Cancel changes nothing")
    L.tap("sort"); L.row("Manual sorting"); L.row("autumn"); L.lift("up"); L.row("Done")
    eq(L.shown(), "autumn | Winter 10 | Winter 9 | Favorites", "Done keeps the order")

    L.tap("plus")
    type_(L, "Winter 9")
    check(L.sheet() and not L.sheet().closed, "a name that is taken is not saved")
    type_(L, "Spring")
    eq(L.texts():match("^Empty | Spring"), "Empty | Spring", "a new collection opens")
    L.tap("back")
    eq(L.shown(), "autumn | Winter 10 | Winter 9 | Favorites | Spring", "a new name adds an empty collection")
    check(saved(L).Spring, "which is saved")
    L.tap("plus")
    L.sheet():onBack()
    L.k.ui.tick()
    eq(#L.win().view.items, 5, "Cancel adds none")
end

do -- The hold: the first collection, a new name, removing.
    local L = lists()
    local collections, ReadCollection = L.manager().collections, require("readcollection")
    make("Sea", file(L, 1))
    make("Sky", file(L, 1), file(L, 2))
    collections:onShowCollList()
    L.hold("Favorites")
    eq(L.rows(), "Connected folders None | Open this collection first [ ]", "Favorites can't be renamed or removed")
    L.sheet():close()
    L.hold("Sea")
    eq(L.rows(), "Connected folders None | Open this collection first [ ] | Rename collection… | Remove collection…",
        "the hold on a collection has everything that changes it")
    L.row("Open this collection first")
    eq(L.rows(), "Connected folders None | Open this collection first [x] | Rename collection… | Remove collection…", "the check stays on the sheet")
    L.sheet():close()
    eq(table.concat(L.win().view.items[2].marks, " "), "flag", "a flag marks it in the list")
    eq(saved(L).Sea.settings.default, true, "and the choice is saved")
    L.hold("Sky")
    L.row("Open this collection first")
    L.sheet():close()
    eq(table.concat(L.win().view.items[2].marks, " ") .. table.concat(L.win().view.items[3].marks, " "), "flag", "only one can open first")
    eq(saved(L).Sea.settings.default, nil, "the one before is saved without it")

    -- As after a restart: the file alone says which one opens.
    L.win():leave()
    ReadCollection.last_read_time, ReadCollection.coll_default = 0, nil
    ReadCollection:_read()
    collections:onShowCollList()
    eq(L.texts(), "2 books | Sky", "that collection opens instead of the list")
    L.tap("back")
    eq(L.shown(), "Favorites | Sea | Sky", "and Back goes to the list")
    eq(L.texts(), "3 collections | Collections & favorites")

    L.hold("Sea")
    L.row("Rename collection…")
    type_(L, "Shore")
    eq(L.shown() .. ": " .. savedBooks(L, "Shore"), "Favorites | Shore | Sky: book01", "a new name keeps the books and the place")
    L.hold("Shore")
    L.row("Remove collection…")
    eq(L.sheet().spec.consequence or L.sheet().spec.body, "The books stay on the Kobo.")
    L.sheet():activate("primary")
    eq(L.shown(), "Favorites | Sky", "removing it asks first")
    eq(saved(L).Shore, nil)
    check(L.home.files[file(L, 1)], "and leaves its books alone")
    L.tap("back")
    eq(L.win(), nil, "Back from the list closes it")
end

do -- One collection: filters, sorts, manual order.
    local L = lists()
    local ReadCollection, BookList = require("readcollection"), require("ui/widget/booklist")
    for i, author in ipairs({ "Ada Example\nBo Sample", "Bo Sample", "Cy Test" }) do L.props[file(L, i)] = { title = "Tale " .. 13 - i, authors = author } end
    make("Sea", file(L, 1), file(L, 2), file(L, 3), file(L, 4))
    BookList.setBookInfoCacheProperty(file(L, 2), "been_opened", true)
    BookList.setBookInfoCacheProperty(file(L, 2), "status", "complete")
    L.manager().collections:onShowColl("Sea")
    eq(L.shown(), "book01 | book02 | book03 | book04", "a collection opens in its manual order")
    eq(L.texts(), "4 books | Sea")
    L.paint()

    L.tap("filter")
    eq(L.rows(), "New 3 [ ] | Reading 0 [ ] | On hold 0 [ ] | Finished 1 [ ] | Author Any | Series Any | Language Any | Keywords Any"
        .. " | Reset all filters (off)", "Filter counts the books of each status")
    L.row("Finished")
    eq(L.shown() .. " / " .. L.texts(), "book02 / Show all | Finished · 1 of 4 | Sea", "a tap filters at once and the title says so")
    check(not L.win():control("sort"), "a filtered list can't be sorted")
    L.tap("clear")
    eq(L.shown(), "book01 | book02 | book03 | book04", "Show all takes the filters off")
    L.tap("filter")
    L.row("Author")
    eq(L.rows(), "Any ✓ | N/A 1 | Ada Example 1 | Bo Sample 2 | Cy Test 1", "each author counts on their own")
    L.row("Bo Sample")
    eq(L.shown(), "book01 | book02", "also in a book of two")
    L.tap("filter")
    check(L.rows():match("^New 1 %[ %] | Reading 0 %[ %] | On hold 0 %[ %] | Finished 1 %[ %]"),
        "each status counts the books of the author chosen: " .. L.rows())
    L.row("Finished")
    eq(L.shown() .. " / " .. L.texts(), "book02 / Show all | 2 filters · 1 of 4 | Sea", "two filters add up")
    L.tap("filter")
    L.row("Author")
    eq(L.rows(), "Any | Bo Sample 1 ✓", "and each author the finished books")
    L.sheet():close()
    eq(saved(L).Sea.settings.filter.show.props.authors, "Bo Sample", "and are saved, as KOReader keeps them")
    L.win():leave()
    L.manager().collections:onShowColl("Sea")
    eq(L.shown() .. " / " .. L.texts(), "book02 / Show all | 2 filters · 1 of 4 | Sea", "they stay when the collection closes")
    L.tap("filter")
    L.row("Reset all filters")
    eq(L.shown(), "book01 | book02 | book03 | book04")

    L.tap("sort")
    eq(L.rows(), "Authors | Title | Keywords | Series | Name | Name (natural sorting) | Size | Last read date"
        .. " | Reverse sorting [ ] (off) | Manual sorting ✓", "every sort is on one sheet")
    L.row("Name")
    L.tap("sort")
    L.row("Reverse sorting")
    eq(L.shown(), "book04 | book03 | book02 | book01", "reversed")
    L.tap("sort")
    L.row("Manual sorting")
    L.row("Tale 12")
    L.row("up")
    L.row("Done")
    eq(L.shown(), "book04 | book03 | book01 | book02", "manual sorting starts from the order on the shelves")
    eq(ReadCollection.coll_settings.Sea.collate, nil, "and replaces the sort")
    L.tap("close")
    eq(L.win(), nil, "× goes straight home")
end

do -- Selecting: copy, move with an exact Undo, remove, and a new collection made only with Save.
    local L = lists()
    local ReadCollection = require("readcollection")
    make("Sea", file(L, 1), file(L, 2), file(L, 3))
    make("Sky", file(L, 3))
    L.manager().collections:onShowColl("Sea")
    L.tap("more")
    eq(L.rows(), "Select books | Add a book | Add all books from a folder | Add all books from a folder and its subfolders")
    L.row("Select books")
    eq(L.texts(), "3 books | Sea | Cancel | 0 selected | Actions", "nothing is selected yet")
    L.tap("actions")
    eq(L.sheet().title .. ": " .. L.rows(), "No books selected: Copy to collection (off) | Move to collection (off)"
        .. " | Remove from collection… (off) | Select all | Deselect all (off) | Select in file browser (off)",
        "Actions opens without a book too, for Select all")
    L.row("Select all")
    eq(L.texts(), "3 books | Sea | Cancel | 3 selected | Actions")
    L.tap("book02")
    L.tap("book01")
    L.tap("book03")
    L.tap("book01")
    L.tap("book03")
    eq(L.texts(), "3 books | Sea | Cancel | 2 selected | Actions")
    L.tap("actions")
    eq(L.rows(), "Copy to collection | Move to collection | Remove from collection… | Select all | Deselect all | Select in file browser")

    L.row("Move to collection")
    eq(L.rows(), "New collection | Favorites [ ] | Sky [ ] | Select all | Deselect all | Save (off)", "the collection itself is not offered")
    L.row("New collection")
    type_(L, "Shore")
    eq(L.rows(), "New collection | Favorites [ ] | Sky [ ] | Shore [x] | Select all | Deselect all | Save")
    L.sheet():close()
    eq(ReadCollection.coll.Shore, nil, "closing the sheet makes no collection")
    eq(held("Sea"), "book01 book02 book03", "and moves nothing")

    local entry, order = ReadCollection.coll.Sea[file(L, 1)], ReadCollection.coll.Sea[file(L, 1)].order
    L.tap("actions")
    L.row("Move to collection")
    L.row("Sky")
    L.row("Save")
    eq(held("Sea") .. " / " .. held("Sky"), "book02 / book01 book03", "a move takes them out and puts them in")
    eq(savedBooks(L, "Sea") .. " / " .. savedBooks(L, "Sky"), "book02 / book01 book03", "in the file too")
    check(not L.win().selected, "and the selection ends")
    eq(L.undo.text, "2 books moved to “Sky”")
    L.undo.undo()
    eq(held("Sea") .. " / " .. held("Sky"), "book01 book02 book03 / book03", "Undo leaves what Sky had before")
    check(ReadCollection.coll.Sea[file(L, 1)] == entry and entry.order == order, "with each book in its own place")
    eq(L.shown(), "book01 | book02 | book03")

    L.win():startSelection({ [file(L, 2)] = true })
    L.tap("actions")
    L.row("Copy to collection")
    L.row("Favorites")
    L.row("Save")
    eq(held("Sea") .. " / " .. held("favorites"), "book01 book02 book03 / book02", "a copy leaves them where they are")

    -- A new collection that is not checked at Save would be empty: it is not made.
    L.win():startSelection({ [file(L, 1)] = true })
    L.tap("actions")
    L.row("Copy to collection")
    L.row("New collection")
    type_(L, "Shore")
    L.row("Shore")
    L.row("Sky")
    L.row("Save")
    eq(held("Sky") .. " / " .. tostring(ReadCollection.coll.Shore) .. tostring(saved(L).Shore), "book01 book03 / nilnil",
        "a new collection unchecked before Save is not made")
    ReadCollection:removeItem(file(L, 1), "Sky")

    L.win():startSelection({ [file(L, 2)] = true, [file(L, 3)] = true })
    L.tap("actions")
    L.row("Remove from collection…")
    eq(L.sheet().spec.title, "Remove from “Sea”?")
    L.sheet():onBack()
    eq(held("Sea"), "book01 book02 book03", "Cancel removes nothing")
    L.k.ui.tick()
    L.tap("actions")
    L.row("Remove from collection…")
    L.sheet():activate("primary")
    eq(held("Sea") .. " / " .. L.shown(), "book01 / book01", "Remove takes both out")
    L.undo.undo()
    eq(L.shown(), "book01 | book02 | book03", "and Undo puts them back in order")

    -- A filter under a selection: only what is still in the list counts.
    L.win():startSelection({ [file(L, 1)] = true, [file(L, 2)] = true })
    require("readcollection"):removeItem(file(L, 1), "Sea", true)
    L.win():reload()
    eq(L.texts(), "2 books | Sea | Cancel | 1 selected | Actions", "a book that left the list is no longer selected")
    L.tap("cancel")
    eq(L.texts(), "2 books | Sea")
end

do -- Hold a book: Home's own sheet, with this list's last row.
    local L = lists()
    make("Sea", file(L, 1), file(L, 2))
    L.manager().collections:onShowColl("Sea")
    L.hold("book01")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions | Remove from collection",
        "a hold opens Home's book sheet, and the way out of the collection is last")
    L.sheets.tap("More actions")
    L.sheets.tap("Files & folders")
    eq(L.sheets.labels():match("^[^|]+| [^|]+"), "Open with… | Show folder ", "Show folder is with the file actions, second")
    L.sheets.back()
    L.sheets.back()
    L.sheets.tap("Remove from collection")
    eq(held("Sea") .. " / " .. L.undo.text, "book02 / Removed from collection", "it takes the book out at once")
    L.undo.undo()
    eq(held("Sea"), "book01 book02")
    L.hold("book01")
    L.sheets.tap("More actions")
    L.sheets.tap("Select books")
    eq(L.texts(), "2 books | Sea | Cancel | 1 selected | Actions", "Select books starts with that book, in this list")
    check(not L.manager().selected_files, "not on Home below")
    L.tap("cancel")
    L.tap("book02")
    L.k.ui.tick()
    eq(#L.opened .. " " .. L.opened[1]:match("[^/]+$"), "1 book02.epub", "a tap opens a book")
    package.loaded.kobo_home_sheets.showSort{ sort_modes = {}, sortMode = function() end } -- the class is Home's again
    check(L.sheet().kobo_sheet)
end

do -- What a book is added to, by name and by number.
    local L = lists()
    local M, said = package.loaded.fern_shelf_list, nil
    M.notify = function(text) said = text end
    make("Sea", file(L, 1), file(L, 2))
    make("Sky")
    L.manager().collections:onShowColl("Sea")
    local function add(files, how, ...)
        M.addSelected(L.win(), { title = "x", files = files, exclude = "Sea", [how] = true })
        for _, name in ipairs({ ... }) do L.row(name) end
        L.row("Save")
        return said
    end
    local one, two = { [file(L, 1)] = true }, { [file(L, 1)] = true, [file(L, 2)] = true }
    eq(add(one, "add", "Sky"), "1 book added to “Sky”", "Added to names the number of books")
    eq(add(two, "add", "Sky"), "2 books added to “Sky”")
    eq(add(two, "add", "Sky", "Favorites"), "2 books added to 2 collections")
    eq(add(two, "copy", "Sky", "Favorites"), "2 books copied to 2 collections")
    add(two, "move", "Sky", "Favorites")
    eq(L.undo.text, "2 books moved to 2 collections")
end

do -- Add a book: folders, books that are already in, and a search, with one selection.
    local L = lists({ before = function(L) L.home.addBooks(3, L.path .. "/Cooking") end })
    make("Sea")
    L.manager().collections:onShowColl("Sea")
    eq(L.texts():gsub("^.-This", "This"), "This collection is empty | Add a book here, or hold any book and tap Add to collection. | Add books",
        "an empty collection says what to do")
    L.tap("card")
    eq(L.sheet().title .. ": " .. L.rows(), "Add books: Add a book | Add all books from a folder"
        .. " | Add all books from a folder and its subfolders", "Add books offers every way to add")
    L.sheet():close()
    require("readcollection"):addItem(file(L, 2), "Sea")
    L.win():reload()
    L.tap("more")
    L.row("Add a book")
    eq(L.shown(), "Cooking | book01 | book02 | book03 | book04 | book05 | book06", "the Home folder, its folders first")
    eq(L.texts(), "Add to Sea | Cancel | 0 selected | Add")
    eq(L.win().view.items[1].detail, "3 books")
    L.tap("book02")
    eq(L.texts(), "Add to Sea | Cancel | 0 selected | Add", "a book that is in can't be added again")
    L.tap("book01")
    L.tap("Cooking")
    eq(L.texts(), "Add to Sea · 3 books | Cooking | Cancel | 1 selected | Add", "a folder opens here and keeps the selection")
    L.tap("book03")
    L.tap("up")
    eq(L.texts(), "Add to Sea | Cancel | 2 selected | Add", "the way up too")
    L.win():startSearch()
    L.win():setQuery(L.win().view.finder, "book06")
    eq(L.shown(), "book06", "search looks through every folder")
    L.tap("book06")
    L.k.ui.tick()
    L.tap("actions")
    eq(held("Sea"), "book02", "the footer is under the keyboard")
    L.tap("keyboard")
    L.tap("actions")
    eq(held("Sea") .. " / " .. savedBooks(L, "Sea"), "book01 book02 book03 book06 / book01 book02 book03 book06", "Add adds them all")
    eq(L.win().view.path .. " " .. tostring(L.win().view.pick), "Sea nil", "and returns to the collection")
    L.tap("more")
    L.row("Add a book")
    L.tap("book04")
    L.tap("cancel")
    eq(held("Sea"), "book01 book02 book03 book06", "Cancel adds nothing")
end

do -- Search: results stay on the screen, and Save as collection is the only thing that keeps them.
    local L = lists()
    local ReadCollection = require("readcollection")
    local Field = require("ui/widget/inputtext")
    function Field:addChars(chars)
        if chars == "\n" then
            L.k.ui.manager:scheduleIn(0.3, function() self.enter_callback() end)
        end
    end
    L.props[file(L, 3)] = { title = "Harbor lights", authors = "Ada Example" }
    L.props[file(L, 2)] = { title = "The harbor’s lights – a walk", authors = "Ada Example" }
    make("Sea", file(L, 1), file(L, 2), file(L, 3))
    L.manager().collections:onShowColl("Sea")
    local before = names(ReadCollection.coll)
    L.win():startSearch()
    local finder = L.win().view.finder
    eq(L.shown(), "book01 | book02 | book03", "before a letter, the whole collection")
    check(finder.row and finder.row.input:isKeyboardVisible(), "with the keyboard")
    L.k.ui.tick()
    check(L.win():control("keyboard"), "and a button that hides it")
    local input = finder.row.input
    input:setText("Harbor")
    L.k.ui.advance(0.35)
    input:addChars("\n")
    L.k.ui.advance(0.26)
    eq(finder.text, "Harbor", "Enter keeps the original typing deadline in Collections")
    check(input:isKeyboardVisible(), "Enter has its ordinary keyboard delay in Collections")
    L.k.ui.advance(0.05)
    check(not input:isKeyboardVisible(), "Enter closes the keyboard at its ordinary deadline")
    input:onShowKeyboard()
    input:setText("Harbor li")
    input:onCloseKeyboard()
    input:onShowKeyboard()
    input:setText("Harbor lig")
    L.k.ui.tick()
    eq(finder.text, "Harbor lig", "closing the keyboard keeps the scheduled apply in Collections")
    input:setText("")
    L.k.ui.advance(0.61)
    L.win():setQuery(finder, "HARBOR LI")
    eq(L.shown(), "book03", "book information counts, in any case")
    L.tap("case")
    eq(L.texts():match("No books found"), "No books found", "Case sensitive is stricter")
    L.tap("case")
    L.win():setQuery(finder, "HARBOR'S LIGHTS - ")
    eq(L.shown(), "book02", "a curly apostrophe and a dash are found with those of the keyboard")
    L.win():setQuery(finder, "HARBOR LI")
    L.tap("keyboard")
    L.tap("word")
    eq(L.sheet().input():getText(), "Search results: HARBOR LI", "Save as collection asks for the name")
    L.sheet():onBack()
    L.k.ui.tick()
    L.win():back()
    eq(L.win().view.path .. ": " .. L.shown(), "Sea: book01 | book02 | book03", "Back is where the search began")
    eq(names(ReadCollection.coll), before, "and there is no new collection")
    L.win():startSearch()
    L.k.ui.tick()
    L.win():setQuery(L.win().view.finder, "*")
    L.tap("keyboard")
    L.tap("word")
    type_(L, "Found")
    eq(savedBooks(L, "Found") .. " / " .. L.texts(), "book01 book02 book03 / 3 books | Found", "Save makes it and opens it")

    -- Inside the books: one at a time, and what was found before a stop stays.
    L.win():startSearch()
    finder = L.win().view.finder
    L.win():setQuery(finder, "whale")
    L.tap("content")
    local Trapper, read = require("ui/trapper"), {}
    Trapper.dismissableRunInSubprocess = function(_, task, card)
        read[#read + 1] = L.texts():match("Searching[^|]+books")
        if #read == 3 then card.dismiss_callback = function() end; finder.busy.stop(); return false end
        return true, task()
    end
    package.loaded.fern_shelf_list.readsInside = function(path) return path == file(L, 2) end
    check(L.win():control("search") and #read == 0, "book content waits for Search")
    finder.row.input:setText("whales") -- Enter comes before the pause that hands the text over
    finder.row.input.enter_callback()
    L.k.ui.tick()
    eq(finder.text, "whales", "the letters just typed count")
    check(not finder.row.input:isKeyboardVisible(), "Enter runs the search, and hides the keyboard")
    eq(table.concat(read, ", "), "Searching… 1 of 3 books, Searching… 2 of 3 books, Searching… 3 of 3 books", "it says how far it is")
    eq(L.shown(), "book02", "and keeps what it found")

    -- Search right after a letter: it counts, without the pause in the typing.
    L.win():setQuery(finder, "wha")
    read = {}
    local asked
    package.loaded.fern_shelf_list.readsInside = function(_, text) asked = text; return true end
    Trapper.dismissableRunInSubprocess = function(_, task) return true, task() end
    finder.row.input:setText("whale song")
    L.tap("search")
    eq(finder.text .. " / " .. tostring(asked), "whale song / whale song", "Search takes the letters just typed")
    L.k.ui.advance(1)
    eq(L.shown(), "book01 | book02 | book03", "and what it found stays after the pause")
end

do -- The search over all collections: nothing to select there, and nothing stays selected.
    local L = lists()
    make("Sea", file(L, 1), file(L, 2))
    L.manager().collections:onShowCollList()
    L.win():startSearch()
    L.k.ui.tick()
    L.tap("keyboard")
    L.hold("book01")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions", "a hold opens the book sheet")
    L.sheets.tap("More actions")
    check(not L.sheets.has("Select books"), "without Select books: " .. L.sheets.labels())
    L.sheets.close()
    L.tap("back")
    eq(L.texts(), "2 collections | Collections & favorites")
    L.tap("Sea")
    L.win():startSearch()
    L.k.ui.tick()
    L.tap("keyboard")
    L.hold("book01")
    L.sheets.tap("More actions")
    check(L.sheets.has("Select books"), "the search in one collection has it")
end

do -- More in this series opens the sheet of another book from inside the first one: the same rules hold there.
    local L = lists({ books = 14 })
    local function entry(n) return { is_file = true, path = file(L, n), text = ("book%02d"):format(n) } end
    L.controller().seriesBooks = function(_, _uuid, path)
        local others = {}
        for _, n in ipairs({ 1, 2, 13, 14 }) do if path ~= file(L, n) then others[#others + 1] = entry(n) end end
        return others, "Tides"
    end
    local function sibling(n)
        L.sheets.tap("Book details")
        L.sheets.tap("More in this series")
        L.sheet():hold(entry(n))
        L.k.ui.tick()
        return L.sheets.labels()
    end
    local ROWS = "Open book | Add to collection | Book details | Reading status | More actions"
    local all = {}
    for n = 1, 13 do all[n] = file(L, n) end
    make("Sea", unpack(all))

    L.manager().collections:onShowCollList()
    L.win():startSearch()
    L.k.ui.tick()
    L.tap("keyboard")
    L.hold("book01")
    eq(sibling(2), ROWS, "over all collections, another book has no last row")
    L.sheets.tap("More actions")
    check(not L.sheets.has("Select books"), "and no Select books: " .. L.sheets.labels())
    L.sheets.close()
    L.tap("back")

    L.tap("Sea")
    L.hold("book01")
    eq(sibling(13), ROWS .. " | Remove from collection", "in a collection, another book of it has the last row")
    eq(sibling(2), ROWS .. " | Remove from collection", "also from sheet to sheet")
    eq(sibling(14), ROWS, "a book of the series that is not in the collection has none")
    L.sheets.tap("More actions")
    check(not L.sheets.has("Select books"), "and can't be selected there: " .. L.sheets.labels())
    L.sheets.tap("Files & folders")
    eq(L.sheets.labels(), "Open with… | Show folder | Rename… | Cut | Copy | Reset document settings… | Delete local book…",
        "Show folder stands second")
    L.sheets.close()
    L.hold("book01")
    sibling(13)
    L.sheets.tap("More actions")
    L.sheets.tap("Files & folders")
    check(L.sheets.has("Show folder"), "a book of the list has Show folder")
    L.sheets.back()
    L.sheets.tap("Select books")
    eq(L.shown() .. " / " .. L.texts(), "book13 / 13 books | Sea | Cancel | 1 selected | Actions", "Select books starts with it, on its page")
    L.tap("actions")
    check(L.rows():match("^Copy to collection | "), "and Actions opens: " .. L.rows())
    L.sheet():close()
    L.tap("cancel")
    L.hold("book13")
    sibling(2)
    L.sheets.tap("Remove from collection")
    check(not require("readcollection").coll.Sea[file(L, 2)] and require("readcollection").coll.Sea[file(L, 13)], "the last row takes out that book")
    L.undo.undo()

    -- A book the search leaves out is still of the collection, but it can't be selected unseen.
    L.win():startSearch()
    L.k.ui.tick()
    L.win():setQuery(L.win().view.finder, "book01")
    L.tap("keyboard")
    L.hold("book01")
    eq(sibling(2), ROWS .. " | Remove from collection")
    L.sheets.tap("More actions")
    check(not L.sheets.has("Select books"), "a book that is not on the shelves can't be selected: " .. L.sheets.labels())
    L.sheets.close()
end

do -- Home opens its own sheet after a list has been open: Choose another edition finds it in package.loaded.
    local L = lists()
    make("Sea", file(L, 1))
    L.manager().collections:onShowColl("Sea")
    L.hold("book01")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions | Remove from collection",
        "in the list, the sheet has the list's last row")
    L.sheets.close()
    L.win():leave()
    L.k.ui.tick()
    check(not L.win(), "the list is closed")
    local home, window = L.controller(), L.k.ui.windows()[#L.k.ui.windows()]
    local done, problem = pcall(home.openBookSheet, home, L.books[2][1], home.state)
    check(done, "Home opens the sheet of the other edition: " .. tostring(problem))
    L.k.ui.tick()
    check(L.k.ui.windows()[#L.k.ui.windows()] ~= window and L.sheet() and L.sheet().title == "Undertow", "of that book")
    check(L.sheets.has("Download book") and not L.sheets.has("Remove from collection"), "with Home's rows only: " .. L.sheets.labels())
    L.sheets.close()
end

do -- The marks of a collection stand beside its title too.
    local L = lists()
    make("Sea", file(L, 1))
    local settings = require("readcollection").coll_settings.Sea
    settings.default, settings.folders, settings.filter = true, { [L.path] = { subfolders = false } }, { add = { filetype = "epub" } }
    L.manager().collections:onShowCollList()
    eq(table.concat(L.win().view.items[2].marks, " "), "flag folder filter")
    L.tap("Sea")
    eq(table.concat(L.win().view:head(L.win()).marks, " "), "flag folder filter", "the open collection has the marks of its tile")
    L.paint()
end

do -- Twelve collections of the same sixty books, by author: what is known of a book is read once.
    local L = lists({ books = 60 })
    local ReadCollection, files = require("readcollection"), {}
    for i = 1, 60 do files[file(L, i)] = true end
    for n = 1, 12 do
        ReadCollection:addCollection("Shelf " .. n)
        ReadCollection:addItemsMultiple(files, { ["Shelf " .. n] = true })
        ReadCollection.coll_settings["Shelf " .. n].collate = "authors"
    end
    ReadCollection:write()
    local function most()
        local top, all = 0, 0
        for _, count in pairs(L.reads) do top, all = math.max(top, count), all + count end
        for path in pairs(L.reads) do L.reads[path] = nil end
        return top .. " " .. all
    end
    most()
    L.manager().collections:onShowCollList()
    L.paint()
    eq(most(), "1 60", "the first drawing asks once for each of the 60 books")
    L.win():refreshAll()
    L.paint()
    eq(most(), "0 0", "the same shelves again ask for none")
    L.win():changed()
    L.paint()
    eq(most(), "1 60", "after a change, once more")
end

do -- Files that are gone: they stay as Deleted, and only the list's own row takes them out.
    local L = lists()
    local ReadCollection, M = require("readcollection"), package.loaded.fern_shelf_list
    local GONE = L.path .. "/gone.epub"
    make("Sea", file(L, 1), file(L, 2))
    -- As KOReader reads the file at the start: without the book whose file is gone.
    local store = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/collection.lua")
    table.insert(store.data.Sea, { file = GONE, order = 9 })
    store:flush()
    ReadCollection.last_read_time = 0
    ReadCollection:_read()
    eq(held("Sea"), "book01 book02", "KOReader drops it")
    M.restoreMissing()
    eq(held("Sea"), "book01 book02 gone", "Fern puts it back")

    -- A book of the server whose download was removed is not a deleted file.
    local AWAY = L.path .. "/away.epub"
    M.removedBooks()["77777777-0000-0000-0000-000000000000"] = { path = AWAY, real = AWAY, collections = { Sea = 5 }, opened = 100 }
    L.manager().collections:onShowColl("Sea")
    eq(L.shown() .. " / " .. L.texts(), "book01 | book02 | away | gone / 4 books | Sea", "both show, each in its place")
    check(L.win().view.items[4].missing and L.win().view.items[3].remote and not L.win().view.items[3].missing, "and only one is deleted")
    L.paint()
    L.tap("gone")
    eq(L.rows(), "Remove from collection", "a tap on a deleted book only offers the way out")
    check(L.sheet().title == "gone" and #L.opened == 0, "and opens nothing")
    L.sheet():close()
    L.tap("filter")
    check(L.rows():match("Deleted 1 %[ %]"), "Deleted is a filter when there are any")
    L.row("Deleted")
    eq(L.shown(), "gone")
    L.tap("filter")
    L.row("Remove deleted files…")
    eq(L.sheet().spec.title .. " " .. (L.sheet().spec.body or ""), "Remove 1 book whose file is gone? No files are deleted.", "clearing asks, with the count")
    L.sheet():onBack()
    eq(held("Sea"), "book01 book02 gone")
    L.k.ui.tick()
    L.tap("filter")
    L.row("Remove deleted files…")
    L.sheet():activate("primary")
    eq(held("Sea") .. " " .. savedBooks(L, "Sea"), "book01 book02 book01 book02", "and takes out the deleted one only")
    eq(L.shown() .. " / " .. L.texts(), "book01 | book02 | away / 3 books | Sea", "the list goes back to all its books")
    eq(require("util").tableGetValue(saved(L).Sea.settings, "filter", "show"), nil, "and no filter stays saved")
    check(M.removedBooks()["77777777-0000-0000-0000-000000000000"].collections.Sea, "never the book of the server")
    L.undo.undo()
    eq(held("Sea"), "book01 book02 gone", "with an Undo")

    -- Picked with the others: what needs a file leaves it out, Remove takes it too.
    L.win():startSelection()
    L.tap("actions")
    L.row("Select all")
    eq(L.texts(), "4 books | Sea | Cancel | 3 selected | Actions", "a deleted book can be selected, one of the server can't")
    L.paint()
    make("Sky")
    L.tap("actions")
    L.row("Copy to collection")
    L.row("Sky")
    L.row("Save")
    eq(held("Sky"), "book01 book02", "a copy takes only the books that are on the Kobo")
    L.win():startSelection({ [GONE] = true })
    L.tap("actions")
    eq(L.rows(), "Copy to collection (off) | Move to collection (off) | Remove from collection… | Select all | Deselect all"
        .. " | Select in file browser (off)", "with only a deleted book there is one thing to do")
    L.row("Remove from collection…")
    eq(L.sheet().spec.consequence or L.sheet().spec.body, "No files are deleted.")
    L.sheet():activate("primary")
    eq(held("Sea"), "book01 book02")

    -- Emptied under a filter, a collection says so and offers the ways to add.
    make("Fog", file(L, 3))
    L.win():leave()
    L.manager().collections:onShowColl("Fog")
    L.tap("filter")
    L.row("New")
    L.hold("book03")
    L.sheets.tap("Remove from collection")
    check(L.texts():match("^Empty | Fog | This collection is empty") and L.win():control("card"), "no filter is left on nothing: " .. L.texts())
end

do -- The file of the collections is cut short, missing or written anew: Deleted books come from the copy KOReader read.
    local L = lists()
    local ReadCollection, M = require("readcollection"), package.loaded.fern_shelf_list
    local PATH, GONE = require("datastorage"):getSettingsDir() .. "/collection.lua", L.path .. "/gone.epub"
    make("Sea", file(L, 1))
    local store = require("luasettings"):open(PATH)
    table.insert(store.data.Sea, { file = GONE, order = 9 })
    local whole = "return " .. require("dump")(store.data, nil, true)
    table.remove(store.data.Sea)
    local without = "return " .. require("dump")(store.data, nil, true)
    local function start(now, old) -- as at the start of Fern
        os.remove(PATH)
        if now then L.write(PATH, now) end
        L.write(PATH .. ".old", old)
        ReadCollection.last_read_time = 0
        ReadCollection:_read()
        M.restoreMissing()
        return held("Sea")
    end
    eq(start(whole:sub(1, 40), whole), "book01 gone", "cut short")
    ReadCollection:write({ Sea = true })
    eq(savedBooks(L, "Sea"), "book01 gone", "and the next save keeps it")
    eq(start("", whole), "book01 gone", "empty")
    eq(start(nil, whole), "book01 gone", "missing")
    eq(start(without, whole), "book01", "a file that can be read is the only one that counts")
end

do -- A book of the server that is taken out stays out after a restart: the note on storage follows, and Undo too.
    local L = lists()
    local M = package.loaded.fern_shelf_list
    local AWAY, ID = L.path .. "/away.epub", "77777777-0000-0000-0000-000000000000"
    local NOTE = require("datastorage"):getDataDir() .. "/settings/fern-removed-downloads.json"
    local function noted()
        local text = L.read(NOTE)
        return text and require("json").decode(text).books[ID].collections.Sea
    end
    make("Sea", file(L, 1))
    M.removedBooks()[ID] = { path = AWAY, real = AWAY, collections = { Sea = 5 }, opened = 100 }
    check(M.saveRemovedBooks() and noted() == 5, "the note is on storage")
    L.manager().collections:onShowColl("Sea")
    L.hold("away")
    L.row("Remove from collection")
    eq(L.shown(), "book01", "it leaves the collection")
    check(L.read(NOTE) and noted() == nil, "and the note on storage")
    L.undo.undo()
    eq(noted(), 5, "Undo brings both back")
end

do -- Manual sorting while a book of the server leaves the list: its note is gone when Done is tapped.
    local L = lists()
    local M = package.loaded.fern_shelf_list
    local AWAY, ID = L.path .. "/away.epub", "77777777-0000-0000-0000-000000000000"
    make("Sea", file(L, 1), file(L, 2))
    L.manager().collections:onShowColl("Sea")
    M.removedBooks()[ID] = { path = AWAY, real = AWAY, collections = { Sea = 5 }, opened = 100 }
    L.win():reload()
    for turn, gone in ipairs({ function() M.removedBooks()[ID].collections = {} end, function() M.removedBooks()[ID] = nil end }) do
        M.removedBooks()[ID] = { path = AWAY, real = AWAY, collections = { Sea = 5 }, opened = 100 }
        L.win():reload()
        L.tap("sort")
        L.row("Manual sorting")
        L.row(turn == 1 and "book02" or "book01")
        L.row("up")
        gone()
        L.row("Done")
        check(not (M.removedBooks()[ID] and M.removedBooks()[ID].collections.Sea), "the book stays out")
        eq(L.shown():match("^book%d+"), turn == 1 and "book02" or "book01", "and the others keep the new order")
    end
end

do -- Names: very long, and the same word twice.
    local L = lists()
    local long = ("Books to finish before the end of the long rainy winter "):rep(3)
    make(long, file(L, 1))
    make("Sea")
    make("sea")
    L.manager().collections:onShowCollList()
    L.paint()
    eq(#L.win().view.items, 4)
    L.tap(long)
    L.paint()
    local title = L.texts():match("| (.*)$")
    check(title:match("^Books to finish before"), "a long title takes two lines at most")
    -- A long value of a filter leaves the title its room.
    local SERIES = ("The long voyages of the northern coast "):rep(3):sub(1, 85)
    L.props[file(L, 1)] = { series = SERIES }
    L.tap("filter")
    L.row("Series")
    L.row(SERIES)
    check(L.texts():match("^Show all | 1 filter .- 1 of 1 | "), "a long value is counted, not written out: " .. L.texts())
    for _, part in ipairs(L.win().parts) do
        if part.widget and part.widget.text and part.widget.text:match("^1 filter") then
            local left = part.x
            for _, other in ipairs(L.win().parts) do
                if other.widget and other.widget.text and other.widget.text:match("^Books to finish") then
                    check(other.x + other.widget:getSize().w <= left, "and stands beside the title")
                end
            end
        end
    end
    L.tap("clear")
    -- A name only a different case apart is another collection.
    L.tap("back")
    L.tap("sea")
    eq(L.win().view.path, "sea")
end

do -- From other places: the sheet that asks for collections.
    local L = lists()
    make("Sea", file(L, 1))
    local got
    L.manager().collections:onShowCollList(file(L, 1), function(names_) got = names_ end)
    eq(L.rows(), "New collection | Favorites [ ] | Sea [x] | Select all | Deselect all | Save", "a book's collections are checked")
    L.row("Sea")
    L.row("Favorites")
    L.row("Save")
    eq(names(got and { ["/" .. next(got) .. ".x"] = true }), "favorites", "Save hands over the names")
    L.manager().collections:onShowCollList({}, function() end, true)
    eq(L.rows(), "Favorites [ ] | Sea [ ] | Select all | Deselect all | Apply", "a filter offers no new collection")
    L.sheet():close()
    -- The door for the menu and a gesture.
    L.manager().collections:onShowColl()
    check(L.texts():match("^Empty | Favorites | This collection is empty"), "the way in to Favorites still opens it")
end
do -- From an open book: over its page, with the way back to it.
    local L = lists()
    make("Sea", file(L, 1), file(L, 2))
    L.read_book(file(L, 1))
    L.manager().collections:onShowCollList()
    check(L.win() and L.win().view, "the list on the shelves opens over a book")
    eq(L.shown(), "Favorites | Sea")
    L.paint()
    L.tap("Sea")
    for _, mode in ipairs({ 0, 1 }) do
        if mode == 1 then L.win():onSetRotationMode(1) end
        L.paint()
        local bar, last = L.win().bar, 0
        eq(bar.slots[1].icon_name, "fern-return", "the first mark of the bar is the way back")
        for place, slot in ipairs(bar.slots) do
            local x = slot.icon_x or slot.label_x
            if place < 9 then
                check(x and x > last, "every mark has its place, one after the other")
                last = x or last
            end
        end
    end
    L.win():onSetRotationMode(0)
    L.paint()
    L.hold("book01")
    eq(L.sheets.labels(), "Open book | Add to collection | Book details | Reading status | More actions | Remove from collection")
    L.sheets.tap("More actions")
    L.sheets.tap("Files & folders")
    eq(L.sheets.labels(), "Show folder | Reset document settings… | Delete local book…", "what moves a file is left out")
    check(not L.sheets.row("Reset document settings…").enabled and not L.sheets.row("Delete local book…").enabled,
        "and the open book can't be reset or deleted")
    L.sheets.close()
    L.hold("book02")
    L.sheets.tap("More actions")
    L.sheets.tap("Files & folders")
    check(L.sheets.row("Delete local book…").enabled, "another book can")
    L.sheets.close()
    L.tap("more")
    check(L.rows():match("Remove current book from collection$"), "More has the open book: " .. L.rows())
    L.row("Remove current book from collection")
    eq(L.shown(), "book02")
    L.tap("more")
    L.row("Add current book to collection")
    eq(L.shown(), "book02 | book01")
    L.win():startSearch()
    L.k.ui.tick()
    L.tap("keyboard")
    check(L.win():control("case") and not L.win():control("content"), "the text of the books can't be searched from a book")
    L.tap("back")
    local Event, Geom = require("ui/event"), require("ui/geometry")
    L.k.ui.manager:sendEvent(Event:new("Gesture", { ges = "tap", time = 0, pos = Geom:new{ x = 68, y = 40, w = 0, h = 0 } }))
    L.k.ui.tick()
    check(not L.win() and L.manager().document, "the mark in the bar closes the list over the page")
end

do -- The Kobo turns: Home is built anew below, and the list reads Storyteller through it.
    local L = lists({ books = 14 })
    local ReadCollection = require("readcollection")
    for i = 1, 14 do ReadCollection:addItem(("%s/book%02d.epub"):format(L.path, i), "favorites") end
    L.manager().collections:onShowColl("favorites")
    local win, was = L.win(), L.controller()
    eq(win:perPage(), 12, "twelve books upright")
    win:onSetRotationMode(1)
    L.paint()
    check(L.controller() ~= was and win.home == L.controller(), "the list follows Home's new controller")
    eq(L.win():perPage() .. " " .. L.win().dimen.w, "10 1680", "ten books sideways")
    eq(L.controller().state.view, win.controller, "and downloads report here")
    -- The first book of the page stays on the screen, whatever a page holds.
    win:onNextPage()
    eq(L.shown(), "book11 | book12 | book13 | book14")
    win:onSetRotationMode(0)
    eq(win.view.page .. " " .. tostring(L.shown():match("book11")), "1 book11", "upright, book 11 is on the first page")
    win:onNextPage()
    eq(L.shown(), "book13 | book14")
    win:onSetRotationMode(1)
    eq(win.view.page .. " " .. L.shown(), "2 book11 | book12 | book13 | book14", "sideways, book 13 is still there")
    win:leave()
    eq(L.controller().state.view, L.controller(), "until the list closes")
    for n = 1, 13 do ReadCollection:addCollection("Shelf " .. n) end
    L.manager().collections:onShowCollList()
    win = L.win()
    win:onNextPage()
    eq(L.shown(), "Shelf 10 | Shelf 11 | Shelf 12 | Shelf 13")
    L.tap("Shelf 11")
    win:onSetRotationMode(0)
    L.tap("back")
    check(L.shown():match("Shelf 10 |"), "the list below the open collection keeps its first one too: " .. L.shown())
end
T.finish()
