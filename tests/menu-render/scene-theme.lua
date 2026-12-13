-- Render scene: the theme (patches/KoboTheme.lua, Settings › Theme & colors).
-- Run with KOBO_RENDER_SCRIPT=scene-theme.lua, KOBO_RENDER_ICONS=<repo>/icons
-- (the Status Bar's marks) and KOBO_RENDER_SHELVES=<repo>/assets/home-backgrounds
-- (the Home shelf art). Scenes, by part:
--   pages    the Theme & colors pages
--   panels   the panel in several palettes and intensities, accents and
--            surfaces off, contrast boost, background tint, grayscale, night
--   scopes   the press highlight under each "where colors apply" scope
--   sheets   Home and reader sheets
--   home     Home shelves following the palette
--   bars     the reader's bars, the battery's Soft fill and the About dialog
-- A wrapper may set KOBO_THEME_PARTS = { pages = true, … } before this file to
-- render only those parts (parallel runs); unset, every part is rendered.
-- The Status Bar and the shelves are the real widgets. The reader footer is a
-- stock-like frame (progress bar and text) wrapped by the real footer hook, and
-- Home is composed from the real shelf painter and cover tiles.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local PARTS = rawget(_G, "KOBO_THEME_PARTS")
local function part(name) return not PARTS or PARTS[name] end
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
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")
step("uimanager")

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
local function scene(name, fn, ...)
    local done, failure = pcall(fn, name, ...)
    screen.bb:setInverse(0)
    screen.night_mode = false
    KOBO_COLOR = true
    if not done then print("KOBO_SCENE_ERROR " .. name .. " " .. tostring(failure)) end
end

-- ── Modules under test ──────────────────────────────────────────────────
local Kobo = dofile("/patches/KoboMenuPanel.lua")
Kobo.plan = dofile("/patches/kobo-menu-plan.lua")
local Theme = assert(package.loaded.kobo_theme, "the panel loads the theme")
local labels = dofile("/labels.lua")
step("panel module")

-- The Status Bar only observes these; no radio is read or changed here.
package.loaded["ui/network/manager"] = package.loaded["ui/network/manager"] or {}
package.loaded["ui/widget/networksetting"] = package.loaded["ui/widget/networksetting"] or {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local BAR_H = StatusBar.height()
step("status bar module")
local Stock = dofile("/patches/2-kobo-theme.lua")
Stock.wireBattery()
step("stock consumers")
local shelves_ok, shelves_error = pcall(dofile, "/patches/2-clean-library-grid.lua")
local Shelves = package.loaded.kobo_library_shelves
step("library grid " .. (shelves_ok and Shelves and "loaded" or ("failed " .. tostring(shelves_error))))
local HomeSheets = dofile("/patches/2-kobo-home-sheets.lua")
local ActionSheet = dofile("/patches/KoboActionSheet.lua")
step("sheets")

-- A look: theme settings by name, `accent_off = { parts }`, `soft = true`
-- for the battery's Soft fill. Everything else is the default.
local function look(settings)
    Theme.reset()
    Theme.batterySet("style", "inside")
    Theme.batterySet("contrast", "split")
    for name, value in pairs(settings or {}) do
        if name == "accent_off" then
            for _, accent in ipairs(value) do Theme.setAccent(accent, false) end
        elseif name == "soft" then
            Theme.batterySet("contrast", "soft")
        elseif not Theme.set(name, value) and Theme.get(name) ~= value then
            error("look: " .. name .. " refused")
        end
    end
end
-- Display mode for the next paint: color (default true) and night.
local function mode(opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night and true or false
    Theme.invalidate()
    if screen.bb:getWidth() ~= W then
        screen.bb:free()
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    end
    screen.bb:setInverse(opts.night and 1 or 0)
end

-- ── Underlays ───────────────────────────────────────────────────────────
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end, open = function() end }
local function statusBar(reader)
    local window = { handleEvent = function() end }
    local bar = StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = reader,
        back = function() end, search = function() end }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
end

-- A footer built like ReaderFooter:updateFooterContainer builds its own
-- (progress bar above the text, white frame), given with its progress bar to
-- the real footer hook.
local function footerFrame()
    local FrameContainer = require("ui/widget/container/framecontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local ProgressWidget = require("ui/widget/progresswidget")
    local Size = require("ui/size")
    local margin = screen:scaleBySize(10)
    local height = screen:scaleBySize(15)
    local progress = ProgressWidget:new{ width = W - 2 * margin, height = screen:scaleBySize(7), percentage = 0.37,
        ticks = { 12, 40, 77, 118, 160, 204, 251, 290 }, last = 318, tick_width = screen:scaleBySize(2) }
    local frame = FrameContainer:new{
        VerticalGroup:new{
            progress,
            VerticalSpan:new{ width = Size.span.vertical_default },
            CenterContainer:new{ dimen = Geom:new{ w = W, h = height },
                TextWidget:new{ text = "118 / 318  ·  37%  ·  Chapter 8  ·  2h 40m left",
                    face = Font:getFace("ffont", 14) } },
        },
        background = BB.COLOR_WHITE, bordersize = 0, padding = 0, padding_bottom = screen:scaleBySize(1),
    }
    Stock.colorFooter(frame, progress)
    return frame
end

local body_face = Font:getFace("NotoSerif-Regular.ttf", 22)
local lines = {
    "The shore was closer than it had seemed from the hill.",
    "She rested a hand on the gate and listened. In the",
    "stillness before dawn she heard the rain moving",
    "across the water.",
    "",
    "A narrow path followed the water. The gray stones",
    "shone in the light; somewhere across the bay a boat",
    "eased away from its mooring.",
}
local line_h, text_top = 74, 330
local function boxFor(row) return { x = 110, y = text_top + row * line_h - 6, w = 1040, h = 62 } end
-- `marks`: { { row, highlight color name }, … } painted as stock highlights are.
local function readerUnderlay(marks)
    screen.bb:fill(BB.COLOR_WHITE)
    for row = 0, 15 do
        local text = lines[row % #lines + 1]
        local t = TextWidget:new{ text = text, face = body_face }
        t:paintTo(screen.bb, 110, text_top + row * line_h)
        for _, mark in ipairs(marks or {}) do
            if mark[1] == row and text ~= "" then
                local color = KOBO_COLOR and BB.colorFromName(mark[2])
                local box = boxFor(row)
                if color and not screen.night_mode then
                    screen.bb:multiplyRectRGB(box.x, box.y, t:getSize().w, box.h, color)
                else
                    screen.bb:darkenRect(box.x, box.y, t:getSize().w, box.h, 0.2)
                end
            end
        end
        t:free()
    end
    statusBar(true)
    local footer = footerFrame()
    footer:paintTo(screen.bb, 0, H - footer:getSize().h)
    footer:free()
end

local cover = ImageWidget:new{ file = "/cover.jpg", width = 250, height = 383 }
cover:_render()
local cover_bb = cover._bb
local HOME_FOOT = 110
G_reader_settings:saveSetting("home_dir", "/home")
-- Home: the real shelf painter behind cover tiles, the Home Status Bar and a
-- white bottom bar. `shelf` is the Home background setting.
local function homeUnderlay(shelf)
    screen.bb:fill(BB.COLOR_WHITE)
    local height = H - BAR_H - HOME_FOOT
    local rows, cols, ledge = 3, 4, screen:scaleBySize(12)
    local gap, top = 2 * ledge, screen:scaleBySize(14)
    local item_h = math.floor((height - top - (rows - 1) * gap - ledge - screen:scaleBySize(10)) / rows)
    local left = screen:scaleBySize(30)
    G_reader_settings:saveSetting("library_home_background", shelf or "shelf-mono")
    local chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/home",
        inner_dimen = Geom:new{ w = W, h = height }, others_height = 0, nb_rows = rows,
        _library_shelf_ledge_height = ledge, _library_grid_left = left, _library_grid_top = top,
        item_height = item_h, _library_row_gap = gap }
    if Shelves then
        Shelves.paint(chooser, screen.bb, 0, BAR_H)
        local layer = chooser._library_background
        if layer then
            if layer.image then layer.image:free() end
            if layer.ledge then layer.ledge:free() end
        end
    end
    local cw, ch = cover_bb:getWidth(), cover_bb:getHeight()
    local span = math.floor((W - 2 * left - cols * cw) / (cols - 1))
    for row = 0, rows - 1 do
        for col = 0, cols - 1 do
            if not (row == rows - 1 and col > 1) then
                local x = left + col * (cw + span)
                local y = BAR_H + top + row * (item_h + gap) + item_h - ch
                screen.bb:blitFrom(cover_bb, x, y, 0, 0, cw, ch)
            end
        end
    end
    statusBar(false)
    screen.bb:paintRect(0, H - HOME_FOOT, W, HOME_FOOT, BB.COLOR_WHITE)
    screen.bb:paintRect(0, H - HOME_FOOT, W, 2, BB.COLOR_GRAY)
    local foot = TextWidget:new{ text = "↑   ⋯                                        1 / 1",
        face = Font:getFace("cfont", 17) }
    foot:paintTo(screen.bb, 40, H - 72)
    foot:free()
end
local function underlay(host, opts)
    if host == "home" then homeUnderlay(opts and opts.shelf) else readerUnderlay(opts and opts.marks) end
end

-- ── Panel scenes ────────────────────────────────────────────────────────
local toggles = { reverse_sorting = true, sort_mixed = true, charging_led = true, vertical_swipe = true,
    keep_alive = true, color_rendering = true }
local function fakeTree()
    local ids = {}
    for id in pairs(labels) do ids[#ids + 1] = id end
    table.sort(ids)
    local tab = {}
    for _, id in ipairs(ids) do
        local item = { id = id, text = labels[id], callback = function() end, hold_callback = function() end }
        if toggles[id] then
            local on = true
            item.checked_func = function() return on end
            item.callback = function() on = not on end
        end
        tab[#tab + 1] = item
    end
    tab[#tab + 1] = { id = "exit", text = "Exit", callback = function() end }
    return { tab }
end

local current = {}
local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
local function currentPanel() return current.panel end
G_reader_settings:saveSetting("lastfile", "/cover.jpg")
package.loaded.bookinfomanager = { getBookInfo = function() return { title = "Tides of Verdance",
    authors = "E. L. Fernsby", has_cover = true, cover_bb = cover_bb } end }
local home_ui = {}
local Configurable = require("frontend/configurable")
local CreOptions = require("ui/data/creoptions")
local configurable = Configurable:new()
configurable:loadDefaults(CreOptions)
function configurable:getValue(name) return self[name] end
local cre_ui = {
    document = { configurable = configurable, file = "/cover.jpg" },
    config = { options = CreOptions },
    font = { font_face = "Bookerly" },
    doc_props = { display_title = "Tides of Verdance" },
    audiobook = { _init_ok = true, _hasMediaOverlays = function() return true end,
        media_sync = { state = "paused", playback_bar = { chapter_title = "Chapter 8", playback_speed = 1.0,
            _speedText = function() return "1×" end } },
        getSleepTimerRemaining = function() return 0 end },
}

local function openPanel(host, tab_index, path)
    local ui = host == "home" and home_ui or cre_ui
    local tabs_fn = host == "home" and Screens.home(ui) or Screens.reader(ui, currentPanel)
    local holder = {}
    local tabs, exit_item = Kobo.build(host, ui, fakeTree(), { tabs = tabs_fn,
        panel_ref = function() return holder.panel end })
    local panel = Kobo.Panel:new{ host = host, ui = ui, top = BAR_H, tab_item_table = tabs, exit_item = exit_item,
        last_index = tab_index, not_shown = true }
    holder.panel = panel
    current.panel = panel
    panel.not_shown = nil
    panel.visible = true
    panel:switchMenuTab(tab_index)
    for _, title in ipairs(path or {}) do
        if type(title) == "function" then
            title(panel)
        else
            local found
            for _, item in ipairs(panel.item_table) do
                local text = item.text_func and item.text_func() or item.text
                if text == title then found = item break end
            end
            if not found then error("no row " .. title) end
            panel:onMenuSelect(found)
        end
    end
    return panel
end

-- opts: look, color, night, page, shelf, marks.
local function panelScene(name, host, tab_index, path, opts)
    opts = opts or {}
    look(opts.look)
    mode(opts)
    local panel = openPanel(host, tab_index, path)
    for _ = 2, opts.page or 1 do panel:onNextPage() end
    underlay(host, opts)
    panel:paintTo(screen.bb, 0, 0)
    screen.bb:setInverse(0)
    local d = panel.dimen
    print(string.format("KOBO_GEOM %s panel=%d,%d,%d,%d pages=%s/%s rows=%d", name, d.x, d.y, d.w, d.h,
        tostring(panel.page), tostring(panel.page_num), #panel.parts.rows))
    if d.y + d.h > H then error(name .. ": panel taller than the screen") end
    emit(name)
    local pages = panel.page_num or 1
    panel:freeWidgets()
    return pages
end
local THEME = { "Theme & colors" }
local function themePath(...)
    local path = { "Theme & colors" }
    for _, title in ipairs({ ... }) do path[#path + 1] = title end
    return path
end
-- The palette picker opens from the palette card, not from a row.
local function openPalettes(panel)
    for _, widget in ipairs(panel.widgets) do
        if widget.open then return widget.open() end
    end
    error("no palette card")
end

if part("pages") then
    local pages = 1
    scene("theme-page-main", function(name) pages = panelScene(name, "home", 2, THEME) end)
    for page = 2, pages do
        scene("theme-page-main-p" .. page, panelScene, "home", 2, THEME, { page = page })
    end
    pages = 1
    scene("theme-page-palettes", function(name) pages = panelScene(name, "home", 2, themePath(openPalettes)) end)
    for page = 2, pages do
        scene("theme-page-palettes-p" .. page, panelScene, "home", 2, themePath(openPalettes), { page = page })
    end
    scene("theme-page-intensity", panelScene, "home", 2, themePath("Intensity"))
    scene("theme-page-apply", panelScene, "home", 2, themePath("Where colors apply"))
    scene("theme-page-more-color", panelScene, "home", 2, themePath("More color"))
    scene("theme-page-night", panelScene, "home", 2, themePath("Grayscale & night"))
    scene("theme-page-night-palette", panelScene, "home", 2, themePath("Grayscale & night", "Night palette"))
    scene("theme-page-battery-style", panelScene, "home", 2, themePath("Battery style"))
    scene("theme-page-number-contrast", panelScene, "home", 2, themePath("Number contrast"))
    scene("theme-page-main-rose-strong", panelScene, "home", 2, THEME,
        { look = { palette = "rose", intensity = "strong" } })
    scene("theme-page-main-teal-vivid", panelScene, "reader", 4, { "Settings", "Theme & colors" },
        { look = { palette = "teal", intensity = "vivid", background = true, bars = true } })
    scene("theme-page-palettes-oak", panelScene, "home", 2, themePath(openPalettes),
        { look = { palette = "oak" }, shelf = "shelf-wood" })
    scene("theme-page-main-gray", panelScene, "home", 2, THEME,
        { look = { palette = "sky", intensity = "strong" }, color = false })
    scene("theme-page-main-night", panelScene, "home", 2, THEME,
        { look = { palette = "sky", intensity = "strong", night_hues = true }, night = true })
end

if part("panels") then
    local looks = {
        { "rose-soft", { palette = "rose", intensity = "soft" }, true },
        { "sky-medium", { palette = "sky", intensity = "medium" } },
        { "butter-strong", { palette = "butter", intensity = "strong" }, true },
        { "oak-medium", { palette = "oak", intensity = "medium" } },
        { "lavender-strong", { palette = "lavender", intensity = "strong" } },
        { "terracotta-vivid", { palette = "terracotta", intensity = "vivid" } },
        { "teal-vivid", { palette = "teal", intensity = "vivid" }, true },
        { "indigo-medium", { palette = "indigo", intensity = "medium" }, true },
    }
    scene("theme-panel-home-sage-medium", panelScene, "home", 1)
    scene("theme-panel-reader-sage-medium", panelScene, "reader", 2)
    for _, entry in ipairs(looks) do
        scene("theme-panel-home-" .. entry[1], panelScene, "home", 1, nil, { look = entry[2] })
        if entry[3] then scene("theme-panel-reader-" .. entry[1], panelScene, "reader", 2, nil, { look = entry[2] }) end
    end
    -- Accent toggles, soft surfaces, contrast boost.
    scene("theme-panel-home-rose-no-accents", panelScene, "home", 2, nil,
        { look = { palette = "rose", intensity = "strong", accent_off = { "icons", "rail", "checks", "labels" } } })
    scene("theme-panel-home-rose-no-surfaces", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong", surfaces = false } })
    scene("theme-panel-home-rose-settings", panelScene, "home", 2, nil,
        { look = { palette = "rose", intensity = "strong" } })
    scene("theme-panel-home-sky-boost", panelScene, "home", 1, nil,
        { look = { palette = "sky", intensity = "medium", contrast = true } })
    -- Background tint off and on.
    scene("theme-panel-home-sky-settings", panelScene, "home", 2, nil, { look = { palette = "sky" } })
    scene("theme-panel-home-sky-settings-wash", panelScene, "home", 2, nil,
        { look = { palette = "sky", background = true } })
    scene("theme-panel-reader-butter-wash", panelScene, "reader", 2, nil,
        { look = { palette = "butter", intensity = "strong", background = true } })
    -- Colored bars: the Status Bar above the panel, in the reader and at Home.
    scene("theme-panel-reader-rose-bars", panelScene, "reader", 2, nil,
        { look = { palette = "rose", intensity = "strong", bars = true } })
    scene("theme-panel-reader-sky-bars-wash", panelScene, "reader", 2, nil,
        { look = { palette = "sky", intensity = "medium", bars = true, background = true } })
    scene("theme-panel-home-rose-bars", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong", bars = true } })
    -- Grayscale and night.
    scene("theme-panel-home-rose-gray", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong" }, color = false })
    scene("theme-panel-reader-teal-gray", panelScene, "reader", 2, nil,
        { look = { palette = "teal", intensity = "vivid" }, color = false })
    scene("theme-panel-home-rose-night", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong" }, night = true })
    scene("theme-panel-home-rose-night-hues", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong", night_hues = true }, night = true })
    scene("theme-panel-home-night-palette-indigo", panelScene, "home", 1, nil,
        { look = { palette = "rose", intensity = "strong", night_hues = true, night_palette = "indigo" }, night = true })
    scene("theme-panel-reader-night-palette-indigo", panelScene, "reader", 2, nil,
        { look = { palette = "rose", intensity = "strong", night_hues = true, night_palette = "indigo" }, night = true })
end

-- ── Sheets ──────────────────────────────────────────────────────────────
local noop = function() end
local last_shown = {}
local show = UIManager.show
function UIManager:show(widget, ...)
    last_shown[#last_shown + 1] = widget
    return show(self, widget, ...)
end
local function closeShown()
    for i = #last_shown, 1, -1 do
        if UIManager:isWidgetShown(last_shown[i]) then UIManager:close(last_shown[i]) end
    end
    last_shown = {}
end

local sort_home = { sort_modes = {
    { "last_read", "Last read" }, { "title_asc", "Title A–Z" }, { "title_desc", "Title Z–A" },
    { "author", "Author A–Z" }, { "series", "Series order" }, { "recently_added", "Recently added" },
}, sortMode = function() return "last_read" end, setSortMode = noop }

local function passageSheet()
    local sheet = ActionSheet:new{
        title = "Selected passage", icon = "mark", quote = lines[1], quote_lines = 2,
        pairs = { { { text = "Highlight", callback = noop, id = "highlight" }, { text = "Add note", callback = noop } } },
        rows = {
            { text = "Look up", icon = "search", callback = noop, id = "lookup" },
            { text = "Translate", icon = "language", callback = noop },
            { text = "Play narration from here", icon = "play", callback = noop, id = "play" },
            { text = "Copy", icon = "copy", callback = noop },
            { text = "Follow link", icon = "link", callback = noop, enabled = false },
            { text = "More actions", icon = "ellipsis", page = { title = "Selection actions", rows = {} } },
        },
        anchor = function() return boxFor(0), true end,
    }
    UIManager:show(sheet)
    return sheet
end
local function sheetTarget(sheet, id)
    for _, target in ipairs(sheet.targets) do
        if target.id == id then
            local r = target.screen
            return Geom:new{ x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2), w = 0, h = 0 }
        end
    end
    error("no sheet target " .. id)
end
-- opts: look, color, night, press (a target id), shelf.
local function readerSheetScene(name, opts)
    opts = opts or {}
    look(opts.look)
    mode(opts)
    local sheet = passageSheet()
    local function paint()
        screen.bb:setInverse(opts.night and 1 or 0)
        readerUnderlay({ { 0, Theme.get("highlight") and Theme.highlightName() or "yellow" } })
        sheet:paintTo(screen.bb, 0, 0)
        screen.bb:setInverse(0)
    end
    paint()
    if opts.press then
        sheet:handleEvent(Event:new("Gesture", { ges = "touch", pos = sheetTarget(sheet, opts.press), time = 0 }))
        paint()
    end
    emit(name)
    closeShown()
end
local function homeSheetScene(name, opts)
    opts = opts or {}
    look(opts.look)
    mode(opts)
    local sheet = HomeSheets.showSort(sort_home)
    homeUnderlay(opts.shelf)
    sheet:paintTo(screen.bb, 0, 0)
    screen.bb:setInverse(0)
    emit(name)
    closeShown()
end

if part("sheets") then
    scene("theme-sheet-home-sage-medium", homeSheetScene)
    scene("theme-sheet-home-rose-strong", homeSheetScene, { look = { palette = "rose", intensity = "strong" } })
    scene("theme-sheet-home-teal-vivid-wash", homeSheetScene,
        { look = { palette = "teal", intensity = "vivid", background = true } })
    scene("theme-sheet-home-oak-wash", homeSheetScene,
        { look = { palette = "oak", intensity = "strong", background = true, shelves = true }, shelf = "shelf-mono" })
    scene("theme-sheet-home-rose-gray", homeSheetScene,
        { look = { palette = "rose", intensity = "strong" }, color = false })
    scene("theme-sheet-home-rose-night", homeSheetScene,
        { look = { palette = "rose", intensity = "strong" }, night = true })
    scene("theme-sheet-home-rose-night-hues", homeSheetScene,
        { look = { palette = "rose", intensity = "strong", night_hues = true }, night = true })
    scene("theme-sheet-reader-sage-medium", readerSheetScene)
    scene("theme-sheet-reader-rose-strong", readerSheetScene, { look = { palette = "rose", intensity = "strong" } })
    scene("theme-sheet-reader-sky-wash", readerSheetScene, { look = { palette = "sky", background = true } })
    scene("theme-sheet-reader-teal-vivid-wash", readerSheetScene,
        { look = { palette = "teal", intensity = "vivid", background = true, highlight = true } })
    scene("theme-sheet-reader-teal-gray", readerSheetScene,
        { look = { palette = "teal", intensity = "vivid" }, color = false })
    scene("theme-sheet-reader-teal-night-hues", readerSheetScene,
        { look = { palette = "teal", intensity = "vivid", night_hues = true }, night = true })
end

-- ── Scopes: the press highlight ─────────────────────────────────────────
local api
if part("scopes") then
    -- The gesture patch publishes show(): the panel in its real window, so the
    -- press runs through the real feedback path.
    local DataStorage = require("datastorage")
    local data_dir = DataStorage.getDataDir
    DataStorage.getDataDir = function() return "" end
    local StubBar = require("ui/widget/container/widgetcontainer"):extend{}
    function StubBar.height() return BAR_H end
    function StubBar:getSize() return Geom:new{ w = W, h = BAR_H } end
    function StubBar:paintTo() end -- the underlay draws the status bar
    package.loaded.kobo_reader_chrome = { StatusBar = StubBar, StatusPopups = {}, goHome = function() end,
        isHome = function() return true end }
    local patched, patch_error = pcall(dofile, "/patches/2-kobo-menu-panel.lua")
    DataStorage.getDataDir = data_dir
    api = package.loaded.kobo_menu_panel
    step("gesture patch " .. (patched and api and "loaded" or ("failed " .. tostring(patch_error))))

    local function panelPress(name, scope)
        look({ palette = "rose", intensity = "strong", press = scope })
        mode({})
        assert(api, "kobo_menu_panel.show is not published")
        home_ui._kobo_panel = nil
        api.show("home", home_ui, { tab_item_table = fakeTree() })
        local panel = home_ui._kobo_panel
        current.panel = panel
        panel:switchMenuTab(1)
        local container = panel.show_parent
        local function paint()
            homeUnderlay()
            container:paintTo(screen.bb, 0, 0)
        end
        paint()
        local x, y
        for _, widget in ipairs(panel.widgets) do
            local item = widget.item
            if item and (item.text_func and item.text_func() or item.text) == "Recently opened" then
                x, y = widget.dimen.x + math.floor(widget.dimen.w / 3), widget.dimen.y + math.floor(widget.dimen.h / 2)
            end
        end
        assert(x, "no Recently opened row")
        container:handleEvent(Event:new("Gesture", { ges = "touch", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
        assert(panel._button_press and panel._button_press.down, "press feedback did not start")
        paint()
        emit(name)
        panel:closeMenu()
    end
    for _, scope in ipairs({ "everywhere", "menus", "panel", "off" }) do
        scene("theme-scope-" .. scope .. "-panel", panelPress, scope)
        scene("theme-scope-" .. scope .. "-sheet", readerSheetScene,
            { look = { palette = "rose", intensity = "strong", press = scope }, press = "lookup" })
    end
    scene("theme-scope-everywhere-sheet-gray", readerSheetScene,
        { look = { palette = "rose", intensity = "strong" }, press = "lookup", color = false })
    scene("theme-scope-everywhere-sheet-pair", readerSheetScene,
        { look = { palette = "teal", intensity = "vivid" }, press = "highlight" })
end

-- ── Home shelves ────────────────────────────────────────────────────────
local function homeScene(name, opts)
    look(opts.look)
    mode(opts)
    homeUnderlay(opts.shelf)
    screen.bb:setInverse(0)
    emit(name)
end
if part("home") then
    scene("theme-home-default-mono", homeScene, { shelf = "shelf-mono" })
    scene("theme-home-default-wood", homeScene, { shelf = "shelf-wood" })
    scene("theme-home-palette-off-rose", homeScene, { shelf = "shelf-mono", look = { palette = "rose" } })
    scene("theme-home-rose-medium", homeScene, { shelf = "shelf-mono", look = { palette = "rose", shelves = true } })
    scene("theme-home-sky-vivid", homeScene, { shelf = "shelf-mono",
        look = { palette = "sky", intensity = "vivid", shelves = true } })
    scene("theme-home-teal-strong", homeScene, { shelf = "shelf-wood",
        look = { palette = "teal", intensity = "strong", shelves = true } })
    scene("theme-home-butter-soft", homeScene, { shelf = "shelf-mono-roomy",
        look = { palette = "butter", intensity = "soft", shelves = true } })
    scene("theme-home-oak-wood", homeScene, { shelf = "shelf-mono", look = { palette = "oak", shelves = true } })
    scene("theme-home-walnut-wood", homeScene, { shelf = "shelf-mono-grain",
        look = { palette = "walnut", shelves = true } })
    scene("theme-home-rose-gray", homeScene, { shelf = "shelf-mono", color = false,
        look = { palette = "rose", intensity = "strong", shelves = true } })
    scene("theme-home-rose-night", homeScene, { shelf = "shelf-mono", night = true,
        look = { palette = "rose", intensity = "strong", shelves = true } })
end

-- ── Reader bars, the battery's Soft fill and About ──────────────────────
local function readerScene(name, opts)
    look(opts.look)
    mode(opts)
    local marks = { { 1, "yellow" }, { 5, "blue" }, { 9, Theme.highlightName("sky") } }
    -- A new highlight takes the book's default color (the palette's with the option on).
    marks[#marks + 1] = { 13, Theme.highlightDefault("yellow", "yellow") }
    readerUnderlay(marks)
    screen.bb:setInverse(0)
    emit(name)
end
local function batteryStrip(name, opts)
    mode(opts)
    local palettes = { "sage", "rose", "sky", "butter", "lavender", "oak", "terracotta", "teal", "indigo", "plum" }
    local caption_h = 44
    local row_h = BAR_H + caption_h
    local canvas = BB.new(W, row_h * #palettes * 2, BB.TYPE_BBRGB32)
    canvas:setInverse(opts.night and 1 or 0)
    canvas:fill(BB.COLOR_WHITE)
    local main = screen.bb
    screen.bb = canvas
    local row = 0
    for _, level in ipairs({ "medium", "vivid" }) do
        for _, id in ipairs(palettes) do
            look({ palette = id, intensity = level, soft = true })
            Theme.invalidate()
            local window = { handleEvent = function() end }
            local bar = StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = true,
                back = noop, search = noop }
            local y = row * row_h
            local caption = TextWidget:new{ text = "Soft fill · " .. Theme.palettes[id].name .. " · " .. level,
                face = Font:getFace("cfont", 12) }
            caption:paintTo(canvas, 33, y + 4)
            caption:free()
            bar:paintTo(canvas, 0, y + caption_h)
            bar:free()
            row = row + 1
        end
    end
    screen.bb = main
    canvas:setInverse(0)
    emit(name, canvas)
    canvas:free()
end
local function aboutScene(name)
    look()
    mode({})
    local Fern = dofile("/patches/2-fern-name.lua")
    homeUnderlay("shelf-mono")
    Fern.showAbout()
    local dialog = last_shown[#last_shown]
    assert(dialog, "About did not open")
    dialog:paintTo(screen.bb, 0, 0)
    print("KOBO_ABOUT " .. Fern.aboutText():gsub("\n", " | "))
    print("KOBO_TITLE " .. tostring(require("apps/filemanager/filemanager").title))
    emit(name)
    closeShown()
end
if part("bars") then
    scene("theme-bars-off-default", readerScene, {})
    scene("theme-bars-rose-strong", readerScene, { look = { palette = "rose", intensity = "strong", bars = true } })
    scene("theme-bars-teal-vivid-highlight", readerScene,
        { look = { palette = "teal", intensity = "vivid", bars = true, highlight = true } })
    scene("theme-bars-oak-soft", readerScene, { look = { palette = "oak", intensity = "soft", bars = true } })
    scene("theme-bars-rose-gray", readerScene,
        { look = { palette = "rose", intensity = "strong", bars = true }, color = false })
    scene("theme-bars-rose-night", readerScene,
        { look = { palette = "rose", intensity = "strong", bars = true }, night = true })
    scene("theme-bars-rose-night-hues", readerScene,
        { look = { palette = "rose", intensity = "strong", bars = true, night_hues = true }, night = true })
    scene("theme-battery-soft", batteryStrip, {})
    scene("theme-battery-soft-night", batteryStrip, { night = true })
    scene("theme-about", aboutScene)
end
look()
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
