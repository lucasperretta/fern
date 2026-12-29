-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/2-kobo-home-sheets.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-menu-icons/green/book-check.svg
-- covers: patches/kobo-menu-icons/green/book.svg patches/kobo-menu-icons/green/copy.svg
-- covers: patches/kobo-menu-icons/green/ellipsis.svg patches/kobo-menu-icons/green/folder.svg
-- covers: patches/kobo-menu-icons/green/grid.svg patches/kobo-menu-icons/green/info.svg
-- covers: patches/kobo-menu-icons/green/list-checks.svg patches/kobo-menu-icons/green/list.svg
-- covers: patches/kobo-menu-icons/green/pen.svg patches/kobo-menu-icons/green/plus.svg
-- covers: patches/kobo-menu-icons/green/refresh.svg patches/kobo-menu-icons/green/trash.svg
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/arrow.svg patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/kobo-menu-icons/green/download.svg patches/kobo-menu-icons/green/mark.svg
-- covers: patches/kobo-menu-icons/muted/pen-off.svg
-- covers: patches/kobo-menu-icons/green/cloud.svg
-- tier: everyday
-- The Home book sheet of a book on the Kobo: its pages and what each row does, Back to the row it came from,
-- Remove download, Reset reading progress, Select books, and the buttons plugins add. Without Home's sheets, the plain popup.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
T.koreader({ ui = "stock", settings = { kobo_theme_intensity = "medium" } })
local S, B = T.use("sheets"), T.use("book-sheet")
local top, labels, row, tap, back = S.top, S.labels, S.row, S.tap, S.back
local PATH, manager, chooser = B.path, B.manager, B.chooser

do -- A miss lasts only for this sheet and this copy of the book.
    local info = require("apps/filemanager/filemanagerbookinfo")
    local props, cover = info.getDocProps, info.getCoverImage
    local reads, lookups = 0, 0
    function info.getDocProps(...) reads = reads + 1; return props(...) end
    function info.getCoverImage() lookups = lookups + 1 end
    local sheet = B.openLocal()
    local hills = sheet.header_cover
    tap("Book details"); back()
    tap("More actions"); back()
    eq(lookups, 1, "Back never reopens the book for the same missing cover")
    eq(reads, 1, "Back reuses the book metadata")
    check(hills and rawequal(hills, sheet.header_cover), "Back reuses Hills")
    local lfs = require("libs/libkoreader-lfs")
    local attributes = lfs.attributes
    function lfs.attributes(path, field)
        if path == PATH and not field then return { mode = "file", ino = 2 } end
        return attributes(path, field)
    end
    sheet:refresh()
    eq(lookups, 2, "a replacement file gets its own lookup")
    lfs.attributes = attributes
    S.close()
    B.openLocal()
    eq(lookups, 3, "a new sheet looks again")
    S.close()
    info.getDocProps, info.getCoverImage = props, cover
end

do -- Indexing can finish while Book details is open.
    local bb = require("ffi/blitbuffer").new(31, 47)
    local images = require("ui/renderimage")
    local scale, db = rawget(images, "scaleBlitBuffer"), package.loaded.bookinfomanager
    local info = require("apps/filemanager/filemanagerbookinfo")
    local props, text = info.getDocProps, B.entry.text
    local title, author, reads = nil, nil, 0
    function info.getDocProps(_, path, _book_props, no_open_document)
        eq(path, PATH, "reads this book's metadata")
        check(no_open_document, "reads metadata without opening the book")
        reads = reads + 1
        return { title = title, authors = author }
    end
    B.entry.text = "new-book.epub"
    B.entry.storyteller_sort = { title = B.entry.text }
    manager.coverbrowser = { getBookInfo = function()
        return { cover_fetched = true, has_cover = title ~= nil, title = title, authors = author }
    end }
    package.loaded.bookinfomanager = { getBookInfo = function() return { cover_bb = bb } end }
    images.scaleBlitBuffer = function(_, image) return image end
    local sheet = B.openLocal()
    eq(sheet.title, "new-book.epub", "the file name while indexing")
    check(sheet.header_cover and sheet.header_cover ~= bb, "Hills before the real picture arrives")
    tap("Book details")
    eq(reads, 1, "an unchanged index row keeps the cached metadata")
    S.changes()
    title, author = "Tides of Verdance", "E. L. Fernsby"
    back()
    eq(sheet.title, title, "Back shows the newly indexed title")
    eq(sheet.header_detail, author, "Back shows the newly indexed author")
    eq(S.changes(), 1, "the new picture needs no second refresh")
    check(rawequal(sheet.header_cover, bb), "Back shows the newly indexed cover")
    eq(reads, 2, "an index change rereads the metadata once")
    sheet:refresh()
    eq(reads, 2, "a fresh copy of the same index row keeps the metadata")
    title = "Tides of Verdance, revised"
    sheet:refresh()
    eq(sheet.title, title, "a later title change is picked up with a thumbnail in place")
    eq(reads, 3, "the later change rereads the metadata once")
    S.close()
    info.getDocProps, B.entry.text, B.entry.storyteller_sort = props, text, nil
    local lfs = require("libs/libkoreader-lfs")
    local attributes, lookup, render = lfs.attributes, B.controller.coverFor, rawget(images, "renderImageFile")
    local file, version, reads = "/covers/example.jpg", 1, 0
    function B.controller:coverFor() return file end
    function lfs.attributes(path, field)
        if path == file then return { mode = "file", size = 120, modification = version } end
        return attributes(path, field)
    end
    function images:renderImageFile()
        reads = reads + 1
        return require("ffi/blitbuffer").new(31, 47)
    end
    sheet = B.openCloud()
    local original = sheet.header_cover
    sheet:refresh()
    eq(reads, 1, "an unchanged file keeps its thumbnail")
    version = 2
    sheet:refresh()
    check(reads == 2 and not rawequal(sheet.header_cover, original), "a new picture at the same path replaces the thumbnail")
    S.close()
    lfs.attributes, B.controller.coverFor, images.renderImageFile = attributes, lookup, render
    manager.coverbrowser, images.scaleBlitBuffer, package.loaded.bookinfomanager = nil, scale, db
