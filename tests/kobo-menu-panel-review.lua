-- run-host: {repo} {stock}
--[[
Kobo menu panel: regressions from the panel review, with the stock ReaderMenu,
ReaderConfig and the real stock ConfigDialog apply methods.

Usage: luajit tests/kobo-menu-panel-review.lua <repo root> <stock koreader root>

Covers: page crop (Manual, Semi-auto) leaves the crop frame on top; rotation
under a dialog does not reopen the panel; hold on a choice offers "Set default";
rows shown or hidden by another setting are current after Back; item.idx as
stock; hold on a disabled row that allows it; the PDF Audio tab; Rotation's
runtime value; the cover cache key; one refresh per value tap; the card glyph
and the Reflow & columns glyph.
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
-- The theme at Medium: the Sage look whose glyphs come from the generated icon
-- sets, as these checks expect; the default (Strong) tints glyphs at run time.
env.settings.kobo_theme_intensity = "medium"
if package.loaded.kobo_theme then package.loaded.kobo_theme.invalidate() end
local UI, Event, Geom = env.UI, env.Event, env.Geom

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- The real stock ConfigDialog (the environment stubs it): its widgets are inert.
for _, name in ipairs{ "ui/widget/buttonprogresswidget", "ui/widget/container/bottomcontainer",
    "ui/widget/fixedtextwidget", "ui/widget/toggleswitch", "ui/widget/focusmanager",
    "ui/widget/spinwidget", "ui/widget/doublespinwidget", "ffi/serpent" } do
    if not package.loaded[name] then
        local ok = pcall(require, name)
        if not ok then package.loaded[name] = env.WidgetContainer:extend{ kobo_stub = name } end
    end
end
package.loaded["ui/widget/configdialog"] = nil
local ConfigDialog = require("ui/widget/configdialog")
check(ConfigDialog.onMakeDefault and ConfigDialog.onConfigChoose, "stock ConfigDialog loaded")

for _, name in ipairs{ "apps/cloudstorage/cloudstorage", "apps/filemanager/filemanagersetdefaults",
    "apps/filemanager/filemanagerutil", "cache", "fontlist", "pluginloader", "readhistory",
    "ui/widget/booklist", "ui/widget/keyvaluepage", "ui/widget/multiconfirmbox" } do
    package.loaded[name] = setmetatable({}, { __index = function() return function() end end })
end
local InputContainer = require("ui/widget/container/inputcontainer")
local ReaderUI = InputContainer:extend{ name = "reader" }
function ReaderUI:onClose()
    self.document = nil
    UI:close(self)
    return true
end
package.loaded["apps/reader/readerui"] = ReaderUI
local FileManager = InputContainer:extend{ name = "filemanager" }
package.loaded["apps/filemanager/filemanager"] = FileManager

local ReaderMenu = require("apps/reader/modules/readermenu")
local ReaderConfig = require("apps/reader/modules/readerconfig")
env.load("2-kobo-menu-panel.lua")
local api = package.loaded.kobo_menu_panel
local Kobo = env.load("KoboMenuPanel.lua")
local W, H = 1264, 1680

local function top()
    local entry = UI.stack[#UI.stack]
    return entry and entry.widget
end

local function newReader(kind, plugin)
    UI:reset()
    local doc = env.document(kind or "cre")
    local reader = ReaderUI:new{ document = doc.document, keyselection = { stopHighlightIndicator = function() end } }
    reader.menu = ReaderMenu:new{ ui = reader }
    reader.menu.tab_item_table = env.tree("reader", {})
    reader.menu:initGesListener()
    reader.config = ReaderConfig:new{ ui = reader, document = doc.document, configurable = doc.document.configurable }
    reader[1], reader[2] = reader.menu, reader.config
    reader.audiobook = plugin
    -- On the device a document module stores each ConfigChange.
    function reader:onConfigChange(name, value) self.document.configurable[name] = value end
    UI:show(reader)
    return reader
end

local function byId(list, id)
    for _, item in ipairs(list) do if item.menu_item_id == id then return item end end
end
local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function texts(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = env.text(item) or (item.kobo_widget and "(note)") or "?" end
    return table.concat(out, " | ")
end

-- ── Page crop: Manual and Semi-auto leave the crop frame on top ──────────
for _, mode in ipairs{ "Manual", "Semi-auto" } do
    local reader = newReader("kopt")
    local crop
    -- ReaderCropping:onPageCrop for the two framed modes: close the bottom
    -- menu, change the view's dimensions, then show the frame (stock order).
    function reader:onPageCrop(arg)
        if arg ~= "manual" and arg ~= "semi-auto" then return end
        self:handleEvent(Event:new("CloseConfigMenu"))
        self:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = H }))
        crop = env.WidgetContainer:new{ name = "bbox" }
        UI:show(crop)
        return true
    end
    check(api.show("reader", reader, reader.menu), mode .. ": panel opens")
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    local cropping = byId(panel.item_table, "kobo_option:trim_page")
    check(cropping, mode .. ": PDF Text tab has Cropping")
    panel:onMenuSelect(cropping)
    local choice = byText(panel.item_table, mode)
    check(choice, mode .. ": crop choice listed: " .. texts(panel.item_table))
    panel:onMenuSelect(choice)
    UI:runTicks()
    check(crop and top() == crop, mode .. ": the crop frame is on top")
    check(reader._kobo_panel == nil and not UI:isWidgetShown(panel.show_parent), mode .. ": the panel is closed")
    UI:runTicks()
    check(reader._kobo_panel == nil and top() == crop, mode .. ": the panel does not reopen over the crop frame")
end

do
    -- Rotation while a dialog covers the panel: it closes and stays closed.
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local dialog = env.WidgetContainer:new{ name = "dialog" }
    UI:show(dialog)
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = H, h = W }))
    UI:runTicks()
    check(not UI:isWidgetShown(panel.show_parent) and reader._kobo_panel == nil,
        "rotation under a dialog closes the panel without reopening it")
    check(top() == dialog, "the dialog stays on top")
    UI:close(dialog)
    -- On top, rotation still reopens it.
    api.show("reader", reader, reader.menu)
    local open = reader._kobo_panel
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = W, h = H }))
    UI:runTicks()
    check(reader._kobo_panel and reader._kobo_panel ~= open, "rotation on top reopens the panel")
    -- A profile that rotates and then closes the menu: the queued reopen is cancelled.
    local again = reader._kobo_panel
    reader:handleEvent(Event:new("SetDimensions", Geom:new{ w = H, h = W }))
    reader:handleEvent(Event:new("CloseConfigMenu"))
    UI:runTicks()
    check(reader._kobo_panel == nil or not UI:isWidgetShown(reader._kobo_panel.show_parent),
        "a close request after a rotation keeps the panel closed")
    check(again ~= nil, "the panel was open before the rotation")
    if reader._kobo_panel then reader._kobo_panel:closeMenu() end
