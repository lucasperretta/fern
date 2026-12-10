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
local Geom
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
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
Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
step("uimanager")
local labels = dofile("/labels.lua")
local Kobo = dofile("/patches/KoboMenuPanel.lua")
Kobo.plan = dofile("/patches/kobo-menu-plan.lua")
step("panel module")
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")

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
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end

-- A stock-like menu tree: every inventory id as a native item. Kinds follow
-- the stock items: plain actions and navigation by default, real toggles as
-- checkboxes, real choice settings as radio sub-menus.
local toggles = { reverse_sorting = true, sort_mixed = true, charging_led = true, vertical_swipe = true,
    ignore_hold_corners = true, screen_disable_double_tap = true, backspace_as_back = true,
    opening_page_location_stack = true, network_dismiss_scan = true, keep_alive = true,
    a_type_to_search = true, button_press_does_hotkeys = true, autodim = false }
local radios = { start_with = { "File browser", "History", "Favorites" },
    sort_by = { "Name", "Last read date", "Size" },
    filemanager_display_mode = { "Cover grid", "List", "Classic" },
    back_to_exit = { "Always", "Ask", "Disable" },
    document_end_action = { "Ask", "Go to beginning", "Close" },
    change_font = { "Bookerly", "Noto Serif", "Noto Sans" },
    units = { "Metric", "Imperial" } }