end

do -- The pages.
    local sheet = B.openLocal()
    check(sheet.kobo_sheet and sheet.title == "Tides of Verdance" and sheet.header_book, "the heading names the book")
    check(sheet.header_cover and sheet.header_cover:getWidth() > 0, "Hills fills the Home book sheet heading")
    eq(sheet.header_detail, "E. L. Fernsby", "and its author, not where it is")
    eq(labels(), "Open book | Add to collection | Book details | Reading status | More actions", "the first page")
    check(not row("Open book").arrow and row("More actions").arrow and row("Reading status").arrow, "arrows lead somewhere")
    check(row("More actions").icon == "book-action-more" and row("Add to collection").icon == "plus"
        and row("Book details").icon == "list" and row("Open book").icon == "book-action-book"
        and row("Reading status").icon == "book-check", "its glyphs")
    tap("Reading status")
    eq(sheet.title, "Reading status", "Reading status is one tap away")
    eq(labels(), "Reading  ✓ | On hold | Finished", "with stock's statuses")
    back()
    check(sheet.title == "Tides of Verdance" and not sheet.back and S.focused() == "Reading status", "Back returns to the first page, on its row")
    tap("Add to collection")
    eq(S.calls[#S.calls], "Collections…", "stock's collection list opens")
    tap("More actions")
    check(sheet.title == "Book actions" and sheet.back, "More actions is a page")
    eq(labels(), "Select books | Browse bookmarks | Export highlights | Files & folders | Cover & metadata", "with these rows")
    check(row("Select books").icon == "list-checks" and row("Select books").arrow and row("Cover & metadata").icon == "grid"
        and row("Browse bookmarks").icon == "mark" and row("Export highlights").icon == "pen", "and glyphs")
    tap("Files & folders")
    eq(sheet.title, "File actions", "the file actions")
    eq(labels(), "Open with… | Rename… | Cut | Copy | Reset document settings… | Delete local book…", "for this book's file")
    check(row("Open with…").icon == nil and row("Cut").icon == nil and row("Copy").icon == "copy"
        and row("Delete local book…").icon == "trash" and not row("Copy").arrow, "with a glyph where one fits")
    back()
    eq(S.focused(), "Files & folders", "Back returns to the row it came from")
    tap("Cover & metadata")
    eq(labels(), "Ignore cover | Refresh cached book information", "Cover browser's own buttons")
    check(row("Ignore cover").icon == "grid" and row("Refresh cached book information").icon == nil, "and their glyphs")
    back()
    eq(S.focused(), "Cover & metadata", "and Back again")
    back()
    check(sheet.title == "Tides of Verdance" and not sheet.back and S.focused() == "More actions", "back on the first page")
    tap("Book details"); back()
    eq(S.focused(), "Book details", "from Book details too")
    S.close()
end

do -- What the file rows do. Each closes the sheet first, and does nothing for a book that is gone.
    local function files() B.openLocal(); tap("More actions"); tap("Files & folders") end
    manager.clipboard = "/Books/Another.epub"
    for label, want in pairs({ ["Open with…"] = "open with " .. PATH, ["Rename…"] = "rename " .. PATH .. " true",
            Cut = "cut " .. PATH, Copy = "copy " .. PATH, Paste = "paste " .. PATH, ["Delete local book…"] = "delete " .. PATH }) do
        files()
        B.ran = {}
        tap(label)
        check(top() == nil and table.concat(B.ran, "|") == want, label .. " asks for it: " .. table.concat(B.ran, "|"))
        files()
        B.ran, B.files[PATH] = {}, nil
        tap(label)
        eq(#B.ran, 0, label .. " does nothing for a file that is gone")
        B.files[PATH] = "opened"
        S.close()
    end
    manager.clipboard, B.ran = nil, {}
    B.after_delete()
    eq(table.concat(B.ran, "|"), "refresh", "Home follows the deleted book")
    B.openLocal()
    B.ran = {}
    tap("Open book")
    check(top() == nil and B.ran[1] == "open " .. PATH, "Open book opens it")
end

do -- The file goes while its sheet is open. The heading names Storyteller only for a book in its catalog.
    local controller, entry, resolveBook = B.controller, B.entry, B.controller.resolveBook
    local listed = true -- whether the catalog still has the book "ember"
    function controller:resolveBook(id, account)
        if listed and id == "ember" then return resolveBook(self, id, account) end
    end
    local function gone(name, fields, detail)
        for _, sort in ipairs({ false, { title = "Tides of Verdance", author = "E. L. Fernsby" } }) do
            entry.storyteller_sort = sort or nil -- Home gives it to every book it lists
            for key, value in pairs(fields) do entry[key] = value end
            local sheet = B.openLocal()
            eq(sheet.header_detail, "E. L. Fernsby", name .. ": on the Kobo, the author alone")
            B.files[PATH] = nil
            tap("Open book")
            local by = sort and sort.author
            eq(sheet.header_detail, by and detail and by .. " · " .. detail or by or detail, name .. ": once its file is gone")
            check(top() == sheet and labels() == "", name .. ": the sheet has no action left")
            S.close()
            B.files[PATH] = "opened"
            for key in pairs(fields) do entry[key] = nil end
        end
        entry.storyteller_sort = nil
    end
    gone("a book of the reader's own", {}, nil)
    gone("a copy with a Book link", { storyteller_uuid = "ember", storyteller_cover_book = B.catalog }, "Storyteller")
    gone("a copy found by its title and size", { storyteller_uuid = "ember" }, "Storyteller")
    gone("a copy listed under its series", { storyteller_cover_book = B.catalog }, "Storyteller")
    B.local_path = "/Books/Another copy.epub"
    gone("a book with another copy on the Kobo", { storyteller_uuid = "ember", storyteller_cover_book = B.catalog }, nil)
    B.local_path, listed = nil, false
    gone("a Book link the catalog has lost", { storyteller_uuid = "ember" }, nil)
    gone("a download the catalog has lost", { storyteller_uuid = "ember", storyteller_cover_book = B.catalog }, nil)
    controller.resolveBook = resolveBook
end

do -- The book's highlights and bookmarks. Export highlights is gray while no export is set up.
    local collections, BookList = manager.collections, require("ui/widget/booklist")
    local export, bookmarks, getDocSettings = collections.genExportHighlightsButton, collections.genBookmarkBrowserButton, BookList.getDocSettings
    local ready
    local function button(name, enabled)
        return function(_, files, close)
            return { text = name, enabled = enabled(), callback = function() close(); B.ran[#B.ran + 1] = name .. " " .. next(files) end }
        end
    end
    collections.genExportHighlightsButton = button("Export highlights", function() return ready end)
    collections.genBookmarkBrowserButton = button("Bookmarks", function() return true end)
    for _, set_up in ipairs({ true, false }) do
        ready = set_up
        B.openLocal(); tap("More actions")
        check(row("Export highlights").enabled == set_up and row("Browse bookmarks").enabled, "Export highlights needs an export that is set up")
        S.close()
    end
    ready = true
    for label, want in pairs({ ["Browse bookmarks"] = "Bookmarks " .. PATH, ["Export highlights"] = "Export highlights " .. PATH }) do
        B.openLocal(); tap("More actions")
        B.ran = {}
        tap(label)
        check(top() == nil and table.concat(B.ran, "|") == want, label .. " acts on this book, with the sheet closed")
    end
    function BookList.getDocSettings() return { readSetting = function() end } end
    B.openLocal(); tap("More actions")
    eq(labels(), "Select books | Files & folders | Cover & metadata", "a book without highlights or bookmarks has neither row")
    S.close()
    collections.genExportHighlightsButton, collections.genBookmarkBrowserButton, BookList.getDocSettings = export, bookmarks, getDocSettings
end

do -- Remove download: only for a Storyteller download. The sheet closes first, and the controller asks.
    local asked = {}
    function B.controller.downloadedBook(_, path) return path == PATH and B.catalog or nil end
    function B.controller.removeDownload(_, path, title)
        check(top() == nil, "the sheet is closed before the question")
        asked[#asked + 1] = path .. "|" .. title
    end
    B.openLocal()
    check(not S.has("Remove download"), "Remove download is not on the first page")
    tap("More actions")
    eq(labels(), "Select books | Browse bookmarks | Export highlights | Remove download | Files & folders | Cover & metadata", "but above Files & folders")
    check(row("Remove download").icon == "download" and not row("Remove download").arrow, "with its glyph, and no arrow")
    tap("Remove download")
    eq(table.concat(asked, ","), PATH .. "|Tides of Verdance", "it asks about this book, once")
    function B.controller.downloadedBook() end
    B.openLocal()
    tap("More actions")
    check(not S.has("Remove download"), "a book that is no download has no such row")
    S.close()
    B.controller.downloadedBook, B.controller.removeDownload = nil, nil
end

do -- A new status stays on the page, and Home is redrawn when the sheet closes.
    local sheet = B.openLocal()
    tap("Reading status")
    B.ran = {}
    tap("Finished")
    check(top() == sheet and sheet.title == "Reading status" and table.concat(B.ran, "|") == "Finished", "the sheet stays open")
    S.close()
    eq(table.concat(B.ran, "|"), "Finished|refresh", "then Home is redrawn once")
end

do -- Select books starts the selection with this book, and draws Home once.
    B.openLocal()
    B.ran = {}
    tap("More actions"); tap("Select books")
    check(B.ran[1] == "select" and manager.selected_files[PATH] and top() == nil, "selection starts with it")
    manager.selected_files = nil
    local toggle, redraws = manager.onToggleSelectMode, 0
    local function draw() redraws = redraws + 1 end
    chooser.updateItems, chooser.item_table = draw, { B.entry }
    for hook, how in pairs({ [true] = "with Home's own redraw on entry", [false] = "without it" }) do
        redraws, B.entry.dim = 0, nil
        function manager:onToggleSelectMode()
            self.selected_files = {}
            if hook then chooser:updateItems(1, true) end
        end
        B.openLocal()
        tap("More actions"); tap("Select books")
        check(redraws == 1 and B.entry.dim and manager.selected_files[PATH], "one redraw, with the book marked, " .. how)
        eq(rawget(chooser, "updateItems"), draw, "and the list draws as before again")
        manager.selected_files = nil
    end
    manager.onToggleSelectMode, chooser.item_table, B.entry.dim = toggle, {}, nil
end

do -- Reset reading progress. Each read is a copy: what is on the Kobo changes only when it is saved.
    local OTHER = "/Books/Unrelated.pdf"
    local BookList = require("ui/widget/booklist")
    local getDocSettings, refreshPath = BookList.getDocSettings, chooser.refreshPath
    local marks = { { text = "Keep this highlight" }, { pos0 = 7 } }
    local original = { summary = { status = "complete", rating = 4, note = "Keep me" }, annotations = marks,
        last_xpointer = "/body/p.7", last_percent = 0.66, last_page = 70, percent_finished = 1,
        font_size = 24, storyteller_book_uuid = "keep-link", narration_position = 908 }
    local other = { last_page = 9, percent_finished = 0.5 }
    local disk = { [PATH] = original, [OTHER] = other }
    local fails, lost, writes, refreshes, cached = false, false, 0, 0, nil
    function BookList.getDocSettings(file)
        local values = {}
        for key, value in pairs(disk[file]) do values[key] = value end
        return { source_candidate = "existing sidecar", readSetting = function(_, key) return values[key] end,
            saveSetting = function(_, key, value) values[key] = value end, delSetting = function(_, key) values[key] = nil end,
            flush = function(_, data, no_custom_metadata)
                check(data == nil and no_custom_metadata and file == PATH, "only this book's position is saved")
                writes = writes + 1
                if fails then return end
                if not lost then disk[file] = values end
                return "sidecar folder"
            end }
    end
    function BookList.setBookInfoCache(file, doc)
        check(file == PATH and doc:readSetting("percent_finished") == 0, "Home's list learns the new position")
        cached = doc
    end
    function chooser:refreshPath() refreshes = refreshes + 1 end
    local function openStatus()
        local sheet = B.openLocal()
        tap("Reading status")
        return sheet
    end
    local RESET = "Reset reading progress"
    local sheet = openStatus()
    check(not row(RESET).arrow, "it acts at once: no arrow")
    local stale = row(RESET).button
    back()
    stale:onActivate()
    check(sheet.title == "Tides of Verdance" and writes == 0 and cached == nil, "a late tap, after Back, changes nothing")
    S.close()

    openStatus()
    B.files[PATH] = nil
    tap(RESET)
    check(writes == 0 and cached == nil and not S.has(RESET), "nor does one for a book that is gone")
    S.close()
    B.files[PATH] = "opened"

    sheet = openStatus()
    fails = true
    tap(RESET)
    check(sheet.title == "Reading status" and writes == 1 and not cached and refreshes == 0, "a failed save says so on the page")
    eq(disk[PATH], original, "and keeps the position")
    fails, lost = false, true
    tap(RESET)
    check(sheet.title == "Reading status" and writes == 2 and not cached and refreshes == 0, "a save that didn't last never reaches Home")
    lost = false
    disk[PATH].font_size = 25
    tap(RESET)
    check(top() == nil and writes == 3 and cached and refreshes == 1, "a good one closes the sheet and redraws Home")
    local saved = disk[PATH]
    check(saved.last_xpointer == nil and saved.last_page == nil and saved.last_percent == nil and saved.percent_finished == 0,
        "the book is at its beginning")
    check(saved.summary.status == "reading" and saved.summary.rating == 4 and saved.summary.note == "Keep me", "with its rating and note")
    check(saved.annotations == marks and saved.font_size == 25 and saved.storyteller_book_uuid == "keep-link"
        and saved.narration_position == 908, "its highlights, look, Book link and narration position")
    check(disk[OTHER] == other and other.last_page == 9, "and no other book changed")
    openStatus()
    check(not S.has(RESET), "a book at its beginning has nothing to reset")
    S.close()
    chooser.refreshPath, BookList.getDocSettings, BookList.setBookInfoCache = refreshPath, getDocSettings, nil
end

do -- Buttons plugins add for a book.
    local held, added = {}, nil
    manager.file_dialog_added_buttons = { function() return added end }
    local function open(buttons)
        added = buttons
        B.openLocal()
        tap("More actions")
        if #buttons > 0 then tap("Cover & metadata") end
    end
    open({ { text = "Plugin action", callback = function() end, hold_callback = function() held[#held + 1] = "action" end },
        { id = "plugin_icon", icon = "appbar.tools", callback = function() end } })
    eq(labels(), "Plugin action | plugin_icon", "an icon alone is named by its id")
    check(row("Plugin action").hold and not row("plugin_icon").hold, "a hold only where there is one")
    S.hold("Plugin action")
    S.close()
    open({ { text = "Hold only", hold_callback = function() held[#held + 1] = "hold only" end }, { text = "No action" } })
    eq(labels(), "Hold only | No action", "both keep a row")
    check(row("Hold only").enabled and row("Hold only").hold and not row("Hold only").arrow, "a button with only a hold is not gray")
    tap("Hold only")
    check(#held == 1 and top().title == "Cover & metadata", "its tap does nothing")
    S.hold("Hold only")
    eq(table.concat(held, ","), "action,hold only", "the holds reach the plugin")
    check(not row("No action").enabled, "a button that does nothing is gray")
    S.close()
    open({})
    eq(labels(), "Select books | Browse bookmarks | Export highlights | Files & folders", "without such buttons there is no Cover & metadata")
    S.close()
end

B.asPopup(function() -- Without Home's sheets.
    local popup = B.openLocal()
    local function control(id)
        for _, line in ipairs(popup.layout) do for _, item in ipairs(line) do if item.id == id then return item end end end
        error("no control " .. id)
    end
    check(not popup.kobo_sheet and popup.title == "Tides of Verdance", "the plain popup opens")
    control("More actions"):onActivate()
    control("File actions"):onActivate()
    eq(popup.title, "File actions", "with the same pages")
    control("Back"):onActivate()
    check(popup.title == "Book actions" and popup.focus_id == "File actions", "Back is a row, to the row it came from")
    control("Back"):onActivate()
    check(popup.title == "Tides of Verdance" and popup.focus_id == "More actions", "and again")
    control("Reading status"):onActivate()
    eq(popup.title, "Reading status", "Reading status is on the first page here too")
    control("Back"):onActivate()
    eq(popup.title, "Tides of Verdance", "and Back returns there")
    popup:close()
end)
T.eq(#S.delays, 0, "no sheet waits for a time of its own")
T.finish()
