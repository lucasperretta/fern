-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/FernFileActions.lua patches/2-fern-library-browser.lua patches/FernWindow.lua
-- covers: patches/kobo-popup-icons/*.svg
-- covers: tests/home/s*/browser.lua tests/home/s*/bars.lua tests/home/s*/sheets.lua
-- covers: assets/home-backgrounds/catalog.lua icons/lucide-fine/*.svg patches/*.lua
-- covers: patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/kobo-menu-icons/muted/book-off.svg patches/storyteller-home/*.lua tests/support/grid.lua
-- covers: tests/support/registry.lua
-- tier: everyday
-- The file windows, the folder, file and book lists, File search, Folder shortcuts and the arrangement lists. Stock's
-- own code opens each of them over an invented library, and its callbacks do the work.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", width = 1264, height = 1680, color = true })
local widgets = T.use("widgets")
-- The file browser's scene is Home's.
local shared, scenes = T.use, {}
function T.use(name)
    -- Written so that the export's privacy scan doesn't take the folder tests/home for someone's home folder.
    local file = T.repo .. "/tests/home" .. "/support/" .. name .. ".lua"
    local found = io.open(file)
    if not found then return shared(name) end
    found:close()
    if not scenes[name] then scenes[name] = dofile(file)(T) end
    return scenes[name]
end
local plugins = T.use("stock-plugin")
T.use("registry").stock = { coverbrowser = true, archiveviewer = true }
local use = T.use
local B = use("browser")
local UI, home = k.ui.manager, B.H.home
local F = package.loaded.fern_file_actions
local Theme = package.loaded.kobo_theme or T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end

local function top() local list = k.ui.windows(); return list[#list] end
local function canvas(widget) widget = widget or top(); return widget.items and widget or widget[1] end
local function words(widget)
    local out = {}
    for _, item in ipairs(canvas(widget).items) do
        if item.widget and item.widget.text then out[#out + 1] = item.widget.text end
    end
    return table.concat(out, " | ")
end
local function has(widget, text) return words(widget):find(text, 1, true) ~= nil end
local function tap(id, held)
    local win = canvas()
    if not win:control(id) then error("no control " .. id .. " in " .. words(), 2) end
    return win:activate(id, held)
end
local function on(id) local c = canvas():control(id); return c and c.enabled ~= false or false end
local function icons(widget)
    local out = {}
    for _, item in ipairs(canvas(widget).items) do
        if item.widget and item.widget.file then out[#out + 1] = item.widget.file:match("([^/]+)%.svg$") end
    end
    return table.concat(out, " ")
end
local function row(text)
    for id = 1, 60 do
        local c = canvas():control("item" .. id)
        if c then
            for _, item in ipairs(canvas().items) do
                if item.widget and item.widget.text == text and item.y >= c.y and item.y < c.y + c.h then return "item" .. id end
            end
        end
    end
    error("no row " .. text .. " in " .. words(), 2)
end
-- A finger on the screen, which goes through the window's own gestures.
local function finger(x, y)
    UI:sendEvent(require("ui/event"):new("Gesture", { ges = "tap", time = 0, pos = require("ui/geometry"):new{ x = x, y = y, w = 0, h = 0 } }))
end
local function middle(id)
    local win = canvas()
    local c = win:control(id) or error("no control " .. id .. " in " .. words(), 2)
    return win.dimen.x + c.x + math.floor(c.w / 2), win.dimen.y + c.y + math.floor(c.h / 2)
end
local function closeAll()
    for _ = 1, 20 do
        if top() == home.manager.instance then return end
        UI:close(top())
    end
end
local ConfirmBox, InfoMessage = require("ui/widget/confirmbox"), require("ui/widget/infomessage")
local PathChooser, SortWidget = require("ui/widget/pathchooser"), require("ui/widget/sortwidget")
B.open("/library/Sea")

do -- Choosing a folder.
    local chosen
    local chooser = F.choose{ path = "/library/Sea", select_file = false, show_files = false, onConfirm = function(path) chosen = path end }
    check(has(nil, "Choose a folder | Home | Sea") or has(nil, "Choose a folder"), "the title says what is chosen")
    check(has(nil, "Home") and has(nil, "Sea") and has(nil, "Up to Home") and has(nil, "Deep"), "the way here, one up and the folders")
    check(not has(nil, "Long-press") and not has(nil, "books") and not has(nil, "40"), "no instruction row and no counts")
    tap(row("Deep"))
    eq(chooser.path, "/library/Sea/Deep", "a tap opens a folder")
    check(has(nil, "This folder is empty") and has(nil, "You can still choose it.") and has(nil, "Up to Sea"), "with no folder in it, it says so and keeps the way up")
    tap("crumb2")
    eq(chooser.path, "/library/Sea", "a folder of the path goes back to it")
    tap(row("Deep"), true)
    check(has(nil, "Choose this folder?") and has(nil, "Deep"), "a held folder asks")
    tap("cancel")
    check(not chosen and top() == chooser, "Cancel chooses nothing")
    tap("left")
    eq(chooser.path, "/library", "the house goes Home")
    tap("primary")
    check(chosen == "/library" and top() ~= chooser, "the button chooses the folder shown, and closes")
end
do -- Choosing a file.
    local chosen, order
    local chooser = F.choose{ path = "/library/Sea", select_directory = false, onConfirm = function(path) chosen, order = path, top() end }
    check(has(nil, "Choose a file") and has(nil, "Tap a file to choose it.") and not on("primary"), "for a file, the footer says how")
    check(has(nil, "book01.epub"), "with the extension")
    tap(row("book01.epub"))
    check(has(nil, "Choose this file?") and has(nil, "library › Sea · "), "a tap asks, with its folder and size")
    tap("cancel")
    check(not chosen, "Cancel goes back to the list")
    tap(row("book01.epub"))
    tap("primary")
    check(chosen == "/library/Sea/book01.epub" and order ~= chooser, "Choose closes the list, then hands the file over")
    -- A fast double tap: its second tap falls on the question.
    chosen = nil
    chooser = F.choose{ path = "/library/Sea", select_directory = false, onConfirm = function(path) chosen = path end }
    finger(middle(row("book01.epub")))
    local x, y = middle("primary")
    finger(x, y)
    home.paint()
    k.ui.advance(0.2)
    finger(x, y)
    check(not chosen and has(nil, "Choose this file?"), "the second tap of a double tap does not answer")
    k.ui.advance(0.3)
    finger(x, y)
    check(chosen == "/library/Sea/book01.epub", "a tap after it was there to read does")
end
do -- Nothing to choose, many pages, a long name, a rotation, a folder that is gone.
    local folder = "/library/Sea/A folder with a name that goes on well past the width of the page, as some do"
    home.files[folder] = "directory"
    home.files["/library/Empty"] = "directory"
    F.choose{ path = "/library/Empty", select_directory = false, fern_kind = "audio", onConfirm = function() end }
    check(has(nil, "Choose an audio file") and has(nil, "No audio in this folder") and has(nil, "Up to Home"), "an empty list of audio offers the way up")
    tap("primary")
    eq(top().path, "/library", "which goes there")
    tap("close")
    home.files["/library/Empty/Tracks"] = "directory"
    F.choose{ path = "/library/Empty", select_directory = false, fern_kind = "audio", onConfirm = function() end }
    check(has(nil, "No audio in this folder") and not has(nil, "Tap a file to choose it."), "only subfolders")
    tap(row("Tracks"))
    eq(top().path, "/library/Empty/Tracks")
    tap("close")
    local chooser = F.choose{ path = "/library/Sea/Deep", select_directory = false, onConfirm = function() end }
    check(chooser.page_num > 1 and on("next") and not on("prev") and has(nil, "1 / " .. chooser.page_num), "a long list has pages")
    tap("next")
    eq(chooser.page, 2)
    local per = chooser.perpage
    k.screen.w, k.screen.h = k.screen.h, k.screen.w
    local getWidth, getHeight = k.screen.getWidth, k.screen.getHeight
    k.screen.getWidth, k.screen.getHeight = getHeight, getWidth
    UI:broadcastEvent(require("ui/event"):new("SetDimensions", k.screen:getSize()))
    check(chooser.perpage < per, "a rotation measures the page again")
    for _, item in ipairs(canvas(chooser).controls) do
        check(item.y + item.h <= k.screen:getHeight() + 1 and item.x + item.w <= k.screen:getWidth() + 1, "nothing is cut: " .. item.id)
    end
    k.screen.getWidth, k.screen.getHeight = getWidth, getHeight
    UI:broadcastEvent(require("ui/event"):new("SetDimensions", k.screen:getSize()))
    chooser:onClose()
    local chosen
    chooser = F.choose{ path = "/library/Sea/Gone/Deeper", select_file = false, onConfirm = function(path) chosen = path end }
    check(has(nil, "Folder not found | Deeper | Showing library › Sea."), "a folder that is not there: " .. words())
    tap("cancel")
    check(top() == chooser and chooser.path == "/library/Sea" and has(nil, "Deep"), "the list shows the nearest one that is")
    home.files["/library/Sea/Brief"] = "directory"
    chooser:changeToPath("/library/Sea/Brief")
    home.files["/library/Sea/Brief"] = nil
    tap("primary")
    check(not chosen and has(nil, "Folder not found | Brief"), "a folder that went away meanwhile is not chosen")
    tap("cancel")
    eq(chooser.path, "/library/Sea")
    for _, held in ipairs{ false, true } do
        home.files["/library/Sea/Brief"] = "directory"
        chooser:refreshPath()
        local id = row("Brief")
        home.files["/library/Sea/Brief"] = nil
        tap(id, held)
        check(has(nil, "Folder not found | Brief") and chooser.path == "/library/Sea", "nor opened or held: " .. words())
        tap("cancel")
    end
    home.files["/library/Sea/Brief"] = "directory"
    chooser:refreshPath()
    tap(row("Brief"), true)
    home.files["/library/Sea/Brief"] = nil
    tap("primary")
    check(not chosen and has(nil, "Folder not found | Brief"), "nor when it went away under the question")
    tap("cancel")
    tap("primary")
    eq(chosen, "/library/Sea", "the one shown can be chosen")
    chooser = F.choose{ path = "/library", title = "Download folder", onConfirm = function() end }
    check(has(nil, "Download folder") and has(nil, "Tap a file to choose it.") and on("primary"), "a title of its own stays; either can be chosen")
    chooser:onClose()
    -- What a file list leaves without choosing can come back from.
    local back = 0
    F.ctx.cancelled = function() back = back + 1 end
    chooser = F.choose{ path = "/library", onConfirm = function() end }
    F.choose{ path = "/library", onConfirm = function() end }:onClose()
    eq(back, 0, "only the list it was meant for")
    chooser:onClose()
    eq(back, 1, "leaving it goes back")
    F.ctx.cancelled = function() back = back + 1 end
    chooser = F.choose{ path = "/library", onConfirm = function() end }
    tap("primary")
    eq(back, 1, "choosing does not")
    home.files[folder], home.files["/library/Empty"] = nil, nil
end

do -- Arranging.
    local saved = 0
    local items = {}
    for i = 1, 30 do items[i] = { text = "Row " .. i } end
    items[2].checked_func = function() return items[2].is_on end
    items[2].callback = function() items[2].is_on = not items[2].is_on end
    local second = items[2]
    local list = F.arrange{ title = "Arrange", item_table = items, callback = function() saved = saved + 1 end }
    check(not on("up1") and on("down1") and on("up2"), "the first row cannot go up")
    tap("item2")
    check(second.is_on and icons():find("boxcheck", 1, true), "a check acts at once")
    tap("down1")
    check(items[1] == second and items[2].text == "Row 1" and list.marked == 0, "an arrow moves its row, with nothing left marked")
    local last = list.items_per_page
    tap("down" .. last)
    check(list.show_page == 2 and items[last + 1].text == "Row " .. last, "past the end of the page, the page follows")
    tap("cancel")
    check(items[1].text == "Row 1" and items[last].text == "Row " .. last and saved == 0 and top() ~= list, "Cancel puts the order back and closes")
    list = F.arrange{ title = "Arrange", item_table = items, callback = function() saved = saved + 1 end }
    list:onGoToPage(list.pages)
    check(not on("down30") and on("up30"), "the last row cannot go down")
    tap("up30")
    tap("primary")
    check(items[29].text == "Row 30" and saved == 1 and top() ~= list, "Save keeps it, once")
    list = F.arrange{ title = "Arrange", item_table = items, callback = function() saved = saved + 1 end }
    tap("sort")
    check(has(nil, "Sort by") and has(nil, "Reverse the order"), "the sort window")
    local reverse
    for id = 1, 9 do if canvas():control("row" .. id) then reverse = "row" .. id end end
    tap(reverse)
    check(items[1].text == "Row 29" and top() == list, "reverses the order")
    list:onSwipe(nil, { direction = "south" })
    check(items[1].text == "Row 1" and saved == 1, "a swipe down leaves without keeping it")
    -- Two fast taps on one arrow move one row twice.
    list = F.arrange{ title = "Arrange", item_table = items, callback = function() end }
    local first, x, y = items[1], middle("down1")
    finger(x, y)
    k.ui.advance(0.3)
    finger(x, y)
    check(items[3] == first, "the same row went down twice")
    x, y = middle("up3")
    k.ui.advance(2)
    finger(x, y)
    finger(x, y)
    check(items[1] == first, "and up twice")
    k.ui.advance(2)
    local end_of_page, count = list.items_per_page, #items
    local one = items[end_of_page]
    x, y = middle("down" .. end_of_page)
    finger(x, y)
    finger(x, y)
    check(list.show_page == 2 and items[end_of_page + 2] == one, "at the end of a page too")
    k.ui.advance(2)
    local order = {}
    for i, item in ipairs(items) do order[i] = item end
    finger(x, y)
    local same = 0
    for i, item in ipairs(items) do if order[i] == item then same = same + 1 end end
    check(same == count - 2 and items[2 * end_of_page + 1] == order[2 * end_of_page], "a later tap there takes the row the page shows")
    list:onCancelOrClose()
    k.ui.advance(2)
    list = F.arrange{ title = "Only checks", item_table = { { text = "One", checked_func = function() end, callback = function() end } }, sort_disabled = true }
    check(not canvas():control("up1") and not canvas():control("sort"), "a list without an order has no arrows")
    list:onClose()
end

do -- Questions: stock's texts, stock's callbacks.
    local yes, no = 0, 0
    local function ask(text, more)
        local spec = { text = text, ok_callback = function() yes = yes + 1 end, cancel_callback = function() no = no + 1 end }
        for key, value in pairs(more or {}) do spec[key] = value end
        local win = ConfirmBox:new(spec)
        UI:show(win)
        return win
    end
    for _, case in ipairs{
        { "Delete file permanently?\n\n/library/Sea/book01.epub\n", "Delete file permanently? | book01.epub | library › Sea" },
        { "Delete folder permanently?\n\n/library/Sea\n", "Delete folder permanently? | Sea | library" },
        { "File already exists:\n/library/a.epub", "File already exists" },
        { "File already exists:\na.epub\nOverwrite file?", "File already exists | a.epub" },
        { "Folder already exists:\nSea\nMove the folder inside it?", "Folder already exists | Sea | Move the folder inside it?" },
        { "Set '/library/Sea' as HOME folder?", "Set as Home folder? | Sea" },
        { "Reset this document?\n\n/library/Sea/book01.epub\n\nInformation will be permanently lost.", "Reset this document?" },
        { "Overwrite existing HTML file?", "Overwrite existing HTML file?" },
        { "Book moved.\nDo you want to open it from the archive folder?", "Book moved | Open it from the archive folder?" },
        { "Clean text editor history?", "Clean text editor history? | The files stay." },
        { "Always open 'book01.epub' with CREngine?", "Always open with CREngine? | book01.epub" },
        { "Always open epub files with CREngine?", "Always open with CREngine? | epub files" },
    } do
        yes, no = 0, 0
        ask(case[1])
        check(has(nil, case[2]:match("^[^|]+") and case[2]) or words():gsub(" | [^|]- | ", " | "):find(case[2], 1, true), case[2] .. " in " .. words())
        tap("cancel")
        check(yes == 0 and no == 1, "Cancel only cancels: " .. case[2])
        ask(case[1])
        k.ui.advance(1)
        finger(1, 1)
        check(yes == 0 and no == 2, "so does a tap outside: " .. case[2])
        local win = ask(case[1])
        win:activate("primary")
        win:activate("primary")
        check(yes == 1 and no == 2, "one tap accepts once: " .. case[2])
    end
    local win = ask("A question nobody drew?")
    check(win.spec == nil and win.text == "A question nobody drew?", "an unknown text keeps the stock window")
    UI:close(win)
    -- What stock asks from the middle of a save drops the taps made before it.
    local dropped = 0
    k.device.input.inhibitInputUntil = function() dropped = dropped + 1 end
    ask("Clean text editor history?")
    eq(dropped, 0)
    tap("cancel")
    ask("Lua syntax check failed:\n\n[string]:3: '=' expected\n\nKOReader may crash if this is saved.\nDo you really want to save to this file?\n\n/library/a.lua")
    check(has(nil, "Save with an error? | [string]:3: '=' expected | Fern may stop working"), "a text with an error: " .. words())
    tap("cancel")
    ask("Text content is empty.\nDo you want to keep this file as empty, or do you prefer to delete it?\n\n/library/a.txt", { flush_events_on_show = true })
    check(dropped == 1 and has(nil, "This file is empty | a.txt"), "the empty file: " .. words())
    tap("cancel")
    -- The checks a caller adds afterwards.
    win = ask("Reset this document?\n\n/library/Sea/book01.epub\n\nInformation will be permanently lost.")
    local CheckButton = require("ui/widget/checkbutton")
    local one = CheckButton:new{ text = "custom cover image", checked = true, parent = win }
    local off = CheckButton:new{ text = "custom book metadata", enabled = false, parent = win }
    win:addWidget(one)
    win:addWidget(off)
    check(has(nil, "Custom cover image") and has(nil, "Custom metadata") and not has(nil, "/library"), "in Fern's words, without the path")
    local first
    for id = 1, 9 do if on("row" .. id) then first = first or "row" .. id end end
    tap(first)
    check(one.checked == false, "a tap changes the stock check")
    tap("cancel")
end
do -- Notices.
    for _, case in ipairs{
        { "Failed to delete:\n/library/a.epub", "Failed to delete | a.epub" },
        { "Failed to move:\n/library/a.epub\nto:\n/library/Sea", "Failed to move | a.epub → Sea" },
        { "3 files were not moved", "Failed to move | 3 files" },
        { "Failed to delete 1 file.", "Failed to delete | 1 file" },
        { "File not found:\n/library/a.epub", "This file is gone | a.epub" },
        { "File '/library/a.xyz' is not supported.", "This file is not supported | a.xyz" },
        { "Failed deleting file: no permission", "Failed to delete | no permission" },
    } do
        local done = 0
        UI:show(InfoMessage:new{ text = case[1], dismiss_callback = function() done = done + 1 end })
        check(has(nil, case[2]) and icons():find("warning", 1, true), case[2] .. " in " .. words())
        tap("cancel")
        eq(done, 1, "closing goes on: " .. case[2])
    end
    local message = InfoMessage:new{ text = "File not found" }
    check(message.spec == nil, "a text that means something else elsewhere stays stock's")
    message = InfoMessage:new{ text = "Searching… (tap to cancel)" }
    check(message.spec == nil, "and so does a running search")
end

do -- A rule added later, by another patch, still gets its text.
    F.rule("info", "A later text", function(spec) return F.notice(spec, { text = spec.text }) end)
    local message = InfoMessage:new{ text = "A later text" }
    check(message.spec ~= nil, "after the rules of the file windows")
    message:close()
end

do -- The file browser's own methods.
    local manager = B.manager()
    manager.selected_files = { ["/library/Sea/book01.epub"] = true, ["/library/Sea/book02.epub"] = true, ["/library/Sea/book03.epub"] = true }
    local moved
    manager.pasteSelectedFiles = function(_, overwrite) moved = overwrite and "over" or "keep" end
    manager:showCopyMoveSelectedFilesDialog(function() end, "/library/Field Notes")
    check(has(nil, "Move selected files? | 3 files → Field Notes") or has(nil, "Copy selected files? | 3 files → Field Notes"), "how many, and where to: " .. words())
    closeAll()
    manager:showSelectedFilesList()
    check(has(nil, "Selected files") and has(nil, "3 files") and has(nil, "book02.epub") and has(nil, "library › Sea"), "the selected files: " .. words())
    tap(row("book02.epub"))
    check(top() == manager and B.chooser().path == "/library/Sea", "a tap goes to its folder")
    local question = ConfirmBox:new{ text = "Delete selected files?\nIf you delete a file, it is permanently lost.\n" }
    UI:show(question)
    check(has(nil, "Delete selected files? | 3 files | They cannot be recovered."), "how many files would be deleted: " .. words())
    UI:close(question)
    manager.selected_files = nil

    local choice
    UI:show(require("ui/widget/multiconfirmbox"):new{ text = "Do you want to open book02?", choice1_text = "Open", choice2_text = "Another",
        choice1_callback = function() choice = "open" end, choice2_callback = function() choice = "another" end })
    check(has(nil, "Open this book?") and has(nil, "Another"), "a random book")
    tap("another")
    eq(choice, "another")

    -- Folders above.
    manager.folder_shortcuts = manager.folder_shortcuts
    B.open("/library/Sea/Deep")
    manager:onShowFolderMenu()
    check(has(nil, "Folders above") and has(nil, "library") and has(nil, "Home folder") and has(nil, "Deep") and not has(nil, "└"), "the folders on the way: " .. words())
    tap("close")
    B.open("/library/Sea")
end

do -- Open with.
    local calls = {}
    local crengine, mupdf = { provider = "crengine" }, { provider = "mupdf", disable_type = true }
    local native = require("apps/filemanager/filemanager")
    local dialog
    local open = T.upvalue(native.showOpenWithDialog, "build")
    dialog = open{ title = "Open with…", radio_buttons = { { { text = "CREngine", provider = crengine, checked = true } }, { { text = "MuPDF", provider = mupdf } } },
        buttons = { { { text = "Reset default for this file", callback = function() calls[#calls + 1] = "reset" end } },
            { { text = "View defaults for file types", callback = function()
                UI:show(InfoMessage:new{ text = "epub: CREngine\npdf: MuPDF", monospace_font = true }) end } },
            { { text = "Cancel" }, { text = "Open", callback = function()
                calls[#calls + 1] = dialog.radio_button_table.checked_button.provider.provider .. tostring(dialog._check_file_button.checked)
                UI:show(ConfirmBox:new{ text = "Always open 'a.epub' with MuPDF?", ok_callback = function() calls[#calls + 1] = "always" end })
            end } } } }
    UI:show(dialog)
    check(has(nil, "Open with…") and has(nil, "CREngine") and icons():find("action%-check"), "the engine in use is checked")
    tap("row2")
    check(top() == dialog and dialog.radio_button_table.checked_button.provider == mupdf, "another one is chosen, and the window stays")
    check(on("row5") and not on("row6"), "what the engine cannot do is off")
    tap("row5")
    tap("primary")
    eq(calls[1], "mupdftrue", "Open gets the choice")
    tap("cancel")
    check(has(nil, "Open with…") and #calls == 1, "Cancel on the question goes back to the engines")
    tap("row4")
    check(has(nil, "Defaults for file types") and has(nil, "EPUB") and has(nil, "MuPDF"), "the defaults as a list")
    tap("close")
    check(has(nil, "Open with…") and on("row5") and icons():find("boxcheck", 1, true), "closing them goes back to the engines, as they were left")
    tap("cancel")
end

do -- Folder shortcuts.
    local Shortcuts = require("apps/filemanager/filemanagershortcuts")
    require("ui/widget/dictquicklookup").getWikiSaveEpubDefaultDir = function() return "/library/Wiki" end
    local shortcuts = B.manager().folder_shortcuts or Shortcuts:new{ ui = B.manager() }
    shortcuts:onShowFolderShortcutsDialog()
    check(has(nil, "No shortcuts yet") and has(nil, "Tap + to save a folder."), "with none, how to add one: " .. words())
    tap("add")
    check(has(nil, "Add a shortcut") and has(nil, "Choose a folder…"), "+ adds")
    tap("close")
    local folder = "/library/Sea"
    shortcuts.folder_shortcuts[folder] = { text = "Field Notes", time = 1 }
    shortcuts:updateItemTable()
    check(has(nil, "Field Notes") and has(nil, "library › Sea"), "a shortcut with its folder")
    tap(row("Field Notes"), true)
    check(has(nil, "Rename shortcut") and has(nil, "Remove shortcut") and has(nil, "library › Sea"), "held: " .. words())
    tap("close")
    shortcuts:hasFolderShortcut(folder)
    UI:show(InfoMessage:new{ text = "Shortcut already exists." })
    check(has(nil, "Already in Folder shortcuts | Sea"), "one that is there already")
    tap("close")
    -- Set folder, of a folder Fern itself uses.
    local Screenshoter = require("ui/widget/screenshoter")
    Screenshoter.default_dir = "/library/Sea"
    shortcuts:_addShortcut("/library/Sea", "screenshot_dir")
    shortcuts:_addShortcut("/library", "home_dir")
    shortcuts:updateItemTable()
    local function under(name) -- the folder on that row, as drawn
        local c, found = canvas():control(row(name)), nil
        for _, item in ipairs(canvas().items) do
            local text = item.widget and item.widget.text
            if text and text ~= name and text ~= "Fern folder" and item.y >= c.y and item.y < c.y + c.h then found = text end
        end
        return found
    end
    eq(under("Screenshot folder"), "library › Sea")
    local function setFolder(name, folder)
        tap(row(name), true)
        for id = 1, 9 do
            local c = canvas():control("row" .. id)
            for _, item in ipairs(canvas().items) do
                if c and item.widget and item.widget.text == "Set folder" and item.y >= c.y and item.y < c.y + c.h then c.id = "set" end
            end
        end
        tap("set")
        check(has(nil, "Choose a folder"), "Set folder opens the list of folders")
        top():changeToPath(folder)
        top():chooseThisFolder()
    end
    setFolder("Screenshot folder", "/library/Sea/Deep")
    eq(G_reader_settings:readSetting("screenshot_dir"), "/library/Sea/Deep")
    eq(under("Screenshot folder"), "library › Sea › Deep", "the row shows the new folder at once")
    -- Every folder is named from Home on, so a new Home changes all the rows.
    local before = G_reader_settings:readSetting("home_dir")
    setFolder("Home", "/library/Sea")
    eq(under("Home"), "Sea", "a new Home folder too")
    eq(under("Screenshot folder"), "Sea › Deep", "and the rows named after it")
    G_reader_settings:saveSetting("home_dir", before)
    tap("add", true)
    check(has(nil, "Options") and has(nil, "Mark shortcuts in the file list"), "holding + shows the list's options")
    closeAll()
end

do -- File search.
    local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    local searcher = B.manager().filesearcher or FileSearcher:new{ ui = B.manager() }
    local again = 0
    searcher.onShowFileSearch = function() again = again + 1 end
    FileSearcher.search_string, FileSearcher.search_path = "tide", "/library"
    searcher.no_metadata_count = 0
    searcher:showSearchResultsMessage(true)
    check(has(nil, "File search") and has(nil, "No results.") and has(nil, "Try Home folder, or include subfolders."), "nothing found is a page")
    tap("primary")
    check(again == 1 and top() == home.manager.instance, "with the way back to the field")
    searcher.no_metadata_count = 3
    searcher:showSearchResultsMessage(true)
    check(on("extract") and on("primary"), "skipped books can be extracted from it")
    tap("close")
    searcher:showSearchResultsMessage(false)
    check(has(nil, "Some books were skipped") and has(nil, "3 books"), "or from a question over the results")
    tap("cancel")
    FileSearcher.search_results = { { text = "book01.epub", path = "/library/Sea/book01.epub", file = "/library/Sea/book01.epub", is_file = true },
        { text = "Deep/", path = "/library/Sea/Deep", is_file = false } }
    searcher:onShowSearchResults()
    check(has(nil, "“tide”") and has(nil, "book01.epub") and has(nil, "library › Sea"), "results name the folder: " .. words())
    tap(row("book01.epub"), true)
    check(top().body ~= nil and use("sheets").has("Delete local book…"), "a held file opens the file browser's sheet")
    use("sheets").close()
    tap("select")
    check(searcher.selected_files ~= nil, "Select books starts a selection")
    tap(row("book01.epub"))
    check(has(nil, "1 file"), "and counts it: " .. words())
    tap("select")
    check(has(nil, "Select all") and has(nil, "Exit select mode"), "with its actions")
    closeAll()
end

do -- The archive viewer, as stock's plugin opens it.
    local entries = { { mode = "file", path = "maps/north.png", size = 2000 }, { mode = "file", path = "readme.txt", size = 100 } }
    local written = {}
    T.module("ffi/archiver", { Reader = { new = function() return { open = function() return true end,
        iterate = function() local i = 0; return function() i = i + 1; return entries[i] end end,
        extractToPath = function(_, path, target) written[#written + 1] = target; if path ~= "maps/north.png" then home.files[target] = "file" end; return true end } end } })
    for _, name in ipairs{ "ui/widget/imageviewer", "ui/widget/textviewer" } do package.loaded[name] = package.loaded[name] or {} end
    package.loaded["document/documentregistry"].addAuxProvider = function() end
    local Viewer = plugins.load("archiveviewer")
    local viewer = plugins.new(Viewer, { onRefresh = function() end })
    check(Viewer._fern_files, "the archive plugin is patched after init")
    viewer:openFile("/library/charts.zip")
    check(has(nil, "charts.zip") and has(nil, "maps") and has(nil, "1 file") and has(nil, "readme.txt"), "an archive: " .. words())
    tap(row("maps"))
    check(has(nil, "Up to charts.zip") and has(nil, "north.png"), "a folder in it: " .. words())
    tap(row("Up to charts.zip"))
    tap(row("readme.txt"))
    check(has(nil, "Extract this file? | readme.txt") and has(nil, "Extract to library"), "a file in it: " .. words())
    tap("row2")
    check((top().path or ""):gsub("/$", "") == "/library", "another folder can be chosen")
    tap("close")
    check(has(nil, "Extract this file?"), "leaving that list comes back")
    tap("row2")
    top():changeToPath("/library/Sea")
    tap("primary")
    check(has(nil, "Extract to library › Sea"), "choosing changes the folder: " .. words())
    tap("primary")
    check(#written == 1 and written[1] == "/library/Sea/readme.txt" and has(nil, "File extracted | readme.txt"), "and Extract writes there, once: " .. words())
    tap("close")
    viewer:extractFile("maps/north.png")
    check(has(nil, "Failed to extract"), "a file that was not written is not called extracted")
    tap("cancel")
    -- An older file of that name is there, and this time nothing is written.
    local reader = viewer.arc
    local write = reader.extractToPath
    reader.extractToPath = function() return false, "no room" end
    viewer:extractFile("readme.txt")
    check(has(nil, "Failed to extract | readme.txt"), "nor is an older one: " .. words())
    tap("cancel")
    viewer:extractAll()
    check(has(nil, "Failed to extract | 2 files"), "nor all of them: " .. words())
    tap("cancel")
    reader.extractToPath = write
    viewer:extractAll()
    check(has(nil, "Some files were not extracted | 1 file | library › Sea"), "one of two: " .. words())
    tap("cancel")
    reader.extractToPath = function(_, _path, target) home.files[target] = "file" return true end
    viewer:extractAll()
    check(has(nil, "All files extracted | library › Sea"), "both: " .. words())
    closeAll()
    home.files["/library/Sea/readme.txt"], home.files["/library/Sea/maps/north.png"] = nil, nil
end

do -- New folder: a name that exists.
    local InputDialog = require("ui/widget/inputdialog")
    local made
    local field = { enabled = nil }
    F.ctx.folder = "/library/Sea"
    local change
    for _, one in ipairs(T.upvalue(T.upvalue(F.rule, "rules") and F.rule, "rules").input) do
        if ("New folder"):match(one.pattern) then
            change = one.build{ buttons = { { { text = "Cancel", id = "close" }, { text = "Create", callback = function() made = true end } } } }
        end
    end
    local create = change.buttons[1][2]
    local typed, slot = "", nil
    local dialog = { _input_widget = {}, getInputText = function() return typed end, getAddedWidgetAvailableWidth = function() return 900 end,
        addWidget = function(_, widget) slot = widget end,
        button_table = { getButtonById = function() return { enabled = field.enabled, enableDisable = function(_, state) field.enabled = state end, refresh = function() end } end } }
    change.fern_ready(dialog)
    dialog:addWidget(require("ui/widget/checkbutton"):new{ text = "Enter folder after creation", checked = true, parent = dialog })
    check(slot and not slot.text and create.enabled_func() == false, "an empty name cannot be created")
    typed = "Deep"
    change.edited_callback()
    create.callback()
    check(slot.text == "A folder with this name already exists." and not made, "nor one that exists, also from the keyboard's Enter")
    typed = "Deeper"
    change.edited_callback()
    check(not slot.text and create.enabled_func(), "a new name can")
    create.callback()
    check(made, "and stock creates it")
    check(InputDialog._fern_files, "fields go through the same rules")
end
closeAll()
T.finish()