local disabled = { network_info = true, file_search_results = true }
local function fakeTree(host, exit_cb)
    local ids = {}
    for id in pairs(labels) do ids[#ids + 1] = id end
    table.sort(ids)
    local tab = {}
    for _, id in ipairs(ids) do
        local item = { id = id, text = labels[id], callback = function() end,
            hold_callback = function() end }
        if toggles[id] then
            local on = #id % 2 == 0
            item.checked_func = function() return on end
            item.callback = function() on = not on end
        elseif radios[id] then
            item.callback = nil
            item.sub_item_table = {}
            for i, choice in ipairs(radios[id]) do
                item.sub_item_table[i] = { text = choice, radio = true,
                    checked_func = function() return i == 1 end, callback = function() end }
            end
        end
        if disabled[id] then item.enabled_func = function() return false end end
        tab[#tab + 1] = item
    end
    -- Stock containers (document, device, screen, ...) hold their children as
    -- in the host's stock order on the device: the panel hides a container
    -- whose children all have a place elsewhere, so flat leaves showed rows
    -- the device never shows. Ids the plan excludes stay out of them.
    local by_id, nested, excluded = {}, {}, {}
    for _, item in ipairs(tab) do by_id[item.id] = item end
    for _, id in ipairs(Kobo.plan[host].excluded) do excluded[id] = true end
    do
        local order = require("ui/elements/" .. (host == "home" and "filemanager" or "reader") .. "_menu_order")
        local tabs = {}
        for _, id in ipairs(order["KOMenu:menu_buttons"] or {}) do tabs[id] = true end
        for parent_id, children in pairs(order) do
            local parent = by_id[parent_id]
            if parent and not tabs[parent_id] and not radios[parent_id] then
                for _, id in ipairs(children) do
                    local child = by_id[id]
                    if child and child ~= parent and not nested[id] and not excluded[id] then
                        parent.sub_item_table = parent.sub_item_table or {}
                        table.insert(parent.sub_item_table, child)
                        parent.callback, parent.checked_func = nil, nil
                        nested[id] = true
                    end
                end
            end
        end
    end
    local top = {}
    for _, item in ipairs(tab) do if not nested[item.id] then top[#top + 1] = item end end
    tab = top
    tab[#tab + 1] = { id = "exit", text = "Exit", callback = exit_cb or function() end }
    tab[#tab + 1] = { id = "hello_plugin", text = "Unfamiliar plugin action", callback = function() end }
    return { tab }
end

-- The panel being rendered, for screens that refresh it.
local current = {}
local cover = ImageWidget:new{ file = "/cover.jpg", width = 300, height = 460 }
cover:_render()
local cover_bb = cover._bb
local shelves = {}

local function underlay(kind)
    -- The shelf is aspect-fit: clear what the previous scene left around it.
    screen.bb:fill(BB.COLOR_WHITE)
    if kind == "home" then
        local key = W .. "x" .. H
        shelves[key] = shelves[key] or ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
        shelves[key]:paintTo(screen.bb, 0, 0)
    else
        screen.bb:fill(BB.COLOR_WHITE)
        local t = TextWidget:new{ text = "It was the narrator who spoke first, low and even.", face = Font:getFace("NotoSerif-Regular.ttf", 22) }
        for row = 0, math.floor(H / 64) do t:paintTo(screen.bb, 90, 200 + row * 64) end
        t:free()
    end
    screen.bb:paintRect(0, 0, W, 129, BB.COLOR_WHITE)
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    -- Status icons are not the harness's subject; the missing-glyph boxes are a harness font artifact.
    local s = TextWidget:new{ text = "100%     Wi-Fi     BT        9:41", face = Font:getFace("cfont", 18) }
    s:paintTo(screen.bb, 40, 45)
    s:free()
end

-- Scene options: color (default true), night, landscape, large (DPI override),
-- page (2 = next page), press = function(panel) returning a screen position.
local function renderScene(name, host, ui, tabs_fn, tab_index, path, opts)
    opts = opts or {}
    KOBO_COLOR = opts.color ~= false
    local w, h = opts.landscape and 1680 or 1264, opts.landscape and 1264 or 1680
    if w ~= W or screen.bb:getType() ~= BB.TYPE_BBRGB32 then
        W, H = w, h
        screen.bb:free()
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    end
    if opts.large then screen.dpi, screen.dpi_override = opts.large, true
    else screen.dpi, screen.dpi_override = 300, nil end
    screen.bb:setInverse(0)
    local holder = {}
    local tabs, exit_item = Kobo.build(host, ui, fakeTree(host), { tabs = tabs_fn,
        panel_ref = function() return holder.panel end })
    local panel = Kobo.Panel:new{ host = host, ui = ui, top = 129, tab_item_table = tabs, exit_item = exit_item,
        last_index = tab_index, not_shown = true }
    holder.panel = panel
    current.panel = panel
    panel.not_shown = nil
    panel.visible = true
    panel:switchMenuTab(tab_index)
    for _, title in ipairs(path or {}) do
        local found
        for _, item in ipairs(panel.item_table) do
            local text = item.text_func and item.text_func() or item.text
            if text == title then found = item break end
        end
        if not found then error("no row " .. title .. " in " .. name) end
        panel:onMenuSelect(found)
    end
    if opts.page then
        for _ = 2, opts.page do panel:onNextPage() end
    end
    if opts.night then screen.bb:setInverse(1) end
    underlay(host)
    panel:paintTo(screen.bb, 0, 0)
    screen.bb:setInverse(0)
    local d = panel.dimen
    print(string.format("KOBO_GEOM %s panel=%d,%d,%d,%d screen=%dx%d pages=%s/%s rows=%d", name,
        d.x, d.y, d.w, d.h, W, H, tostring(panel.page), tostring(panel.page_num), #panel.parts.rows))
    if d.y + d.h > H then error(name .. ": panel taller than the screen") end
    emit(name)
    panel:freeWidgets()
    step("rendered " .. name)
end

local function render(name, ...)
    local done, failure = pcall(renderScene, name, ...)
    if not done then print("KOBO_SCENE_ERROR " .. name .. " " .. tostring(failure)) end
end

-- The gesture hook patch, loaded as KOReader loads it, publishes show(): the
-- panel inside its real window container (status bar strip in a book).
-- Press scenes use it, so feedback runs against what is on the window stack.
local DataStorage = require("datastorage")
local data_dir = DataStorage.getDataDir
DataStorage.getDataDir = function() return "" end
local StubBar = require("ui/widget/container/widgetcontainer"):extend{}
function StubBar.height() return 129 end
function StubBar:getSize() return Geom:new{ w = W, h = 129 } end
function StubBar:paintTo() end -- the underlay draws the status bar
package.loaded.kobo_reader_chrome = { StatusBar = StubBar, StatusPopups = {}, goHome = function() end,
    isHome = function() return true end }
local patched, patch_error = pcall(dofile, "/patches/2-kobo-menu-panel.lua")
DataStorage.getDataDir = data_dir
local api = package.loaded.kobo_menu_panel
step("gesture patch " .. (patched and api and "loaded" or ("failed " .. tostring(patch_error))))

-- Press options also take gray8 (the 8-bit grayscale framebuffer of a
-- black-and-white Kobo) and hw_night (hardware inversion: the panel paints in
-- day space and the display inverts it, so the PNG is inverted after painting).
local function pressScene(name, host, ui, tab_index, opts)
    KOBO_COLOR = opts.color ~= false and not opts.gray8
    local bb_type = opts.gray8 and BB.TYPE_BB8 or BB.TYPE_BBRGB32
    if W ~= 1264 or screen.bb:getType() ~= bb_type then
        W, H = 1264, 1680
        screen.bb:free()
        screen.bb = BB.new(W, H, bb_type)
    end
    screen.dpi, screen.dpi_override = 300, nil
    screen.bb:setInverse(0)
    assert(api, "kobo_menu_panel.show is not published")
    ui._kobo_panel = nil
    api.show(host, ui, { tab_item_table = fakeTree(host) })
    local panel = ui._kobo_panel
    assert(panel and UIManager:isWidgetShown(panel.show_parent), "panel container not shown")
    current.panel = panel
    panel:switchMenuTab(tab_index)
    local container = panel.show_parent
    local function paint()
        if opts.night then screen.bb:setInverse(1) end
        underlay(host)
        container:paintTo(screen.bb, 0, 0)
        screen.bb:setInverse(0)
    end
    paint()
    -- Drive the real press-feedback path with a touch gesture on the window, then repaint.
    local x, y = opts.press(panel)
    container:handleEvent(Event:new("Gesture", { ges = "touch", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
    local down = panel._button_press and panel._button_press.down
    print("KOBO_PRESS " .. name .. " down=" .. tostring(down))
    if not down then error(name .. ": press feedback did not start") end
    paint()
    if opts.hw_night then screen.bb:invertRect(0, 0, W, H) end
    emit(name)
    panel:closeMenu()
    if UIManager:isWidgetShown(container) then error(name .. ": container still shown after close") end
    step("rendered " .. name)
end

local function press(name, ...)
    local done, failure = pcall(pressScene, name, ...)
    if not done then print("KOBO_SCENE_ERROR " .. name .. " " .. tostring(failure)) end
end

-- Finds a painted row by label and returns a point inside it (or its + box).
local function widgetPoint(match)
    return function(panel)
        for _, widget in ipairs(panel.widgets) do
            if match(widget) then
                local d = widget.dimen
                return d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2)
            end
        end
        error("no painted widget for the press")
    end
end
local closePoint = widgetPoint(function(w) return w.icon_name == "x" end)
local cardPoint = widgetPoint(function(w) return w.item and w.item.kobo_card ~= nil end)

local function rowPoint(label, where)
    return function(panel)
        for _, widget in ipairs(panel.widgets) do
            local item = widget.item
            local text = item and (item.text_func and item.text_func() or item.text)
            if text == label then
                local d = widget.dimen
                if where == "plus" and widget.plus_box then
                    return d.x + widget.plus_box.x + 4, d.y + widget.plus_box.y + 4
                end
                return d.x + math.floor(d.w / 3), d.y + math.floor(d.h / 2)
            end
        end
        error("no painted row " .. label)
    end
end

local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
local function currentPanel() return current.panel end
G_reader_settings:saveSetting("lastfile", "/cover.jpg")
package.loaded.bookinfomanager = { getBookInfo = function() return { title = "Tides of Verdance",
    authors = "E. L. Fernsby", has_cover = true, cover_bb = cover_bb } end }

-- Home
local home_ui = {}
local function home(name, index, path, opts) render(name, "home", home_ui, Screens.home(home_ui), index, path, opts) end
home("home-library", 1)
home("home-settings", 2)
home("home-settings-p2", 2, nil, { page = 2 })
home("home-settings-library", 2, { "Library" })
home("home-settings-screen", 2, { "Screen" })
home("home-more", 3)
home("home-more-power", 3, { "Power options" })

-- EPUB (CRE) with narration
local Configurable = require("frontend/configurable")
local function configurableFor(options)
    local c = Configurable:new()
    c:loadDefaults(options)
    function c:getValue(name) return self[name] end
    return c
end
local CreOptions = require("ui/data/creoptions")
local function narration(state)
    return {
        _init_ok = true, _hasMediaOverlays = function() return true end,
        media_sync = { state = state, setSpeed = function() end,
            playback_bar = { chapter_title = "Chapter 8", playback_speed = 1.0,
                _speedText = function() return "1×" end, requestSpeed = function() end } },
        getSleepTimerRemaining = function() return 0 end,
    }
end
local cre_ui = {
    document = { configurable = configurableFor(CreOptions), file = "/cover.jpg" },
    config = { options = CreOptions },
    font = { font_face = "Bookerly" },
    doc_props = { display_title = "Tides of Verdance" },
    audiobook = narration("paused"),
}
local function cre(name, index, path, opts) render(name, "reader", cre_ui, Screens.reader(cre_ui, currentPanel), index, path, opts) end
cre("reader-book", 1)
cre("reader-book-navigate", 1, { "Navigation tools" })
cre("reader-text", 2)
cre("reader-text-font", 2, { "Font" })
cre("reader-text-more", 2, { "More text options" })
cre("reader-audio", 3)
cre("reader-more", 4)
cre("reader-more-settings", 4, { "Settings" })
cre_ui.audiobook = narration("stopped")
cre("reader-audio-stopped", 3)
cre_ui.audiobook = narration("paused")

-- PDF (KOPT)
local KoptOptions = require("ui/data/koptoptions")
local pdf_ui = {
    document = { configurable = configurableFor(KoptOptions), file = "/cover.jpg", koptinterface = {},
        info = { has_pages = true } },
    config = { options = KoptOptions },
    doc_props = { display_title = "Field Notes" },
}
local function pdf(name, index, path, opts) render(name, "reader", pdf_ui, Screens.reader(pdf_ui, currentPanel), index, path, opts) end
pdf("reader-pdf-book", 1)
pdf("reader-pdf-text", 2)
pdf("reader-pdf-text-reflow", 2, { "Reflow & columns" })

-- Modes: grayscale, night, landscape, larger text, press feedback
home("home-library-gray", 1, nil, { color = false })
cre("reader-text-gray", 2, nil, { color = false })
cre_ui.audiobook = narration("stopped")
cre("reader-audio-stopped-gray", 3, nil, { color = false })
cre_ui.audiobook = narration("paused")
home("home-library-night", 1, nil, { night = true })
cre("reader-text-night-gray", 2, nil, { color = false, night = true })
home("home-settings-landscape", 2, nil, { landscape = true })
cre("reader-text-landscape", 2, nil, { landscape = true })
home("home-library-large", 1, nil, { large = 450 })
cre("reader-text-large", 2, nil, { large = 450 })
press("home-library-press", "home", home_ui, 1, { press = rowPoint("Recently opened") })
press("home-library-press-night", "home", home_ui, 1, { press = rowPoint("Recently opened"), night = true })
press("home-library-press-night-gray", "home", home_ui, 1,
    { press = rowPoint("Recently opened"), night = true, color = false })
press("reader-text-press-plus", "reader", cre_ui, 2, { press = rowPoint("Size", "plus") })
-- The 8-bit grayscale framebuffer and hardware night mode.
press("home-library-press-gray8", "home", home_ui, 1, { press = rowPoint("Recently opened"), gray8 = true })
press("reader-text-press-plus-gray8", "reader", cre_ui, 2, { press = rowPoint("Size", "plus"), gray8 = true })
press("home-library-press-hwnight", "home", home_ui, 1, { press = rowPoint("Recently opened"), hw_night = true })
press("home-library-press-hwnight-gray8", "home", home_ui, 1,
    { press = rowPoint("Recently opened"), hw_night = true, gray8 = true })
-- Rounded tints: the × chip, the card frame.
press("home-library-press-close", "home", home_ui, 1, { press = closePoint })
press("home-library-press-card", "home", home_ui, 1, { press = cardPoint })
press("home-library-press-card-gray8", "home", home_ui, 1, { press = cardPoint, gray8 = true })
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
