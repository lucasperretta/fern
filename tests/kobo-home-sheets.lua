-- LuaJIT tests/kobo-home-sheets.lua <patches directory>
-- run-host: {patches}
-- Host checks for the Home contextual sheets. Widgets, files, accounts, sync and
-- downloads are stubs: nothing here touches a real file, network or device.
local patches = assert(arg[1], "usage: luajit tests/kobo-home-sheets.lua patches")
local mods = package.loaded

-- ── Widget and runtime stubs ────────────────────────────────────────────
local base = {}
function base:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
function base:new(o)
    o = self:extend(o)
    if o._init then o:_init() end
    if o.init then o:init() end
    return o
end
function base:getSize() return self.dimen or { w = self.width or 10, h = self.height or 10 } end
function base:free() self.freed = true end
function base:paintTo() end
function base:onCloseWidget() end
function base:handleEvent() end
local function class(extra)
    local c = base:extend{}
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

local geom = class()
function geom:new(o) return setmetatable(o or {}, { __index = self }) end
function geom:copy() return geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function geom:contains() return true end
function geom:intersect(o) return o end
function geom:intersectWith() return true end
geom.__index = geom

local input = class{ _init = function(self)
    self.ges_events = self.ges_events or {}
    self.key_events = self.key_events or {}
end }

