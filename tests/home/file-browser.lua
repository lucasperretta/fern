-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-fern-library-browser.lua
-- covers: patches/2-kobo-home-sheets.lua patches/2-material-library-icons.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernScrollBar.lua
-- covers: patches/KoboBatteryIcon.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboStatusPopups.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-bottom-panel.lua patches/kobo-menu-icons/ink/book-check.svg
-- covers: patches/kobo-menu-icons/ink/book.svg patches/kobo-menu-icons/ink/check.svg
-- covers: patches/kobo-menu-icons/ink/copy.svg patches/kobo-menu-icons/ink/ellipsis.svg
-- covers: patches/kobo-menu-icons/ink/folder.svg patches/kobo-menu-icons/ink/info.svg
-- covers: patches/kobo-menu-icons/ink/list-checks.svg patches/kobo-menu-icons/ink/plus.svg
-- covers: patches/kobo-menu-icons/ink/trash.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/arrow.svg patches/kobo-menu-icons/muted/book-off.svg
-- covers: patches/kobo-status-bar.lua patches/kobo-status-popups.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/*.lua
-- tier: everyday
-- The file browser's rows: the folders above Home as a list in every display mode, each row with its glyph, its
-- name and what is in it, one way up, and a check in place of the glyph while selecting books.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local B = T.use("browser")
local home, S, manager = B.H.home, B.S, k.ui.manager
local M = package.loaded.fern_library_browser
local colors = S.Sheets.palette()
local function names()
    local list = {}
    for i, row in ipairs(B.rows()) do list[i] = row.entry.text end
    return table.concat(list, " | ")
end
local function detail(text) return B.shape(B.row(text)).detail.text end

do -- Names.
    eq(M.displayName("Name Vol.2.epub", true), "Name Vol.2", "only the extension goes")
    eq(M.displayName("Name Vol.2", true), "Name Vol.2", "a number after a dot is not an extension")
    eq(M.displayName("Folder/", false), "Folder", "a folder loses its slash")
end

do -- A list above Home, the cover grid at Home.
    local chooser = B.chooser()
    check(chooser.display_mode_type == "mosaic" and #home.tiles() > 0 and not chooser._fern_list, "Home shows its cover grid")
    local reads = function() end
    chooser.items_update_action = reads
    manager:scheduleIn(60, reads)
    B.manager().dithered = true
    B.open("/library/Sea")
    eq(names(), "Deep | book01 | book02 | book03 | book04 | book05", "a folder above it is a list, folders first, without a row to go up")
    check(chooser._fern_list and not B.manager().dithered, "which is not dithered")
    check(chooser.items_update_action == nil and not manager:unschedule(reads), "the covers Home still waited for are not read")
    local own = rawget(chooser, "_recalculateDimen")
    check(own and chooser._fern_base_dimen and chooser._fern_base_dimen ~= own, "the footer still measures the page, over the list's own measure")
    B.open("/library")
    check(not chooser._fern_list and #home.tiles() > 0 and names() == "", "back at Home the grid returns")
    check(rawget(chooser, "_recalculateDimen") == own and chooser._fern_base_dimen == nil, "with the footer's measure over the grid's")
end

do -- A row.
    B.open("/library/Sea")
    eq(detail("Deep"), "40 books", "a folder says how many books it has")
    eq(detail("book01"), "EPUB · 1000 B", "a book says its format and size")
    local row = B.row("book01")
    local shape = B.shape(row)
    eq(row.shortcut, "fern:book", "a book has the book glyph")
    eq(B.row("Deep").shortcut, "fern:folder", "a folder the folder glyph")
    local line = shape.line.dimen
    check(#shape.parts == 3 and shape.glyph and line.x == row.dimen.w - line.x - line.w, "the glyph is over the divider, which has the same space on both sides")
    check(shape.name.fgcolor == colors.ink and shape.detail.fgcolor == colors.muted, "the name in ink, the detail muted")

    home.files["/library/Sea/Deep/Cove"], home.files["/library/Sea/Empty"] = "directory", "directory"
    home.files["/library/Sea/One"], home.files["/library/Sea/One/tides.pdf"] = "directory", "file"
    B.chooser():refreshPath()
    eq(detail("Deep"), "1 folder · 40 books", "folders are counted too")
    eq(detail("Empty"), "Empty", "an empty folder says so")
    eq(detail("One"), "1 book", "one book is one book")
    B.manager().folder_shortcuts.folder_shortcuts["/library/Sea/One"] = { text = "One" }
    B.chooser():refreshPath()
    eq(detail("One"), "1 book", "a folder shortcut has no star")
    local collections = require("readcollection")
    collections.isFileInCollections = function(_, path) return path:match("book02") ~= nil end
    B.chooser():refreshPath()
    check(detail("book02") == "☆ EPUB · 1000 B" and detail("book01") == "EPUB · 1000 B", "a book in a collection does")
    eq(B.chooser():getMenuItemMandatory({ path = "/library/Sea/book01.epub" }, { mandatory_func = function() return "62 %" end }), "62 %",
        "an order with a detail of its own keeps it")
end

do -- Selecting books.
    B.manager():onToggleSelectMode()
    home.paint()
    eq(names():match("^[^|]+"), "Up to Home ", "the footer has no Up now, so the list has a row for it")
    eq(B.rows()[1].shortcut, "fern:up", "with the footer's glyph")
    B.open("/library/Sea/Deep")
    eq(B.rows()[1].entry.text, "Up to Sea", "it names the folder it leads to")
    B.open("/library/Sea")
    B.row("book01"):onTapSelect(nil, { pos = { x = 0, y = 0 } })
    home.paint()
    local row = B.row("book01")
    check(B.manager().selected_files["/library/Sea/book01.epub"] and row.shortcut == "fern:check" and not row.dim,
        "a selected book has a check and is not gray")
    eq(B.shape(row).name.fgcolor, colors.ink, "its name stays in ink")
    local asked
    local rowGlyph = S.Sheets.rowGlyph
    S.Sheets.rowGlyph = function(name, size, tone) asked = name .. " " .. tostring(tone); return rowGlyph(name, size, tone) end
    B.chooser():getItemShortCutIcon({ w = 20, h = 20 }, "fern:check")
    S.Sheets.rowGlyph = rowGlyph
    eq(asked, "check check", "the check has the color of the checks in sheets")
    B.row("book01"):onTapSelect(nil, { pos = { x = 0, y = 0 } })
    home.paint()
    check(not B.manager().selected_files["/library/Sea/book01.epub"] and B.row("book01").shortcut == "fern:book", "another tap takes it out")
    B.manager():onToggleSelectMode()
    home.paint()
    check(not names():find("Up to"), "without a selection that row goes")
end

do -- Select on the sheet of a book rebuilds the list first: one tap still takes that book out.
    B.hold("book03")
    S.tap("Select books")
    home.paint()
    check(B.manager().selected_files["/library/Sea/book03.epub"] and B.row("book03").shortcut == "fern:check", "Select books takes the book that was held")
    B.row("book03"):onTapSelect(nil, { pos = { x = 0, y = 0 } })
    home.paint()
    check(not next(B.manager().selected_files) and B.row("book03").shortcut == "fern:book", "one tap lets it go")
    B.manager():onToggleSelectMode(true)
end

do -- A folder chooser that shows no files counts the books all the same.
    local filter = function() return false end
    local registry = require("document/documentregistry")
    local hasProvider = registry.hasProvider
    registry.hasProvider = function(_, file) return file:match("%.epub$") ~= nil end
    local chooser = { show_files = false, file_filter = filter, show_unsupported = true, getList = function(self)
        check(not self.show_unsupported and self.file_filter("A.epub") and not self.file_filter("notes.unknown"), "only books are counted")
        return { true }, { true }
    end }
    eq(M.folderDetail(chooser, "/x"), "1 folder · 1 book", "it counts the books it hides")
    check(chooser.file_filter == filter and chooser.show_unsupported == true, "and hides them still")
    registry.hasProvider = hasProvider
    eq(M.folderDetail({ getList = function() error("no permission") end }, "/x"), nil, "a folder that can't be read has no detail")
end
T.eq(table.concat(B.H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
