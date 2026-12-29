-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg patches/*.lua
-- covers: patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg patches/storyteller-home/*.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- tier: everyday
--[[
Search on Home finds the books in the folders below it. Home, its Storyteller controller, the catalog and stock's
file chooser are the real ones (support/shelf.lua); the input field, the keyboard and the books' metadata are
stand-ins. Every scene has the three books of the shelf in the Home folder, book01 to book03.
  1. A book is found at any depth, by its file name, title, author or series, beside the books of the Home folder and
     of Storyteller, in the order of Home. Only books are found, and nothing that Home hides.
  2. A book found in a folder opens on a tap and gives the Home book sheet on a hold, and can be selected.
  3. A Storyteller book shows once: a copy in a folder stands for it, a download in a folder stays one tile, and
     of several linked copies one shows.
  4. Nothing in the folders is read before Search opens, or for a letter or a search. They are read in short steps
     with the input between them, and a letter puts the next step off. Results that come later than the search cost
     one refresh without a flash, or none when nothing is added.
  5. A book added, renamed, moved or removed while Search is open is followed. Closing Search shows Home as before
     and forgets the list; a rotation keeps it. A folder that can't be read leaves the others. A book Cover browser
     has no record of yet is read again only after Cover browser worked.
  6. More in this series counts the folder books while Search is open, each Storyteller book once and never as one to
     download; nothing is read for it. Without Search it is as before.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local shelf = T.use("shelf")

-- A shelf with folders. books: path below Home -> { title, author, series, index =, size =, access = }, or false for
-- a file Cover browser has no record of. options.catalog: the server's books, as L.books.
local function library(books, options)
    local L = shelf(options)
    L.books = options and options.catalog or L.books
    local W, Geom = T.use("widgets"), require("ui/geometry")
    local home, lfs = L.home, require("libs/libkoreader-lfs")
    L.infos, L.read_for, L.cost = {}, {}, 0 -- the metadata; the folder books it was asked for; µs it takes to give

    local InputText = W.class{ paintTo = function() end, focus = function() end, unfocus = function() end }
    function InputText:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
        self.keyboard = { free = function() end }
    end
    function InputText:getText() return self.text end
    function InputText:isKeyboardVisible() return false end
    function InputText:onShowKeyboard() L.keyboard = true end
    function InputText:onCloseKeyboard() end
    T.module("ui/widget/inputtext", InputText)

    local registry = require("document/documentregistry")
    local kinds = { epub = true, pdf = true, jpg = true, txt = true, sh = true }
    function registry:hasProvider(name) return kinds[(name:match("%.([^./]+)$") or ""):lower()] or false end
    function registry:isImageFile(name) return name:match("%.jpg$") ~= nil end

    local details = {}
    local attributes = lfs.attributes
    function lfs.attributes(path, field)
        local found = attributes(path)
        if not found then return attributes(path, field) end
        for name, value in pairs(details[path] or {}) do found[name] = value end
        if field then return found[field] end
        return found
    end
    function L.add(name, book)
        local path = L.path .. "/" .. name
        local folder = L.path
        for part in name:gmatch("([^/]+)/") do
            folder = folder .. "/" .. part
            home.files[folder] = "directory"
        end
        home.files[path] = "file"
        L.infos[path] = book and { title = book[1], authors = book[2], series = book[3], series_index = book.index } or nil
        details[path] = book and { size = book.size, access = book.access } or nil
        return path
    end
    function L.drop(name) home.files[L.path .. "/" .. name] = nil end
    for name, book in pairs(books) do L.add(name, book) end

    L.start()
    L.k.screen.waveform_color_reagl = 4
    local manager = require("bookinfomanager")
    manager.subprocesses_last_added_time = 0
    function manager:isExtractingInBackground() return L.extracting end
    function manager:extractInBackground()
        self.subprocesses_last_added_time = self.subprocesses_last_added_time + 1
        return true
    end
    local getBookInfo = manager.getBookInfo
    function manager:getBookInfo(path, cover)
        if path:sub(#L.path + 2):find("/") then
            L.k.clock = L.k.clock + L.cost
            if not cover then L.read_for[#L.read_for + 1] = path:sub(#L.path + 2) end
        end
        local info = getBookInfo(self, path, cover)
        local own = L.infos[path]
        if info and own then info.title, info.authors, info.series, info.series_index = own.title, own.authors, own.series, own.series_index end
        return own and info or nil
    end

    function L.field() return L.controller().search.input end
    function L.open()
        L.controller().search_open = true
        L.controller():attachSearch(home.chooser(), 1264, 60)
        L.k.ui.tick()
    end
    function L.type(text)
        L.field().text = text
        L.field().edit_callback(true)
    end
    function L.find(text)
        L.type(text)
        L.k.ui.advance(1.5)
        return L.names()
    end
    -- Every result, also on later pages, by title or file name.
    function L.names()
        local names = {}
        for i, item in ipairs(home.chooser().item_table) do
            names[i] = item.storyteller_book and item.text .. (item.storyteller_local and " (download)" or " (server)")
                or item.path:sub(#L.path + 2)
        end
        return table.concat(names, " | ")
    end
    -- Search opened and the folders read.
    function L.ready()
        L.open()
        L.k.ui.advance(1)
        check(not L.controller().folder_reading, "the folders are read")
        return L
    end
    return L
end
local function refreshes(L, action)
    L.home.paint()
    local before, kinds = #L.k.screen_refreshes, {}
    action()
    L.home.paint()
    for i = before + 1, #L.k.screen_refreshes do kinds[#kinds + 1] = L.k.screen_refreshes[i].mode end
    return table.concat(kinds, ",")
end

do -- 1. What is found.
    local L = library{
        ["Sea/Harbor Light.epub"] = { "The Lantern", "Mara Hallow", "Shore" },
        ["Sea/Deep/Deeper/x7.pdf"] = { "Kelp Forest", "Iona Quill" },
        ["Sea/unread.txt"] = false,
        ["Land/Heather.epub"] = { "Moor", "Mara Hallow" },
        ["Land/harbor.jpg"] = false, ["Land/harbor.sh"] = false, ["Land/harbor.bin"] = false,
        ["Land/._harbor.epub"] = false, ["Land/.harbor.epub"] = false,
        ["Land/.storyteller-11111111-2222.part"] = false,
        ["Land/Heather.sdr/harbor.epub"] = false,
        [".trash/harbor.epub"] = false,
        ["Harbor folder/empty.bin"] = false,
        ["Harbor.epub"] = { "Harbor", "Ada Example" },
    }
    local HOME = "book01.epub | book02.epub | book03.epub | Harbor.epub | Tidewater (server) | Undertow (server)"
        .. " | Harbor folder | Land | Sea"
    eq(L.names(), HOME, "Home shows its own folder, as before")
    L.ready()
    check(L.keyboard, "Search opens with the keyboard")
    eq(L.names(), HOME, "Search without text shows Home as it was")
    eq(L.find("harbor"), "Sea/Harbor Light.epub | Harbor.epub", "by file name: only books, no folder, nothing hidden")
    eq(L.find("lantern"), "Sea/Harbor Light.epub", "by title")
    eq(L.find("mara hallow"), "Sea/Harbor Light.epub | Land/Heather.epub", "by author, in two folders")
    eq(L.find("SHORE light"), "Sea/Harbor Light.epub", "by series and file name together, in any case")
    eq(L.find("kelp"), "Sea/Deep/Deeper/x7.pdf", "three folders down")
    eq(L.find("unread"), "Sea/unread.txt", "a book without metadata, by its file name")
    eq(L.find("nothing of the kind"), "", "no result when there is none")
    eq(L.find("e"), "book01.epub | book02.epub | book03.epub | Sea/Harbor Light.epub | Harbor.epub | Land/Heather.epub"
        .. " | Sea/unread.txt | Sea/Deep/Deeper/x7.pdf | Tidewater (server) | Undertow (server)",
        "one list, in the grid's order, before the server's books")
    L.controller():setSortMode("title_asc")
    eq(L.names(), "book01.epub | book02.epub | book03.epub | Harbor.epub | Sea/Deep/Deeper/x7.pdf | Land/Heather.epub"
        .. " | Sea/Harbor Light.epub | Sea/unread.txt | Tidewater (server) | Undertow (server)", "by title, through Sort")

    -- What the reader has chosen for Home counts in the folders.
    local chooser = L.home.chooser()
    chooser.show_hidden = true
    chooser:refreshPath()
    L.k.ui.advance(1)
    eq(L.find("harbor"), "Harbor.epub | .trash/harbor.epub | Land/.harbor.epub | Sea/Harbor Light.epub",
        "hidden files only when Home shows them, and never a sidecar folder")
    chooser.show_hidden = false
    -- KOReader's own filter by Reading status.
    require("util").makePath(L.path .. "/Sea")
    local settings = require("docsettings"):open(L.path .. "/Sea/Harbor Light.epub")
    settings:saveSetting("summary", { status = "complete" })
    settings:flush()
    require("ui/widget/booklist").resetBookInfoCache(L.path .. "/Sea/Harbor Light.epub")
    local filter = require("ui/widget/filechooser").show_filter
    filter.status = { complete = true }
    chooser:refreshPath()
    L.k.ui.advance(1)
    eq(L.find("e"), "Sea/Harbor Light.epub | Tidewater (server) | Undertow (server)", "a filter by Reading status holds in the folders")
    filter.status = nil
    chooser.show_flat_view = true
    chooser:refreshPath()
    L.k.ui.advance(1)
    check(not L.controller().folder_books and not L.controller().folder_reading,
        "a Home that lists its folders' books itself needs no second list")
end

do -- 2. A found book is a book like Home's own.
    local L = library{ ["Sea/Deep/Lantern.epub"] = { "The Lantern", "Mara Hallow" }, ["Sea/Lantern.epub"] = { "The Lantern", "Mara Hallow" } }
    L.ready()
    eq(L.find("lantern"), "Sea/Lantern.epub | Sea/Deep/Lantern.epub", "two files with one name both show")
    local path = L.path .. "/Sea/Deep/Lantern.epub"
    local tile = L.home.tile(path)
    check(tile and tile.entry.is_file and tile.entry.attr.mode == "file" and tile.entry.mandatory, "its entry is stock's own")
    L.home.paint()
    L.tap("Lantern.epub")
    check(#L.opened == 1 and (L.opened[1] == path or L.opened[1] == L.path .. "/Sea/Lantern.epub"), "a tap opens it")
    L.hold("Lantern.epub")
    local rows = L.sheets.labels()
    check(rows:find("Open book", 1, true) and rows:find("Book details", 1, true) and rows:find("More actions", 1, true),
        "a hold gives the Home book sheet: " .. rows)
    L.sheets.top():close()
    L.home.paint()
    L.home.manager.instance.selected_files = { [path] = true }
    L.controller():rebuild(false)
    check(L.home.tile(path).entry.dim and not L.home.tile(L.path .. "/Sea/Lantern.epub").entry.dim, "a selected one keeps its mark")
end

do -- 3. Storyteller books.
    local uuid = "11111111-2222-3333-4444-555555555555"
    local L = library({
        ["Sea/Tidewater.epub"] = { "Tidewater", "Ada Example", size = 4321, access = 5 },
        ["Sea/Other Tidewater.epub"] = { "Tidewater", "Ada Example", size = 99 },
    }, { size = 4321 })
    L.ready()
    eq(L.find("tidewater"), "Sea/Tidewater.epub | Sea/Other Tidewater.epub",
        "a copy with the server edition's title, author and size stands for it; another edition is a book of its own")
    eq(L.home.tile(L.path .. "/Sea/Tidewater.epub").entry.storyteller_uuid, uuid, "the copy knows its Storyteller book")
    check(select(2, L.controller():resolveBook(uuid, L.controller().state)) == L.path .. "/Sea/Tidewater.epub", "and Home finds it by that")
    L.add("Land/Tidewater again.epub", { "Tidewater", "Ada Example", size = 4321, access = 9 })
    L.home.chooser():refreshPath()
    L.k.ui.advance(1)
    eq(L.names(), "Land/Tidewater again.epub | Sea/Other Tidewater.epub", "of two copies the one read last shows")
    L.add("Tidewater.epub", { "Tidewater", "Ada Example", size = 4321 })
    L.home.chooser():refreshPath()
    L.k.ui.advance(1)
    eq(L.names(), "Sea/Other Tidewater.epub | Tidewater.epub", "and none when the Home folder has one")

    -- A Fern download that was moved to a folder keeps its one tile.
    L.drop("Tidewater.epub")
    L.drop("Land/Tidewater again.epub")
    local state = L.controller().state
    state.downloads[uuid] = { path = L.path .. "/Sea/Tidewater.epub", book = state.books[1] }
    L.home.chooser():refreshPath()
    L.k.ui.advance(1)
    eq(L.names(), "Tidewater (download) | Sea/Other Tidewater.epub", "a download in a folder shows once")
    L.add("Sea/Old name.epub", { "Tidewater", "Ada Example", size = 4321 })
    state.downloads[uuid].path = L.path .. "/Sea/Old name.epub"
    L.drop("Sea/Tidewater.epub")
    L.home.chooser():refreshPath()
    L.k.ui.advance(1)
    eq(L.find("old name"), "Tidewater (download)", "and is found by its file name as well")
    L.controller():toggleSearch()
    check(L.names():find("Tidewater (download)", 1, true) and not L.names():find("Sea/", 1, true), "as it does without Search")
end

do -- 3. A Book link, and a download that ends while Search is open.
    local L = library{ ["Sea/Old name.epub"] = { "Another title", "Somebody" }, ["Sea/Tide.epub"] = { "Tide" } }
    local path = L.path .. "/Sea/Old name.epub"
    require("util").makePath(L.path .. "/Sea")
    local settings = require("docsettings"):open(path)
    settings:saveSetting("storyteller_book_uuid", L.books[2][1])
    settings:flush()
    L.ready()
    eq(L.find("undertow"), "Sea/Old name.epub", "a linked copy is found by its Storyteller title, and stands for that book")
    local entry = L.home.tile(path).entry
    check(entry.storyteller_cover_book and entry.storyteller_cover_book.title == "Undertow" and not entry.storyteller_book,
        "with that book's cover and no download badge")
    eq(L.find("old name"), "Sea/Old name.epub", "and by its own name")
    eq(L.find("tide"), "Sea/Tide.epub | Tidewater (server)", "a book of the server is still there")
    L.home.paint()
    local before = #L.read_for
    L.tap("Tidewater")
    L.run()
    eq(L.names(), "Sea/Tide.epub | Tidewater.epub", "downloaded, it shows once, as a file in the Home folder")
    L.k.ui.advance(5)
    eq(#L.read_for, before, "and the folders are not read again for it")
end

do -- 3. A running download, and a copy of its book in a folder.
    local L = library({ ["Sea/Old name.epub"] = { "Tidewater", "Ada Example", size = 4321 } }, { size = 4321 })
    L.hold_workers = true
    L.home.paint()
    L.tap("Tidewater")
    L.ready()
    eq(L.find("tidewater"), "Tidewater (server)", "while a book downloads, its own tile stands for it, once")
    L.home.paint()
    L.hold("Tidewater")
    check(L.sheets.labels():find("Cancel download", 1, true), "with Cancel download in its sheet: " .. L.sheets.labels())
    L.sheets.top():close()
    eq(L.find("old name"), "Sea/Old name.epub", "text that only the copy has finds the copy")
    L.find("tidewater")
    L.home.paint()
    L.hold("Tidewater")
    L.sheets.tap("Cancel download")
    if L.sheets.top().close then L.sheets.top():close() end
    eq(L.find("tidewater "), "Sea/Old name.epub", "canceled, the next search has the copy again")
end

do -- 3. The catalog changes while Search is open without a text.
    local L = library({ ["Sea/Old name.epub"] = { "Lantern", "Ada Example", size = 4321 } }, { size = 4321 })
    L.ready()
    eq(L.find("lantern"), "Sea/Old name.epub", "a book the server doesn't have")
    L.find("")
    L.books[3] = { "33333333-4444-5555-6666-777777777777", "Lantern" }
    L.controller():refresh(true)
    L.run()
    check(L.names():find("Lantern (server)", 1, true), "the server has it now: " .. L.names())
    eq(L.find("lantern"), "Sea/Old name.epub", "the copy stands for it from the next search on")
end

do -- 3. Without a Storyteller account.
    local L = library{ ["Sea/a.epub"] = { "Lantern" }, ["Sea/b.epub"] = { "Lantern" } }
    L.k.settings.storyteller_sync = nil
    L.home.chooser():refreshPath()
    L.ready()
    eq(L.find("lantern"), "Sea/a.epub | Sea/b.epub", "signed out, the folders are searched as well")
end

do -- 4. When the folders are read.
    local books = {}
    for folder = 1, 5 do
        for i = 1, 40 do books[("Shelf %d/Volume %02d.epub"):format(folder, i)] = { ("Tale %d"):format(i), "Mara Hallow" } end
    end
    local L = library(books)
    L.home.chooser():refreshPath()
    L.k.ui.advance(5)
    eq(#L.read_for, 0, "nobody searches: no book in a folder is read")

    -- 4 ms a book on the test's clock; a step may finish the book it is at.
    L.cost = 4000
    local longest, steps = 0, 0
    local manager = L.k.ui.manager
    local checkTasks = manager._checkTasks
    local function pass()
        local from, count = L.k.clock, #L.read_for
        checkTasks(manager)
        if #L.read_for > count then steps, longest = steps + 1, math.max(longest, L.k.clock - from) end
    end
    L.controller().search_open = true
    L.controller():attachSearch(L.home.chooser(), 1264, 60)
    pass()
    check(L.keyboard and #L.read_for == 0, "the keyboard comes first")
    local passes = 0
    while #L.read_for < 30 do
        L.k.clock = L.k.clock + 10000
        pass()
        passes = passes + 1
        assert(passes < 500, "the folders are not read")
    end
    check(steps >= 10 and longest <= 14000, ("30 books in %d steps of at most %.0f ms"):format(steps, longest / 1000))

    local before = #L.read_for
    L.type("t")
    L.k.clock = L.k.clock + 90000
    pass()
    eq(#L.read_for, before, "a letter puts the next step off")
    L.k.clock = L.k.clock + 20000
    pass()
    check(#L.read_for > before, "for a tenth of a second")

    -- The pause in typing ends before the folders do: first what is known, then the rest at once.
    L.cost = 10000 -- keep the scan running beyond the longer pause
    L.type("tale 20")
    local shown
    local sent = refreshes(L, function()
        while not L.controller().query:find("tale 20", 1, true) do L.k.clock = L.k.clock + 10000; pass() end
        shown = #L.home.chooser().item_table
        check(L.controller().folder_reading, "the search doesn't wait for the folders")
    end)
    check(shown >= 1 and shown < 5, "the results so far: " .. shown)
    check(sent ~= "" and not sent:find("Full"), "without a flash: " .. sent)
    sent = refreshes(L, function() while L.controller().folder_reading do L.k.clock = L.k.clock + 10000; pass() end end)
    eq(#L.home.chooser().item_table, 5, "and all of them once the folders are read")
    check(sent ~= "" and not sent:find("Full") and not sent:find(","), "with one refresh and no flash: " .. sent)
    check(#L.read_for == 200, "each book was read once: " .. #L.read_for)
    eq(refreshes(L, function() L.k.ui.advance(10) end), "", "then nothing goes on")

    before = #L.read_for
    L.cost = 0
    L.find("tale 1")
    L.find("volume 02")
    eq(#L.read_for, before, "a search reads nothing in the folders")

    -- Read again with the same outcome: no refresh.
    L.find("tale 3")
    L.home.chooser():refreshPath()
    L.home.paint()
    check(L.controller().folder_reading, "stock lists Home again: the folders are read anew")
    eq(refreshes(L, function() L.k.ui.advance(5) end), "", "and nothing is drawn when they are the same")

    -- Text still waiting for its pause takes the late results along.
    L.add("Shelf 1/New.epub", { "Tale 3 again" })
    L.home.chooser():refreshPath()
    L.home.paint()
    L.type("tale 3 ")
    L.type("tale 3")
    sent = refreshes(L, function() L.k.ui.advance(1.4) end)
    check(sent == "" and not L.controller().folder_reading, "late results don't show between two letters: " .. sent)
    sent = refreshes(L, function() L.k.ui.advance(0.2) end)
    check(L.names():find("New.epub", 1, true) and sent ~= "" and not sent:find("Full"), "but at the end of the pause: " .. sent)
end

do -- 5. The list follows the storage, and goes with Search.
    local L = library{ ["Sea/Lantern.epub"] = { "The Lantern" }, ["Land/Moor.epub"] = { "Moor" } }
    L.ready()
    eq(L.find("lantern"), "Sea/Lantern.epub", "a book in a folder")
    local function changed(change)
        change()
        L.home.chooser():refreshPath() -- as stock does after its own file actions
        L.k.ui.advance(1)
        return L.names()
    end
    eq(changed(function() L.add("Land/Lantern 2.epub", { "The Lantern, again" }) end), "Land/Lantern 2.epub | Sea/Lantern.epub", "one more")
    eq(changed(function() L.drop("Sea/Lantern.epub"); L.add("Sea/Deep/Lantern.epub", { "The Lantern" }) end),
        "Land/Lantern 2.epub | Sea/Deep/Lantern.epub", "moved to another folder")
    eq(changed(function() L.drop("Land/Lantern 2.epub"); L.add("Land/Lamp.epub", { "The Lantern, again" }) end),
        "Land/Lamp.epub | Sea/Deep/Lantern.epub", "renamed")
    eq(changed(function() L.drop("Land/Lamp.epub") end), "Sea/Deep/Lantern.epub", "removed")
    L.drop("Sea/Deep/Lantern.epub")
    L.find("lanter")
    eq(L.names(), "", "a file that is gone isn't found, whoever removed it")
    L.find("moor")
    eq(L.names(), "Land/Moor.epub", "the others stay")

    -- A book Cover browser reads once its cover is on the page.
    L.add("Land/m1.epub", false)
    changed(function() end)
    eq(L.find("m1"), "Land/m1.epub", "not read yet: by its file name")
    L.home.paint()
    L.infos[L.path .. "/Land/m1.epub"] = { title = "Windmill" }
    eq(L.find("windmill"), "Land/m1.epub", "by its title from then on")

    -- A record without a title is read once, however often its cover was on the page.
    local function reads(name)
        local count = 0
        for _, path in ipairs(L.read_for) do if path == name then count = count + 1 end end
        return count
    end
    L.add("Land/m2.epub", {})
    L.add("Land/m3.epub", false)
    changed(function() end)
    L.read_for = {}
    for _, text in ipairs{ "m2", "land", "m2", "m", "m2" } do L.find(text); L.home.paint() end
    eq(reads("Land/m2.epub"), 0, "nothing new in its record: it isn't read again")
    -- Without a record it is read again only after Cover browser worked.
    L.find("m3")
    L.home.paint()
    L.k.ui.advance(2)
    L.find("moor") -- the book is off the page: no new try for it
    L.home.paint()
    L.read_for = {}
    for _, text in ipairs{ "moo", "moor", "moo" } do L.find(text); L.home.paint() end
    eq(reads("Land/m3.epub"), 0, "Cover browser did nothing since: not read again")
    L.extracting = true
    L.find("moor")
    eq(reads("Land/m3.epub"), 1, "Cover browser is at work: it may have the book by now")
    L.infos[L.path .. "/Land/m3.epub"] = { title = "Watermill" }
    L.extracting = false
    eq(L.find("watermill"), "Land/m3.epub", "and once it has, the title is found")
    L.read_for = {}
    for _, text in ipairs{ "moor", "watermill" } do L.find(text); L.home.paint() end
    eq(reads("Land/m3.epub"), 0, "from then on it isn't read again")

    -- A rotation applies even the text still waiting for its pause.
    L.type("moor")
    L.k.ui.advance(1)
    L.home.rotate(true)
    eq(L.names(), "Land/Moor.epub", "the results are there at once after a rotation")
    local controller = L.controller()
    controller:attachSearch(L.home.chooser(), 1680, 60)
    L.k.ui.advance(1)
    eq(L.names(), "Land/Moor.epub", "and stay")

    controller:toggleSearch()
    check(not controller.folder_books and not controller.folder_reading, "closing Search forgets the list")
    eq(L.names(), "book01.epub | book02.epub | book03.epub | Tidewater (server) | Undertow (server) | Land | Sea", "and shows Home as before")
    eq(L.home.chooser().path, L.path, "in the folder it was opened from")
    L.read_for = {}
    L.open()
    controller:toggleSearch()
    L.k.ui.advance(5)
    eq(#L.read_for, 0, "closed before a step: nothing is read any more")

    L.ready()
    L.home.chooser():refreshPath()
    check(controller.folder_reading, "Home closes while the folders are read")
    L.home.manager.instance:onCloseWidget()
    L.read_for = {}
    L.k.ui.advance(5)
    check(#L.read_for == 0 and not controller.folder_books, "and the reading ends with it")
end

do -- 5. A folder that can't be read, one that links back, and an error on the way.
    local L = library{ ["Closed/a.epub"] = { "Lantern one" }, ["Open/b.epub"] = { "Lantern two" }, ["Open/Back/c.epub"] = { "Lantern three" } }
    local lfs, util = require("libs/libkoreader-lfs"), require("ffi/util")
    local dir, realpath, closed = lfs.dir, util.realpath, 0
    function lfs.dir(path)
        if path:find("Closed", 1, true) then error("cannot open " .. path .. ": Permission denied") end
        return dir(path), { close = function() closed = closed + 1 end }
    end
    L.ready()
    eq(L.find("lantern"), "Open/b.epub | Open/Back/c.epub", "the other folders are read")
    L.home.chooser():refreshPath()
    L.k.ui.tick()
    L.cost = 20000
    L.k.ui.advance(0.015)
    check(L.controller().folder_reading, "the folders are read again")
    L.controller():toggleSearch()
    eq(closed, 1, "no folder stays open when Search closes: that would keep the storage busy")
    L.cost, lfs.dir, util.realpath = 0, dir, realpath

    L.ready()
    eq(L.find("lantern"), "Closed/a.epub | Open/b.epub | Open/Back/c.epub", "all of them")
    local chooser = L.home.chooser()
    local getListItem = chooser.getListItem
    function chooser:getListItem(folder, name, ...)
        if name == "b.epub" then error("a book's name is not for the log: " .. name) end
        return getListItem(self, folder, name, ...)
    end
    L.server.logged = {}
    chooser:refreshPath()
    L.k.ui.advance(1)
    eq(L.names(), "Closed/a.epub | Open/b.epub | Open/Back/c.epub", "an error leaves the list there was")
    check(#L.server.logged == 1 and not table.concat(L.server.logged[1], " "):find("b.epub", 1, true), "and a line in the log without the book's name")
end

do -- 6. More in this series.
    local L = library({
        ["book04.epub"] = { "Tides of Four", "Mara Hallow", "Tides", index = 4 },
        ["Sea/v1.epub"] = { "Tides of One", "Mara Hallow", "Tides", index = 1 },
        ["Sea/v2.epub"] = { "Tides of Two", "Mara Hallow", "Tides", index = 2 },
        ["Sea/Deep/v3.epub"] = { "Tidewater", "Ada Example", size = 4321, access = 5 },
        ["Land/v3 again.epub"] = { "Tidewater", "Ada Example", size = 4321, access = 9 },
        ["Land/other.epub"] = { "Moor", "Ada Example", "Heaths", index = 1 },
    }, { size = 4321, catalog = {
        { "11111111-2222-3333-4444-555555555555", "Tidewater", 3 }, { "22222222-3333-4444-5555-666666666666", "Undertow", 5 },
    } })
    L.home.chooser():refreshPath()
    local controller = L.controller()
    local function series(name, uuid)
        local names = {}
        for i, entry in ipairs(controller:seriesBooks(uuid, L.path .. "/" .. name) or {}) do
            names[i] = entry.storyteller_book and entry.text .. " (server)" or entry.path:sub(#L.path + 2)
        end
        return table.concat(names, " | ")
    end
    local listed, dir = 0, require("libs/libkoreader-lfs").dir
    require("libs/libkoreader-lfs").dir = function(path) listed = listed + 1; return dir(path) end
    eq(series("book04.epub"), "Tidewater (server) | Undertow (server)", "without Search: Home and the server, as before")
    check(listed == 0 and #L.read_for == 0, "and no folder is read for it")

    L.ready()
    eq(series("book04.epub"), "Sea/v1.epub | Sea/v2.epub | Land/v3 again.epub | Undertow (server)", "Search open, no text yet: the folder books count")
    eq(L.find("tides of one"), "Sea/v1.epub", "the first volume, in a folder")
    L.home.paint()
    L.hold("v1.epub")
    L.sheets.tap("Book details")
    check(L.sheets.has("More in this series"), "its Book details have the row: " .. L.sheets.labels())
    L.sheets.top():close()
    listed, L.read_for = 0, {}
    eq(series("Sea/v1.epub"), "Sea/v2.epub | Land/v3 again.epub | book04.epub | Undertow (server)",
        "the other volumes, in order; the one the server has too is there once, as the file that is here")
    eq(series("Sea/v2.epub"), "Sea/v1.epub | Land/v3 again.epub | book04.epub | Undertow (server)", "from the second volume")
    eq(series("Sea/Deep/v3.epub"), "Sea/v1.epub | Sea/v2.epub | book04.epub | Undertow (server)", "a book isn't in its own series, nor its copy")
    eq(series("Land/other.epub"), "", "a book alone in its series")
    check(listed == 0 and #L.read_for == 0, "nothing is read for any of it")
    L.drop("Land/v3 again.epub")
    L.drop("Sea/v2.epub")
    eq(series("book04.epub"), "Sea/v1.epub | Sea/Deep/v3.epub | Undertow (server)", "a file that is gone isn't listed")
    controller:toggleSearch()
    eq(series("book04.epub"), "Tidewater (server) | Undertow (server)", "Search closed: as before")
    require("libs/libkoreader-lfs").dir = dir
end

T.finish()
