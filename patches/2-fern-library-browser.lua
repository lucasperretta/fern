--[[
Fern file browser: the folders above Home and the folder chooser.

Going up from Home keeps KOReader's file list (folders first, then files) in
Fern's language, in every display mode:
- Above Home the list is drawn as Fern rows even when the Cover browser shows
  Home as a mosaic or a cover list (the device's mode): Home keeps its grid,
  the folders above it are the list. Classic mode draws the same rows.
- Rows carry the sheet row glyph (folder or book) inside the row, so the row
  divider runs the full width as stock's does; the name without the folder
  slash or the file extension in ink, and a detail in the muted token: "3
  books", "2 folders · 3 books", "Empty", "EPUB · 1.2 MB", or the sort's own
  detail (date, progress) when the sort has one. A selected book shows the
  check in its glyph place instead of graying out.
- One way up: Home's footer (kobo-bottom-panel.lua) shows Up, so the "../"
  row goes when that footer is installed. While selecting, the footer has no
  Up, so the row comes back as "Up to <parent>" with the footer's Up glyph,
  as in the folder chooser.
- Holding a file or a folder outside Home opens the stock file dialog's own
  buttons as a Fern sheet. Every action of the stock dialog's first screen
  keeps its tap count (hold, then one tap): Rename, Cut, Copy, Paste, the
  reading status (one row of three, the current one filled), Book
  information, Book description, Collections…, Select. Rarer rows go to More
  actions, and Delete sits last, set apart. Labels are the stock ones.
- The folder chooser (PathChooser) uses the same rows. Its "Long-press here
  to choose current folder" row becomes "Choose this folder", chosen on a
  tap. A file chooser keeps the stock confirmation before it acts on a file.

Refreshes are the stock ones (the list repaints with "ui"); nothing here
schedules a timer. Delete this file to restore the stock rows and dialogs.
]]
local DocumentRegistry = require("document/documentregistry")
local FileChooser = require("ui/widget/filechooser")
local Menu = require("ui/widget/menu")
local UIManager = require("ui/uimanager")
local util = require("util")
local ffiUtil = require("ffi/util")
local T = ffiUtil.template
local _ = require("gettext")
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
local C_ = type(_) == "table" and _.pgettext or function(_ctx, text) return _(text) end

local function sheets() return package.loaded.kobo_home_sheets end

local function chrome() return package.loaded.kobo_reader_chrome end

local function isHomePath(path)
    local c = chrome()
    local home = c and c.homePath and c.homePath()
        or require("apps/filemanager/filemanagerutil").getHomeFolder()
    return home ~= nil and (path or "/"):gsub("/+$", "") == home:gsub("/+$", "")
end

-- The file manager's list above Home, where Home's footer carries Up.
local function browsing(chooser)
    local c = chrome()
    return chooser.name == "filemanager" and c and c.browser_footer and not isHomePath(chooser.path) or false
end

-- ── Names and details (shared with the floating folder) ────────────────
-- A file name without its extension: only a final dot-part with a letter is
-- an extension ("Vol.2" stays whole, "Vol.2.epub" → "Vol.2").
local function extension(path)
    local ext = path and path:match("%.([%w]+)$")
    return ext and ext:find("%a") and ext or nil
end

local function displayName(name, is_file)
    name = (name or ""):gsub("/$", "")
    if not is_file then return name end
    local ext = extension(name)
    if ext and #name > #ext + 1 then return name:sub(1, -(#ext + 2)) end
    return name
end

local function supportedBook(filename)
    return DocumentRegistry:hasProvider(filename)
end

-- "2 folders · 3 books", "1 book", "Empty"; nil when the folder can't be listed.
local function folderDetail(chooser, path)
    -- A folder picker that hides files (Move to, Copy to) still counts the
    -- books in each folder, as the browser does: its filter is set aside
    -- for the count only.
    local hidden = chooser.show_files == false
    local filter, unsupported = rawget(chooser, "file_filter"), rawget(chooser, "show_unsupported")
    if hidden then chooser.file_filter, chooser.show_unsupported = supportedBook, false end
    local ok, dirs, files = pcall(chooser.getList, chooser, path)
    if hidden then chooser.file_filter, chooser.show_unsupported = filter, unsupported end
    if not ok then return end
    local folders, books = #(dirs or {}), #(files or {})
    local parts = {}
    if folders > 0 then parts[#parts + 1] = T(N_("1 folder", "%1 folders", folders), folders) end
    if books > 0 then parts[#parts + 1] = T(N_("1 book", "%1 books", books), books) end
    return #parts > 0 and table.concat(parts, " · ") or _("Empty")
end

-- "EPUB · 1.2 MB": a file's detail in the browser and in collections.
local function fileDetail(path, size)
    local ext = extension(path)
    local friendly = util.getFriendlySize(size or 0)
    return ext and (ext:upper() .. " · " .. friendly) or friendly
end

local M = { displayName = displayName, folderDetail = folderDetail, fileDetail = fileDetail }
package.loaded.fern_library_browser = M

-- ── The list above Home in the Cover browser's modes ───────────────────
-- CoverBrowser swaps FileChooser's drawing for the whole class (mosaic or
-- cover list). Above Home this chooser draws with the stock list instead, as
-- classic mode does, so the Fern rows below show on the device; at Home the
-- class drawing (Home's grid) is used again. Only the drawing changes: the
-- item table, paging, selection and refresh type are the stock list's.
-- Another patch's own per-chooser _recalculateDimen (the footer measurement,
-- 2-material-library-icons.lua) is kept: it reads `_fern_base_dimen`, the
-- drawing's measurement under it. Without one, the chooser's own field is set.
local listUpdate = FileChooser.updateItems
local listDimen = FileChooser._recalculateDimen
local function setDimen(self, base)
    local own = rawget(self, "_recalculateDimen")
    if own ~= nil and own ~= listDimen then
        self._fern_base_dimen = base
    else
        self._recalculateDimen = base
    end
end
local function updateItems(self, ...)
    if self.display_mode_type and browsing(self) then
        setDimen(self, listDimen)
        self._fern_list = true
        -- CoverBrowser's pending tile refresh belongs to the grid this list replaces.
        if self.items_update_action then
            UIManager:unschedule(self.items_update_action)
            self.items_update_action = nil
        end
        if self.show_parent then self.show_parent.dithered = nil end
        return listUpdate(self, ...)
    end
    setDimen(self, nil)
    self._fern_list = nil
    return FileChooser.updateItems(self, ...)
end

-- ── Rows ────────────────────────────────────────────────────────────────
local function selecting(chooser)
    return chooser.ui and chooser.ui.selected_files ~= nil
end

local genItemTable = FileChooser.genItemTable
function FileChooser:genItemTable(dirs, files, path)
    local items = genItemTable(self, dirs, files, path)
    local footer_up = self.name == "filemanager" and chrome() and chrome().browser_footer and not selecting(self)
    for i = #items, 1, -1 do
        local item = items[i]
        if item.is_go_up then
            if footer_up then
                table.remove(items, i)
            elseif self._fern_rows then
                local parent = (path or "/"):gsub("/+$", ""):match("^(.*)/[^/]*$")
                local name = parent and parent:match("([^/]+)$") or "/"
                -- The Home folder has one name everywhere: "Home" (the footer's "↑ Home").
                if parent and isHomePath(parent) then name = _("Home") end
                item.text, item._fern_glyph = T(_("Up to %1"), name), "up"
            end
        end
    end
    return items
end

local getListItem = FileChooser.getListItem
function FileChooser:getListItem(dirpath, f, fullpath, attributes, collate)
    local item = getListItem(self, dirpath, f, fullpath, attributes, collate)
    if not self._fern_rows then return item end
    if item.is_file then
        item.text = displayName(item.text, true)
        item._fern_glyph = DocumentRegistry:hasProvider(fullpath) and "book" or "folder"
    elseif attributes and attributes.mode == "directory" and f ~= "./." then
        item.text = displayName(item.text, false)
        item._fern_glyph = "folder"
    end
    return item
end

local getMandatory = FileChooser.getMenuItemMandatory
function FileChooser:getMenuItemMandatory(item, collate)
    if not self._fern_rows then return getMandatory(self, item, collate) end
    local star = ""
    if collate then -- a file
        local ok, ReadCollection = pcall(require, "readcollection")
        if ok and ReadCollection.isFileInCollections and ReadCollection:isFileInCollections(item.path) then
            star = "☆ "
        end
        -- A sort with its own detail (date, progress) keeps it, as stock does.
        if collate.mandatory_func then return star .. (collate.mandatory_func(item) or "") end
        return star .. M.fileDetail(item.path, item.attr and item.attr.size)
    end
    -- ☆ means one thing, "in a collection" (as in History): a folder shortcut
    -- is not starred; Folder shortcuts lists them.
    return folderDetail(self, item.path)
end

-- The row glyph is sized like a sheet row glyph (18 units of the 500-unit
-- sheet base) and sits inside the row's underline, so the divider runs from
-- the row's left edge as stock's does (full width, design history 1.4).
-- Labels take the ink token and details the muted token (CS5).
local userpatch_ok, userpatch = pcall(require, "userpatch")
local MenuItem = userpatch_ok and userpatch.getUpValue(Menu.updateItems, "MenuItem")
local function glyphSize()
    local Screen = require("device").screen
    return math.floor(18 * math.min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5)
end

local function isSelected(menu, entry)
    local selected = menu.ui and menu.ui.selected_files
    return entry.is_file and selected and entry.path and selected[entry.path] and true or false
end

if MenuItem and not MenuItem._fern_rows then
    MenuItem._fern_rows = true
    local init = MenuItem.init
    function MenuItem:init(...)
        local entry, menu = self.entry, self.menu
        local fern = menu and menu._fern_rows and entry
        if fern then
            self.infont = "cfont"
            local glyph = entry._fern_glyph or entry._fern_choose and "boxcheck"
            -- Selected: the check takes the glyph's place; the row stays ink.
            if isSelected(menu, entry) then glyph, self.dim = "check", nil end
            if glyph then
                self.shortcut = "fern:" .. glyph
                entry.shortcut_icon_width = glyphSize()
            end
        end
        local result = init(self, ...)
        if fern then
            -- Stock lays out [pad, glyph, gap, underline, pad]: move the glyph and
            -- its gap into the underline so the rule spans them.
            local row, line = self[1] and self[1][1], self._underline_container
            if self.shortcut and row and line and line[1] and row[4] == line then
                local glyph_widget = table.remove(row, 2)
                local gap = table.remove(row, 2)
                table.insert(line[1], 1, gap)
                table.insert(line[1], 1, glyph_widget)
                line.dimen.w = line.dimen.w + glyph_widget:getSize().w + gap:getSize().w
                if line[1].resetLayout then line[1]:resetLayout() end
                if row.resetLayout then row:resetLayout() end
            end
            local s = sheets()
            local colors = s and s.palette and s.palette()
            local overlap = line and line[1] and line[1][#line[1]]
            if colors and overlap then
                local text_box = overlap[2] and overlap[2][1]
                local name = text_box and text_box[2]
                -- A TextWidget paints its color when drawn; a wrapped name keeps stock black.
                if name and name.text and not name._bb and not self.dim then name.fgcolor = colors.ink end
                local detail = overlap[3] and overlap[3][1]
                if detail and detail.text and detail.text ~= "" then detail.fgcolor = colors.muted end
            end
        end
        return result
    end
end

local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
-- The Up row takes the footer's own Up glyph (2-material-library-icons.lua),
-- so Up has one glyph everywhere.
local function upGlyph(px)
    local ok, icon = pcall(function()
        return require("ui/widget/iconwidget"):new{ icon = "lucide-fine/arrow_upward", width = px, height = px,
            alpha = true }
    end)
    return ok and icon or nil
end

local function rowGlyph(menu, dimen, key)
    local name = type(key) == "string" and key:match("^fern:(.+)$")
    local s = sheets()
    if not (menu._fern_rows and name and s and s.rowGlyph) then return end
    local icon
    if name == "up" then icon = upGlyph(dimen.w) end
    icon = icon or s.rowGlyph(name == "up" and "back" or name, dimen.w, name == "check" and "check" or nil)
    if not icon then return end
    return CenterContainer:new{ dimen = Geom:new{ w = dimen.w, h = dimen.h }, icon }
end

local getShortCutIcon = Menu.getItemShortCutIcon
function FileChooser:getItemShortCutIcon(dimen, key, style)
    return rowGlyph(self, dimen, key) or getShortCutIcon(self, dimen, key, style)
end

local init = FileChooser.init
function FileChooser:init(...)
    if self.name == "filemanager" then
        self._fern_rows = true
        self.updateItems = updateItems
    end
    return init(self, ...)
end

-- Entering or leaving selection above Home brings the Up row back or takes it
-- away (the selection footer has no Up). One list rebuild; the stock Select
-- redraw that follows lands in the same repaint.
local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
if ok_fm and type(FileManager) == "table" and FileManager.onToggleSelectMode and not FileManager._fern_select_up then
    FileManager._fern_select_up = true
    local toggle = FileManager.onToggleSelectMode
    function FileManager:onToggleSelectMode(...)
        local result = toggle(self, ...)
        local chooser = self.file_chooser
        if chooser and browsing(chooser) and chooser.refreshPath then chooser:refreshPath() end
        return result
    end
end

-- ── Hold: Fern sheets ───────────────────────────────────────────────────
-- Places by stock label: { group, rank, glyph, label }. Labels are the ones
-- Home's book and folder sheets give the same actions (Fern main's set, one
-- set until the rewording question Q8): "Rename…", "Add to collection",
-- "Select books", "Set as Home folder", "Reset document settings…", "Browse
-- bookmarks", "Delete local book…". Glyphs: folder for file actions (Home's
-- "folders and files" glyph), copy for Copy (Home's selection sheet), info
-- for Book information, the book for its description, the cover glyph for
-- Book cover, trash for Delete and the removals (the sheets' "remove").
local function places(is_file, is_book)
    local p = {
        [_("Rename")] = { "root", 1, "folder", _("Rename…") },
        [_("Cut")] = { "root", 2, "folder" },
        [C_("File", "Copy")] = { "root", 3, "copy" },
        [_("Copy")] = { "root", 3, "copy" },
        [C_("File", "Paste")] = { "root", 4, "folder", paste = true },
        [_("Paste")] = { "root", 4, "folder", paste = true },
        [_("Remove from history")] = { "remove", 1, "trash" },
        [_("Remove from collection")] = { "remove", 1, "trash" },
        [_("Add to folder shortcuts")] = { "root", 12, "folder", shortcut = true },
        [_("Remove from folder shortcuts")] = { "root", 12, "trash", shortcut = true },
        [_("Book information")] = { "root", 6, "info" },
        [_("Book description")] = { "root", 7, "book" },
        [_("Collections…")] = { "root", 8, "plus", _("Add to collection") },
        [_("Select")] = { "root", 9, "list-checks", _("Select books") },
        [_("Set as HOME folder")] = { "root", 10, "folder", _("Set as Home folder") },
        [_("Show folder")] = { "root", 11, "folder" },
        [_("Open with…")] = { "more", 1, "folder" },
        [_("Book cover")] = { "more", 2, "grid" },
        [_("Reset")] = { "more", 3, "refresh", _("Reset document settings…") },
        [_("Export highlights")] = { "more", 4, "download" },
        [_("Bookmarks")] = { "more", 5, "mark", _("Browse bookmarks") },
        [_("Delete")] = { "delete", 99, "trash", is_book and _("Delete local book…") or _("Delete…") },
    }
    -- A folder's sheet is short enough to keep every row on its first screen.
    if not is_file then
        for _k, place in pairs(p) do
            if place[1] == "more" then place[1] = "root"; place[2] = 20 + place[2] end
        end
    end
    return p
end

local function statusLabels()
    local labels = {}
    local ok, BookList = pcall(require, "ui/widget/booklist")
    for _k, status in ipairs({ "reading", "abandoned", "complete" }) do
        local text = ok and BookList.getBookStatusString and BookList.getBookStatusString(status, false, true)
        if text then labels[text] = true end
    end
    return labels
end

-- The reading status as one row of three: the book-check glyph, then the
-- three statuses as the secondary buttons, the current one filled (the
-- switch's chosen half). One tap sets a status, as in the stock dialog, and
-- the sheet stays open with the filled half on the new status (U9,
-- kobo_home_sheets.stay); the list under it updates when the sheet closes.
-- `state.current` is the current status's index once one was set here.
local function statusRow(p, specs, state, hold)
    local Horizontal = require("ui/widget/horizontalgroup")
    local HSpace = require("ui/widget/horizontalspan")
    local line = Horizontal:new{ align = "center", p:icon("book-check", 18), HSpace:new{ width = p:u(10) } }
    local gap = p:u(6)
    local width = math.floor((p.body_width - p:u(28) - 2 * gap) / 3)
    local targets = {}
    -- The popup family's own control (the sheet's override paints rows on paper).
    local Popup = getmetatable(sheets().Sheet) or {}
    local control_of = rawget(Popup, "control") and Popup.control or p.control
    local stay = sheets().stay
    for index, spec in ipairs(specs) do
        local text = (spec.text or ""):gsub("%s*✓%s*$", "")
        local current
        if state.current then current = state.current == index else current = spec.enabled == false end
        local run = function() end
        if not current and spec.callback then
            run = function()
                if not stay then return spec.callback() end
                state.current = index
                stay(p, spec.callback, hold)
            end
        end
        -- The current status is not a target, as in stock; its tap does nothing.
        local control = control_of(p, { id = text, text = text, pressed = current, height = p:u(34), run = run }, width)
        if index > 1 then line[#line + 1] = HSpace:new{ width = gap } end
        line[#line + 1] = control
        if not current then targets[#targets + 1] = control end
    end
    p:add(line, targets, 4)
end

-- "Add to folder shortcuts" / "Remove from folder shortcuts" as one row that
-- stays (U9): Remove acts at once and the row turns into Add; Add asks for
-- the name over the sheet, and after Save the row turns into Remove.
local function shortcutRow(p, folder, after, icon)
    local shortcuts = p.context and p.context.ui and p.context.ui.folder_shortcuts
    if not (shortcuts and shortcuts.hasFolderShortcut and folder) then return false end
    if shortcuts:hasFolderShortcut(folder) then
        p:action(_("Remove from folder shortcuts"), icon or "trash", function()
            shortcuts:removeShortcut(folder)
            if after then after() end
            p:refresh()
        end, false)
    else
        p:action(_("Add to folder shortcuts"), icon or "folder", function()
            shortcuts:editShortcut(folder, function()
                if after then after() end
                p:refresh()
            end)
        end, false)
    end
    return true
end
M.shortcutRow = shortcutRow

-- A row group set apart from the rows above it: the header rule's token.
local function apart(p)
    if #p.body > 0 then
        p.body[#p.body + 1] = p:rule(p.body_width, p.colors.head_rule, p.colors.head_rule_rgb)
        p.no_rule_next = true
    end
end

-- The stock dialog's buttons as rows of a Fern sheet: the file browser's
-- hold, and History's and a collection's book hold (2-fern-library-undo.lua),
-- whose items name their file in `file`.
local function showAsSheet(chooser, item, spec)
    local s = sheets()
    if not (s and s.Sheet and s.pages) then return end
    local file = item.path or item.file
    local is_file = (item.is_file or item.file ~= nil) and true or false
    local is_book = is_file and file and DocumentRegistry:hasProvider(file) and true or false
    local placed, statuses = places(is_file, is_book), statusLabels()
    local groups = { root = {}, more = {}, remove = {}, delete = {} }
    local status_specs, status_state = {}, {}
    -- The list refreshes a status change asks for, held until the sheet
    -- closes: the browser's list, History's and a collection's.
    local manager = rawget(chooser, "_manager")
    local hold = { { chooser, "refreshPath" } }
    if type(manager) == "table" then
        hold[#hold + 1] = { manager, "fetchStatuses" }
        hold[#hold + 1] = { manager, "updateItemTable" }
    end
    local index = 0
    for _r, row in ipairs(spec.buttons or {}) do
        for _b, button in ipairs(row) do
            if type(button) == "table" and (button.text or button.text_func or button.id or button.icon) then
                index = index + 1
                local label = s.label(button)
                local bare = type(label) == "string" and label:gsub("%s*✓%s*$", "") or label
                local place = placed[label]
                if statuses[bare] then
                    status_specs[#status_specs + 1] = button
                elseif not (place and place.paste and not s.enabled(button)) then
                    -- Paste shows only when there is something to paste, as on Home's book sheet.
                    local group = place and place[1] or (is_file and "more" or "root")
                    table.insert(groups[group], { spec = button, icon = place and place[3] or nil,
                        label = place and place[4] or nil, rank = place and place[2] or 50, index = index,
                        shortcut = place and place.shortcut })
                end
            end
        end
    end
    for _g, list in pairs(groups) do
        table.sort(list, function(a, b)
            if a.rank ~= b.rank then return a.rank < b.rank end
            return a.index < b.index
        end)
    end
    local function rows(p, list, from, to)
        for _r, row in ipairs(list) do
            if row.rank >= from and row.rank <= to then
                if not (row.shortcut and shortcutRow(p, file and (ffiUtil.realpath(file) or file), function()
                        if chooser.refreshPath then chooser:refreshPath() end
                    end)) then
                    p:native(row.spec, row.label, row.icon)
                end
            end
        end
    end
    local title = displayName(file and file:match("([^/]+)$") or item.text or spec.title, is_file)
    local icon = is_file and "book" or "folder"
    local build = s.pages({
        root = { title = title, icon = icon, build = function(p, open)
            rows(p, groups.root, 1, 5)
            if #status_specs > 0 then statusRow(p, status_specs, status_state, hold) end
            rows(p, groups.root, 6, 98)
            if #groups.more > 0 then
                p:action(_("More actions"), "ellipsis", function() open("more") end, true)
            end
            -- Remove from history or the collection, then Delete under the rule:
            -- the two rows that take the book out are last, apart from the rest.
            rows(p, groups.remove, 1, 99)
            if #groups.delete > 0 then
                apart(p)
                rows(p, groups.delete, 1, 99)
            end
        end },
        more = { title = _("More actions"), build = function(p) rows(p, groups.more, 1, 99) end },
    }, "root")
    local sheet
    sheet = s.Sheet:new{
        title = title,
        header_icon = icon,
        context = { ui = chooser.ui },
        build = build,
        closed = function()
            if chooser.file_dialog == sheet then chooser.file_dialog = nil end
        end,
    }
    return sheet
end
M.showAsSheet = showAsSheet

local function wrapFileDialog(chooser)
    local show = chooser.showFileDialog
    if not show or chooser._fern_file_dialog then return end
    chooser._fern_file_dialog = true
    local ButtonDialog = require("ui/widget/buttondialog")
    function chooser:showFileDialog(item)
        -- Home's own book hold (Home's book sheet) comes before this one.
        local own = rawget(ButtonDialog, "new")
        ButtonDialog.new = function(class, spec)
            ButtonDialog.new = own
            return showAsSheet(chooser, item, spec or {}) or (own or ButtonDialog.new)(class, spec)
        end
        local ok, result = pcall(show, self, item)
        ButtonDialog.new = own
        if not ok then error(result, 0) end
        return result
    end
end

if ok_fm and type(FileManager) == "table" and FileManager.setupLayout and not FileManager._fern_library_browser then
    FileManager._fern_library_browser = true
    local setupLayout = FileManager.setupLayout
    function FileManager:setupLayout(...)
        local result = setupLayout(self, ...)
        local chooser = self.file_chooser
        if chooser then
            wrapFileDialog(chooser)
            local select_file = chooser.onFileSelect
            if select_file then
                function chooser:onFileSelect(item, ...)
                    -- Select may rebuild the list before stock sets dim on the old row.
                    local selected = self.ui.selected_files
                    if selected and browsing(self) then item.dim = selected[item.path] end
                    return select_file(self, item, ...)
                end
            end
        end
        return result
    end
end

-- ── Rename, New folder, Delete ──────────────────────────────────────────
-- Rename and New folder keep a draft per file or folder (the dialogs area's
-- withDraftKey): Cancel keeps the typed name for the session; the same
-- file's Rename, or New folder in the same folder, opens with it.
if ok_fm and type(FileManager) == "table" and not FileManager._fern_drafts then
    FileManager._fern_drafts = true
    local function withKey(key, fn, ...)
        local quiet = package.loaded.fern_dialogs_quiet
        if quiet and quiet.withDraftKey then return quiet.withDraftKey(key, fn, ...) end
        return fn(...)
    end
    local rename = FileManager.showRenameFileDialog
    if rename then
        function FileManager:showRenameFileDialog(file, ...)
            return withKey("rename\0" .. tostring(file), rename, self, file, ...)
        end
    end
    local create = FileManager.createFolder
    if create then
        function FileManager:createFolder(...)
            local chooser = self.file_chooser
            return withKey("new-folder\0" .. tostring(chooser and chooser.path or ""), create, self, ...)
        end
    end
    -- The delete confirmation is stock's: it names the file by its full
    -- path, so two books of the same name in different folders (reached
    -- from History or a collection) never get the same warning.
end

-- ── History and collections: names as the browser shows them ────────────
-- "Name.epub" → "Name"; a collection's detail is the browser's "EPUB · 1.2
-- MB" (a sort with its own detail keeps it). History keeps its read date.
-- The rows' look is the shared list's (2-fern-dialogs-lists.lua).
local function nameRows(manager, detail)
    local menu = manager and manager.booklist_menu
    if not menu or rawget(menu, "_fern_names") then return end
    menu._fern_names = true
    -- The rows take the browser's row glyph (the book), inside the row's
    -- underline as on the browser's rows (the MenuItem hook above).
    menu._fern_rows = true
    local own_icon = menu.getItemShortCutIcon
    menu.getItemShortCutIcon = function(m, dimen, key, style)
        return rowGlyph(m, dimen, key) or (own_icon and own_icon(m, dimen, key, style))
    end
    local switch = menu.switchItemTable
    menu.switchItemTable = function(m, title, items, ...)
        if type(items) == "table" then
            for i, entry in ipairs(items) do
                if type(entry) == "table" and entry.file and entry.text then
                    local copy = {}
                    for k, v in pairs(entry) do copy[k] = v end
                    copy.text = displayName(entry.text, true)
                    copy._fern_glyph = "book"
                    if detail and not manager.mandatory_func and entry.attr then
                        copy.mandatory = fileDetail(entry.file, entry.attr.size)
                    end
                    items[i] = copy
                end
            end
        end
        return switch(m, title, items, ...)
    end
end

local ok_hist, History = pcall(require, "apps/filemanager/filemanagerhistory")
if ok_hist and type(History) == "table" and History.updateItemTable and not History._fern_names then
    History._fern_names = true
    local update = History.updateItemTable
    function History:updateItemTable(...)
        nameRows(self, false)
        return update(self, ...)
    end
end
local ok_coll, Collection = pcall(require, "apps/filemanager/filemanagercollection")
if ok_coll and type(Collection) == "table" and Collection.updateItemTable and not Collection._fern_names then
    Collection._fern_names = true
    local update = Collection.updateItemTable
    function Collection:updateItemTable(...)
        nameRows(self, true)
        return update(self, ...)
    end
end

-- ── Folder chooser ──────────────────────────────────────────────────────
local ok_pc, PathChooser = pcall(require, "ui/widget/pathchooser")
if ok_pc and type(PathChooser) == "table" and not PathChooser._fern_rows then
    PathChooser._fern_rows = true
    -- The pager is the one list pager ("← n / m →", KoboPopup.styleMenuPager);
    -- the shared chrome leaves FileChooser's to this area. Its header is the
    -- popup family's (stock title bars with a ×, 2-fern-consistency-chrome.lua).
    local function onePager(menu)
        local Popup = package.loaded.kobo_popup
        if Popup and Popup.styleMenuPager then pcall(Popup.styleMenuPager, menu) end
    end
    -- The instruction title names what is chosen, now that a tap chooses a folder.
    local pc_init = PathChooser.init
    function PathChooser:init(...)
        self._fern_rows = true
        if self.title == true then
            if self.select_directory and not self.select_file then
                self.title = _("Choose a folder")
            elseif self.select_file and not self.select_directory then
                self.title = _("Choose a file")
            else
                self.title = _("Choose a folder or file")
            end
        end
        -- The browser's header, not the popup header: the title centered over
        -- its path, the browser's Home glyph left, the one × right.
        local ok_tb, TitleBar = pcall(require, "ui/widget/titlebar")
        local own_new = ok_tb and type(TitleBar) == "table" and rawget(TitleBar, "new")
        if ok_tb and type(TitleBar) == "table" then
            TitleBar.new = function(class, spec)
                TitleBar.new = own_new
                if type(spec) == "table" then
                    spec._fern_header = false
                    -- Home and × at the one close glyph's size (KoboPopup.closeMetrics),
                    -- as on every Fern header; the stock icons were about 1.6× that.
                    local Popup = package.loaded.kobo_popup
                    if Popup and Popup.closeMetrics then
                        local Screen = require("device").screen
                        local base = Screen:scaleBySize(DGENERIC_ICON_SIZE or 40)
                        local ratio = Popup.closeMetrics().glyph / base
                        spec.left_icon_size_ratio, spec.right_icon_size_ratio = ratio, ratio
                    end
                end
                return (own_new or TitleBar.new)(class, spec)
            end
        end
        local ok, result = pcall(pc_init, self, ...)
        if ok_tb and type(TitleBar) == "table" then TitleBar.new = own_new end
        if not ok then error(result, 0) end
        local bar = self.title_bar
        if bar and package.loaded.kobo_popup then
            pcall(function()
                if bar.right_button and bar.right_icon == "close" then bar.right_button:setIcon("fern.close") end
                if bar.left_button and bar.left_icon == "home" then bar.left_button:setIcon("lucide-fine/home") end
            end)
        end
        onePager(self)
        return result
    end
    local pc_page_info = PathChooser.updatePageInfo
    if pc_page_info then
        function PathChooser:updatePageInfo(...)
            local result = pc_page_info(self, ...)
            if self._fern_pager then onePager(self) end
            return result
        end
    end
    local pc_genItemTable = PathChooser.genItemTable
    function PathChooser:genItemTable(dirs, files, path)
        local items = pc_genItemTable(self, dirs, files, path)
        for _i, item in ipairs(items) do
            if item.path and item.path:sub(-2) == "/." then
                item.text, item.bold, item._fern_choose = _("Choose this folder"), true, true
            end
        end
        return items
    end
    -- "Choose this folder" chooses on a tap. A file keeps the stock
    -- confirmation: callers (cloud upload, open with) act on it at once.
    local select = PathChooser.onMenuSelect
    function PathChooser:onMenuSelect(item)
        local path = item.path or ""
        if path:sub(-2) == "/." and self.select_directory then
            local confirm = self.onConfirm
            UIManager:close(self)
            if confirm then confirm(ffiUtil.realpath(path:sub(1, -3)) or path:sub(1, -3)) end
            return true
        end
        return select(self, item)
    end
end

return true
