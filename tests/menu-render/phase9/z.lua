-- KOBO_RENDER_SCRIPT=phase9/z.lua. The file windows, choosers, File search, Folder shortcuts and arrangement
-- lists, opened by stock's own classes over invented files in the VM's /tmp.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local UIManager = require("ui/uimanager")
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local lfs = require("libs/libkoreader-lfs")
-- The VM has the Noto fonts only.
local fonts = require("ui/font").fontmap
for name, font in pairs(fonts) do if not font:find("Noto") then fonts[name] = fonts.cfont end end
local Theme = dofile("/patches/KoboTheme.lua")
local function folder(path) lfs.mkdir(path); return path end
local function file(path, size)
    local f = assert(io.open(path, "wb"))
    f:write(("x"):rep(size))
    f:close()
end
local home = folder("/tmp/books")
folder(home .. "/Field Notes"); folder(home .. "/Kelp Library"); folder(home .. "/Tide"); folder(home .. "/Empty")
folder(home .. "/Cuadernos de campo sobre las mareas, los faros y las aves de la costa norte")
for i = 1, 14 do folder(("%s/Shelf %02d"):format(home, i)) end
folder(home .. "/Field Notes/2025"); folder(home .. "/Field Notes/2025/Summer"); folder(home .. "/Field Notes/2025/Summer/Harbor")
for _, name in ipairs{ "Tide Tables.pdf", "Low Water.epub", "Lanterns.epub", "The Quiet Harbor and Other Letters from the Last Lighthouse on the Northern Coast.epub" } do
    file(home .. "/Field Notes/" .. name, 40000 + 7000 * #name)
end
G_reader_settings:saveSetting("home_dir", home)
G_reader_settings:saveSetting("lastdir", home)
-- Books known to the Cover browser, which is a plugin and not in the VM.
package.loaded.bookinfomanager = { getBookInfo = function(_, path, cover)
    if path:find("pdf") then return end
    local quiet = path:find("Quiet")
    return { title = quiet and "The Quiet Harbor and Other Letters from the Last Lighthouse on the Northern Coast" or path:match("([^/]+)%.%w+$"),
        authors = quiet and "Mara Quill\nTomás Ibarra" or "Mara Quill",
        cover_bb = cover and not path:find("Lanterns") and require("ui/renderimage"):renderImageFile("/cover.jpg", false, 200, 300) or nil }
end }
step("filemanager"); require("apps/filemanager/filemanager").instance = { folder_shortcuts = { hasFolderShortcut = function() end, getShortcutFullName = function(_, _, text) return text end } }
-- The fields keep the shared dialogs' frame, which loads first on the Kobo too.
for _, name in ipairs{ "2-fern-dialogs-quiet", "2-fern-dialogs-shared" } do
    local fine, why = pcall(dofile, "/patches/" .. name .. ".lua")
    if not fine then step("without " .. name .. ": " .. tostring(why)) end
end
local F = dofile("/patches/FernFileActions.lua").install()
local shown = {}
UIManager.show = function(_, widget) if widget then shown[#shown + 1] = widget end end
UIManager.close = function(_, widget)
    for i = #shown, 1, -1 do if shown[i] == widget then table.remove(shown, i) end end
end
UIManager.setDirty = function() end
UIManager.isSubwidgetShown = function() return false end
local function draw(name, widget)
    widget = widget or shown[#shown]
    screen.bb:fill(BB.COLOR_WHITE)
    widget:paintTo(screen.bb, 0, 0)
    if widget.isKeyboardVisible and widget:isKeyboardVisible() and widget.fullscreen then widget._input_widget.keyboard:paintTo(screen.bb, 0, 0) end
    local canvas = widget.items and widget or widget[1]
    for _, c in ipairs(canvas.controls or {}) do
        assert(c.x >= 0 and c.y >= 0 and c.x + c.w <= canvas.dimen.w and c.y + c.h <= canvas.dimen.h, name .. ": a target leaves the window: " .. c.id)
    end
    assert(not canvas.dimen or canvas.dimen.w <= W and canvas.dimen.h <= H, name .. " exceeds the screen")
    screen.bb:setInverse(0)
    emit(name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    shown = {}
end
local ConfirmBox, InfoMessage = require("ui/widget/confirmbox"), require("ui/widget/infomessage")
local CheckButton, PathChooser = require("ui/widget/checkbutton"), require("ui/widget/pathchooser")
local SortWidget = require("ui/widget/sortwidget")
local function noop() end
local function field()
    for i = #shown, 1, -1 do if shown[i].getInputText then return shown[i] end end
end
local function ask(text, ok_text, checks)
    local win = ConfirmBox:new{ text = text, ok_text = ok_text, ok_callback = noop }
    for _, check in ipairs(checks or {}) do
        win:addWidget(CheckButton:new{ text = check[1], checked = check[2], enabled = check[3], parent = win })
    end
    return win
end
-- A cover of one's own, from a folder with images.
folder(home .. "/Covers")
do
    local f = assert(io.open("/cover.jpg", "rb"))
    local image = f:read("*a")
    f:close()
    for _, name in ipairs{ "Low Water, first edition.jpg", "Low Water.jpg", "Lighthouse at dusk.jpg" } do
        local out = assert(io.open(home .. "/Covers/" .. name, "wb"))
        out:write(image)
        out:close()
    end
end
local function covers(name)
    require("apps/filemanager/filemanagerbookinfo"):setCustomCover(home .. "/Field Notes/Low Water.epub", {})
    local chooser = shown[#shown]
    chooser:changeToPath(home .. "/Covers")
    for _, item in ipairs(chooser.item_table) do if item.text == name then chooser:onMenuSelect(item) end end
end
-- Folder defaults as the plugin docsettingtweak opens it; the VM has no plugins.
local Tweak = { settings_file = "/tmp/directory_defaults.lua" }
local defaults = [[
-- Settings for new books, by folder.
return {
    ["/mnt/onboard/Field Notes"] = {
        ["copt_font_size"] = 24,
        ["copt_line_spacing"] = 110,
        ["copt_h_page_margins"] = { 20, 20 },
        ["font_face"] = "Noto Serif",
        ["hyphenation"] = true,
        ["highlight_drawer"] = "underscore",
    },
    ["/mnt/onboard/Kelp Library"] = {
        ["copt_font_size"] = 28,
        ["floating_punctuation"] = 1,
    },
}
]]
function Tweak:editDirectoryDefaults()
    local dialog
    dialog = require("ui/widget/inputdialog"):new{ title = "Directory Defaults: " .. self.settings_file, input = defaults,
        para_direction_rtl = false, fullscreen = true, condensed = true, allow_newline = true, cursor_at_end = false, add_nav_bar = true,
        reset_callback = function() return defaults end, save_callback = function() return false, "Defaults invalid: [string \"return {\"]:3: '}' expected near '='" end }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    dialog._input_widget.keyboard.visible = true
end
F.installFolderDefaults(Tweak)
local function editor(change)
    Tweak:editDirectoryDefaults()
    local dialog = field()
    if change then dialog._input_widget:addChars("-- 2025\n") end
    return dialog
end
local scenes = {
    { "cover-choose", function() covers() end },
    { "cover-ask", function() covers("Low Water.jpg") end },
    { "folder-defaults", function() return editor() end },
    { "folder-defaults-changed", function() local dialog = editor(true) dialog:toggleKeyboard() return dialog end },
    { "folder-defaults-save", function() F.ctx.folder_defaults = editor(true) F.ctx.folder_defaults:onCloseDialog() end },
    { "folder-defaults-invalid", function() return InfoMessage:new{ text = "Defaults invalid: directory_defaults.lua:3: '}' expected near '='" } end },
    { "choose-folder", function() return PathChooser:new{ path = home, select_file = false, show_files = false } end },
    { "choose-nested", function() return PathChooser:new{ path = home .. "/Field Notes/2025/Summer/Harbor", select_file = false, show_files = false } end },
    { "choose-file", function() return PathChooser:new{ path = home .. "/Field Notes", select_directory = false } end },
    { "choose-audio", function() return PathChooser:new{ path = home .. "/Empty", select_directory = false, fern_kind = "audio" } end },
    { "choose-file-ask", function()
        local chooser = PathChooser:new{ path = home .. "/Field Notes", select_directory = false }
        for _, item in ipairs(chooser.item_table) do if item.text == "Low Water.epub" then chooser:onMenuHold(item) end end
    end },
    { "choose-book", function() return F.chooseBook{ files = { home .. "/Field Notes/Low Water.epub", home .. "/Field Notes/Lanterns.epub",
        home .. "/Field Notes/The Quiet Harbor and Other Letters from the Last Lighthouse on the Northern Coast.epub" }, subtitle = "Recently opened", onChoose = noop } end },
    { "arrange", function()
        return SortWidget:new{ title = "Arrange footer items", item_table = { { text = "Battery" }, { text = "Current page" }, { text = "Pages left in chapter" }, { text = "Clock" } } }
    end },
    { "arrange-checks", function()
        local items = { { text = "Oxford Dictionary of English and of the Words of the Sea, with Notes on Usage and Origin" }, { text = "Diccionario de la lengua", off = true } }
        for i = 1, 14 do items[#items + 1] = { text = "Glossary " .. i } end
        for _, item in ipairs(items) do item.checked_func = function() return not item.off end end
        return SortWidget:new{ title = "Manage installed dictionaries", item_table = items }
    end },
    { "arrange-sort", function() SortWidget:new{ title = "Arrange", item_table = { { text = "A" }, { text = "B" } } }:onShowWidgetMenu() end },
    { "delete", function() return ask("Delete file permanently?\n\n" .. home .. "/Field Notes/Tide Tables.pdf\n", "Delete", { { "save book metadata to archive", true } }) end },
    { "delete-many", function() return ask("Delete selected files?\nIf you delete a file, it is permanently lost.\n", "Delete") end },
    { "exists", function() return ask("File already exists:\nTide Tables.pdf\nOverwrite file?", "Overwrite") end },
    { "move", function()
        F.ctx.moving = { files = { 1, 2, 3 }, folder = "Field Notes" }
        local win = ask("Move selected files?", "Move", { { "overwrite existing files", false } })
        return win
    end },
    { "failed-move", function() return InfoMessage:new{ text = "Failed to move:\n" .. home .. "/Tide Tables.pdf\nto:\n" .. home .. "/Field Notes" } end },
    { "gone", function() return InfoMessage:new{ text = "File '" .. home .. "/Tide Tables.xyz' does not exist." } end },
    { "open-file", function()
        F.ctx.opening = home .. "/Field Notes/Low Water.epub"
        return ask("Open this file?\n\nLow Water.epub", "Open")
    end },
    { "open-random", function()
        F.ctx.random = home .. "/The Quiet Harbor.epub"
        return require("ui/widget/multiconfirmbox"):new{ text = "Do you want to open x?", choice1_text = "Open", choice2_text = "Another", choice1_callback = noop, choice2_callback = noop }
    end },
    { "reset", function() return ask("Reset this document?\n\n" .. home .. "/Field Notes/Low Water.epub\n\nInformation will be permanently lost.", "Reset",
        { { "document settings, progress, bookmarks, highlights, notes", true }, { "custom cover image", false, false }, { "custom book metadata", false, false } }) end },
    { "status", function()
        F.ctx.status = { files = { 1, 2, 3, 4 }, status = "Finished" }
        return ask("Set selected documents status?", "Set")
    end },
    { "home", function() return ask("Set '" .. home .. "/Kelp Library' as HOME folder?", "Set") end },
    { "archived", function() return ask("Book moved.\nDo you want to open it from the archive folder?", "Open") end },
    { "folders-above", function()
        local Manager = require("apps/filemanager/filemanager")
        Manager.onShowFolderMenu(setmetatable({ file_chooser = { path = home .. "/Field Notes/2025" } }, { __index = Manager }))
    end },
    { "no-results", function()
        require("apps/filemanager/filemanagerfilesearcher").search_string = "kelp"
        return ask("No results for 'kelp'.", "File search")
    end },
    { "results", function()
        local Searcher = require("apps/filemanager/filemanagerfilesearcher")
        Searcher.search_string, Searcher.search_results = "Tide", {}
        for i, name in ipairs{ "Tide", "Field Notes/Tide Tables.pdf", "Field Notes/The Quiet Harbor and Other Letters from the Last Lighthouse on the Northern Coast.epub" } do
            Searcher.search_results[i] = { text = name, path = home .. "/" .. name, is_file = i > 1 }
        end
        Searcher.onShowSearchResults(setmetatable({ ui = {} }, { __index = Searcher }))
    end },
    { "shortcuts", function()
        local Shortcuts = require("apps/filemanager/filemanagershortcuts")
        local manager = setmetatable({ ui = {}, folder_shortcuts = { [home .. "/Field Notes"] = { text = "Field Notes", time = 1 },
            [home .. "/Kelp Library"] = { text = "Papers to read", time = 2 }, [home] = { providers = { home_dir = true }, time = 3 } }, settings = {} }, { __index = Shortcuts })
        manager:onShowFolderShortcutsDialog()
    end },
    { "shortcuts-none", function()
        local Shortcuts = require("apps/filemanager/filemanagershortcuts")
        setmetatable({ ui = {}, folder_shortcuts = {}, settings = {} }, { __index = Shortcuts }):onShowFolderShortcutsDialog()
    end },
    { "open-with", function()
        local engine = { provider = "crengine" }
        require("apps/filemanager/filemanager").showOpenWithDialog({ ui = {} }, home .. "/Field Notes/Low Water.epub")
        return engine and nil
    end },
    { "open-with-defaults", function()
        F.ctx.defaults = true
        return InfoMessage:new{ text = "epub: CREngine\npdf: MuPDF\ntxt: CREngine" }
    end },
    { "convert", function()
        require("apps/filemanager/filemanagerconverter"):showConvertButtons(home .. "/Field Notes/notes.md", {}, noop)
    end },
    { "shortcut-held", function()
        local Shortcuts = require("apps/filemanager/filemanagershortcuts")
        local manager = setmetatable({ ui = {}, folder_shortcuts = {}, settings = {} }, { __index = Shortcuts })
        Shortcuts.onMenuHold({ _manager = manager, ui = {} }, { name = "Papers to read", text = "Papers to read", folder = home .. "/Kelp Library", callback = noop })
    end },
    { "shortcut-options", function()
        local Shortcuts = require("apps/filemanager/filemanagershortcuts")
        setmetatable({ ui = {}, folder_shortcuts = {}, settings = {} }, { __index = Shortcuts }):showMenu()
    end },
    { "folder-setting", function()
        require("apps/filemanager/filemanagerutil").showChooseDialog("Current export folder:", noop, home .. "/Kelp Library", home)
    end },
    { "script", function() return InfoMessage:new{ text = "Running Shell script sync-notes.sh…" } end },
    { "notebook", function()
        local Info = require("apps/filemanager/filemanagerbookinfo")
        Info.showNotebookFileDialog({ ui = {} }, home .. "/Field Notes/Low Water.epub.txt", home .. "/Field Notes/Low Water.epub")
    end },
    { "archive", function()
        local BookList = require("ui/widget/booklist")
        local Viewer = { openFile = function(_, path)
            local menu = BookList:new{ title = path, item_table = { { text = "../", path = "" , mandatory = nil }, { text = "maps/", path = "maps/", mandatory = "2 \u{F114} 5 \u{F016}" },
                { text = "readme.txt", path = "readme.txt", is_file = true, mandatory = "2 kB" } } }
            UIManager:show(menu)
        end, showMenu = noop, showFileDialog = noop, extractAllDialog = noop }
        F.installArchive(Viewer)
        Viewer:openFile(home .. "/charts.zip")
    end },
    { "field-search", function()
        G_reader_settings:saveSetting("home_dir", home)
        local Searcher = require("apps/filemanager/filemanagerfilesearcher")
        Searcher.search_string = "Tide"
        Searcher.onShowFileSearch(setmetatable({ ui = { file_chooser = { path = home }, coverbrowser = {} } }, { __index = Searcher }))
        return field()
    end },
    { "field-folder", function()
        local Manager = require("apps/filemanager/filemanager")
        Manager.createFolder(setmetatable({ file_chooser = { path = home } }, { __index = Manager }))
        return field()
    end },
    { "field-folder-taken", function()
        local Manager = require("apps/filemanager/filemanager")
        Manager.createFolder(setmetatable({ file_chooser = { path = home } }, { __index = Manager }))
        local dialog = field()
        dialog:setInputText("Kelp Library", true)
        dialog._input_widget.edit_callback(true)
        return dialog
    end },
    { "field-password", function()
        return require("ui/widget/inputdialog"):new{ title = "Password is incorrect, try again?", text_type = "password",
            buttons = { { { text = "Cancel", id = "close", callback = noop }, { text = "OK", is_enter_default = true, callback = noop } } } }
    end },
    { "spanish", function()
        return F.confirm({ ok_callback = noop, cancel_callback = noop }, { title = "¿Eliminar definitivamente los archivos seleccionados de esta carpeta?",
            blocks = { { text = "Cuadernos de campo sobre las mareas, los faros y las aves de la costa norte.epub" },
                { text = "No se pueden recuperar.", size = 34, fg = "muted" } }, ok = "Eliminar definitivamente" })
    end },
}
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        for _, scene in ipairs(scenes) do
            F.ctx = {}
            shown = {}
            step(prefix .. scene[1])
            draw(prefix .. scene[1], scene[2]())
            collectgarbage()
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