local timers, dirty, shown = {}, {}, {}
local UIManager = {
    setDirty = function(_, widget, mode, region) dirty[#dirty + 1] = { widget = widget, mode = mode, region = region } end,
    scheduleIn = function(_, delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end,
    unschedule = function(_, fn)
        for i = #timers, 1, -1 do if timers[i].fn == fn then table.remove(timers, i) end end
    end,
    nextTick = function(_, fn) timers[#timers + 1] = { delay = 0, fn = fn } end,
    -- _window_stack follows the stock rule: a non-modal widget goes beneath modal ones.
    _window_stack = {},
    show = function(self, widget)
        shown[#shown + 1] = widget
        local stack = self._window_stack
        local at = #stack + 1
        if not widget.modal then
            while at > 1 and stack[at - 1].widget.modal do at = at - 1 end
        end
        table.insert(stack, at, { widget = widget })
        if widget.onShow then widget:onShow() end
    end,
    close = function(self, widget)
        for i = #self._window_stack, 1, -1 do
            if self._window_stack[i].widget == widget then table.remove(self._window_stack, i) end
        end
        for i = #shown, 1, -1 do
            if shown[i] == widget then
                table.remove(shown, i)
                widget:onCloseWidget()
                return
            end
        end
    end,
}
local function top() return shown[#shown] end
local function resetTimers() for i = #timers, 1, -1 do timers[i] = nil end end

local screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    getSize = function() return { w = 1264, h = 1680 } end,
    scaleBySize = function(_, n) return math.ceil(n * 1264 / 600) end,
    isColorEnabled = function() return true end }
local device = { screen = screen, hasKeys = function() return false end, hasKeyboard = function() return false end,
    canExecuteScript = function() return false end, input = { group = {} } }
local files = {}
mods["ffi/blitbuffer"] = {
    COLOR_WHITE = 255, COLOR_BLACK = 0, COLOR_GRAY = 128, COLOR_DARK_GRAY = 64,
    Color8 = function(v) return { gray = v } end,
    ColorRGB32 = function(r, g, b) return { r = r, g = g, b = b } end,
}
mods.device = device
mods["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
mods["ui/geometry"] = geom
mods["ui/gesturerange"] = class()
mods["ui/widget/focusmanager"] = input:extend{}
mods["ui/widget/container/inputcontainer"] = input
mods["ui/widget/container/widgetcontainer"] = class()
for _, name in ipairs({ "ui/widget/container/framecontainer", "ui/widget/container/centercontainer",
        "ui/widget/container/scrollablecontainer", "ui/widget/horizontalgroup", "ui/widget/verticalgroup",
        "ui/widget/horizontalspan", "ui/widget/verticalspan", "ui/widget/iconwidget", "ui/widget/imagewidget",
        "ui/widget/linewidget", "ui/widget/textwidget", "ui/widget/textboxwidget", "ui/widget/progresswidget",
        "ui/widget/container/bottomcontainer", "ui/widget/button", "ui/widget/overlapgroup" }) do
    mods[name] = class()
end
mods["ui/uimanager"] = UIManager
mods["libs/libkoreader-lfs"] = { attributes = function(path, field)
    if files[path] then return field == "mode" and "file" or 1 end
    local f = io.open(path)
    if f then f:close(); return "file" end
end }
mods["ffi/util"] = { template = function(text, ...)
    local values = { ... }
    return (text:gsub("%%(%d)", function(i) return tostring(values[tonumber(i)]) end))
end }
mods.gettext = function(text) return text end
mods["ui/widget/booklist"] = {
    getBookStatusString = function(status)
        return ({ reading = "Reading", abandoned = "On hold", complete = "Finished" })[status]
    end,
    hasBookBeenOpened = function(path) return files[path] == "opened" end,
    getDocSettings = function(path)
        return { readSetting = function(_, key)
            if key == "annotations" then return { {} } end
        end, path = path }
    end,
}
mods["document/documentregistry"] = { hasProvider = function() return true end }
mods["apps/filemanager/filemanagerbookinfo"] = { getDocProps = function() return { title = "Tides of Verdance",
    authors = "E. L. Fernsby" } end, extendProps = function(p) return p or {} end }
mods["ui/renderimage"] = {}
mods["apps/filemanager/filemanagerconverter"] = { isSupported = function() return false end }
local opened = {}
local util_calls = {}
mods["apps/filemanager/filemanagerutil"] = {
    openFile = function(_, path) opened[#opened + 1] = path end,
    genStatusButtonsRow = function(_, cb)
        return { { text = "Reading  ✓", enabled = false, callback = cb },
            { text = "On hold", callback = function() util_calls[#util_calls + 1] = "status" end },
            { text = "Finished", callback = function() util_calls[#util_calls + 1] = "status" end } }
    end,
    genBookInformationButton = function() return { text = "Book information", callback = function() end } end,
    genBookCoverButton = function() return { text = "Book cover", callback = function() end } end,
    genBookDescriptionButton = function() return { text = "Book description", callback = function() end } end,
    genResetSettingsButton = function() return { text = "Reset", callback = function() util_calls[#util_calls + 1] = "reset" end } end,
    genExecuteScriptButton = function() return { text = "Execute", callback = function() end } end,
}

-- Settings: the theme at Medium, the Sage look whose glyphs come from the
-- generated icon sets. The default (Strong) tints glyphs at run time, which
-- needs widgets these stubs do not provide; these checks are not about color.
local hardcover_enabled = true
G_reader_settings = {
    readSetting = function(_, key)
        if key == "kobo_theme_intensity" then return "medium" end
    end,
    isTrue = function() return false end,
    nilOrTrue = function(_, key) return key ~= "library_hardcover" or hardcover_enabled end,
}

-- Record every sheet row so order, labels, glyphs and states can be checked.
local Sheets = dofile(patches .. "/2-kobo-home-sheets.lua")
assert(mods.kobo_home_sheets == Sheets and Sheets.Sheet.kobo_sheet, "module registers itself")
local Sheet = Sheets.Sheet
local rows
local action = Sheet.action
local recorded_body
function Sheet:action(label, icon, callback, show_arrow, options)
    -- A page built again in the same rebuild (to align icon-less rows) records its rows once.
    if self.body ~= recorded_body then
        if recorded_body ~= nil and rows and #rows > 0 and rows.sheet == self then rows = {} end
        recorded_body = self.body
    end
    rows.sheet = self
    local button = action(self, label, icon, callback, show_arrow, options)
    rows[#rows + 1] = { label = label, icon = icon, arrow = show_arrow ~= false and button.disabled ~= true,
        enabled = not button.disabled, checked = options and options.checked, button = button,
        hold = button.ges_events.HoldActivate ~= nil }
    return button
end
local build = Sheet.rebuild
function Sheet:rebuild()
    rows = {}
    return build(self)
end
local function labels()
    local out = {}
    for i, row in ipairs(rows) do out[i] = row.label end
    return table.concat(out, " | ")
end
local function find(label)
    for _, row in ipairs(rows) do if row.label == label then return row end end
    error("no row " .. label .. " in " .. labels())
end
local function tap(label)
    local row = find(label)
    assert(row.enabled, label .. " is disabled")
    row.button:onActivate()
end

-- A wide cover fits in the same header slot with Hardcover on or off.
do
    local source = { getWidth = function() return 90 end, getHeight = function() return 45 end }
    local function coverSlot()
        local sheet = Sheet:new{ title = "Example book", header_book = true, header_cover = source,
            build = function(p) p:action("More actions", nil, function() end) end }
        return sheet, sheet.frame[1][1][2]
    end
    local sheet, slot = coverSlot()
    local w, h = sheet:u(31), sheet:u(47)
    local widget, image = slot[1], slot[1][1]
    assert(widget.dimen.w == w and widget.dimen.h == h and image.image == source)
    assert(image.width + widget.depth <= w and image.height + widget.rise <= h)
    assert(math.abs(image.width - 2 * image.height) <= 1, "wide header cover keeps its aspect ratio")
    hardcover_enabled = false
    sheet, slot = coverSlot()
    assert(slot.dimen.w == w and slot.dimen.h == h and slot[1].image == source,
        "turning Hardcover off shows the flat cover in the same slot")
    hardcover_enabled = true
end

-- The fallback book popup reserves its own slot for the same binding.
do
    local Popup = dofile(patches .. "/KoboPopup.lua")
    local source = { getWidth = function() return 90 end, getHeight = function() return 45 end }
    local function coverSlot()
        local popup = Popup:new{ title = "Example book", header_book = true, header_cover = source,
            build = function() end }
        return popup.frame[1][1][2], popup:u(44), popup:u(60)
    end
    local slot, w, h = coverSlot()
    local cover = slot[1]
    assert(cover.dimen.w == w and cover.dimen.h == h and cover[1].image == source)
    assert(cover[1].width + cover.depth <= w and cover[1].height + cover.rise <= h)
    hardcover_enabled = false
    slot = coverSlot()
    assert(slot.dimen.w == w and slot.dimen.h == h and slot[1].image == source)
    hardcover_enabled = true
end

-- ── Footer Sort: six choices, current checked, tap applies once ─────────
local Home = { sort_modes = {
    { "last_read", "Last read" }, { "title_asc", "Title A–Z" }, { "title_desc", "Title Z–A" },
    { "author", "Author A–Z" }, { "series", "Series order" }, { "recently_added", "Recently added" },
} }
local sort_mode, applied = "title_desc", {}
function Home:sortMode() return sort_mode end
function Home:setSortMode(mode) applied[#applied + 1] = mode end
-- The chosen row's check uses the theme's check tone, as the panel's list checks.
local check_tones, sheet_icon = {}, Sheet.icon
function Sheet:icon(name, size, tone)
    if name == "check" then check_tones[#check_tones + 1] = tostring(tone) .. "@" .. size end
    return sheet_icon(self, name, size, tone)
end
local sort_sheet = Sheets.showSort(Home)
Sheet.icon = sheet_icon
assert(#check_tones > 0, "the sort sheet draws a check")
for _, tone in ipairs(check_tones) do assert(tone == "check@18", "sort check tone " .. tone) end
assert(labels() == "Last read | Recently added | Title A–Z | Title Z–A | Author A–Z | Series order", labels())
assert(sort_sheet.title == "Sort books" and top() == sort_sheet)
-- The reader sheets' shadow, 2 units down, belongs to the refreshed and closed area.
do
    local b, size = sort_sheet:bounds(), sort_sheet.frame:getSize()
    assert(b.w == size.w and b.h == size.h + sort_sheet:u(2), "Home sheet bounds include the shadow")
    local shade = sort_sheet.colors.shadow
    assert(shade and shade.gray == math.floor(0.299 * 0xC9 + 0.587 * 0xCB + 0.114 * 0xC2 + 0.5),
        "the reader sheets' shadow color")
end
for _, row in ipairs(rows) do
    assert((row.checked == true) == (row.label == "Title Z–A") and not row.arrow)
end
tap("Author A–Z")
assert(#applied == 1 and applied[1] == "author" and top() == nil and Home.sort_sheet == nil)
assert(#timers == 0, "the sort sheet schedules nothing")

-- ── Plus menu at Home: selection mode ───────────────────────────────────
local calls = {}
local function spec(text, enabled, extra)
    local s = { text = text, enabled = enabled, callback = function() calls[#calls + 1] = text end }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end
local stock_plus = 0
local FileManager = mods["apps/filemanager/filemanager"]
assert(FileManager == nil, "no stock file manager in this host test")
local manager = { folder_shortcuts = { title = "Folder shortcuts" }, file_chooser = { _kobo_bottom_panel = {} } }
local function selectionButtons(count)
    local on = count > 0
    return "title", {
        { spec("Delete", on), spec("Move", on), spec("Copy", on) }, {},
        { spec("Reading", on), spec("On hold", on), spec("Finished", on) }, {},
        { spec("Reset", on), spec("Collections…", on) },
        { spec("Export highlights", on), spec("Bookmarks", on) }, {},
        { spec("Refresh cached book information", on) },
        { spec("Deselect all", on), spec("Select all files in folder", true) },
        { spec("Exit select mode", true), spec("Show selected files list", on) }, {},
        { spec("New folder", true), spec("Folder shortcuts", true) },
        { spec("Plugin bulk action", true) },
    }
end
function manager:getPlusDialogButtons() return selectionButtons(self.count) end
manager.selected_files, manager.count = { ["/Books/a.epub"] = true, ["/Books/b.epub"] = true }, 2
Sheets.showPlus(manager)
local sheet = top()
assert(manager.plus_dialog == sheet and sheet.title == "2 books selected")
assert(sheet.header_icon == "list-checks" and find("View selected books").icon == "list",
    "the selection header and View selected books use different glyphs")
assert(labels() == "Add to collection | Reading status | View selected books | Selection & file options", labels())
assert(find("Add to collection").arrow and find("Selection & file options").arrow)
tap("Reading status")
assert(sheet.title == "Reading status" and labels() == "Reading | On hold | Finished" and sheet.back)
tap("On hold")
assert(calls[#calls] == "On hold", "native status button (with its own bulk confirmation)")
sheet.back()
assert(sheet.title == "2 books selected" and sheet.focus_id == "Reading status")
tap("Selection & file options")
assert(labels() == "Select all files in folder | Deselect all | Highlights & bookmarks | Files & folders | "
    .. "Refresh book information | Reset document settings… | Plugin bulk action | Exit selection", labels())
tap("Files & folders")
assert(labels() == "Move… | Copy… | Folder shortcuts | New folder | Delete selected files…", labels())
-- Move… asks for the target folder first, then runs the native confirmation for that folder.
local picked, confirmed
mods["ui/widget/pathchooser"] = { new = function(_, o) picked = o; return { o = o } end }
local show_widget = mods["ui/uimanager"].show
mods["ui/uimanager"].show = function(ui, w, ...) if w.o then return end return show_widget(ui, w, ...) end
manager.file_chooser.path = "/Books"
function manager:showCopyMoveSelectedFilesDialog(close, folder) confirmed = { cut = self.cutfile, folder = folder, close = close } end
tap("Move…")
assert(picked and picked.path == "/Books" and picked.select_file == false and picked.title == "Move to",
    "Move… opens the folder chooser at the current folder")
assert(calls[#calls] ~= "Move", "the native Move (paste into the current folder) does not run")
picked.onConfirm("/Books/Sea")
assert(confirmed and confirmed.cut == true and confirmed.folder == "/Books/Sea", "the native confirmation, for the chosen folder")
tap("Copy…")
picked.onConfirm("/Books/Essays")
assert(confirmed.cut == false and confirmed.folder == "/Books/Essays")
mods["ui/uimanager"].show = show_widget
mods["ui/widget/pathchooser"] = nil
manager.showCopyMoveSelectedFilesDialog = nil
tap("Delete selected files…")
assert(calls[#calls] == "Delete", "Delete keeps the native confirmation callback")
sheet.back()
tap("Highlights & bookmarks")
assert(labels() == "Browse bookmarks | Export highlights", labels())
sheet.back(); sheet.back()
assert(sheet.title == "2 books selected" and not sheet.back)
-- Every native button is reachable exactly once across the pages.
local seen = {}
local function visit(open)
    if open then tap(open) end
    for _, row in ipairs(rows) do seen[row.label] = (seen[row.label] or 0) + 1 end
    if open then sheet.back() end
end
visit(); visit("Reading status"); tap("Selection & file options"); visit(); visit("Highlights & bookmarks")
visit("Files & folders"); sheet.back()
for _, label in ipairs({ "Add to collection", "View selected books", "Reading", "On hold", "Finished",
        "Select all files in folder", "Deselect all", "Refresh book information", "Reset document settings…",
        "Plugin bulk action", "Exit selection", "Browse bookmarks", "Export highlights", "Move…", "Copy…",
        "Folder shortcuts", "New folder", "Delete selected files…" }) do
    assert(seen[label] == 1, label .. " seen " .. tostring(seen[label]))
end
-- A native callback closes plus_dialog exactly like the stock dialog.
UIManager:close(manager.plus_dialog)
assert(top() == nil and manager.plus_dialog == nil)

-- Zero selected: direct actions are disabled, navigation remains where useful.
manager.selected_files, manager.count = {}, 0
Sheets.showPlus(manager)
sheet = top()
assert(sheet.title == "No books selected")
assert(not find("Add to collection").enabled and not find("Reading status").enabled
    and not find("View selected books").enabled and find("Selection & file options").enabled)
tap("Selection & file options")
assert(find("Select all files in folder").enabled and not find("Deselect all").enabled
    and not find("Highlights & bookmarks").enabled and find("Files & folders").enabled
    and not find("Reset document settings…").enabled and find("Exit selection").enabled)
local before = #calls
find("Deselect all").button:onActivate()
assert(#calls == before, "a disabled row ignores taps")
sheet:close()

-- Approved Home selection: one status tap, Undo, and live Select all/Deselect all.
do
    local BookList = mods["ui/widget/booklist"]
    local util = mods["apps/filemanager/filemanagerutil"]
    local old_doc = BookList.getDocSettings
    local a, b, c = "/Books/a.epub", "/Books/b.epub", "/Books/c.epub"
    local summaries = { [a] = { status = "reading", rating = 4, modified = "2026-01-01" } }
    local purged, writes, refreshes, grid_updates, bulk_confirmations = {}, 0, 0, 0, 0
    BookList.getBookStatus = function(file) return summaries[file] and summaries[file].status or "new" end
    BookList.getDocSettings = function(file)
        return {
            data = { doc_path = file, summary = summaries[file] },
            source_candidate = summaries[file] and "sidecar",
            readSetting = function(self, key) return self.data[key] end,
            saveSetting = function(self, key, value) self.data[key] = value end,
            delSetting = function(self, key) self.data[key] = nil end,
            flush = function(self) summaries[file] = self.data.summary end,
            purge = function(_, _, fields)
                assert(fields.doc_settings and not fields.custom_metadata_file and not fields.custom_cover_file)
                summaries[file], purged[file] = nil, true
            end,
        }
    end
    BookList.setBookInfoCacheProperty = function() end
    BookList.resetBookInfoCache = function() end
    util.getHomeFolder = function() return "/Books/" end
    util.saveSummary = function(doc, summary)
        writes = writes + 1
        summary.modified = "2026-01-02"
        doc:saveSetting("summary", summary)
        doc:flush()
    end
    local undo
    mods.kobo_undo = { show = function(spec) undo = spec.undo end }
    local initial = { [a] = true, [b] = true }
    local fm = { selected_files = initial, folder_shortcuts = { title = "Folder shortcuts" } }
    local chooser = {
        path = "/Books",
        updateItems = function() grid_updates = grid_updates + 1 end,
        refreshPath = function() refreshes = refreshes + 1 end,
    }
    fm.file_chooser = chooser
    function fm:getPlusDialogButtons()
        local count = 0
        for _ in pairs(self.selected_files) do count = count + 1 end
        local title, buttons = selectionButtons(count)
        for _, button in ipairs(buttons[3]) do
            button.callback = function() bulk_confirmations = bulk_confirmations + 1 end
        end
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
    Sheets.showPlus(fm)
    local selection = top()
    tap("Reading status")
    assert(not find("Reading").checked, "mixed selection has no check")
    tap("Finished")
    assert(top() == selection and selection.page == "status" and find("Finished").checked)
    assert(fm.selected_files == initial and writes == 2 and summaries[a].rating == 4
        and summaries[a].status == "complete" and summaries[b].status == "complete")
    assert(bulk_confirmations == 0 and refreshes == 0, "one tap changes status with no confirmation or grid refresh")
    assert(undo, "status changes offer Undo")
    undo()
    assert(summaries[a].status == "reading" and summaries[a].modified == "2026-01-01"
        and summaries[a].rating == 4 and summaries[b] == nil and purged[b],
        "Undo restores the old summary and removes only the new status-only sidecar")
    assert(not find("Finished").checked and top() == selection and refreshes == 0)
    selection.back()
    tap("Selection & file options")
    tap("Select all files in folder")
    assert(top() == selection and selection.page == "options" and selection.title == "3 books selected"
        and fm.selected_files[c] and not labels():find("Select all files in folder", 1, true))
    tap("Deselect all")
    assert(top() == selection and selection.title == "No books selected" and next(fm.selected_files) == nil
        and not labels():find("Deselect all", 1, true) and find("Select all files in folder").enabled)
    assert(grid_updates == 0 and refreshes == 0, "grid updates are held while the sheet stays")
    selection.back()
    assert(selection.page == "root" and not find("Reading status").enabled and not find("View selected books").enabled)
    selection:close()
    assert(top() == nil and fm.plus_dialog == nil and refreshes == 1, "close flushes one grid refresh")
    BookList.getDocSettings = old_doc
    BookList.getBookStatus, BookList.setBookInfoCacheProperty, BookList.resetBookInfoCache = nil, nil, nil
    util.getHomeFolder, util.saveSummary, mods.kobo_undo = nil, nil, nil
end

-- ── Plus menu at Home: Folder actions ───────────────────────────────────
manager.selected_files = nil
local held = 0
function manager:getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { spec("Select files", true) }, { spec("New folder", true) }, { spec("Paste", false) },
        { spec("Set as HOME folder", true) }, { spec("Go to HOME folder", true) },
        { spec("Open random document", true, { hold_callback = function() held = held + 1 end }) },
        { spec("Folder shortcuts", true) }, { spec("Add to folder shortcuts", true) },
        {}, { spec("Extract and cache book information", true) },
        { { text_func = function() return "Switch to SDCard" end, callback = function() end } },
        { spec("Registered folder action", true) },
    }
end
local reopened = 0
Sheets.showPlus(manager, { back = function() reopened = reopened + 1 end })
sheet = top()
assert(sheet.title == "Folder actions" and not sheet.header_detail)
assert(labels() == "New folder | Folder shortcuts | Add to folder shortcuts | Set as Home folder | Go to Home folder"
    .. " | Open random document | Extract book information | Select books | Paste | Switch to SDCard"
    .. " | Registered folder action", labels())
assert(not find("Paste").enabled and find("Open random document").hold)
for _, row in ipairs(rows) do assert(row.icon == "folder", row.label .. " uses the Folder actions glyph") end
find("Open random document").button:onHoldActivate()
assert(held == 1, "hold keeps the native unopened-only random document")
assert(sheet.back, "Folder actions returns to More")
sheet.back()
assert(reopened == 1 and top() == nil)

-- ── onShowPlusMenu routing: Home and the folders above it ──────────────
local FM = { onShowPlusMenu = function() stock_plus = stock_plus + 1; return true end }
mods["apps/filemanager/filemanager"] = FM
local recorded = package.loaded.kobo_home_sheets
package.loaded.kobo_home_sheets = nil
dofile(patches .. "/2-kobo-home-sheets.lua")
local away = { file_chooser = {}, folder_shortcuts = manager.folder_shortcuts, count = 0,
    getPlusDialogButtons = manager.getPlusDialogButtons }
FM.onShowPlusMenu(away)
assert(stock_plus == 0 and top() and top().kobo_sheet and away.plus_dialog == top(),
    "a folder above Home shows the same Folder actions sheet")
top():close()
local bare = {}
FM.onShowPlusMenu(bare)
assert(stock_plus == 1 and top() == nil, "without a file chooser the stock dialog is unchanged")
local home_manager = { file_chooser = { _kobo_bottom_panel = {} }, folder_shortcuts = manager.folder_shortcuts,
    getPlusDialogButtons = manager.getPlusDialogButtons }
FM.onShowPlusMenu(home_manager)
assert(stock_plus == 1 and top() and top().kobo_sheet and home_manager.plus_dialog == top())
top():close()
dofile(patches .. "/2-kobo-home-sheets.lua")
FM.onShowPlusMenu(bare)
assert(stock_plus == 2, "a reload does not wrap the handler twice")
-- Later sections use the recorded Sheet class.
package.loaded.kobo_home_sheets = recorded

-- ── Book hold: local and cloud ──────────────────────────────────────────
local Actions = assert(loadfile(patches .. "/storyteller-home/StorytellerBookActions.lua"))(patches .. "/storyteller-home")
files["/Books/Tides of Verdance.epub"] = "opened"
local toggled = 0
local collections_spec = spec("Collections…", true)
local book_manager = {
    collections = {
        genAddToCollectionButton = function() return collections_spec end,
        genExportHighlightsButton = function() return spec("Export highlights", true) end,
        genBookmarkBrowserButton = function() return spec("Bookmarks", true) end,
    },
    onToggleSelectMode = function(self) toggled = toggled + 1; self.selected_files = {} end,
    file_dialog_added_buttons = { function() return { spec("Ignore cover", true), spec("Refresh cached book information", true) } end },
    showDeleteFileDialog = function() calls[#calls + 1] = "delete dialog" end,
}
local chooser = { ui = book_manager, item_table = {}, updateItems = function() end, refreshPath = function() end }
local catalog = { title = "Tides of Ember", author = "E. L. Fernsby", uuid = "ruin" }
local job, failure = nil, nil
local cancels, starts = {}, 0
local controller = { state = {}, visible = function() return true end, hideSearchKeyboard = function() end,
    coverFor = function() end,
    resolveBook = function(_, uuid) return catalog, nil, job, failure end,
    startDownload = function() starts = starts + 1 end,
    cancelDownload = function(_, uuid, account, expected) cancels[#cancels + 1] = expected end,
}
local local_entry = { is_file = true, path = "/Books/Tides of Verdance.epub", text = "Tides of Verdance" }
assert(Actions.open(chooser, local_entry, controller))
sheet = top()
assert(sheet.kobo_sheet and sheet.title == "Tides of Verdance" and sheet.header_book)
assert(sheet.header_detail == "E. L. Fernsby", "on-device books show the author only")
assert(labels() == "Open book | Add to collection | Book details | Select books | More actions", labels())
assert(not find("Open book").arrow and find("More actions").arrow and find("Select books").arrow)
tap("Add to collection")
assert(calls[#calls] == "Collections…", "native collection picker")
tap("More actions")
assert(sheet.title == "Book actions" and sheet.back)
assert(labels() == "Reading status | Highlights & bookmarks | Files & folders | Cover & metadata", labels())
tap("Files & folders")
assert(sheet.title == "File actions")
assert(labels() == "Open with… | Rename… | Cut | Copy | Reset document settings… | Delete local book…", labels())
sheet.back()
tap("Cover & metadata")
assert(labels() == "Ignore cover | Refresh cached book information", labels())
sheet.back()
tap("Reading status")
assert(labels() == "Reading  ✓ | On hold | Finished", labels())
sheet.back(); sheet.back()
assert(sheet.title == "Tides of Verdance" and not sheet.back)
tap("Select books")
assert(toggled == 1 and book_manager.selected_files["/Books/Tides of Verdance.epub"] and top() == nil)
book_manager.selected_files = nil

local cloud_entry = { is_file = true, storyteller_book = catalog, storyteller_uuid = "ruin", text = "Tides of Ember" }
assert(Actions.open(chooser, cloud_entry, controller))
sheet = top()
assert(labels() == "Download book | Book details", labels())
assert(sheet.header_detail == "E. L. Fernsby · Storyteller")
tap("Download book")
assert(starts == 1, "Download is explicit and goes through the controller")
job = { progress_label = "36%" }
sheet:refresh()
assert(labels() == "Cancel download… | Book details", labels())
assert(sheet.header_detail == "Storyteller · Downloading 36%", sheet.header_detail)
tap("Cancel download…")
assert(sheet.title == "Cancel this download?" and labels() == "Keep downloading | Cancel download")
tap("Cancel download")
assert(cancels[1] == job, "cancel is scoped to the exact job")
tap("Cancel download…")
job = { progress_label = "40%" } -- a different transfer replaced it
sheet:refresh()
assert(labels() == "" and sheet.back, "a changed job cannot be canceled from the stale confirmation")
assert(#cancels == 1)
sheet.back()
job, failure = nil, "Couldn’t reach the server."
sheet:refresh()
assert(labels() == "Download book | Book details", "failed download offers Download again")
sheet:close()
job, failure = nil, nil

-- Reset the affected book's position through the sheet. Use a copy at every
-- open so the only persisted writes happen when the sidecar is flushed.
do
    local path, other_path = local_entry.path, "/Books/Unrelated.pdf"
    local BookList = mods["ui/widget/booklist"]
    local original_doc = BookList.getDocSettings
    local annotations = { { text = "Keep this highlight" }, { pos0 = 7 } }
    local original = {
        summary = { status = "complete", rating = 4, note = "Keep me" }, annotations = annotations,
        last_xpointer = "/body/p.7", last_percent = 0.66, last_page = 70, percent_finished = 1,
        font_size = 24, storyteller_book_uuid = "keep-link", narration_position = 908,
    }
    local other = { last_page = 9, percent_finished = 0.5 }
    local function copy(table_)
        local values = {}
        for key, value in pairs(table_) do values[key] = value end
        return values
    end
    local disk = { [path] = original, [other_path] = other }
    local fail, readback_mismatch, writes, refreshes = nil, nil, 0, 0
    local refreshed
    function BookList.getDocSettings(file)
        local values = copy(disk[file])
        return {
            source_candidate = "existing sidecar",
            readSetting = function(_, key) return values[key] end,
            saveSetting = function(_, key, value) values[key] = value end,
            delSetting = function(_, key) values[key] = nil end,
            flush = function(_, data, no_custom_metadata)
                assert(data == nil and no_custom_metadata and file == path)
                writes = writes + 1
                if fail then return end
                if not readback_mismatch then disk[file] = values end
                return "sidecar folder"
            end,
        }
    end
    function BookList.setBookInfoCache(file, doc)
        assert(file == path and doc:readSetting("percent_finished") == 0)
        refreshed = doc
    end
    local original_refresh = chooser.refreshPath
    chooser.refreshPath = function() refreshes = refreshes + 1 end
    local function confirmReset()
        assert(Actions.open(chooser, local_entry, controller))
        sheet = top()
        tap("More actions"); tap("Reading status"); tap("Reset reading progress…")
        assert(sheet.title == "Reset reading progress?")
        assert(labels() == "Keep progress | Reset reading progress", labels())
    end
    confirmReset()
    tap("Keep progress")
    assert(sheet.title == "Reading status" and writes == 0 and refreshed == nil)
    sheet:close()

    confirmReset()
    files[path] = nil
    tap("Reset reading progress")
    assert(writes == 0 and refreshed == nil and not labels():find("Reset reading progress", 1, true))
    sheet:close()
    files[path] = "opened"

    confirmReset()
    fail = true
    tap("Reset reading progress")
    assert(sheet.title == "Reset reading progress?" and writes == 1 and not refreshed and refreshes == 0)
    assert(disk[path] == original, "a write failure keeps the prior progress")
    fail, readback_mismatch = false, true
    tap("Reset reading progress")
    assert(sheet.title == "Reset reading progress?" and writes == 2 and not refreshed and refreshes == 0,
        "unverified progress never updates Home")

    readback_mismatch = false
    disk[path].font_size = 25
    tap("Reset reading progress")
    assert(top() == nil and writes == 3 and refreshed and refreshes == 1)
    local updated = disk[path]
    assert(updated.last_xpointer == nil and updated.last_page == nil and updated.last_percent == nil
        and updated.percent_finished == 0)
    assert(updated.summary.status == "reading" and updated.summary.rating == 4 and updated.summary.note == "Keep me")
    assert(updated.annotations == annotations and updated.font_size == 25
        and updated.storyteller_book_uuid == "keep-link" and updated.narration_position == 908)
    assert(disk[other_path] == other and other.last_page == 9)

    assert(Actions.open(chooser, local_entry, controller))
    sheet = top()
    tap("More actions"); tap("Reading status")
    assert(not labels():find("Reset reading progress…", 1, true), "a book at the beginning has nothing to reset")
    sheet:close()
    chooser.refreshPath = original_refresh
    BookList.getDocSettings, BookList.setBookInfoCache = original_doc, nil
end

-- Without the sheets patch the previous KoboPopup flow, with Back rows, is unchanged.
package.loaded.kobo_home_sheets = nil
assert(Actions.open(chooser, local_entry, controller))
local fallback = top()
local function control(id)
    for _, row in ipairs(fallback.layout) do
        for _, item in ipairs(row) do if item.id == id then return item end end
    end
    error("no control " .. id)
end
assert(not fallback.kobo_sheet and fallback.title == "Tides of Verdance")
control("More actions"):onActivate()
assert(fallback.title == "Book actions" and control("Back"))
control("Back"):onActivate()
assert(fallback.title == "Tides of Verdance")
fallback:close()
package.loaded.kobo_home_sheets = recorded

-- The sheets never create idle timers.
for _, t in ipairs(timers) do assert(t.delay == 0, "only next-tick refreshes") end
resetTimers()

-- ── Bottom panel: More, Sort and the Sync 700 ms success dismissal ──────
mods["ui/widget/container/bottomcontainer"] = class()
local Panel = assert(loadfile(patches .. "/kobo-bottom-panel.lua"))()
local buttons, button_widgets = {}, {}
local status, message, receipt = "ready", nil, nil
local refreshes = {}
local home = {
    serverBooksVisible = function() return true end, toggleServerBooks = function() end,
    sortMode = function() return "last_read" end, setSortMode = function() end, sort_modes = Home.sort_modes,
    catalogStatus = function() return status, message, receipt end,
    refresh = function(_, manual, reconnect, on_request)
        refreshes[#refreshes + 1] = true
        receipt = { n = #refreshes }
        status = "refreshing"
        on_request(receipt)
    end,
}
local panel_manager = { selected_files = nil, onToggleSelectMode = function() toggled = toggled + 1 end,
    folder_shortcuts = manager.folder_shortcuts, getPlusDialogButtons = manager.getPlusDialogButtons }
local content = {}
local panel_chooser = { [1] = { [1] = content }, ui = panel_manager, _storyteller_home = home, page = 1, page_num = 1,
    inner_dimen = geom:new{ w = 1264, h = 1680 }, custom_title_bar = {} }
panel_manager.file_chooser = panel_chooser
local screen_popup
local status_popups = { networkSettings = function(p) p:close() end,
    open = function(name, ui) screen_popup = name == "screen" and ui == panel_manager end }
assert(Panel.attach(panel_chooser, { at_home = true, height = 90, width = 1264, status_popups = status_popups,
    icon = function(n) return n end,
    button = function(name, cb) local b = mods["ui/widget/button"]:new{ icon = name, dimen = {} }
        buttons[name] = cb; button_widgets[name] = b; return b end }))
panel_chooser._kobo_bottom_panel = content[#content]
buttons.more()
sheet = top()
assert(sheet.kobo_sheet and sheet.title == "More")
assert(labels() == "Select books | Folder actions | Screen settings | Network settings", labels())
assert(find("Select books").arrow and find("Folder actions").arrow and not find("Screen settings").arrow)
assert(find("Screen settings").icon == "sun" and find("Network settings").icon == "wifi",
    "screen and network shortcuts have their own glyphs")
tap("Screen settings")
assert(screen_popup and not panel_manager._kobo_more_sheet, "Screen settings closes More and opens its popup")
buttons.more()
tap("Folder actions")
sheet = top()
assert(sheet.title == "Folder actions" and sheet.back and panel_manager.plus_dialog == sheet)
sheet.back()
assert(top().title == "More", "Back from Folder actions reopens More")
top():close()
buttons["arrow-down-wide-narrow"]()
assert(top().title == "Sort books" and #rows == 6)
top():close()
-- Sync: a success the popup requested dismisses after 700 ms; a cached success does not.
resetTimers()
buttons["refresh-cw"]()
local sync = top()
assert(sync and home.sync_popup == sync and #refreshes == 1, "an up-to-date catalog syncs again once")
status = "ready"
sync:rebuild()
assert(#timers == 1 and math.abs(timers[1].delay - 0.7) < 1e-9, "700 ms success dismissal")
-- The timed close never flashes, even where a plain close would (over a reader).
local saved_reader = package.loaded["apps/reader/readerui"]
package.loaded["apps/reader/readerui"] = { instance = {} }
timers[1].fn()
package.loaded["apps/reader/readerui"] = saved_reader
assert(top() == nil and home.sync_popup == nil)
assert(dirty[#dirty].mode == "ui", "the timed Sync close refreshes with ui, not flashui")
resetTimers()
status, receipt = "error", nil
buttons["refresh-cw"]()
sync = top()
sync:rebuild()
assert(#timers == 0 and top() == sync, "failures stay open")
sync:close()
-- The Sync badge (R80): only a problem that needs the user. A first network failure
-- ("unreachable", retried quietly) shows no badge; the Sync popup still says what failed.
local badge = button_widgets["refresh-cw"]
local function badgeFor(new_status, new_message)
    status, message, receipt = new_status, new_message, nil
    home.catalog_changed()
    return badge.warning
end
assert(badgeFor("ready") == false)
assert(badgeFor("unreachable", "Storyteller network request failed.") == false,
    "no badge after one network failure")
assert(badgeFor("refreshing") == false, "no badge while the quiet retry runs")
assert(badgeFor("error", "Storyteller network request failed.") == true,
    "the badge shows when the failure outlasts the retry")
assert(badgeFor("ready") == false, "a successful sync clears the badge")
assert(badgeFor("login", "Storyteller rejected the saved sign-in.") == true, "a sign-in error shows at once")
assert(badgeFor("error", "This account lacks permission to access this resource.") == true,
    "a permission error shows at once")
assert(badgeFor("error", "Storyteller returned HTTP 503.") == true, "a server reply error shows at once")
assert(badgeFor("unknown") == false and badgeFor("offline", "Wi-Fi is off.") == false,
    "Wi-Fi events clear the badge")
-- Tapping Sync shows the full status of a network failure, with a retry.
status, message = "unreachable", "Storyteller network request failed."
buttons["refresh-cw"]()
sync = top()
local shown_rows, shown_actions = {}, {}
sync.row = function(_, label, detail) shown_rows[#shown_rows + 1] = label .. (detail and " / " .. detail or "") end
sync.action = function(_, label) shown_actions[#shown_actions + 1] = label end
sync.before_rebuild(sync)
sync.build(sync)
assert(sync.header_icon == "book-action-warning", "the popup marks the failure")
assert(shown_rows[1] == "Couldn’t reach Storyteller / Storyteller network request failed.", shown_rows[1])
assert(shown_actions[1] == "Retry catalog sync", tostring(shown_actions[1]))
sync:close()
status, message = "ready", nil
home.catalog_changed()

-- ── Wave 2: glyphs, chevrons, intros, Back target and the Home band ────
package.loaded.kobo_home_sheets = recorded
local wave = { folder_shortcuts = { title = "Folder shortcuts" }, selected_files = { x = true },
    file_chooser = { _kobo_bottom_panel = { height = 150 },
        custom_title_bar = { dimen = { y = 0, h = 140 } } } }
function wave:getPlusDialogButtons() return selectionButtons(1) end
Sheets.showPlus(wave)
sheet = top()
assert(sheet.band.y == 140 and sheet.band.h == 1680 - 140 - 150, "between the status bar and the footer")
tap("Selection & file options")
assert(find("Select all files in folder").icon == "folder" and find("Deselect all").icon == nil)
tap("Files & folders")
for _, row in ipairs(rows) do assert(not row.arrow, row.label .. " has no chevron") end
assert(find("Move…").icon == nil and find("Copy…").icon == "copy" and find("Folder shortcuts").icon == "folder")
local back_control = sheet.layout[1][1]
assert(back_control.id == "back" and back_control.width >= math.floor(44 * 1264 / 500),
    "Back is at least 44 preview units wide")
sheet:close()
-- Without known insets the band still keeps 52 preview units clear at each edge.
wave.file_chooser.custom_title_bar, wave.file_chooser._kobo_bottom_panel = nil, {}
Sheets.showPlus(wave)
local margin = math.floor(52 * 1264 / 500 + 0.5)
assert(top().band.y == margin and top().band.h == 1680 - 2 * margin)
top():close()
assert(Sheets.semantic("Delete local book…") == "trash" and Sheets.semantic("Open with…") == nil
    and Sheets.semantic("Ignore cover") == "grid" and Sheets.semantic("Delete selected files…") == "folder"
    and Sheets.semantic("Remove from folder shortcuts") == "trash")

assert(Actions.open(chooser, local_entry, controller))
sheet = top()
assert(find("More actions").icon == "book-action-more", "mapped to the panel's ellipsis glyph by Sheet:icon")
assert(find("Add to collection").icon == "plus" and find("Book details").icon == "list"
    and find("Open book").icon == "book-action-book")
tap("More actions")
assert(find("Reading status").icon == "book-check" and find("Cover & metadata").icon == "grid")
tap("Files & folders")
assert(find("Open with…").icon == nil and find("Cut").icon == nil and find("Copy").icon == "copy"
    and find("Delete local book…").icon == "trash" and not find("Copy").arrow)
sheet.back()
tap("Cover & metadata")
assert(find("Ignore cover").icon == "grid" and find("Refresh cached book information").icon == nil)
sheet:close()

-- ── Behavior review: Back focus, disposal, icon-only and held plugin buttons ──
local function focused(p)
    local at = p.selected
    local item = at and p.layout[at.y] and p.layout[at.y][at.x]
    return p.focus_id, item and item.id
end
-- 1. Back lands on the row that opened the page (sheet path).
assert(Actions.open(chooser, local_entry, controller))
sheet = top()
tap("More actions")
sheet.back()
local id, item = focused(sheet)
assert(id == "More actions" and item == "More actions", "Back from Book actions focuses More actions")
tap("More actions"); tap("Files & folders")
sheet.back()
id, item = focused(sheet)
assert(sheet.title == "Book actions" and id == "Files & folders" and item == "Files & folders", tostring(id))
tap("Cover & metadata"); sheet.back()
assert(sheet.focus_id == "Cover & metadata")
sheet.back(); tap("Book details"); sheet.back()
assert(sheet.focus_id == "Book details")
sheet:close()
-- 1. The fallback popup's Back lands on its own row labels too.
package.loaded.kobo_home_sheets = nil
assert(Actions.open(chooser, local_entry, controller))
fallback = top()
control("More actions"):onActivate()
control("File actions"):onActivate()
assert(fallback.title == "File actions")
control("Back"):onActivate()
assert(fallback.title == "Book actions" and fallback.focus_id == "File actions")
control("Back"):onActivate()
assert(fallback.title == "Tides of Verdance" and fallback.focus_id == "More actions")
fallback:close()
package.loaded.kobo_home_sheets = recorded
-- 1. Back from Folder actions reopens More with Folder actions focused.
buttons.more()
tap("Folder actions")
top().back()
id, item = focused(top())
assert(top().title == "More" and id == "Folder actions" and item == "Folder actions")
-- 2. Home's disposal closes the footer More sheet and the plus_dialog sheet.
assert(panel_manager._kobo_more_sheet == top())
Sheets.closeAll(panel_manager)
assert(top() == nil and panel_manager._kobo_more_sheet == nil, "More closes with Home")
Sheets.showPlus(panel_manager)
assert(panel_manager.plus_dialog == top())
Sheets.closeAll(panel_manager)
assert(top() == nil and panel_manager.plus_dialog == nil, "Folder actions closes with Home")
local stock_dialog = { closed = 0, close = function(d) d.closed = d.closed + 1 end }
panel_manager.plus_dialog = stock_dialog
Sheets.closeAll(panel_manager)
assert(stock_dialog.closed == 0 and panel_manager.plus_dialog == stock_dialog, "a stock plus dialog is FileManager's")
panel_manager.plus_dialog = nil
-- 3. The floating Home folder closes with Home, as when a book opens (closeAll).
local folder_closed = 0
panel_manager._fern_folder = { close = function() folder_closed = folder_closed + 1 end }
Sheets.closeAll(panel_manager)
assert(folder_closed == 1 and panel_manager._fern_folder == nil, "the floating folder closes with Home")
Sheets.closeAll(nil)
-- 4. Icon-only plugin buttons keep a row, named by id (else icon).
local plugin_taps = 0
function manager:getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { spec("New folder", true) },
        { { id = "plugin_sync", icon = "appbar.sync", callback = function() plugin_taps = plugin_taps + 1 end },
          { icon = "appbar.tools", callback = function() plugin_taps = plugin_taps + 10 end } },
    }
end
Sheets.showPlus(manager)
assert(labels() == "New folder | plugin_sync | appbar.tools", labels())
tap("plugin_sync"); tap("appbar.tools")
assert(plugin_taps == 11)
top():close()
-- 5. A plugin row in file_dialog_added_buttons keeps its hold callback (and its icon-only id).
local plugin_held = 0
book_manager.file_dialog_added_buttons = { function()
    return { { text = "Plugin action", callback = function() end, hold_callback = function() plugin_held = plugin_held + 1 end },
        { id = "plugin_icon", icon = "appbar.tools", callback = function() end } }
end }
assert(Actions.open(chooser, local_entry, controller))
sheet = top()
tap("More actions"); tap("Cover & metadata")
assert(labels() == "Plugin action | plugin_icon", labels())
assert(find("Plugin action").hold and not find("plugin_icon").hold)
find("Plugin action").button:onHoldActivate()
assert(plugin_held == 1, "native hold callback forwarded")
sheet:close()
-- 6. No Cover & metadata row when no plugin supplies buttons for the book.
book_manager.file_dialog_added_buttons = { function() return {} end }
assert(Actions.open(chooser, local_entry, controller))
sheet = top()
tap("More actions")
assert(labels() == "Reading status | Highlights & bookmarks | Files & folders", labels())
sheet:close()

-- ── Final review fixes ──────────────────────────────────────────────────
-- 1. A hold-only plugin button on the book sheet: enabled, a no-op tap (it used
-- to pass false as the callback and crash in KoboPopup), its hold forwarded.
local hold_only = 0
book_manager.file_dialog_added_buttons = { function()
    return { { text = "Hold only", hold_callback = function() hold_only = hold_only + 1 end },
        { text = "No action" } }
end }
assert(Actions.open(chooser, local_entry, controller))
sheet = top()
tap("More actions"); tap("Cover & metadata")
assert(labels() == "Hold only | No action", labels())
assert(find("Hold only").enabled and find("Hold only").hold and not find("Hold only").arrow)
tap("Hold only")
assert(hold_only == 0 and top() == sheet and sheet.title == "Cover & metadata", "the tap does nothing")
find("Hold only").button:onHoldActivate()
assert(hold_only == 1, "hold reaches the plugin")
assert(not find("No action").enabled, "a button with neither callback is greyed out")
sheet:close()
-- A false callback passed straight to the sheet counts as none.
local direct = Sheet:new{ build = function(p)
    p:action("False tap", nil, false, false, { hold = function() hold_only = hold_only + 10 end })
    p:action("False only", nil, false)
end }
UIManager:show(direct)
assert(find("False tap").enabled and not find("False only").enabled)
tap("False tap")
find("False tap").button:onHoldActivate()
assert(hold_only == 11)
direct:close()

-- 2 and 6. Folder actions: hold-only rows are enabled with their hold; a disabled
-- row keeps its hold only with allow_hold_when_disabled; unnamed buttons get a row.
local holds = {}
local function note(name) return function() holds[#holds + 1] = name end end
function manager:getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { { text = "Hold-only folder action", hold_callback = note("hold") } },
        { { text = "Disabled with hold", enabled = false, allow_hold_when_disabled = true,
            callback = note("tap"), hold_callback = note("allowed") } },
        { { text = "Disabled hold", enabled = false, callback = note("tap"), hold_callback = note("dropped") } },
        { { callback = note("unnamed") } },
    }
end
Sheets.showPlus(manager)
sheet = top()
assert(labels() == "Hold-only folder action | Disabled with hold | Disabled hold | Unnamed action", labels())
assert(find("Hold-only folder action").enabled and find("Hold-only folder action").hold)
tap("Hold-only folder action")
find("Hold-only folder action").button:onHoldActivate()
assert(not find("Disabled with hold").enabled and find("Disabled with hold").hold)
find("Disabled with hold").button:onHoldActivate()
find("Disabled with hold").button:onActivate()
assert(not find("Disabled hold").enabled and not find("Disabled hold").hold)
tap("Unnamed action")
assert(table.concat(holds, ",") == "hold,allowed,unnamed", table.concat(holds, ","))
sheet:close()
-- 2. The selection Actions sheet keeps a hold-only plugin button too.
manager.selected_files, manager.count = { ["/Books/a.epub"] = true }, 1
function manager:getPlusDialogButtons()
    local title, buttons = selectionButtons(1)
    buttons[#buttons + 1] = { { text = "Bulk hold", hold_callback = note("bulk") } }
    return title, buttons
end
Sheets.showPlus(manager)
sheet = top()
tap("Selection & file options")
assert(find("Bulk hold").enabled and find("Bulk hold").hold)
find("Bulk hold").button:onHoldActivate()
assert(holds[#holds] == "bulk")
sheet:close()
manager.selected_files, manager.count = nil, nil

-- 3. A plugin row that shows a non-modal widget closes the sheet so the widget
-- surfaces; a modal dialog stays above the sheet, which stays open.
local function widget(modal) return { modal = modal, onCloseWidget = function() end } end
local picker, confirm, after = widget(false), widget(true), widget(false)
function manager:getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { { text = "Open picker", callback = function() UIManager:show(picker) end } },
        { { text = "Confirm", callback = function() UIManager:show(confirm) end } },
        { { text = "Close first", callback = function()
            UIManager:close(manager.plus_dialog)
            UIManager:show(after)
        end } },
        { { text = "Hold picker", hold_callback = function() UIManager:show(picker) end } },
    }
end
local stack = UIManager._window_stack
Sheets.showPlus(manager)
sheet = top()
tap("Open picker")
assert(not sheet.visible and manager.plus_dialog == nil and stack[#stack].widget == picker,
    "the picker is no longer hidden beneath the sheet")
UIManager:close(picker)
Sheets.showPlus(manager)
sheet = top()
tap("Confirm")
assert(sheet.visible and manager.plus_dialog == sheet and stack[#stack].widget == confirm, "modal confirmation")
UIManager:close(confirm)
tap("Close first")
assert(not sheet.visible and stack[#stack].widget == after)
UIManager:close(after)
Sheets.showPlus(manager)
sheet = top()
find("Hold picker").button:onHoldActivate()
assert(not sheet.visible and stack[#stack].widget == picker, "a held plugin row surfaces its widget too")
UIManager:close(picker)
assert(#stack == 0, "nothing left on the window stack")

-- 5. Row labels wrap to two lines at most and end in an ellipsis.
local long = string.rep("A very long plugin label ", 12)
function manager:getPlusDialogButtons() return "/mnt/onboard/Books", { { spec(long, true) } } end
Sheets.showPlus(manager)
local label_box
for _, item in ipairs(find(long).button[1][1][1]) do
    if item[1] and item[1].text == long then label_box = item[1] end
end
assert(label_box and label_box.height_overflow_show_ellipsis and label_box.height_adjust
    and label_box.height == 2 * math.floor(1.12 * label_box.face.size + 0.5), "two lines, then an ellipsis")
top():close()

-- 7. Night mode: neutral fills and ink glyphs, so the inverted sheet is not pink.
screen.night_mode = true
local night = Sheets.palette()
assert(night.night and not night.rgb and night.paper.gray and night.sage.gray, "gray fills at night")
assert(night.shadow.gray and night.shadow_rgb == nil, "a gray shadow at night")
function manager:getPlusDialogButtons() return "/mnt/onboard/Books", { { spec("New folder", true) } } end
Sheets.showPlus(manager)
assert(find("New folder").button[1][1][1][1].file:find("/ink/folder.svg", 1, true), "ink glyph at night")
top():close()
screen.night_mode = nil
assert(Sheets.palette().rgb and not Sheets.palette().night)
Sheets.showPlus(manager)
assert(find("New folder").button[1][1][1][1].file:find("/green/folder.svg", 1, true), "evergreen by day")
top():close()

-- 8. A progress tick rewrites only the heading's transfer line; a new job rebuilds.
resetTimers()
job = { progress_label = "10%" }
assert(Actions.open(chooser, cloud_entry, controller))
sheet = top()
local rebuilds = 0
sheet.rebuild = function(s) rebuilds = rebuilds + 1; return Sheet.rebuild(s) end
local detail_box = sheet.title_group[sheet.detail_index]
local size = detail_box:getSize()
detail_box.dimen = { x = 5, y = 6, w = size.w, h = size.h }
job.progress_label = "11%"
controller.book_changed("ruin")
controller.book_changed("ruin")
assert(#timers == 1, "ticks are coalesced")
timers[1].fn(); resetTimers()
assert(rebuilds == 0 and sheet.header_detail == "Storyteller · Downloading 11%", sheet.header_detail)
local last = dirty[#dirty]
assert(last.widget == sheet and last.region.x == 5 and last.region.y == 6 and last.region.h == size.h,
    "only the transfer line is refreshed")
local cancel_job = job
job = { progress_label = "12%" }
controller.book_changed("ruin")
timers[1].fn(); resetTimers()
assert(rebuilds == 1 and sheet.header_detail == "Storyteller · Downloading 12%", "another job rebuilds")
-- "Cancel download" rebuilds once, even when the cancel notifies the sheet.
local cancel = controller.cancelDownload
controller.cancelDownload = function(c, uuid, account, expected)
    cancel(c, uuid, account, expected)
    c.book_changed(uuid)
end
tap("Cancel download…")
rebuilds = 0
tap("Cancel download")
assert(cancels[#cancels] == job and cancel_job ~= job)
assert(rebuilds == 1 and #timers == 0, "one rebuild, nothing queued")
controller.cancelDownload = cancel
sheet:close()
job = nil

-- 8. "Select books" redraws the grid once, with or without Home's select-mode hook.
local redraws = 0
chooser.updateItems = function() redraws = redraws + 1 end
for _, hook in ipairs({ true, false }) do
    redraws = 0
    book_manager.onToggleSelectMode = function(self)
        self.selected_files = {}
        if hook then chooser:updateItems(1, true) end
    end
    chooser.item_table = { local_entry }
    local_entry.dim = nil
    assert(Actions.open(chooser, local_entry, controller))
    tap("Select books")
    assert(redraws == 1 and local_entry.dim and book_manager.selected_files[local_entry.path], tostring(redraws))
    assert(rawget(chooser, "updateItems") ~= nil and chooser.updateItems ~= nil)
    book_manager.selected_files = nil
end
chooser.item_table = {}

-- ── Tap outside a Home sheet closes it; a tap inside leaves it open ─────
do
    local closed = 0
    local probe = setmetatable({ frame = {}, visible = true,
        bounds = function() return { contains = function(_, p) return p.inside end } end,
        close = function() closed = closed + 1 end }, { __index = Sheet })
    assert(probe:onOutside(nil, { pos = { inside = true } }) == true and closed == 0, "a tap inside keeps the sheet")
    assert(probe:onOutside(nil, { pos = { inside = false } }) == true and closed == 1, "a tap outside closes the sheet")
end

-- ── U9: a row acts and the sheet stays (Sheets.stay) ───────────────────
do
    local closes, refreshes, held_runs = {}, 0, {}
    local stay_sheet = { visible = true, refresh = function() refreshes = refreshes + 1 end,
        closed = function() closes[#closes + 1] = "closed" end }
    local list = { refreshPath = function(_, arg) held_runs[#held_runs + 1] = arg end }
    local ui_close = UIManager.close
    local other = {}
    Sheets.stay(stay_sheet, function()
        UIManager:close(stay_sheet) -- the stock callback's own close
        UIManager:close(other)
        list:refreshPath("after")
    end, { { list, "refreshPath" } })
    assert(UIManager.close == ui_close, "stay puts UIManager.close back")
    assert(refreshes == 1, "the sheet rebuilds in place once")
    assert(#held_runs == 0 and rawget(list, "refreshPath") ~= nil, "the list refresh waits for the close")
    stay_sheet.closed()
    assert(held_runs[1] == "after" and closes[1] == "closed", "the held list refresh runs when the sheet closes")
end

print("PASS Home sheets: sort, selection pages and zero state, folder actions and hold, plus routing at Home and above it, Move to and Copy to folder choice, tap outside,"
    .. " local and cloud book sheets, exact-job cancel, More, Sync 700 ms dismissal, Sync badge only on a real issue, Back focus,"
    .. " disposal, icon-only and held plugin buttons, empty Cover & metadata, hold-only and unnamed buttons,"
    .. " surfacing non-modal plugin widgets, two-line labels, night palette, progress-only refresh,"
    .. " single rebuilds, rows that stay (U9)")