end

do
    -- Other CloseConfigMenu senders (a profile, a reload) close the panel too.
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    reader:handleEvent(Event:new("CloseConfigMenu"))
    check(reader._kobo_panel == nil, "CloseConfigMenu closes the reader panel")
end

-- ── Hold on a choice: "Set default … to …?" ──────────────────────────────
do
    local reader = newReader("kopt")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    panel:onMenuSelect(byId(panel.item_table, "kobo_option:trim_page"))
    local choice = byText(panel.item_table, "Semi-auto")
    local shown = #UI.shown
    panel:onMenuHold(choice)
    local box = UI.shown[#UI.shown]
    check(#UI.shown == shown + 1 and box and box.ok_callback, "hold on a choice shows a confirmation")
    check(box and box.text == "Set default Cropping to semi-auto?", "confirmation text: " .. tostring(box and box.text))
    check(reader._kobo_panel == panel, "the panel stays open under the confirmation")
    if box and box.ok_callback then box.ok_callback() end
    check(env.settings.kopt_trim_page == 2, "Set as default stores the choice's value, got "
        .. tostring(env.settings.kopt_trim_page))
    env.settings.kopt_trim_page = nil
    panel:closeMenu()
    UI:runTicks()
end

-- ── Rows shown by another setting are current, here and after Back ──────
do
    local reader = newReader("kopt")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") ~= nil, "Zoom (Fit) shown while zooming to the page")
    -- Find the page that holds Zoom to (zoom_mode_genus).
    local function find(depth)
        if byId(panel.item_table, "kobo_option:zoom_mode_genus") then return true end
        if depth > 3 then return false end
        local list = {}
        for _, item in ipairs(panel.item_table) do list[#list + 1] = item end
        for _, item in ipairs(list) do
            if item.sub_item_table_func and not item.menu_item_id:match("^kobo_option:") then
                local before = #panel.item_table_stack
                panel:onMenuSelect(item)
                if #panel.item_table_stack > before then
                    if find(depth + 1) then return true end
                    panel:backToUpperMenu(true)
                end
            end
        end
        return false
    end
    check(find(0), "a page holds Zoom to")
    local group_depth = #panel.item_table_stack
    check(byId(panel.item_table, "kobo_option:zoom_overlap_h") == nil, "overlap hidden while zooming to the page")
    panel:onMenuSelect(byId(panel.item_table, "kobo_option:zoom_mode_genus"))
    panel:onMenuSelect(byText(panel.item_table, "Columns"))
    UI:runTicks()
    check(reader.document.configurable.zoom_mode_genus == 2, "Zoom to columns applied")
    panel:onBack()
    check(#panel.item_table_stack == group_depth, "Back returns to the group")
    check(byId(panel.item_table, "kobo_option:zoom_overlap_h") ~= nil,
        "after Back the group shows the overlap rows: " .. texts(panel.item_table))
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") == nil, "after Back the group hides Fit")
    while #panel.item_table_stack > 0 do panel:onBack() end
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") == nil,
        "the first screen hides Zoom (Fit): " .. texts(panel.item_table))
    check(panel.tab_item_table[2] == panel.item_table, "the rebuilt first screen is the tab")
    panel:switchMenuTab(2)
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") == nil, "switching back keeps the rebuilt tab")
    -- A change applied while this page is on screen rebuilds it in place on
    -- the next refresh (what an apply's update() asks for).
    reader.document.configurable.zoom_mode_genus = 4
    panel:configChanged()
    UI:runTicks()
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") ~= nil,
        "the page on screen is rebuilt after a change: " .. texts(panel.item_table))
    -- A change made deeper down, then leaving by the rail instead of Back:
    -- the tab comes back rebuilt.
    check(find(0), "a page holds Zoom to again")
    reader.document.configurable.zoom_mode_genus = 2
    panel:configChanged()
    UI:runTicks()
    panel:switchMenuTab(1)
    panel:switchMenuTab(2)
    check(#panel.item_table_stack == 0, "the rail opens the first screen")
    check(byId(panel.item_table, "kobo_option:zoom_mode_type") == nil,
        "after the rail the first screen hides Zoom (Fit): " .. texts(panel.item_table))
    check(panel.tab_item_table[2] == panel.item_table, "the rebuilt first screen is the tab")
    panel:closeMenu()
    UI:runTicks()
end

-- ── One refresh per value tap ────────────────────────────────────────────
do
    local reader = newReader("kopt")
    function reader:onPageCrop() return true end
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(2)
    panel:onMenuSelect(byId(panel.item_table, "kobo_option:trim_page"))
    UI:runTicks()
    UI.dirty = {}
    panel:onMenuSelect(byText(panel.item_table, "None"))
    UI:runTicks()
    check(reader.document.configurable.trim_page == 3, "None applied")
    local panel_refreshes = 0
    for _, d in ipairs(UI.dirty) do if d.widget == panel.show_parent then panel_refreshes = panel_refreshes + 1 end end
    check(panel_refreshes == 1, "a value tap refreshes the panel once, got " .. panel_refreshes)
    local choice = byText(panel.item_table, "None")
    check(choice and choice.checked_func(), "the chosen value is checked after the refresh")
    panel:closeMenu()
end

-- ── item.idx, as stock TouchMenu sets it ─────────────────────────────────
do
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(4)
    local list = panel.item_table
    local ok = #list > 2
    for i, item in ipairs(list) do if item.idx ~= i then ok = false end end
    check(ok, "every row has idx = its place in item_table")
    -- What presets.lua and the text editor plugin do on delete.
    local second, third = list[2], list[3]
    table.remove(panel.item_table, second.idx)
    panel:updateItems()
    check(panel.item_table[2] == third and third.idx == 2, "removing item_table[item.idx] removes that row")
    panel:closeMenu()
end

-- ── Hold on a disabled row ───────────────────────────────────────────────
do
    UI:reset()
    local held, helped = 0, 0
    local InfoMessage = package.loaded["ui/widget/infomessage"]
    local info_new = InfoMessage.new
    function InfoMessage:new(o) helped = helped + 1; return info_new(self, o) end
    local allowed = { text = "Allowed", enabled = false, allow_hold_when_disabled = true,
        hold_callback = function() held = held + 1 end, callback = function() end }
    local plain = { text = "Plain", enabled = false, help_text = "Why", hold_callback = function() held = held + 100 end,
        callback = function() end }
    local tabs = { Kobo.tab("t", "T", "type", "T", { allowed, plain }) }
    local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local rows = {}
    for _, widget in ipairs(panel.widgets) do if widget.item then rows[widget.item] = widget end end
    local function has_disabled_mark(row)
        for _, part in ipairs(row.parts) do
            if part.widget and tostring(part.widget.file):match("/muted/minus%-off%.svg$") then return true end
        end
        return false
    end
    check(has_disabled_mark(rows[allowed]) and has_disabled_mark(rows[plain]),
        "disabled text-only rows have a visible mark beside the label")
    rows[allowed]._painted, rows[plain]._painted = true, true
    rows[allowed]:onHoldSelect()
    check(held == 1 and helped == 0, "hold on a disabled row that allows it runs its hold")
    rows[plain]:onHoldSelect()
    check(held == 1 and helped == 1, "hold on another disabled row shows its help only")
    InfoMessage.new = info_new
    -- Option rows allow it where the bottom dialog's option name does.
    local reader = newReader("kopt")
    local item = Kobo.optionItem(function() return nil end, reader, "trim_page")
    check(item.allow_hold_when_disabled == true, "an option with a name hold allows it while disabled")
end

-- ── Rotation shows the screen's rotation (current_func) ──────────────────
do
    local reader = newReader("kopt")
    local option = Kobo.findOption(reader.config.options, "rotation_mode")
    -- The host screen has no rotation constants: give the option the device's four.
    local values, labels = option.values, option.labels
    option.values, option.labels = { 0, 1, 2, 3 }, { "↑ 0°", "→ 90°", "↓ 180°", "← 270°" }
    reader.document.configurable.rotation_mode = 3 -- stale stored value
    local item = Kobo.optionItem(function() return nil end, reader, "rotation_mode")
    local runtime = option.current_func()
    local index
    for i, v in ipairs(option.values) do if v == runtime then index = i end end
    -- (Host tables may lack the rotation labels: then the value itself shows.)
    local expected = tostring(option.labels and option.labels[index] or runtime):gsub("^%l", string.upper)
    check(runtime ~= 3, "the runtime rotation differs from the stale stored one")
    check(item.mandatory_func() == expected, "Rotation shows " .. expected .. ", got " .. item.mandatory_func())
    local checked = {}
    for _, choice in ipairs(item.sub_item_table_func()) do
        if choice.checked_func and choice.checked_func() then checked[#checked + 1] = choice.text end
    end
    check(#checked == 1 and checked[1] == expected, "the runtime rotation is the checked choice")
    option.values, option.labels = values, labels
end

-- ── PDF Audio tab (gallery) ──────────────────────────────────────────────
do
    local plugin = { _init_ok = true, media_sync = { state = "stopped" },
        _hasMediaOverlays = function() return false end,
        openAudioFile = function(self) self.opened = (self.opened or 0) + 1 end }
    local reader = newReader("kopt", plugin)
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(3)
    check(texts(panel.item_table) == "(note) | Open an audiobook file | Devices | Narration settings",
        "PDF Audio rows: " .. texts(panel.item_table))
    local note = panel.item_table[1].kobo_widget(panel, 600)
    check(note.height > 0 and note.enabled == false, "the note is a non-interactive paragraph")
    note:free()
    local open = panel.item_table[2]
    check(open.kobo_icon == "file-audio" and open.enabled_func(), "Open an audiobook file is enabled with the player")
    panel:onMenuSelect(open)
    check(plugin.opened == 1 and reader._kobo_panel == nil, "it closes the panel and opens the plugin's file picker")
    -- An EPUB keeps the player rows.
    local epub = newReader("cre", plugin)
    api.show("reader", epub, epub.menu)
    epub._kobo_panel:switchMenuTab(3)
    check(texts(epub._kobo_panel.item_table):match("^Speed | Sleep timer | Chapters"), "EPUB Audio keeps the player rows")
    epub._kobo_panel:closeMenu()
    -- Reflow & columns uses the gallery's Aa glyph.
    local pdf = newReader("kopt")
    api.show("reader", pdf, pdf.menu)
    local reflow = byText(pdf._kobo_panel.tab_item_table[2], "Reflow & columns")
    check(reflow and reflow.kobo_icon == "type", "Reflow & columns glyph is Aa (type)")
    pdf._kobo_panel:closeMenu()
end

-- ── The cover cache follows custom covers and metadata ───────────────────
do
    UI:reset()
    local lfs = package.loaded["libs/libkoreader-lfs"]
    local attributes = lfs.attributes
    local book = root .. "/AGENTS.md"
    local mtimes = { [book] = 100 }
    lfs.attributes = function(path, field)
        if field == "modification" then return mtimes[path] end
        return attributes(path, field)
    end
    local custom
    package.loaded.docsettings = {
        findCustomCoverFile = function() return custom end,
        findCustomMetadataFile = function() return nil end,
    }
    local calls, bbs = 0, {}
    package.loaded.bookinfomanager = { getBookInfo = function()
        calls = calls + 1
        local bb = { free = function(self) self.freed = true end }
        bbs[#bbs + 1] = bb
        return { title = "Book " .. calls, authors = "A", has_cover = true, cover_bb = bb }
    end }
    env.settings.lastfile = book
    local Screens = dofile(root .. "/patches/kobo-menu-screens.lua")(Kobo)
    local ui = { file_chooser = { path = "/home" } }
    local function card()
        local tabs = Kobo.build("home", ui, env.tree("filemanager", {}), { tabs = Screens.home(ui) })
        return tabs[1][1].kobo_card
    end
    local first = card()
    check(first and first.title == "Book 1" and calls == 1, "the card reads the book once")
    card()
    check(calls == 1, "an unchanged book is not read again")
    custom = "/books/x.sdr/cover.jpg"
    mtimes[custom] = 5
    check(card().title == "Book 2" and calls == 2, "a new custom cover is read")
    check(bbs[1].freed, "the replaced cover is freed")
    mtimes[custom] = 6
    check(card().title == "Book 3" and calls == 3, "a replaced custom cover is read")
    card()
    check(calls == 3, "unchanged again: cached")
    lfs.attributes = attributes
    package.loaded.docsettings, package.loaded.bookinfomanager = nil, nil
    env.settings.lastfile = nil
end

-- ── The card glyph uses the theme's icon accent ──────────────────────────
do
    UI:reset()
    local color = env.screen.isColorEnabled
    env.screen.isColorEnabled = function() return true end
    local card = { kobo_card = { label = "Continue reading", title = "T" }, callback = function() end }
    local tabs = { Kobo.tab("library", "Library", "library", "Library", { card }) }
    local panel = Kobo.Panel:new{ host = "home", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local glyph
    for _, widget in ipairs(panel.widgets) do
        if widget.item == card then glyph = widget.parts[#widget.parts].widget end
    end
    check(glyph and tostring(glyph.file):match("/green/arrow%.svg$"),
        "the card chevron is the accent glyph, got " .. tostring(glyph and glyph.file))
    panel:closeMenu()
    env.screen.isColorEnabled = color
end

-- ── Hardcover uses the panel's existing cover slot ─────────────────────
do
    UI:reset()
    local source = { getWidth = function() return 400 end, getHeight = function() return 900 end }
    local card = { kobo_card = { label = "Original narration", title = "Example book", cover = source } }
    local tabs = { Kobo.tab("audio", "Audio", "audio", "Audio", { card }) }
    local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local row
    for _, widget in ipairs(panel.widgets) do
        if widget.item == card then row = widget end
    end
    local part = assert(row, "book card is visible").parts[1]
    local cover, image = part.widget, part.widget[1]
    check(not part.framed and image.image == source and not image.image_disposable,
        "Hardcover supplies the binding for the panel's cached cover")
    check(cover.dimen.w == part.w and cover.dimen.h == part.h
        and image.width + cover.depth <= part.w and image.height + cover.rise <= part.h,
        "narrow cover and binding fit inside the panel slot")
    check(math.abs(image.width - image.height * 400 / 900) <= 1, "panel cover keeps its aspect ratio")
    env.settings.library_hardcover = false
    row:free()
    row:buildParts()
    local flat = row.parts[1]
    check(flat.framed and flat.widget.image == source and flat.w == part.w and flat.h == part.h,
        "the panel keeps the original flat cover and frame with Hardcover off")
    env.settings.library_hardcover = nil
    panel:closeMenu()
end

-- ── Syncing rows use the footer Sync's glyph, not refresh ───────────────
do
    for label, want in pairs{
        ["Progress sync"] = "sync", ["Storyteller sync"] = "sync", ["Sync now"] = "sync",
        ["Automatically sync"] = "sync", ["Sync on open and close"] = "sync", ["Pages before sync"] = "sync",
        ["Synchronize clock"] = "sync",
        -- Linked margins are a margin setting, not a sync.
        ["Sync T/B Margins"] = "margin",
        -- Refresh keeps its own words.
        ["Reconnect"] = "refresh", ["Restore defaults"] = "refresh", ["Check for update"] = "refresh",
    } do
        local got = Kobo.semanticIcon(label)
        check(got == want, label .. " glyph is " .. want .. ", got " .. tostring(got))
    end
end

if failures > 0 then
    io.stderr:write(failures .. " review regression failure(s)\n")
    os.exit(1)
end
print("Panel review regressions passed: page crop, rotation under a dialog, Set default, show_func rows after Back, "
    .. "item.idx, disabled hold, Rotation value, PDF Audio, cover cache, one refresh per tap, glyphs")
