-- run-host: {repo} {stock}
--[[
Kobo menu panel: menu search, closed-panel updates, the stock fallback and
off switch, per-open work (one build, cached covers and media-overlay checks).

Usage: luajit tests/kobo-menu-panel-safety.lua <repo root> <stock koreader root>
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
-- Hardcover needs the stock color methods when it paints the binding.
package.loaded["ffi/blitbuffer"] = nil
package.loaded["ffi/util"].idiv = function(a, b) return math.floor(a / b) end
require("ffi/blitbuffer")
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

for _, name in ipairs{ "apps/cloudstorage/cloudstorage", "apps/filemanager/filemanagersetdefaults",
    "apps/filemanager/filemanagerutil", "cache", "fontlist", "pluginloader", "readhistory",
    "ui/widget/booklist", "ui/widget/doublespinwidget", "ui/widget/filechooser", "ui/widget/keyvaluepage",
    "ui/widget/spinwidget", "ui/widget/multiconfirmbox" } do
    package.loaded[name] = setmetatable({}, { __index = function() return function() end end })
end
-- TouchMenu:search lowercases labels.
rawset(package.loaded["ffi/utf8proc"], "lowercase", function(text) return text:lower() end)
local InputContainer = require("ui/widget/container/inputcontainer")
local FileManager = InputContainer:extend{ name = "filemanager" }
function FileManager:onClose() UI:close(self) return true end
local ReaderUI = InputContainer:extend{ name = "reader" }
function ReaderUI:onClose() self.document = nil UI:close(self) return true end
package.loaded["apps/filemanager/filemanager"] = FileManager
package.loaded["apps/reader/readerui"] = ReaderUI
local ConfigDialog = package.loaded["ui/widget/configdialog"]
function ConfigDialog:new(o) local d = env.WidgetContainer:new(o) function d.onShowConfigPanel() end return d end

-- Count widget builds and frees.
local counts = {}
for _, n in ipairs{ "iconwidget", "textwidget", "imagewidget" } do
    local class = package.loaded["ui/widget/" .. n]
    local new = class.new
    class.new = function(self, o) counts[n] = (counts[n] or 0) + 1 return new(self, o) end
end

local StatusBar = env.WidgetContainer:extend{}
function StatusBar.height() return 129 end
function StatusBar:getSize() return Geom:new{ w = 1264, h = 129 } end
function StatusBar:paintTo() end
function StatusBar:free() self.freed = true end
local bars = {}
local bar_new = StatusBar.new
function StatusBar:new(o) local bar = bar_new(self, o) bars[#bars + 1] = bar return bar end
package.loaded.kobo_reader_chrome = { StatusBar = StatusBar, StatusPopups = {},
    isHome = function(chooser) return chooser.path == "/home" end, goHome = function() end }

-- Book info: count cover decodes and frees.
local decodes, freed = 0, 0
package.loaded.bookinfomanager = { getBookInfo = function(_, path, cover)
    decodes = decodes + 1
    return { title = "Title", authors = "Author", has_cover = cover and true or false,
        cover_bb = cover and {
            getWidth = function() return 600 end, getHeight = function() return 900 end,
            free = function() freed = freed + 1 end,
        } or nil }
end }
G_reader_settings:saveSetting("lastfile", root .. "/LICENSE")

local FileManagerMenu = require("apps/filemanager/filemanagermenu")
local ReaderMenu = require("apps/reader/modules/readermenu")
local ReaderConfig = require("apps/reader/modules/readerconfig")
local stock_fm_swipe = FileManagerMenu.onSwipeShowMenu
env.load("2-kobo-menu-panel.lua")

local W, H = 1264, 1680
local function ges(kind, x, y, direction)
    return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, direction = direction, time = 0 }
end

local function newHome()
    UI:reset()
    local fm = FileManager:new{ file_chooser = { path = "/home" } }
    fm.menu = FileManagerMenu:new{ ui = fm }
    fm.menu.tab_item_table = env.tree("filemanager", {})
    fm.menu:initGesListener()
    fm[1] = fm.menu
    UI:show(fm)
    return fm
end

local function newReader(kind, plugin)
    UI:reset()
    local doc = env.document(kind or "cre")
    local reader = ReaderUI:new{ document = doc.document, keyselection = { stopHighlightIndicator = function() end },
        audiobook = plugin }
    reader.menu = ReaderMenu:new{ ui = reader }
    reader.menu.tab_item_table = env.tree("reader", {})
    reader.menu:initGesListener()
    reader.config = ReaderConfig:new{ ui = reader, document = doc.document, configurable = doc.document.configurable }
    reader[1], reader[2] = reader.menu, reader.config
    UI:show(reader)
    return reader
end

local function openHome(fm)
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    return fm._kobo_panel
end

-- A gesture failure keeps its original stack and releases the temporary refresh handler.
do
    local panel = openHome(newHome())
    local function failDuringGesture() error("gesture failed") end
    local failing = { handleEvent = function() failDuringGesture() end }
    local setDirty = UI.setDirty
    panel.refinePressRefreshes(failing)
    local ok, message = pcall(failing.handleEvent, failing, Event:new("Gesture", ges("tap", 30, 30)))
    check(not ok and message:find("gesture failed", 1, true)
        and message:find("failDuringGesture", 1, true), "gesture errors retain the failing stack frame")
    check(UI.setDirty == setDirty and failing._last_press == nil, "the refresh handler is restored after an error")
    panel:closeMenu()
end

-- Menu search uses the native dialog and opens results in the panel.
do
    local fm = newHome()
    local panel = openHome(fm)
    local InputDialog = require("ui/widget/inputdialog")
    local keyboard_shown = false
    InputDialog.onShowKeyboard = function() keyboard_shown = true end
    UI:sendEvent(Event:new("ShowMenuSearch"))
    UI:runTicks()
    local dialog = UI.shown[#UI.shown]
    check(keyboard_shown and dialog.title == "Search menu entry", "Menu search opens the native input dialog")
    check(fm._kobo_panel == panel and UI:isWidgetShown(panel.show_parent), "Menu search keeps the panel")
    UI:close(dialog)
    check(#panel:search("cover image") == 0, "Menu search omits cover export")

    local results = panel:search("e")
    check(#results > 0, "the panel tree is searchable")
    local walked, errors = 0, 0
    for i = 1, math.min(#results, 60) do
        local path = results[i][3]
        local done, failure = pcall(function() panel:openMenu(path); panel:openMenu(path, true); UI:runTicks() end)
        if not done then
            errors = errors + 1
            io.stderr:write("  openMenu " .. path .. ": " .. tostring(failure) .. "\n")
        end
        if not fm._kobo_panel then panel = openHome(fm) end
        walked = walked + 1
    end
    check(errors == 0, "openMenu walks every search result path without error (" .. walked .. " paths)")
    -- A walked path shows the page holding the target row.
    local deep
    for _, r in ipairs(results) do if select(2, r[3]:gsub("%.", "")) >= 2 then deep = r break end end
    if deep then
        panel:openMenu(deep[3])
        local found = false
        for _, part in ipairs(panel.parts.rows) do
            local item = part.widget.item
            if item and (item.text_func and item.text_func() or item.text) == deep[1] then found = true end
        end
        check(found and #panel.item_table_stack > 0, "openMenu " .. deep[3] .. " shows " .. tostring(deep[1]))
    end
    panel:closeMenu()

    -- A background radio change can move a plain device action into the
    -- index that pointed to the disconnect alert submenu in search.
    panel = openHome(fm)
    local devices = {
        { text = "Disconnect alert", sub_item_table = { { text = "15 seconds" } } },
    }
    panel.tab_item_table[2] = { kobo_key = "settings", kobo_icon = "gear", kobo_caption = "Settings", {
        text = "Bluetooth settings", sub_item_table_func = function() return devices end,
    } }
    local result = assert(panel:search("15 seconds")[1])
    local calls = 0
    table.insert(devices, 1, { text = "Speaker", callback = function() calls = calls + 1 end })
    check(not panel:openMenu(result[3]) and calls == 0, "a stale search path never runs a device action")
    panel:switchMenuTab(1)
    panel:closeMenu()
end

-- The status popup opens the projected Screen settings directly. All of the
-- native Screen container's children may have been moved out into that page.
do
    local api = assert(package.loaded.kobo_menu_panel)
    for _, makeHost in ipairs({ newHome, newReader }) do
        local host = makeHost()
        local windows = #UI.shown
        check(api.openAt(host, "screen") == true, "Advanced screen settings opens the panel")
        check(#UI.shown == windows + 1, "the settings handoff shows exactly one window")
        local panel = host._kobo_panel
        check(panel and panel:pageTitle() == "Screen", "Advanced screen settings lands on Screen")
        check(panel and #panel.item_table_stack == 1,
            "Screen settings is reached without a second tap")
        if panel then
            panel:switchMenuTab(1)
            panel.openMenu = function() error("fixture: settings walk failed") end
            check(api.openAt(host, "screen") == false and not host._kobo_panel,
                "a failed settings walk leaves the caller free to show its fallback")
        end

        -- An empty host has no projected Screen settings, so the caller
        -- can fall back without showing any panel on the way there.
        host.menu.tab_item_table = {}
        check(api.openAt(host, "screen") == false and not host._kobo_panel,
            "missing projected page leaves the caller free to show its fallback")
    end
end

-- ── F10: a closed panel neither rebuilds nor refreshes ────────────────────
do
    local fm = newHome()
    local panel = openHome(fm)
    panel:closeMenu()
    UI.dirty, UI.ticks = {}, {}
    counts = {}
    panel:updateItems()
    panel:refreshSoon()
    UI:runTicks()
    check(#UI.dirty == 0, "updateItems on a closed panel queues no refresh")
    check(next(counts) == nil, "updateItems on a closed panel builds no widgets")
end

-- ── F8: one build per open ────────────────────────────────────────────────
do
    local fm = newHome()
    counts = {}
    local panel = openHome(fm)
    local built = counts.iconwidget or 0
    counts = {}
    panel:updateItems()
    local per_build = counts.iconwidget or 0
    check(per_build > 0 and built == per_build, "opening builds the rows once (" .. built .. " icons, "
        .. per_build .. " per build)")
    panel:closeMenu()
end

-- ── F9: the cover is decoded once per book and freed when replaced ───────
do
    decodes, freed = 0, 0
    local fm = newHome()
    for _ = 1, 3 do
        local panel = openHome(fm)
        check(panel ~= nil, "Home panel opens")
        panel:closeMenu()
    end
    check(decodes <= 1, "the last book's cover is decoded once for three opens, got " .. decodes)
    -- Two other books evict and free it.
    G_reader_settings:saveSetting("lastfile", root .. "/README.md")
    openHome(fm):closeMenu()
    G_reader_settings:saveSetting("lastfile", root .. "/KOBO-CUSTOMIZATIONS.md")
    openHome(fm):closeMenu()
    check(freed >= 1, "an evicted cover is freed")
    G_reader_settings:saveSetting("lastfile", root .. "/LICENSE")
end

-- ── F6: the media overlay check runs once per book ───────────────────────
do
    local checks = 0
    local plugin = { _init_ok = true, media_sync = { state = "stopped" } }
    function plugin:_hasMediaOverlays() checks = checks + 1 return true end
    for _ = 1, 3 do
        local reader = newReader("cre", plugin)
        reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
        local panel = reader._kobo_panel
        check(panel and panel.host == "reader", "reader panel opens")
        if panel then panel:closeMenu() end
    end
    check(checks == 1, "media overlays are checked once per book, got " .. checks)
end

-- Nit: the reader panel's status bar is freed on close.
do
    bars = {}
    local reader = newReader("cre")
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    reader._kobo_panel:closeMenu()
    check(#bars == 1 and bars[1].freed, "the panel's status bar is freed on close")
end

-- ── Press refreshes: a stepper tap repaints its row once, without a separate untint ──
local bb = setmetatable({}, { __index = function() return function() end end })
local function rowNamed(panel, label)
    for _, widget in ipairs(panel.widgets) do
        if widget.item and env.text(widget.item) == label then return widget end
    end
end
do
    local speed
    local plugin = { _init_ok = true, media_sync = { state = "playing", playback_bar = { playback_speed = 1.0,
        on_speed = function(v) speed = v end, _speedText = function() return "1×" end } } }
    function plugin:_hasMediaOverlays() return false end
    local reader = newReader("cre", plugin)
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    local panel = reader._kobo_panel
    panel:switchMenuTab(3)
    UI:runTicks()
    local container = panel.show_parent
    container:paintTo(bb, 0, 0)
    local row = rowNamed(panel, "Speed")
    check(row and row.plus_box, "the Audio tab has the Speed stepper")
    if row and row.plus_box then
        local x, y = row.dimen.x + row.plus_box.x + 2, row.dimen.y + row.plus_box.y + 2
        UI.dirty = {}
        container:handleEvent(Event:new("Gesture", ges("touch", x, y)))
        local tint = #UI.dirty
        container:handleEvent(Event:new("Gesture", ges("tap", x, y)))
        local untint = #UI.dirty - tint
        UI:runTicks()
        check(speed and math.abs(speed - 1.05) < 1e-9, "the + tap steps the speed")
        check(tint == 1, "the press tints once, got " .. tint)
        check(untint == 0, "the release adds no separate untint refresh, got " .. untint)
        check(#UI.dirty == 2, "one update refresh repaints the stepper, got " .. (#UI.dirty - tint))
        local last = UI.dirty[#UI.dirty]
        check(last and last.region and last.region.h == row.height, "the update refreshes only the Speed row")
        check(not panel._button_press, "no press is left down")

        container:paintTo(bb, 0, 0)
        row = rowNamed(panel, "Speed")
        local sleep = rowNamed(panel, "Sleep timer")
        check(sleep ~= nil, "the Audio tab has a Sleep timer row")
        if sleep then
            UI.dirty = {}
            container:handleEvent(Event:new("Gesture", ges("touch", x, sleep.dimen.y + 2)))
            container:handleEvent(Event:new("Gesture", ges("tap", x, row.dimen.y + row.height - 2)))
            UI:runTicks()
            local restored = UI.dirty[2]
            check(restored and restored.region and restored.region.y == sleep.dimen.y,
                "a release on the stepper restores the adjacent row that was tinted")
        end
    end
    panel:closeMenu()
end

-- Panel and press refreshes that include a cover are dithered.
do
    local fm = newHome()
    local captured = {}
    local setDirty = UI.setDirty
    function UI:setDirty(widget, mode, region)
        if type(mode) == "function" then
            local m, r, dither = mode()
            captured[#captured + 1] = { mode = m, region = r, dither = dither }
        end
        return setDirty(self, widget, mode, region)
    end
    local panel = openHome(fm)
    check(captured[#captured] and captured[#captured].dither == true, "the open refresh with the cover card is dithered")
    panel.show_parent:paintTo(bb, 0, 0)
    local card
    for _, widget in ipairs(panel.widgets) do if widget.item and widget.item.kobo_card then card = widget end end
    captured = {}
    local d = card and card.dimen
    if d then
        panel.show_parent:handleEvent(Event:new("Gesture", ges("touch", d.x + 20, d.y + math.floor(d.h / 2))))
        check(captured[1] and captured[1].dither == true, "the card's press tint refresh is dithered")
    end
    UI.setDirty = setDirty
    panel:closeMenu()
end

-- Gallery tones: row chevrons #51594c (soft), disabled glyphs from the -off set,
-- rail icons idle and active in their own tones (color rendering on).
do
    local function file(widget, pattern)
        for _, part in ipairs(widget.parts or {}) do
            local f = part.widget.file
            if f and f:match(pattern) then return f end
        end
    end
    local color = env.screen.isColorEnabled
    env.screen.isColorEnabled = function() return true end
    local fm = newHome()
    local panel = openHome(fm)
    panel:switchMenuTab(2)
    local row = rowNamed(panel, "Screen")
    check(row and file(row, "/soft/arrow%.svg$"), "row chevrons use the soft tone")
    local active, idle
    for _, widget in ipairs(panel.widgets) do
        if widget.caption_text == "Settings" then active = widget.glyph.file end
        if widget.caption_text == "Library" then idle = widget.glyph.file end
    end
    check(active and active:match("/rail%-active/gear%.svg$"), "the active rail icon is darker: " .. tostring(active))
    check(idle and idle:match("/rail/library%.svg$"), "idle rail icons use the rail tone: " .. tostring(idle))
    panel:closeMenu()
    env.screen.isColorEnabled = color
    -- A disabled row (narration controls while stopped) draws -off glyphs.
    local plugin = { _init_ok = true, media_sync = { state = "stopped" } }
    function plugin:_hasMediaOverlays() return false end
    local reader = newReader("cre", plugin)
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    panel = reader._kobo_panel
    panel:switchMenuTab(3)
    local speed_row, timer_row = rowNamed(panel, "Speed"), rowNamed(panel, "Sleep timer")
    check(speed_row and not speed_row.enabled and file(speed_row, "muted/speed%-off%.svg$")
        and file(speed_row, "muted/plus%-off%.svg$"), "a disabled stepper draws -off glyphs")
    check(timer_row and file(timer_row, "muted/arrow%-off%.svg$"), "a disabled row's chevron is -off")
    panel:closeMenu()
end

-- ── H1: a failing panel falls back to the stock menu; off switch ─────────
do
    local fm = newHome()
    local stock_shown = 0
    fm.menu.onShowMenu = function() stock_shown = stock_shown + 1 return true end
    -- Break the panel: the host's menu tree is not a table.
    fm.menu.tab_item_table = { "not a tab" }
    local ok, err = pcall(function()
        return fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    end)
    check(ok, "a failing panel does not raise: " .. tostring(err))
    check(stock_shown == 1, "a failing panel falls back to the stock top menu")
    check(fm._kobo_panel == nil and #UI.stack == 1, "no half-shown panel is left on screen")
    -- The bottom zone falls back to its stock meaning.
    local handled
    ok, err = pcall(function()
        handled = fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    end)
    check(ok and not handled, "a failing bottom swipe is left to stock: " .. tostring(err))
    -- Paint failures close the panel instead of recurring.
    fm.menu.tab_item_table = env.tree("filemanager", {})
    local panel = openHome(fm)
    local container = panel.show_parent
    panel.paintTo = function() error("paint broke") end
    ok = pcall(container.paintTo, container, {}, 0, 0)
    UI:runTicks()
    check(ok and not UI:isWidgetShown(container), "a paint error closes the panel")
end
do
    local fm = newHome()
    local stock_shown = 0
    fm.menu.onShowMenu = function() stock_shown = stock_shown + 1 return true end
    G_reader_settings:saveSetting("kobo_menu_panel_off", true)
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    check(fm._kobo_panel == nil and stock_shown == 1, "kobo_menu_panel_off keeps the stock Home menu")
    local reader = newReader("cre")
    local stock_config = 0
    reader.config.onShowConfigMenu = function() stock_config = stock_config + 1 return true end
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    check(reader._kobo_panel == nil, "kobo_menu_panel_off keeps the stock reader bottom menu")
    G_reader_settings:saveSetting("kobo_menu_panel_off", nil)
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, H - 30, "north")))
    check(reader._kobo_panel ~= nil, "the panel returns once the switch is cleared")
end
check(FileManagerMenu.onSwipeShowMenu ~= stock_fm_swipe, "the Home swipe hook is installed")

if failures > 0 then
    io.stderr:write(failures .. " safety failure(s)\n")
    os.exit(1)
end
print("kobo menu panel safety: ok")
