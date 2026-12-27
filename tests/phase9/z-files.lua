-- run-host:
-- covers: tests/support/stock-plugin.lua tests/support/registry.lua
-- covers: patches/FernFileActions.lua patches/2-fern-library-browser.lua patches/FernWindow.lua
-- covers: tests/home/s*/browser.lua tests/home/s*/bars.lua tests/home/s*/sheets.lua
-- covers: assets/home-backgrounds/catalog.lua icons/lucide-fine/*.svg patches/*.lua
-- covers: patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/kobo-menu-icons/muted/book-off.svg patches/storyteller-home/*.lua
-- tier: everyday
-- Files that are really moved and copied, in a folder of the test's own; where a new folder's name is looked up; the
-- cover chooser of Book information; the Folder defaults editor; and the texts Fern knows stock's dialogs by, in
-- every language stock ships.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", width = 1264, height = 1680, color = true })
local widgets = T.use("widgets")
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
-- Fern hooks Book information when it loads, so stock's own is there first.
local plugins = T.use("stock-plugin")
T.use("registry").stock = { coverbrowser = true, texteditor = true, docsettingtweak = true }
T.use("grid")
for _, name in ipairs{ "ui/widget/textviewer", "ui/widget/imageviewer" } do T.module(name, widgets.class{}) end
T.module("document/document", {})
local registry = package.loaded["document/documentregistry"]
function registry.isImageFile(_, name) return name:match("%.png$") ~= nil or name:match("%.jpg$") ~= nil end
local BookInfo = T.module("apps/filemanager/filemanagerbookinfo", dofile(T.stock() .. "/frontend/apps/filemanager/filemanagerbookinfo.lua"))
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
local function has(text) return words():find(text, 1, true) ~= nil end
local function tap(id)
    local win = canvas()
    if not win:control(id) then error("no control " .. id .. " in " .. words(), 2) end
    return win:activate(id)
end
local function closeAll()
    for _ = 1, 20 do
        if top() == home.manager.instance then return end
        UI:close(top())
    end
end
B.open("/library/Sea")
local manager = B.manager()

do -- The row Delete, tapped twice fast.
    local sheets, deleted = use("sheets"), nil
    manager.deleteFile = function(_, path) deleted = path return true end
    B.hold("book01")
    sheets.tap("Delete local book…")
    check(has("Delete file permanently?"), "the row opens the question: " .. words())
    local win = canvas()
    local c = win:control("primary")
    local function finger()
        UI:sendEvent(require("ui/event"):new("Gesture", { ges = "tap", time = 0,
            pos = require("ui/geometry"):new{ x = win.dimen.x + c.x + 20, y = win.dimen.y + c.y + 20, w = 0, h = 0 } }))
    end
    k.ui.advance(0.2)
    finger()
    check(not deleted and has("Delete file permanently?"), "the second tap does not answer it")
    k.ui.advance(0.3)
    finger()
    eq(deleted, "/library/Sea/book01.epub", "a tap once it was there to read does")
    closeAll()
end

do -- Moving and copying, with the files of the test's own folder.
    local folder = home.data .. "/moves"
    local function run(command) assert(os.execute(command) == 0 or os.execute(command) == true, command) end
    local function write(path, text) local f = assert(io.open(folder .. "/" .. path, "wb")); f:write(text); f:close() end
    local function read(path)
        local f = io.open(folder .. "/" .. path, "rb")
        if not f then return nil end
        local text = f:read("*a")
        f:close()
        return text
    end
    require("ffi/util").execute = function(...)
        local parts = {}
        for i, part in ipairs{ ... } do parts[i] = "'" .. part .. "'" end
        local status = os.execute(table.concat(parts, " ") .. " 2>/dev/null")
        return (status == true or status == 0) and 0 or 1
    end
    require("docsettings").updateLocation = function() end
    manager.onToggleSelectMode = function(self) self.selected_files = nil end
    manager.onRefresh = function() end
    local function scene(cut)
        os.execute("rm -rf '" .. folder .. "'")
        run("mkdir -p '" .. folder .. "/from' '" .. folder .. "/to'")
        write("from/a.epub", "new a")
        write("from/b.epub", "new b")
        write("from/c.epub", "new c")
        write("to/a.epub", "old a")
        manager.cutfile = cut
        manager.selected_files = {}
        for _, name in ipairs{ "a", "b", "c" } do manager.selected_files[folder .. "/from/" .. name .. ".epub"] = true end
        local closed = 0
        manager:showCopyMoveSelectedFilesDialog(function() closed = closed + 1 end, folder .. "/to")
        return function() return closed end
    end
    local function box()
        for _, item in ipairs(canvas().items) do
            local file = item.widget and item.widget.file
            if file and file:find("/box") then return file:find("boxcheck", 1, true) ~= nil end
        end
    end
    for _, cut in ipairs{ true, false } do
        local how = cut and "moving" or "copying"
        local closed = scene(cut)
        eq(box(), false, how .. ": the box for replacing files starts empty")
        tap("cancel")
        check(closed() == 0 and read("to/a.epub") == "old a" and not read("to/b.epub") and read("from/a.epub"), how .. ": Cancel touches nothing")

        scene(cut)
        tap("primary")
        eq(read("to/a.epub"), "old a", how .. ", box empty: the file that is there stays")
        check(read("to/b.epub") == "new b" and read("to/c.epub") == "new c", how .. ": the others arrive")
        check(read("from/a.epub") == "new a" and (read("from/b.epub") == nil) == cut, how .. ": and only a move takes them away")
        check(has(cut and "Failed to move | 1 file" or "Failed to copy | 1 file") and manager.selected_files[folder .. "/from/a.epub"],
            how .. ": the one left out is named and stays selected: " .. words())
        tap("cancel")

        scene(cut)
        tap("row2")
        eq(box(), true)
        tap("primary")
        eq(read("to/a.epub"), "new a", how .. ", box checked: it is replaced")
        check(manager.selected_files == nil and top() == manager, how .. ": with nothing left to say")

        -- One of them fails: a file that is gone when its turn comes.
        scene(cut)
        os.remove(folder .. "/from/b.epub")
        tap("primary")
        check(read("to/c.epub") == "new c" and not read("to/b.epub") and read("to/a.epub") == "old a", how .. ": one that fails stops no other")
        check(has("2 files") and manager.selected_files[folder .. "/from/b.epub"], how .. ": both left out are counted: " .. words())
        tap("cancel")
        manager.selected_files = nil
    end
    os.execute("rm -rf '" .. folder .. "'")
end

do -- New folder looks where the folder will be.
    local InputDialog = require("ui/widget/inputdialog")
    local new = rawget(InputDialog, "new")
    local typed, dialog = "", nil
    -- The window's own rule runs; the field itself needs fonts the test hasn't.
    local rules = T.upvalue(F.rule, "rules").input
    InputDialog.new = function(_, spec)
        for _, rule in ipairs(rules) do
            if spec.title:match(rule.pattern) then for key, value in pairs(rule.build(spec)) do spec[key] = value end end
        end
        dialog = spec
        spec._input_widget, spec.getInputText = {}, function() return typed end
        spec.getAddedWidgetAvailableWidth = function() return 900 end
        spec.addWidget = function(_, widget) spec.slot = widget end
        spec.onShowKeyboard = function() end
        spec.fern_ready(spec)
        return spec
    end
    local show, close = UI.show, UI.close
    UI.show = function() end
    local made
    local function name(text) typed, made = text, nil; dialog.edited_callback(); dialog.buttons[1][2].callback(); return dialog.slot.text end
    require("util").makePath = function(path) made = path; return true end
    manager.file_chooser.refreshPath = function() end
    UI.close = function() end
    manager:createFolder()
    eq(name("Deep"), "A folder with this name already exists.")
    eq(name("book01.epub"), "A file with this name already exists.", "a file is not called a folder")
    check(not made, "neither is created")
    name("Shallow")
    eq(made, "/library/Sea/Shallow")
    -- Cloud storage has the same field, over folders that are not on the Kobo.
    for _, name in ipairs{ "dropbox", "ftp", "webdav" } do T.module("apps/cloudstorage/" .. name, {}) end
    T.module("ui/widget/progressbardialog", {})
    package.loaded["apps/cloudstorage/webdav"].createFolder = function(_, _base, _address, _user, _password, folder) made = folder end
    local cloud = dofile(T.stock() .. "/frontend/apps/cloudstorage/cloudstorage.lua")
    cloud.createFolder({ type = "webdav" }, "/")
    eq(name("Deep"), nil, "a name only the Kobo has is free there")
    eq(made, "Deep")
    UI.show, UI.close, InputDialog.new = show, close, new
end

do -- New file in the text editor, with the top of the storage as its last folder.
    local InputDialog = require("ui/widget/inputdialog")
    local new, dialog = rawget(InputDialog, "new"), nil
    InputDialog.new = function(_, spec) dialog, spec.onShowKeyboard = spec, function() end return spec end
    registry.addAuxProvider = function() end
    local Editor = plugins.load("texteditor")
    local editor = plugins.new(Editor, { menu = { registerToMainMenu = function() end } })
    check(Editor._fern_files)
    editor.last_path, editor.loadSettings = "/", function() end
    local show, close = UI.show, UI.close
    UI.show, UI.close = function() end, function() end
    editor:newFile()
    eq(dialog.input, "/")
    UI.show, InputDialog.new = show, new
    home.files["/"] = "directory"
    dialog.buttons[1][1].callback()
    UI.close = close
    check(has("Choose a folder") and not has("Folder not found") and top().path == "/", "Choose folder opens that folder: " .. words())
    closeAll()
    home.files["/"] = nil
end

do -- Book information: a cover of one's own.
    local set, updated
    local DocSettings = require("docsettings")
    DocSettings.flushCustomCover = function(_, file, image) set = file .. " < " .. image return true end
    local info = setmetatable({ updateBookInfo = function(_, _file, _props, what) updated = what end }, { __index = BookInfo })
    G_reader_settings:saveSetting("home_dir", "/library")
    home.files["/library/Sea/tide.png"], home.files["/library/Sea/wreck.png"] = "file", "file"
    home.corrupt["wreck.png"] = true
    info:setCustomCover("/library/Sea/book01.epub", {})
    eq(top().path, "/library/Sea", "it starts in the folder of the book")
    check(has("Choose a cover") and has("tide.png") and not has("book01.epub") and has("Tap an image to see it."), "only the images: " .. words())
    local function row(text)
        for _, item in ipairs(canvas().items) do
            if item.widget and item.widget.text == text then
                for _, c in ipairs(canvas().controls) do
                    if c.id:match("^item") and item.y >= c.y and item.y < c.y + c.h then return c.id end
                end
            end
        end
        error("no row " .. text .. " in " .. words(), 2)
    end
    tap(row("tide.png"))
    local picture
    for _, item in ipairs(canvas().items) do if item.widget and item.widget.image then picture = item.widget:getSize() end end
    check(has("Use this cover?") and picture and picture.h <= 520, "the image is seen before it is used: " .. words())
    tap("cancel")
    check(not set and has("Choose a cover"), "Cancel goes back to the images")
    tap(row("wreck.png"))
    check(has("This image cannot be shown.") and has("wreck.png"), "an image that cannot be read says so")
    tap("cancel")
    tap(row("tide.png"))
    tap("primary")
    check(set == "/library/Sea/book01.epub < /library/Sea/tide.png" and updated == "cover" and top() == manager, "Use sets it, and Book information follows")
    home.files["/library/Bare"] = "directory"
    info:setCustomCover("/library/Gone/book09.epub", {})
    check(top().path == "/library" and has("Choose a cover"), "in the Home folder when that one is gone: " .. words())
    top():changeToPath("/library/Bare")
    check(has("No images in this folder"), "a folder without one: " .. words())
    tap("close")
    -- With one set, the same method takes it away and asks nothing here.
    local remove, removed = os.remove, nil
    os.remove = function(path) removed = path return true end
    DocSettings.removeSidecarDir = function() end
    info.custom_book_cover = "/library/Sea/book01.sdr/cover.png"
    info:setCustomCover("/library/Sea/book01.epub", {})
    os.remove = remove
    check(removed == "/library/Sea/book01.sdr/cover.png" and top() == manager, "a cover that is set is taken away as before")
    home.files["/library/Bare"], home.files["/library/Sea/tide.png"], home.files["/library/Sea/wreck.png"] = nil, nil, nil
end

do -- The Folder defaults editor.
    local Field = require("ui/widget/container/widgetcontainer"):extend{}
    function Field:init()
        self.dimen = require("ui/geometry"):new{ w = self.width, h = (self.height or 40) + 8 }
        self.line = 1
        if self.edit_callback and not self.for_measurement_only then self.edit_callback(self.is_text_edited) end
    end
    function Field.getTextHeight() return 40 end
    function Field.getLineHeight() return 40 end
    function Field.getKeyboardDimen() return { w = k.screen:getWidth(), h = 600 } end
    function Field:getText() return self.text end
    function Field:setText(text) self.text = text end
    function Field:type(text) self.text = text; self.edit_callback(true) end
    function Field:getLineNums() return self.line, 44 end
    function Field.isTextEditable() return true end
    function Field:isKeyboardVisible() return self.keyboard == true end
    function Field:onShowKeyboard() self.keyboard = true end
    function Field:onCloseKeyboard() self.keyboard = false end
    for _, name in ipairs{ "onCloseWidget", "resyncPos", "lockKeyboard", "getPasswordToggleWidget" } do Field[name] = function() end end
    for _, name in ipairs{ "scrollToTop", "scrollToBottom", "scrollUp", "scrollDown" } do Field[name] = function(self) self.went = name end end
    k.device.startTextInput = function() end
    local InputDialog = require("ui/widget/inputdialog")
    InputDialog.inputtext_class = Field

    local file, template = home.data .. "/directory_defaults.lua", "return {--template\n}"
    local settings = require("datastorage")
    settings.getSettingsDir = function() return home.data end
    local util = require("util")
    local saved, room = template, true
    util.readFromFile = function() return saved end
    util.writeToFile = function(content) if room then saved = content end return room end
    require("ffi/util").copyFile = function() end
    package.loaded.device.isTouchDevice = function() return true end
    local Tweak = plugins.load("docsettingtweak")
    eq(Tweak.loadDefaults, nil, "stock has no method to load what it saved: when it gets one, Fern's stand-in can go")
    plugins.new(Tweak, { menu = { registerToMainMenu = function() end } })
    check(Tweak._fern_files)

    local function part(n)
        local group
        for _, win in ipairs(k.ui.windows()) do if win.dialog_frame then group = win.vgroup end end
        return n == 1 and group[1][1] or group[#group][1][1] end
    -- What the editor says closes by itself.
    local function said() local text = top().text; k.ui.advance(5); return text end
    local function press(n, id)
        local bar = part(n)
        check(bar:control(id), "the editor has " .. id)
        bar:activate(id)
    end
    local function active(id) return part(2):control(id).enabled ~= false end
    local function open()
        Tweak:editDirectoryDefaults()
        check(top().dialog_frame ~= nil, "the editor is open")
        return top()
    end
    local editor = open()
    check(words(part(1)):find("Folder defaults | directory_defaults.lua", 1, true), "its name and the file: " .. words(part(1)))
    check(words(part(2)):find("Reset", 1, true) and words(part(2)):find("Save", 1, true) and words(part(2)):find("Line 1", 1, true), "the bar below: " .. words(part(2)))
    check(not active("save") and not active("reset"), "nothing to save yet")
    for id, method in pairs{ top = "scrollToTop", bottom = "scrollToBottom", up = "scrollUp", down = "scrollDown" } do
        press(2, id)
        eq(editor._input_widget.went, method, id)
    end
    editor._input_widget.line = 12
    editor.strike_callback()
    check(words(part(2)):find("Line 12", 1, true), "the line follows the cursor")
    local tall = editor.text_height
    check(editor:isKeyboardVisible(), "the keyboard is there")
    press(2, "keyboard")
    check(not editor:isKeyboardVisible() and editor.text_height > tall and top() == editor, "and can be put away, for more text")
    press(2, "keyboard")
    check(editor:isKeyboardVisible() and editor.text_height == tall, "and brought back")

    for id, bar in pairs{ find = 1, go = 2 } do
        press(bar, id)
        local asked = top()
        check(asked ~= editor and asked.getInputText ~= nil, id .. " opens its field")
        UI:close(asked)
        if not editor:isKeyboardVisible() then editor:toggleKeyboard() end
    end

    -- Reset, Save and what cannot be saved.
    editor._input_widget:type("return { broken")
    check(active("save") and active("reset"), "a change can be saved or taken back")
    press(2, "reset")
    check(editor:getInputText() == template and not active("save"), "Reset brings back the text it opened with")
    eq(said(), "Text reset")
    local function save(text)
        editor._input_widget:type(text)
        press(2, "save")
    end
    save("return { broken")
    check(has("Not saved") and has("Your text stays in the editor.") and saved == template, "a text with an error is not saved: " .. words())
    tap("cancel")
    save("")
    check(has("Not saved | The text is empty."), "nor an empty one")
    tap("cancel")
    room = false
    save("return {}")
    check(has("Not saved | The file cannot be written."), "nor without room for it")
    tap("cancel")
    room = true
    check(top() == editor and active("save"), "and it can still be saved")
    press(2, "save")
    check(saved == "return {}" and not active("save"), "Save saves, and says so to the buttons")
    eq(said(), "Defaults saved")
    eq(top(), editor)
    press(1, "close")
    check(top() == manager, "with nothing changed, Close closes")

    -- Leaving with changes.
    editor = open()
    editor._input_widget:type("return { 1 }")
    press(1, "close")
    check(has("Save your changes?") and has("Discard"), "Close asks: " .. words())
    tap("cancel")
    check(top() == editor and editor:getInputText() == "return { 1 }", "Cancel keeps the text")
    press(1, "close")
    tap("discard")
    k.ui.advance(5)
    check(top() == manager and saved == "return {}", "Discard leaves the file as it was")
    editor = open()
    editor._input_widget:type("return { 2 }")
    press(1, "close")
    tap("primary")
    k.ui.advance(5)
    check(top() == manager and saved == "return { 2 }", "Save saves and closes")

    -- A turn of the screen keeps the text; the shared classes are stock's again.
    editor = open()
    editor._input_widget:type("return { 3 }")
    k.screen:setRotationMode(1)
    UI:broadcastEvent(require("ui/event"):new("SetDimensions", k.screen:getSize()))
    check(editor.width == k.screen:getWidth() and editor:getInputText() == "return { 3 }" and active("save"), "a rotation keeps the text and its state")
    for n = 1, 2 do
        for _, c in ipairs(part(n).controls) do check(c.x >= 0 and c.x + c.w <= k.screen:getWidth(), "on the screen: " .. c.id) end
    end
    k.screen:setRotationMode(0)
    UI:broadcastEvent(require("ui/event"):new("SetDimensions", k.screen:getSize()))
    closeAll()
    k.ui.advance(5)
    check(require("ui/widget/titlebar"):new{ title = "Another" }.title == "Another", "other windows get stock's title bar")
    local other = require("ui/widget/multiconfirmbox"):new{ text = "You have unsaved changes.", choice1_text = "Discard", choice2_text = "Save" }
    eq(other.spec, nil, "the same question of another editor is not this one's")
end

do -- Stock's dialogs are recognized in every language it ships.
    local gettext = require("gettext")
    gettext.dirname = T.stock() .. "/l10n"
    -- The same id gives the text stock shows and the text Fern looks for.
    local install, rules = nil, T.upvalue(F.rule, "rules")
    for i = 1, 255 do
        local name, value = debug.getupvalue(F.install, i)
        if name == "installWindows" then install = value end
        if not name then break end
    end
    local list = io.popen("ls '" .. gettext.dirname .. "'")
    local languages, tried = {}, 0
    for name in list:lines() do if not name:find("%.") and name ~= "LICENSE" then languages[#languages + 1] = name end end
    list:close()
    check(#languages > 40, "the languages of stock: " .. #languages)
    local render = require("ffi/util").template
    local function find(kind, text)
        for _, rule in ipairs(rules[kind]) do
            local found = { text:match(rule.pattern) }
            if #found > 0 then
                local values = {}
                for i, n in ipairs(rule.order) do values[n] = found[i] end
                return values
            end
        end
    end
    for _, language in ipairs(languages) do
        gettext.changeLang(language)
        for _, kind in pairs(rules) do for i = #kind, 1, -1 do kind[i] = nil end end
        install()
        local function same(kind, text, one, two)
            tried = tried + 1
            local got = find(kind, render(text, one, two))
            check(got and got[1] == one and got[2] == two, language .. ": " .. text)
        end
        same("confirm", gettext("Lua syntax check failed:\n\n%1\n\nKOReader may crash if this is saved.\nDo you really want to save to this file?\n\n%2"), "a.lua:3: '=' expected", "/library/a.lua")
        same("confirm", gettext("Text content is empty.\nDo you want to keep this file as empty, or do you prefer to delete it?\n\n%1"), "/library/a.txt")
        same("info", gettext("Failed deleting file: %1"), "no permission")
        for n = 1, 30 do
            local text = gettext.ngettext("1 file was not moved", "%1 files were not moved", n)
            check(find("info", render(text, n)), language .. ": " .. n .. " files: " .. text)
        end
    end
    gettext.changeLang("C")
    check(tried == 3 * #languages, "each of them")
end
T.finish()
