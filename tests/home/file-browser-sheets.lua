-- run-host:
-- covers: assets/home-backgrounds/catalog.lua icons/lucide-fine/*.svg patches/2-clean-library-grid.lua
-- covers: patches/2-fern-library-browser.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/FernScrollBar.lua patches/KoboBatteryIcon.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/book-check.svg
-- covers: patches/kobo-menu-icons/ink/book.svg patches/kobo-menu-icons/ink/copy.svg
-- covers: patches/kobo-menu-icons/ink/ellipsis.svg patches/kobo-menu-icons/ink/folder.svg
-- covers: patches/kobo-menu-icons/ink/grid.svg patches/kobo-menu-icons/ink/info.svg
-- covers: patches/kobo-menu-icons/ink/list-checks.svg patches/kobo-menu-icons/ink/plus.svg
-- covers: patches/kobo-menu-icons/ink/refresh.svg patches/kobo-menu-icons/ink/trash.svg
-- covers: patches/kobo-menu-icons/ink/x.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/kobo-menu-icons/muted/book-off.svg patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: patches/*.lua
-- tier: everyday
-- Holding a book or a folder in the file browser: stock's own buttons as a sheet, each as many taps away as in
-- stock. The reading status changes on the sheet, which stays; names are asked for with a draft kept.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local W, BB = T.use("widgets"), require("ffi/blitbuffer")
local field -- the text field opened last
T.module("ui/widget/inputdialog", W.class{ onShowKeyboard = function() end,
    init = function(self) field = self end })
local B = T.use("browser")
local home, S = B.H.home, B.S
local function press(text) -- a button of the text field
    for _, button in ipairs(field.buttons[1]) do if button.text == text then button.callback(); k.ui.tick(); return end end
    error("no button " .. text)
end
-- Books' settings, in memory.
local DocSettings, books, saved = require("docsettings"), {}, {}
function DocSettings:open(file)
    books[file] = books[file] or setmetatable({ data = { doc_path = file } }, { __index = DocSettings })
    return books[file]
end
function DocSettings:hasSidecarFile(file) return books[file] ~= nil end
function DocSettings:flush() saved[#saved + 1] = self.data.doc_path .. " " .. self.data.summary.status end
local BookList = require("ui/widget/booklist")
local function status(sheet) -- "Reading ON | On hold | Finished", and the controls by name
    local text, controls = {}, {}
    local function walk(widget)
        if type(widget) ~= "table" then return end
        if widget.id == "Reading" or widget.id == "On hold" or widget.id == "Finished" then
            text[#text + 1] = widget.id .. (widget[1][1][1].fgcolor == BB.COLOR_WHITE and " ON" or "")
            controls[widget.id] = widget
        end
        for _, child in ipairs(widget) do walk(child) end
    end
    walk(sheet)
    return table.concat(text, " | "), controls
end
local reloads = 0
local FileChooser = require("ui/widget/filechooser")
local refreshPath = FileChooser.refreshPath
function FileChooser:refreshPath(...) reloads = reloads + 1; return refreshPath(self, ...) end
B.open("/library/Sea")

do -- A book.
    DocSettings:open("/library/Sea/book01.epub"):saveSetting("summary", { status = "reading" })
    BookList.setBookInfoCacheProperty("/library/Sea/book01.epub", "status", "reading")
    local sheet = B.hold("book01")
    check(sheet.kobo_sheet and sheet.title == "book01" and sheet.header_icon == "book", "a hold opens a sheet with the name of the book")
    eq(B.chooser().file_dialog, sheet, "in the place of stock's dialog")
    eq(S.labels(), "Rename… | Cut | Copy | Book information | Book description | Add to collection | Select books | More actions | Delete local book…",
        "the actions of stock's dialog, with the names Home gives them")
    for label, icon in pairs({ Copy = "copy", Cut = "folder", ["Book description"] = "book", ["Book information"] = "info", ["Delete local book…"] = "trash" }) do
        eq(S.row(label).icon, icon, label .. " has its glyph")
    end
    local text, controls = status(sheet)
    eq(text, "Reading ON | On hold | Finished", "the status is one row of three, the current one filled")
    local targets = 0
    for _, line in ipairs(sheet.layout) do for _, control in ipairs(line) do if controls[control.id] == control then targets = targets + 1 end end end
    eq(targets, 2, "two of them can be chosen")
    controls.Reading:onActivate()
    k.ui.tick()
    check(#saved == 0 and S.top() == sheet, "a tap on the current one does nothing")
    local before, last, ruled = reloads, 0, nil
    local strong = sheet:rule(10, sheet.colors.head_rule).background
    for i, part in ipairs(sheet.body) do
        last = i
        if part.background and part.background == strong and not part[1] then ruled = i end
    end
    check(ruled and ruled == last - 1 and sheet.body[ruled - 1][1], "one stronger line is above Delete, the last row")
    controls["On hold"]:onActivate()
    k.ui.tick()
    eq(saved[1], "/library/Sea/book01.epub abandoned", "another status is saved at once")
    check(S.top() == sheet and status(sheet) == "Reading | On hold ON | Finished", "the sheet stays, with that one filled")
    eq(reloads, before, "the list waits")
    S.close()
    home.paint()
    check(reloads > before and not B.chooser().file_dialog, "until the sheet closes")
    B.hold("book01")
    S.tap("More actions")
    eq(S.labels(), "Open with… | Book cover | Reset document settings… | Ignore cover | Ignore metadata | Refresh cached book information", "the rarer actions are one tap further")
    S.back()
    check(S.has("Rename…") and not S.has("Paste"), "Back returns; Paste shows only when there is something to paste")
    S.close()
end

do -- A folder.
    B.manager().clipboard = "/library/Sea/book01.epub"
    local sheet = B.hold("Deep")
    check(sheet.title == "Deep" and sheet.header_icon == "folder", "a folder has its own sheet")
    eq(S.labels(), "Rename… | Cut | Copy | Paste | Select books | Set as Home folder | Add to folder shortcuts | Delete…", "with all its actions on one page")
    S.close()
    B.manager().clipboard = nil
end

do -- Names keep a draft for each file and folder; the question before a delete is stock's.
    local keys, create = {}, B.manager().createFolder
    package.loaded.fern_dialogs_quiet = { withDraftKey = function(key, fn, ...) keys[#keys + 1] = key; return fn(...) end }
    B.hold("book01")
    S.tap("Rename…")
    check(field.title == "Rename" and field.input == "book01.epub" and keys[1] == "rename\0/library/Sea/book01.epub", "Rename keeps a draft for that file")
    press("Cancel")
    pcall(create, B.manager())
    eq(keys[2], "new-folder\0/library/Sea", "New folder keeps one for the folder it is in")
    package.loaded.fern_dialogs_quiet = nil
    k.ui.manager:close(field)
    local question
    local ConfirmBox = require("ui/widget/confirmbox")
    ConfirmBox.new = function(_, spec) question = spec; return setmetatable(spec, { __index = W.class{} }) end
    B.manager():showDeleteFileDialog("/library/Sea/book01.epub")
    eq(question.text, "Delete file permanently?\n\n/library/Sea/book01.epub\n", "the full path, so that two books with one name are told apart")
end
T.finish()
