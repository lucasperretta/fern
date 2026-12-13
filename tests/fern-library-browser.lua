-- run-host: {patches}
-- LuaJIT tests/fern-library-browser.lua <patches directory>
-- Host checks for the Fern file browser (2-fern-library-browser.lua) and the
-- library Undo (2-fern-library-undo.lua). Widgets, files and the stock
-- dialogs are stubs: nothing here touches a real file or device.
local patches = assert(arg[1], "usage: luajit tests/fern-library-browser.lua patches")
local mods = package.loaded
local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then error("FAIL " .. message, 2) end
end

local class = {}
function class:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
function class:new(o)
    o = self:extend(o)
    if o.init then o:init() end
    return o
end
function class:getSize() return { w = self.width or 10, h = self.height or 10 } end
function class:resetLayout() end

mods.gettext = setmetatable({ ngettext = function(one, many, n) return n == 1 and one or many end,
    pgettext = function(_ctx, s) return s end }, { __call = function(_, s) return s end })
mods["ffi/util"] = { template = function(s, a, b) return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end,
    realpath = function(p) return p end }
mods.util = { getFriendlySize = function(n) return n .. " B" end }
mods["document/documentregistry"] = { hasProvider = function(_, p) return p:match("%.epub$") ~= nil end }
mods["ui/geometry"] = class:extend{}
mods["ui/widget/container/centercontainer"] = class:extend{}
mods["ui/widget/horizontalgroup"] = class:extend{}
mods["ui/widget/horizontalspan"] = class:extend{}
mods["ui/widget/iconwidget"] = class:extend{}
mods["libs/libkoreader-lfs"] = { attributes = function(path, what)
    if path == "/x/gone.epub" then return nil end
    return what == "mode" and "file" or { mode = "file" }
end }
mods.device = { screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end } }
local shown, closed, unscheduled = {}, {}, {}
mods["ui/uimanager"] = { show = function(_, w) shown[#shown + 1] = w end,
    close = function(_, w) closed[#closed + 1] = w end, isWidgetShown = function() return true end,
    unschedule = function(_, fn) unscheduled[#unscheduled + 1] = fn end }
mods["ui/widget/booklist"] = { getBookStatusString = function(status)
    return ({ reading = "Reading", abandoned = "On hold", complete = "Finished" })[status] end }

-- FileChooser and Menu, as far as the patch reads them.
local home = "/Books"
local class_updates, list_updates = 0, 0
local FileChooser = class:extend{
    genItemTable = function(_, _d, _f, _p)
        return { { text = "../", is_go_up = true, path = "/" }, { text = "A/", path = "/x/A" } }
    end,
    getListItem = function(_, _dir, f, full, attr) return { text = f, path = full, is_file = attr.mode == "file" } end,
    getMenuItemMandatory = function() return "stock" end,
    getList = function(_, path)
        if path == "/x/A" then return { 1, 2 }, { 1, 2, 3 } end
        return {}, {}
    end,
    updateItems = function() list_updates = list_updates + 1 end,
    _recalculateDimen = function() end,
    init = function() end,
}
mods["ui/widget/filechooser"] = FileChooser
local Menu = class:extend{ updateItems = function() end, getItemShortCutIcon = function() return "stock icon" end }
mods["ui/widget/menu"] = Menu

-- A MenuItem whose layout is stock's: [pad, glyph, gap, underline, pad].
local MenuItem = class:extend{}
function MenuItem:init()
    local glyph = self.shortcut and { width = 20, getSize = function() return { w = 20 } end }
    local overlap = { {}, { { {}, { text = "name" } } }, { { text = "detail" } } }
    local line = { { overlap, resetLayout = function() end }, dimen = { w = 500 } }
    self._underline_container = line
    local row = { { width = 8 } }
    if glyph then
        row[#row + 1] = glyph
        row[#row + 1] = { width = 6, getSize = function() return { w = 6 } end }
    end
    row[#row + 1] = line
    row[#row + 1] = { width = 8 }
    row.resetLayout = function() end
    self[1] = { row }
end
mods.userpatch = { getUpValue = function(_, name) return name == "MenuItem" and MenuItem or nil end }
mods.kobo_reader_chrome = { browser_footer = true, homePath = function() return home end }

-- The Home sheet, recording its rows.
local sheet_rows
local Sheet = class:extend{}
local Popup = { control = function(_, spec) return { spec = spec, popup_control = true } end }
setmetatable(Sheet, Popup)
Popup.__index = Popup
local function fakeSheet(o)
    local p = setmetatable(o, { __index = Sheet })
    p.body, p.body_width, p.colors = {}, 400, { head_rule = "head", ink = "ink", muted = "muted" }
    p.u = function(_, n) return n end
    p.icon = function(_, name) return { glyph = name } end
    p.rule = function(_, _w, color) return { rule = color } end
    p.add = function(self, widget, targets)
        if self.no_rule_next then self.no_rule_next = nil else self.body[#self.body + 1] = { rule = "row" } end
        self.body[#self.body + 1] = widget
        sheet_rows[#sheet_rows + 1] = { status = widget, targets = targets }
    end
    p.native = function(self, spec, label, icon)
        self.body[#self.body + 1] = { native = spec }
        sheet_rows[#sheet_rows + 1] = { label = label or spec.text, icon = icon, spec = spec }
    end
    p.action = function(_, label, icon, run, arrow)
        sheet_rows[#sheet_rows + 1] = { label = label, icon = icon, run = run, arrow = arrow }
    end
    p.control = function() error("the sheet's own control paints on paper") end
    return p
end
mods.kobo_home_sheets = {
    Sheet = setmetatable({ new = function(_, o)
        local p = fakeSheet(o)
        sheet_rows = {}
        p.page = nil
        o.build(p)
        return p
    end }, { __index = Sheet }),
    label = function(spec) return spec.text end,
    enabled = function(spec) return spec.enabled ~= false end,
    palette = function() return { ink = "ink", muted = "muted" } end,
    rowGlyph = function(name, _px, tone) return { glyph = name, tone = tone } end,
    -- U9: the real one keeps the sheet open, holds the list refreshes and rebuilds.
    stay = function(sheet, fn, hold)
        mods.kobo_home_sheets.stayed = { sheet = sheet, hold = hold }
        fn()
        sheet_rows = {}
        sheet.build(sheet)
    end,
    pages = function(pages, root)
        return function(p)
            local page = pages[p.page or root]
            p.title, p.header_icon = page.title, page.icon
            page.build(p, function(name) p.opened = name end)
        end
    end,
}
setmetatable(mods.kobo_home_sheets.Sheet, Popup)

-- Stock dialogs the patch captures.
local ButtonDialog = class:extend{}
mods["ui/widget/buttondialog"] = ButtonDialog
local confirm_text
mods["ui/widget/confirmbox"] = class:extend{ init = function(self) confirm_text = self.text end }
local draft_keys = {}
mods.fern_dialogs_quiet = { withDraftKey = function(key, fn, ...)
    draft_keys[#draft_keys + 1] = key
    return fn(...)
end }
local FM = { setupLayout = function(self)
    local chooser = self.file_chooser
    function chooser:onFileSelect(item)
        item.dim = not item.dim and true or nil
        self.ui.selected_files[item.path] = item.dim
        self:updateItems(1, true)
    end
end, onToggleSelectMode = function(self)
    self.selected_files = not self.selected_files and {} or nil
end,
    showRenameFileDialog = function(_, file) return "rename " .. file end,
    createFolder = function() return "created" end,
    showDeleteFileDialog = function(_, path)
        mods["ui/widget/confirmbox"]:new{ text = "Delete file permanently?\n\n" .. path .. "\n" }
    end,
}
mods["apps/filemanager/filemanager"] = FM
-- History and collections, as far as the patches read them.
local History = { updateItemTable = function(self)
    self.booklist_menu:switchItemTable("History", { { text = "Tides.epub", file = "/x/Tides.epub",
        mandatory = "2026-12-01" } })
end }
local Collection = { updateItemTable = function(self)
    self.booklist_menu:switchItemTable("Fav", { { text = "Tides.epub", file = "/x/Tides.epub",
        attr = { size = 5 }, mandatory = "5 B" } })
end }
mods["apps/filemanager/filemanagerhistory"] = History
mods["apps/filemanager/filemanagercollection"] = Collection
local select_calls = 0
local PathChooser = class:extend{ init = function() end, genItemTable = function()
    return { { path = "/x/." }, { path = "/x/b.epub", is_file = true } } end,
    onMenuSelect = function() select_calls = select_calls + 1 end }
mods["ui/widget/pathchooser"] = PathChooser

dofile(patches .. "/2-fern-library-browser.lua")
local M = assert(mods.fern_library_browser, "module published")

-- ── Names ───────────────────────────────────────────────────────────────
check(M.displayName("Name Vol.2.epub", true) == "Name Vol.2", "only the extension goes")
check(M.displayName("Name Vol.2", true) == "Name Vol.2", "a dot-number is not an extension")
check(M.displayName("Folder/", false) == "Folder", "a folder loses its slash")

-- ── The list above Home in the Cover browser's modes ───────────────────
local chooser = FileChooser:new{ name = "filemanager", path = "/x", show_parent = { dithered = true } }
FileChooser.init(chooser)
check(rawget(chooser, "updateItems"), "the file manager draws through the dispatcher")
FileChooser.display_mode_type = "mosaic"
local cover_update = function() class_updates = class_updates + 1 end
local stock_update = FileChooser.updateItems
FileChooser.updateItems = cover_update
chooser:updateItems()
check(list_updates == 1 and class_updates == 0, "above Home a mosaic device draws the list")
check(chooser._fern_list and chooser.show_parent.dithered == nil, "the list is not dithered")
chooser.path = home
chooser:updateItems()
check(class_updates == 1 and rawget(chooser, "_recalculateDimen") == nil, "Home keeps the class drawing (grid)")
-- Another patch's own measurement (the footer's) is kept: it reads the base.
local own_dimen = function() end
chooser._recalculateDimen = own_dimen
chooser.path = "/x"
local pending = function() end
chooser.items_update_action = pending
chooser:updateItems()
check(rawget(chooser, "_recalculateDimen") == own_dimen and chooser._fern_base_dimen == FileChooser._recalculateDimen,
    "above Home the footer's own measurement stays, over the list's")
check(unscheduled[#unscheduled] == pending and chooser.items_update_action == nil,
    "CoverBrowser's pending tile refresh is cancelled above Home")
chooser.path = home
chooser:updateItems()
check(rawget(chooser, "_recalculateDimen") == own_dimen and chooser._fern_base_dimen == nil,
    "at Home the footer's measurement runs over the grid's")
chooser._recalculateDimen = nil
FileChooser.updateItems, FileChooser.display_mode_type = stock_update, nil
chooser.path = "/x"

-- ── Rows ────────────────────────────────────────────────────────────────
chooser.ui = {}
local items = chooser:genItemTable({}, {}, "/x")
check(#items == 1 and not items[1].is_go_up, "the footer's Up replaces the ../ row")
chooser.ui.selected_files = {}
items = chooser:genItemTable({}, {}, "/x/y")
check(items[1].is_go_up and items[1].text == "Up to x" and items[1]._fern_glyph == "up",
    "while selecting the Up row comes back, named and with the Up glyph")
chooser.ui.selected_files = nil
check(chooser:getMenuItemMandatory({ path = "/x/A" }) == "2 folders · 3 books", "folder detail")
chooser.ui.folder_shortcuts = { hasFolderShortcut = function() return true end }
check(chooser:getMenuItemMandatory({ path = "/x/A" }) == "2 folders · 3 books", "☆ is not a folder shortcut mark")
chooser.ui.folder_shortcuts = nil
check(chooser:getMenuItemMandatory({ path = "/x/b.epub", attr = { size = 5 } }, {}) == "EPUB · 5 B", "file detail")
check(chooser:getMenuItemMandatory({ path = "/x/b.epub" }, { mandatory_func = function() return "62 %" end })
    == "62 %", "a sort's own detail is kept")

local entry = { _fern_glyph = "book", is_file = true, path = "/x/b.epub" }
local item = MenuItem:new{ entry = entry, menu = chooser }
local row, line = item[1][1], item._underline_container
check(#row == 3 and row[2] == line, "the glyph left the row's padding")
check(line[1][1].width == 20 and line[1][2].width == 6, "the glyph and its gap sit inside the underline")
check(line.dimen.w == 526, "the divider spans the glyph: full width")
check(line[1][3][2][1][2].fgcolor == "ink" and line[1][3][3][1].fgcolor == "muted", "ink label, muted detail")
chooser.ui.selected_files = { ["/x/b.epub"] = true }
item = MenuItem:new{ entry = entry, menu = chooser, dim = true }
check(item.shortcut == "fern:check" and not item.dim, "a selected book shows the check, not gray")
chooser.ui.selected_files = nil
local icon = chooser:getItemShortCutIcon({ w = 20, h = 20 }, "fern:check")
check(icon[1].tone == "check", "the check takes the list check tone")

-- ── Hold above Home: today's tap counts ────────────────────────────────
local function spec(text, enabled) return { text = text, enabled = enabled, callback = function() end } end
local book_buttons = {
    { spec("Paste", false), spec("Select"), spec("Rename") },
    { spec("Delete"), spec("Cut"), spec("Copy") },
    {},
    { spec("Reading  ✓", false), spec("On hold"), spec("Finished") },
    {},
    { spec("Reset"), spec("Collections…") },
    { spec("Open with…"), spec("Book information") },
    { spec("Book cover"), spec("Book description") },
    { spec("Refresh cached book information") },
}
local sheet = M.showAsSheet(chooser, { text = "Tides.epub", is_file = true, path = "/x/Tides.epub" },
    { buttons = book_buttons })
check(sheet.title == "Tides" and sheet.header_icon == "book", "titled with the book's name")
local labels, status = {}, nil
for _i, r in ipairs(sheet_rows) do
    if r.status and r.targets then status = r else labels[#labels + 1] = r.label end
end
check(table.concat(labels, " | ") == "Rename… | Cut | Copy | Book information | Book description"
    .. " | Add to collection | Select books | More actions | Delete local book…",
    "first screen, Home's labels: " .. table.concat(labels, " | "))
check(status and #status.targets == 2, "status: one row, the current status not tappable")
local icons = {}
for _i, r in ipairs(sheet_rows) do if r.label then icons[r.label] = r.icon end end
check(icons.Copy == "copy" and icons.Cut == "folder" and icons["Book description"] == "book"
    and icons["Book information"] == "info", "distinct glyphs: copy, book for the description, info")
check(status.status[#status.status].spec.text == "Finished" and status.status[#status.status].popup_control,
    "status buttons are the popup's secondary buttons with stock labels")
local reading
for _i, w in ipairs(status.status) do if w.spec and w.spec.text == "Reading" then reading = w end end
check(reading and reading.spec.pressed, "the current status is the filled one, without its ✓")
check(type(reading.spec.run) == "function" and pcall(reading.spec.run),
    "a tap on the current status does nothing (no crash)")
-- U9: another status stays on the sheet; the filled half moves to it.
local chooser_refresh = chooser.refreshPath
local on_hold
for _i, w in ipairs(status.status) do if w.spec and w.spec.text == "On hold" then on_hold = w end end
local hold_set = false
local stock_cb = book_buttons[4][2].callback
book_buttons[4][2].callback = function() hold_set = true end
on_hold.spec.run()
check(hold_set, "the stock status callback ran (the status is saved)")
local stayed = mods.kobo_home_sheets.stayed
check(stayed and stayed.sheet == sheet and stayed.hold[1][1] == chooser and stayed.hold[1][2] == "refreshPath",
    "a status keeps the sheet open and holds the list refresh until it closes")
local now_status
for _i, r in ipairs(sheet_rows) do if r.status and r.targets then now_status = r end end
local pressed = {}
for _i, w in ipairs(now_status.status) do if w.spec and w.spec.pressed then pressed[#pressed + 1] = w.spec.text end end
check(#pressed == 1 and pressed[1] == "On hold", "the filled half is on the new status: " .. table.concat(pressed, ","))
book_buttons[4][2].callback = stock_cb
chooser.refreshPath = chooser_refresh
check(sheet.body[#sheet.body - 1].rule == "head", "Delete is set apart by the group rule")
for _i, r in ipairs(sheet_rows) do
    if r.label == "Paste" then check(false, "a disabled Paste is hidden") end
end
check(sheet_rows[#sheet_rows].icon == "trash", "Delete keeps the trash glyph")
sheet.page = "more"
sheet_rows = {}
sheet.build(sheet)
labels = {}
for _i, r in ipairs(sheet_rows) do labels[#labels + 1] = r.label end
check(table.concat(labels, " | ")
    == "Open with… | Book cover | Reset document settings… | Refresh cached book information",
    "More actions: " .. table.concat(labels, " | "))

local folder_sheet = M.showAsSheet(chooser, { text = "Saga/", path = "/x/Saga" }, { buttons = {
    { spec("Paste", true), spec("Select"), spec("Rename") },
    { spec("Delete"), spec("Cut"), spec("Copy") },
    {}, { spec("Set as HOME folder") }, { spec("Add to folder shortcuts") } } })
labels = {}
for _i, r in ipairs(sheet_rows) do labels[#labels + 1] = r.label end
check(folder_sheet.header_icon == "folder" and table.concat(labels, " | ")
    == "Rename… | Cut | Copy | Paste | Select books | Set as Home folder | Add to folder shortcuts | Delete…",
    "folder sheet: " .. table.concat(labels, " | "))

-- ── Rename, New folder, Delete ──────────────────────────────────────────
check(FM.showRenameFileDialog(FM, "/x/b.epub") == "rename /x/b.epub" and draft_keys[1] == "rename\0/x/b.epub",
    "Rename keeps a draft per file")
check(FM.createFolder({ file_chooser = { path = "/x" } }) == "created" and draft_keys[2] == "new-folder\0/x",
    "New folder keeps a draft per folder")
FM.showDeleteFileDialog(FM, "/mnt/onboard/x/Tides.epub")
check(confirm_text == "Delete file permanently?\n\n/mnt/onboard/x/Tides.epub\n",
    "the delete confirmation is stock's, with the full path (two same-named books never warn alike)")

-- ── History and collections: browser names and details ──────────────────
local hist_items
local hist = { booklist_menu = { switchItemTable = function(_, _t, list) hist_items = list end } }
History.updateItemTable(hist)
check(hist_items[1].text == "Tides" and hist_items[1].mandatory == "2026-12-01", "History: name, read date kept")
check(hist_items[1]._fern_glyph == "book" and hist.booklist_menu._fern_rows
    and hist.booklist_menu:getItemShortCutIcon({ w = 20, h = 20 }, "fern:book"), "History rows take the book glyph")
local coll = { booklist_menu = { switchItemTable = function(_, _t, list) hist_items = list end } }
Collection.updateItemTable(coll)
check(hist_items[1].text == "Tides" and hist_items[1].mandatory == "EPUB · 5 B", "collection: name and file detail")

-- ── Folder chooser ──────────────────────────────────────────────────────
local chosen
-- Folder-only pickers count readable books without showing their file rows.
do
    local original = function() return false end
    local chooser = { show_files = false, file_filter = original, show_unsupported = true, getList = function(self)
        check(not self.show_unsupported, "the count honors the supported-book filter")
        check(self.file_filter("A.epub") and not self.file_filter("fixture.unrecognized"), "count only documents with providers")
        return { true }, { true }
    end }
    check(package.loaded.fern_library_browser.folderDetail(chooser, "/x") == "1 folder · 1 book",
        "folder-only picker includes books")
    check(chooser.file_filter == original and chooser.show_unsupported == true,
        "the picker keeps its original filter after counting")
end
local picker = PathChooser:new{ select_directory = true, select_file = true, title = true,
    onConfirm = function(p) chosen = p end }
check(picker.title == "Choose a folder or file", "the title says what is chosen")
local rows = picker:genItemTable({}, {}, "/x")
check(rows[1].text == "Choose this folder" and rows[1]._fern_choose, "the choose row")
picker:onMenuSelect(rows[1])
check(chosen == "/x" and closed[#closed] == picker, "a tap chooses the folder")
chosen = nil
picker:onMenuSelect(rows[2])
check(chosen == nil and select_calls == 1, "a file keeps the stock confirmation")

-- ── Undo for history and collections ───────────────────────────────────
local undo_spec
mods.kobo_undo = { show = function(s) undo_spec = s end }
local added
mods.readhistory = { addItem = function(_, file, time) added = { file, time } end }
local manager = setmetatable({ ui = {}, file_chooser = chooser }, { __index = FM })
chooser.ui = manager
function chooser:refreshPath()
    self.rebuilt_item = { path = "/x/b.epub", is_file = true }
end
manager:setupLayout()
local held_item = { path = "/x/b.epub", is_file = true }
manager:onToggleSelectMode()
manager.selected_files[held_item.path] = true
held_item.dim = true
chooser:onFileSelect(chooser.rebuilt_item)
local deselected = manager.selected_files[held_item.path] == nil
chooser.ui = {}
local removed_coll
local saved_entry = { file = "/x/b.epub", order = 3 }
mods.readcollection = { coll = { Fav = { ["/x/b.epub"] = saved_entry } } }
History.onMenuHold = function(self, item)
    self.file_dialog = ButtonDialog:new{ buttons = {
        { { text = "Remove from history", callback = function() self.removed = item end } },
        { { text = "Delete", callback = function() end } } } }
end
Collection.onMenuHold = function(self)
    ButtonDialog:new{ buttons = { { { text = "Remove from collection", callback = function()
        mods.readcollection.coll.Fav["/x/b.epub"] = nil
        removed_coll = true
    end } } } }
end
local made
ButtonDialog.new = function(_, o) made = o; return o end
dofile(patches .. "/2-fern-library-undo.lua")
-- The hold shows the browser's Fern sheet; its rows run the stock callbacks.
local function rowNamed(label)
    for _i, r in ipairs(sheet_rows) do if r.label == label then return r end end
end
local history_menu = { ui = {}, _manager = {
    statuses_fetched = true, booklist_menu = {},
    fetchStatuses = function(_, count)
        assert(not count and added)
        added.status = "reading"
    end,
    updateItemTable = function(m)
        m.updated = added.status == "reading"
    end,
} }
made = nil
History.onMenuHold(history_menu, { file = "/x/b.epub", time = 42 })
check(made == nil and history_menu.file_dialog and history_menu.file_dialog.title == "b",
    "History's book hold is the browser's Fern sheet")
check(rowNamed("Remove from history").icon == "trash" and rowNamed("Delete local book…"),
    "History's rows: Remove from history, Delete set apart")
rowNamed("Remove from history").spec.callback()
check(history_menu.removed and undo_spec.text == "Removed from history", "history removes at once, then Undo")
undo_spec.undo()
check(added[1] == "/x/b.epub" and added[2] == 42, "Undo restores the read time")
check(history_menu._manager.updated and deselected,
    ("Undo hydrates filtered history (%s) and one tap deselects a held book (%s)")
        :format(tostring(history_menu._manager.updated), tostring(deselected)))
undo_spec = nil
History.onMenuHold(history_menu, { file = "/x/gone.epub", time = 7 })
rowNamed("Remove from history").spec.callback()
check(undo_spec == nil, "no Undo for a History entry whose file is gone (it could not come back)")
local order = {}
History.onMenuHold(history_menu, { file = "/x/b.epub", time = 42 })
for _i, r in ipairs(sheet_rows) do order[#order + 1] = r.label end
check(order[#order - 1] == "Remove from history" and order[#order] == "Delete local book…",
    "Remove from history sits last, above the rule before Delete: " .. table.concat(order, " | "))
local coll_menu = { path = "Fav", _manager = { updated_collections = {}, updateItemTable = function(m)
    m.updated = true end, booklist_menu = {} } }
undo_spec = nil
Collection.onMenuHold(coll_menu, { file = "/x/b.epub" })
rowNamed("Remove from collection").spec.callback()
check(removed_coll and undo_spec.text == "Removed from collection", "collection removes at once, then Undo")
undo_spec.undo()
check(mods.readcollection.coll.Fav["/x/b.epub"] == saved_entry and coll_menu._manager.updated_collections.Fav,
    "Undo puts the entry back with its order")

print(("PASS Fern file browser: list rows in cover modes, full-width dividers, tokens, selection check,"
    .. " Up row, sort detail, hold sheets at today's tap counts, picker confirmation, library Undo (%d checks)")
    :format(checks))
