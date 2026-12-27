-- run-host:
-- covers: assets/home-backgrounds/catalog.lua icons/lucide-fine/*.svg patches/2-clean-library-grid.lua
-- covers: patches/2-fern-library-browser.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/FernScrollBar.lua patches/KoboBatteryIcon.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua
-- covers: patches/kobo-menu-icons/ink/book.svg patches/kobo-menu-icons/ink/copy.svg
-- covers: patches/kobo-menu-icons/ink/folder.svg patches/kobo-menu-icons/ink/list-checks.svg
-- covers: patches/kobo-menu-icons/ink/trash.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/folder-off.svg patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: patches/*.lua
-- tier: everyday
-- A folder shortcut, added and removed on the sheet of a folder and on Folder actions. Adding one asks for its name,
-- and the sheet closes for that field, which would otherwise open under it. Removing one keeps the sheet, whose row
-- then adds it again. The field is a stand-in, answered through its own buttons; it is not modal, as stock's.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local typed, field -- what the next text field gives back, and the field itself
T.module("ui/widget/inputdialog", T.use("widgets").class{ getInputText = function() return typed end,
    onShowKeyboard = function() end, init = function(self) field = self end })
local B = T.use("browser")
local S, shortcuts = B.S, B.manager().folder_shortcuts
local function press(text) -- a button of the text field
    for _, button in ipairs(field.buttons[1]) do if button.text == text then button.callback(); k.ui.tick(); return end end
    error("no button " .. text)
end
local ADD, REMOVE = "Add to folder shortcuts", "Remove from folder shortcuts"
B.open("/library/Sea")
local updates -- how often the list, or the title of the folder on screen, was brought up to date
local function counted(object, name)
    local method = object[name]
    object[name] = function(...) updates = updates + 1; return method(...) end
    return function() object[name] = method end
end
for _, case in ipairs({ { "the sheet of a folder", "/library/Sea/Deep", "trash", function() return B.hold("Deep") end, B.chooser(), "refreshPath" },
        { "Folder actions", "/library/Sea", "folder", function() S.Sheets.showPlus(B.manager()); return S.top() end, B.manager(), "updateTitleBarPath" } }) do
    local where, folder, icon, open, object, update = unpack(case)
    local function ask()
        local sheet = open()
        check(S.has(ADD) and not S.has(REMOVE), where .. " offers to add a shortcut")
        field = nil
        S.tap(ADD)
        check(field and field.title == "Shortcut name", where .. ": it asks for a name")
        check(S.top() == field and not k.ui.manager:isWidgetShown(sheet), where .. ": the field is on top, and the sheet closes for it")
    end
    local function alone() return #k.ui.windows() == 1 and S.top() == B.manager() end
    ask()
    press("Cancel")
    check(not shortcuts:hasFolderShortcut(folder) and alone(), where .. ": Cancel adds nothing and leaves no window")
    ask()
    typed, updates = "Deep waters", 0
    local restore = counted(object, update)
    press("Save")
    restore()
    check(shortcuts:hasFolderShortcut(folder) and shortcuts.folder_shortcuts[folder].text == typed, where .. ": Save adds it under that name")
    eq(updates, 1, where .. ": what shows the folder is brought up to date once")
    check(alone(), where .. ": and no window is left")
    local sheet = open()
    check(S.has(REMOVE) and not S.has(ADD), where .. " now removes the shortcut")
    eq(S.row(REMOVE).icon, icon, where .. ": with its glyph")
    S.tap(REMOVE)
    k.ui.tick()
    check(not shortcuts:hasFolderShortcut(folder) and S.top() == sheet and S.has(ADD), where .. ": a tap removes it at once, and the row adds it again")
    S.close()
end
T.finish()
