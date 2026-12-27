-- run-host:
-- covers: patches/2-kobo-home-sheets.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-menu-icons/green/book-check.svg
-- covers: patches/kobo-menu-icons/green/check.svg patches/kobo-menu-icons/green/copy.svg
-- covers: patches/kobo-menu-icons/green/download.svg patches/kobo-menu-icons/green/ellipsis.svg
-- covers: patches/kobo-menu-icons/green/folder.svg patches/kobo-menu-icons/green/list-checks.svg
-- covers: patches/kobo-menu-icons/green/list.svg patches/kobo-menu-icons/green/pen.svg
-- covers: patches/kobo-menu-icons/green/plus.svg patches/kobo-menu-icons/ink/back.svg
-- covers: patches/kobo-menu-icons/ink/folder.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/arrow.svg patches/kobo-menu-icons/muted/book-check-off.svg
-- covers: patches/kobo-menu-icons/muted/folder-off.svg patches/kobo-menu-icons/muted/list-off.svg
-- covers: patches/kobo-menu-icons/muted/pen-off.svg patches/kobo-menu-icons/muted/plus-off.svg
-- tier: everyday
-- The sheet of the plus button: the actions for selected books, Reading status in one tap with Undo, and Folder
-- actions, on Home and in the folders above it. Buttons plugins add keep their tap, their hold and a name.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { kobo_theme_intensity = "medium" } }) -- the look drawn from icon files
local S = T.use("sheets")
local Sheets, spec, top, labels, row, tap = S.Sheets, S.spec, S.top, S.labels, S.row, S.tap
local UIManager, Widget = k.ui.manager, require("ui/widget/widget")
local function lastCall() return S.calls[#S.calls] end

local manager = { folder_shortcuts = { title = "Folder shortcuts" }, file_chooser = { _kobo_bottom_panel = {} } }
function manager:getPlusDialogButtons() return S.selection(self.count) end
local function folderActions(rows) function manager.getPlusDialogButtons() return "/mnt/onboard/Books", rows end end

do -- Two selected books: every stock action, in pages.
    manager.selected_files, manager.count = { ["/Books/a.epub"] = true, ["/Books/b.epub"] = true }, 2
    Sheets.showPlus(manager)
    local sheet = top()
    check(manager.plus_dialog == sheet and sheet.title == "2 books selected", "the sheet says how many are selected")
    check(sheet.header_icon == "list-checks" and row("View selected books").icon == "list",
        "the heading and View selected books use different glyphs")
    eq(labels(), "Add to collection | Reading status | View selected books | Selection & file options", "the first page")
    check(row("Add to collection").arrow and row("Selection & file options").arrow, "rows that open something have an arrow")
    tap("Reading status")
    check(sheet.title == "Reading status" and sheet.back, "Reading status is a page")
    eq(labels(), "Reading | On hold | Finished", "with the three statuses")
    tap("On hold")
    eq(lastCall(), "On hold", "stock's own status button runs, with its confirmation")
    S.back()
    check(sheet.title == "2 books selected" and sheet.focus_id == "Reading status", "Back returns to the row it came from")
    tap("Selection & file options")
    eq(labels(), "Select all files in folder | Deselect all | Highlights & bookmarks | Files & folders | "
        .. "Refresh book information | Reset document settings… | Plugin bulk action | Exit selection", "the options")
    tap("Files & folders")
    eq(labels(), "Move… | Copy… | Folder shortcuts | New folder | Delete selected files…", "the file actions")

    -- Move… asks for the folder first, then runs stock's confirmation for that folder.
    local picked, confirmed
    local function openFiles() -- the folder chooser took the sheet's place
        UIManager:close(top())
        Sheets.showPlus(manager)
        tap("Selection & file options"); tap("Files & folders")
        return top()
    end
    T.module("ui/widget/pathchooser", { new = function(_, options) picked = options; return Widget:new{} end })
    manager.file_chooser.path = "/Books"
    function manager:showCopyMoveSelectedFilesDialog(_, folder) confirmed = { cut = self.cutfile, folder = folder } end
    tap("Move…")
    check(picked and picked.path == "/Books" and picked.select_file == false and picked.title == "Move to",
        "Move… opens the folder chooser at the current folder")
    check(lastCall() ~= "Move", "stock's Move into the current folder does not run")
    picked.onConfirm("/Books/Sea")
    check(confirmed and confirmed.cut == true and confirmed.folder == "/Books/Sea", "stock confirms the move to the chosen folder")
    sheet = openFiles()
    tap("Copy…")
    picked.onConfirm("/Books/Essays")
    check(confirmed.cut == false and confirmed.folder == "/Books/Essays", "Copy… the same, as a copy")
    manager.showCopyMoveSelectedFilesDialog = nil
    sheet = openFiles()
    tap("Delete selected files…")
    eq(lastCall(), "Delete", "Delete keeps stock's confirmation")
    S.back()
    tap("Highlights & bookmarks")
    eq(labels(), "Browse bookmarks | Export highlights", "the marks")
    S.back(); S.back()
    check(sheet.title == "2 books selected" and not sheet.back, "back on the first page")

    -- Each stock button is reachable exactly once.
    local seen = {}
    local function visit(page)
        if page then tap(page) end
        for _, found in ipairs(S.rows()) do seen[found.label] = (seen[found.label] or 0) + 1 end
        if page then S.back() end
    end
    visit(); visit("Reading status"); tap("Selection & file options"); visit(); visit("Highlights & bookmarks")
    visit("Files & folders"); S.back()
    for _, label in ipairs({ "Add to collection", "View selected books", "Reading", "On hold", "Finished",
            "Select all files in folder", "Deselect all", "Refresh book information", "Reset document settings…",
            "Plugin bulk action", "Exit selection", "Browse bookmarks", "Export highlights", "Move…", "Copy…",
            "Folder shortcuts", "New folder", "Delete selected files…" }) do
        eq(seen[label], 1, label .. " is in one place")
    end
    UIManager:close(manager.plus_dialog) -- as a stock callback does
    check(top() == nil and manager.plus_dialog == nil, "stock closes it like its own dialog")
end

do -- Nothing selected yet.
    manager.selected_files, manager.count = {}, 0
    Sheets.showPlus(manager)
    eq(top().title, "No books selected", "the sheet says so")
    check(not row("Add to collection").enabled and not row("Reading status").enabled
        and not row("View selected books").enabled and row("Selection & file options").enabled, "what needs books is gray")
    tap("Selection & file options")
    check(row("Select all files in folder").enabled and not row("Deselect all").enabled
        and not row("Highlights & bookmarks").enabled and row("Files & folders").enabled
        and not row("Reset document settings…").enabled and row("Exit selection").enabled, "in the options too")
    local before = #S.calls
    row("Deselect all").button:onActivate()
    eq(#S.calls, before, "a gray row ignores taps")
    S.close()
end

do -- On Home: Reading status in one tap with Undo, and Select all with the sheet open.
    local a, b, c = "/Books/a.epub", "/Books/b.epub", "/Books/c.epub"
    local summaries = { [a] = { status = "reading", rating = 4, modified = "2026-01-01" } }
    local purged, writes, refreshes, updates, confirmations, undo = {}, 0, 0, 0, 0, nil
    T.module("ui/widget/booklist", {
        getBookStatusString = function(status) return ({ reading = "Reading", abandoned = "On hold", complete = "Finished" })[status] end,
        getBookStatus = function(file) return summaries[file] and summaries[file].status or "new" end,
        getDocSettings = function(file)
            return { data = { doc_path = file, summary = summaries[file] }, source_candidate = summaries[file] and "sidecar",
                readSetting = function(self, key) return self.data[key] end,
                saveSetting = function(self, key, value) self.data[key] = value end,
                delSetting = function(self, key) self.data[key] = nil end,
                flush = function(self) summaries[file] = self.data.summary end,
                purge = function(_, _, fields)
                    check(fields.doc_settings and not fields.custom_metadata_file and not fields.custom_cover_file,
                        "Undo removes the reading position only, not a custom title or cover")
                    summaries[file], purged[file] = nil, true
                end }
        end,
        setBookInfoCacheProperty = function() end, resetBookInfoCache = function() end })
    T.module("apps/filemanager/filemanagerutil", { getHomeFolder = function() return "/Books/" end,
        saveSummary = function(doc, summary)
            writes = writes + 1
            summary.modified = "2026-01-02"
            doc:saveSetting("summary", summary)
            doc:flush()
        end })
    T.module("kobo_undo", { show = function(options) undo = options.undo end })
    local selected = { [a] = true, [b] = true }
    local chooser = { path = "/Books", updateItems = function() updates = updates + 1 end,
        refreshPath = function() refreshes = refreshes + 1 end }
    local home = { selected_files = selected, folder_shortcuts = { title = "Folder shortcuts" }, file_chooser = chooser }
    function home:getPlusDialogButtons()
        local count = 0
        for _ in pairs(self.selected_files) do count = count + 1 end
        local title, buttons = S.selection(count)
        for _, button in ipairs(buttons[3]) do button.callback = function() confirmations = confirmations + 1 end end
        buttons[9][1].callback = function()
            UIManager:close(self.plus_dialog)
            for file in pairs(self.selected_files) do self.selected_files[file] = nil end
            chooser:updateItems()
        end
        buttons[9][2].callback = function()
            UIManager:close(self.plus_dialog)
            self.selected_files[a], self.selected_files[b], self.selected_files[c] = true, true, true
            chooser:updateItems()
        end
        return title, buttons
    end
    Sheets.showPlus(home)
    local sheet = top()
    tap("Reading status")
    check(not row("Reading").checked, "books with different statuses have no check")
    tap("Finished")
    check(top() == sheet and sheet.page == "status" and row("Finished").checked, "a tap sets the status and the sheet stays")
    check(home.selected_files == selected and writes == 2 and summaries[a].rating == 4
        and summaries[a].status == "complete" and summaries[b].status == "complete", "for both books, with the rating kept")
    check(confirmations == 0 and refreshes == 0, "without a confirmation, and Home is not redrawn under the sheet")
    if check(undo, "Undo is offered") then undo() end
    check(summaries[a].status == "reading" and summaries[a].modified == "2026-01-01" and summaries[a].rating == 4,
        "Undo restores what was saved")
    check(summaries[b] == nil and purged[b], "and leaves nothing saved for a book that had nothing")
    check(not row("Finished").checked and top() == sheet and refreshes == 0, "the open sheet follows")
    S.back()
    tap("Selection & file options")
    tap("Select all files in folder")
    check(top() == sheet and sheet.page == "options" and sheet.title == "3 books selected" and home.selected_files[c],
        "Select all keeps the sheet open, with the new count")
    check(not S.has("Select all files in folder"), "and nothing left to select")
    tap("Deselect all")
    check(top() == sheet and sheet.title == "No books selected" and next(home.selected_files) == nil, "Deselect all the same")
    check(not S.has("Deselect all") and row("Select all files in folder").enabled, "and the other way round")
    check(updates == 0 and refreshes == 0, "Home waits while the sheet is open")
    S.back()
    check(sheet.page == "root" and not row("Reading status").enabled and not row("View selected books").enabled,
        "the first page follows the empty selection")
    S.close()
    check(top() == nil and home.plus_dialog == nil and refreshes == 1, "closing redraws Home once")
    for _, name in ipairs({ "ui/widget/booklist", "apps/filemanager/filemanagerutil", "kobo_undo" }) do T.module(name, nil) end
end

do -- Folder actions, opened from More.
    manager.selected_files = nil
    local held, reopened = 0, 0
    folderActions({
        { spec("Select files") }, { spec("New folder") }, { spec("Paste", false) },
        { spec("Set as HOME folder") }, { spec("Go to HOME folder") },
        { spec("Open random document", true, { hold_callback = function() held = held + 1 end }) },
        { spec("Folder shortcuts") }, { spec("Add to folder shortcuts") },
        {}, { spec("Extract and cache book information") },
        { { text_func = function() return "Switch to SDCard" end, callback = function() end } },
        { spec("Registered folder action") },
    })
    Sheets.showPlus(manager, { back = function() reopened = reopened + 1 end })
    local sheet = top()
    check(sheet.title == "Folder actions" and not sheet.header_detail, "the heading has no path under it")
    eq(labels(), "New folder | Folder shortcuts | Add to folder shortcuts | Set as Home folder | Go to Home folder"
        .. " | Open random document | Extract book information | Select books | Paste | Switch to SDCard"
        .. " | Registered folder action", "stock's actions in Fern's words, then what others add")
    check(not row("Paste").enabled and row("Open random document").hold, "states and holds are kept")
    for _, found in ipairs(S.rows()) do eq(found.icon, "folder", found.label .. " has the folder glyph") end
    S.hold("Open random document")
    eq(held, 1, "the hold runs stock's own")
    if check(sheet.back, "Back leads to More") then S.back() end
    check(reopened == 1 and top() == nil, "and closes this sheet")
end

do -- The plus button itself: on Home, above it, and without a list of files.
    local stock = 0
    local FileManager = T.module("apps/filemanager/filemanager", { onShowPlusMenu = function() stock = stock + 1; return true end })
    local recorded = package.loaded.kobo_home_sheets
    package.loaded.kobo_home_sheets = nil
    T.patch("2-kobo-home-sheets")
    for where, chooser in pairs({ ["on Home"] = { _kobo_bottom_panel = {} }, ["in a folder above Home"] = {} }) do
        local here = { file_chooser = chooser, folder_shortcuts = manager.folder_shortcuts, count = 0,
            getPlusDialogButtons = manager.getPlusDialogButtons }
        FileManager.onShowPlusMenu(here)
        check(stock == 0 and top() and top().kobo_sheet and here.plus_dialog == top(), "Folder actions opens " .. where)
        S.close()
    end
    FileManager.onShowPlusMenu({})
    check(stock == 1 and top() == nil, "without a file list, stock's dialog is left alone")
    T.patch("2-kobo-home-sheets")
    FileManager.onShowPlusMenu({})
    eq(stock, 2, "loading the patch again does not wrap it twice")
    package.loaded.kobo_home_sheets = recorded
end

do -- Glyphs, arrows, and the room between the status bar and the Home footer.
    local home = { folder_shortcuts = { title = "Folder shortcuts" }, selected_files = { x = true },
        file_chooser = { _kobo_bottom_panel = { height = 150 }, custom_title_bar = { dimen = { y = 0, h = 140 } } } }
    function home.getPlusDialogButtons() return S.selection(1) end
    Sheets.showPlus(home)
    check(top().band.y == 140 and top().band.h == 1680 - 140 - 150, "the sheet stays between the status bar and the footer")
    tap("Selection & file options")
    check(row("Select all files in folder").icon == "folder" and row("Deselect all").icon == nil, "a glyph only where one fits")
    tap("Files & folders")
    for _, found in ipairs(S.rows()) do check(not found.arrow, found.label .. " acts at once: no arrow") end
    check(row("Move…").icon == nil and row("Copy…").icon == "copy" and row("Folder shortcuts").icon == "folder", "the file glyphs")
    local back = top().layout[1][1]
    check(back.id == "back" and back.width >= math.floor(44 * 1264 / 500), "Back is wide enough to hit")
    S.close()
    home.file_chooser.custom_title_bar, home.file_chooser._kobo_bottom_panel = nil, {}
    Sheets.showPlus(home)
    local margin = math.floor(52 * 1264 / 500 + 0.5)
    check(top().band.y == margin and top().band.h == 1680 - 2 * margin, "a margin is kept when the bars are unknown")
    S.close()
    for label, glyph in pairs({ ["Delete local book…"] = "trash", ["Open with…"] = false, ["Ignore cover"] = "grid",
            ["Delete selected files…"] = "folder", ["Remove from folder shortcuts"] = "trash" }) do
        eq(Sheets.semantic(label) or false, glyph, "the glyph for " .. label)
    end
end

do -- Buttons of plugins: icon only, hold only, gray with a hold, without any name.
    local ran = {}
    local function note(name) return function() ran[#ran + 1] = name end end
    folderActions({ { spec("New folder") },
        { { id = "plugin_sync", icon = "appbar.sync", callback = note("sync") }, { icon = "appbar.tools", callback = note("tools") } } })
    Sheets.showPlus(manager)
    eq(labels(), "New folder | plugin_sync | appbar.tools", "a button with only an icon is named by its id, or its icon")
    tap("plugin_sync"); tap("appbar.tools")
    eq(table.concat(ran, ","), "sync,tools", "and works")
    S.close()

    ran = {}
    folderActions({
        { { text = "Hold only", hold_callback = note("hold") } },
        { { text = "Gray with hold", enabled = false, allow_hold_when_disabled = true, callback = note("tap"), hold_callback = note("allowed") } },
        { { text = "Gray", enabled = false, callback = note("tap"), hold_callback = note("dropped") } },
        { { callback = note("unnamed") } },
    })
    Sheets.showPlus(manager)
    eq(labels(), "Hold only | Gray with hold | Gray | Unnamed action", "every button has a row")
    check(row("Hold only").enabled and row("Hold only").hold, "a button with only a hold is not gray")
    tap("Hold only")
    S.hold("Hold only")
    check(not row("Gray with hold").enabled and row("Gray with hold").hold, "a gray button keeps a hold it asks to keep")
    S.hold("Gray with hold")
    row("Gray with hold").button:onActivate()
    check(not row("Gray").enabled and not row("Gray").hold, "and no other")
    tap("Unnamed action")
    eq(table.concat(ran, ","), "hold,allowed,unnamed", "each ran what it should")
    S.close()

    manager.selected_files = { ["/Books/a.epub"] = true }
    function manager.getPlusDialogButtons()
        local title, buttons = S.selection(1)
        buttons[#buttons + 1] = { { text = "Bulk hold", hold_callback = note("bulk") } }
        return title, buttons
    end
    Sheets.showPlus(manager)
    tap("Selection & file options")
    check(row("Bulk hold").enabled and row("Bulk hold").hold, "the same for selected books")
    S.hold("Bulk hold")
    eq(ran[#ran], "bulk", "with its hold")
    S.close()
    manager.selected_files = nil
end

do -- A window a plugin's row opens must not stay hidden under the sheet.
    local function window(modal) return Widget:new{ modal = modal } end
    local picker, confirm, after = window(false), window(true), window(false)
    folderActions({
        { { text = "Open picker", callback = function() UIManager:show(picker) end } },
        { { text = "Confirm", callback = function() UIManager:show(confirm) end } },
        { { text = "Close first", callback = function() UIManager:close(manager.plus_dialog); UIManager:show(after) end } },
        { { text = "Hold picker", hold_callback = function() UIManager:show(picker) end } },
    })
    Sheets.showPlus(manager)
    local sheet = top()
    tap("Open picker")
    check(not sheet.visible and manager.plus_dialog == nil and top() == picker, "the sheet makes way for a window")
    UIManager:close(picker)
    Sheets.showPlus(manager)
    sheet = top()
    tap("Confirm")
    check(sheet.visible and manager.plus_dialog == sheet and top() == confirm, "a dialog shows above it, and it stays")
    UIManager:close(confirm)
    tap("Close first")
    check(not sheet.visible and top() == after, "a row that closes it first works too")
    UIManager:close(after)
    Sheets.showPlus(manager)
    sheet = top()
    S.hold("Hold picker")
    check(not sheet.visible and top() == picker, "and so does a hold")
    UIManager:close(picker)
    eq(#k.ui.windows(), 0, "nothing is left on the screen")
end

do -- A long label takes two lines at most.
    local long = string.rep("A very long plugin label ", 12)
    folderActions({ { spec(long) } })
    Sheets.showPlus(manager)
    local box
    for _, part in ipairs(row(long).button[1][1][1]) do if part[1] and part[1].text == long then box = part[1] end end
    check(box and box.height_overflow_show_ellipsis and box.height_adjust
        and box.height == 2 * math.floor(1.12 * box.face.size + 0.5), "two lines, then an ellipsis")
    S.close()
end

do -- Night mode turns every pixel around: the theme shifts the colors first, so the sheet keeps its hue.
    local function glyph() return row("New folder").button[1][1][1][1].file end
    folderActions({ { spec("New folder") } })
    k.screen.night_mode = true
    local night = Sheets.palette()
    check(night.rgb and not night.night and night.paper.r and night.sage.r, "color fills at night")
    local theme, tinted = package.loaded.kobo_theme
    local tintedIcon = theme.tintedIcon
    function theme.tintedIcon(file, size, tint)
        tinted = tint
        return require("ui/widget/iconwidget"):new{ file = file, width = size, height = size }
    end
    Sheets.showPlus(manager)
    check(glyph():find("/ink/folder.svg", 1, true) and tinted == theme.resolved().icon, "evergreen glyphs at night")
    S.close()
    theme.tintedIcon = tintedIcon
    k.settings.color_rendering = false
    night = Sheets.palette()
    check(not night.rgb and night.paper.a and night.sage.a, "gray fills at night without color")
    check(night.shadow.a and night.shadow_rgb == nil, "and a gray shadow")
    k.settings.color_rendering = nil
    k.screen.night_mode = false
    check(Sheets.palette().rgb and not Sheets.palette().night, "color by day")
    Sheets.showPlus(manager)
    check(glyph():find("/green/folder.svg", 1, true), "evergreen glyphs by day")
    S.close()
end
T.eq(#S.delays, 0, "no sheet waits for a time of its own")
T.finish()
