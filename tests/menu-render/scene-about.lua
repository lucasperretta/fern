-- Render scene: About Fern (patches/KoboAbout.lua) and its entry points.
-- Run with KOBO_RENDER_SCRIPT=scene-about.lua, KOBO_RENDER_ICONS=<repo>/icons
-- (the Status Bar's marks) and a private KOBO_RENDER_OUT.
-- Scenes:
--   about-home-*        the page opened from Home (More › About Fern): Sage
--                       at Strong (the default) in color, night, night with
--                       "Keep palette hues", grayscale, Rose and Teal
--   about-reader        the page in a book, opened from the header pill
--   home-settings       Home Settings with its eleven rows on one page
--   reader-settings-*   a book's Settings tab, pages 1 and 2
--   home-more, reader-more-*  About Fern below Power options, with Plugins
--   help-about          More › Help › About: the same page
--   pill-*              the header: the pill on Home's Library tab, in a book,
--                       pressed, the mockup's long title (it fits), the frond
--                       alone on a longer one, at night and in Rose
--                       (each also as a "-zoom" crop of the header)
-- Each scene prints KOBO_GEOM with the panel's size and page count; the About
-- scenes print KOBO_ABOUT with the space the page uses and has, and KOBO_BAD
-- when it needs a second page or the pill is not where it belongs.
-- The version shown is a stamp this scene writes (release/build-release.py
-- writes the real one into the package).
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
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
-- KOReader's own revision, as on the device (stock reads it from git-rev).
package.loaded.version = { getCurrentRevision = function() return "v2026.07.1" end }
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
local Theme = assert(package.loaded.kobo_theme, "the panel loads the theme")
local About = assert(Kobo.about, "the panel loads KoboAbout.lua")
About.version_file = "/tmp/fern-version.txt"
local stamp = io.open(About.version_file, "w")
stamp:write("0.2.0\n")
stamp:close()
local labels = dofile("/labels.lua")
step("panel module")
package.loaded["ui/network/manager"] = package.loaded["ui/network/manager"] or {}
package.loaded["ui/widget/networksetting"] = package.loaded["ui/widget/networksetting"] or {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local BAR_H = StatusBar.height()
step("status bar module")

local function look(settings)
    Theme.reset()
    for name, value in pairs(settings or {}) do
        if not Theme.set(name, value) and Theme.get(name) ~= value then error("look: " .. name .. " refused") end
    end
end
local function mode(opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night and true or false
    Theme.invalidate()
    screen.bb:setInverse(opts.night and 1 or 0)
end

-- ── Underlays: the Status Bar over plain shelves or a page of text ──────
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end, open = function() end }
local body_face = Font:getFace("NotoSerif-Regular.ttf", 22)
local function underlay(host)
    screen.bb:fill(BB.COLOR_WHITE)
    if host == "home" then
        for row = 0, 3 do
            local y = BAR_H + 120 + row * 380
            screen.bb:paintRect(0, y, W, 380, BB.gray(0.08))
            for col = 0, 4 do screen.bb:paintRect(60 + col * 230, y + 60, 180, 290, BB.gray(0.45 + 0.08 * col)) end
            screen.bb:paintRect(0, y + 350, W, 12, BB.gray(0.6))
        end
    else
        for row = 0, 18 do
            local t = TextWidget:new{ text = "The shore was closer than it had seemed from the hill.", face = body_face }
            t:paintTo(screen.bb, 110, BAR_H + 80 + row * 74)
            t:free()
        end
    end
    local window = { handleEvent = function() end }
    local bar = StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = host ~= "home",
        back = function() end, search = function() end }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
end

-- ── Panel ───────────────────────────────────────────────────────────────
local function fakeTree()
    local ids = {}
    for id in pairs(labels) do ids[#ids + 1] = id end
    table.sort(ids)
    local tab = {}
    for _, id in ipairs(ids) do
        tab[#tab + 1] = { id = id, text = labels[id], callback = function() end, hold_callback = function() end }
    end
    -- Include a plugin outside the plan so More has its full set of rows.
    tab[#tab + 1] = { id = "extra_plugin", text = "Extra plugin", callback = function() end }
    tab[#tab + 1] = { id = "exit", text = "Exit", callback = function() end }
    return { tab }
end

local current = {}
local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
local Configurable = require("frontend/configurable")
local CreOptions = require("ui/data/creoptions")
local configurable = Configurable:new()
configurable:loadDefaults(CreOptions)
function configurable:getValue(name) return self[name] end
local home_ui = {}
local cre_ui = { document = { configurable = configurable, file = "/cover.jpg" }, config = { options = CreOptions },
    font = { font_face = "Bookerly" }, doc_props = { display_title = "Tides of Verdance" } }

local function openPanel(host, tab_index, path)
    local ui = host == "home" and home_ui or cre_ui
    local tabs_fn = host == "home" and Screens.home(ui) or Screens.reader(ui, function() return current.panel end)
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

local function pillOf(panel)
    for _, widget in ipairs(panel.widgets) do
        if widget.pill_w then return widget end
    end
end

local function zoom(name, panel)
    local h = panel.head_h + 8
    local crop = BB.new(W, h, BB.TYPE_BBRGB32)
    crop:blitFrom(screen.bb, 0, 0, 0, panel.top, W, h)
    emit(name .. "-zoom", crop)
    crop:free()
end

-- opts: look, color, night, page, more (expected last row on this page), pressed, zoom, pill ("full", "solo" or "none").
local function panelScene(name, host, tab_index, path, opts)
    opts = opts or {}
    look(opts.look)
    mode(opts)
    local panel = openPanel(host, tab_index, path)
    if opts.page then panel:onGotoPage(opts.page) end
    underlay(host)
    panel:paintTo(screen.bb, 0, 0)
    local pill = pillOf(panel)
    if opts.pressed and pill then
        local _, region = pill:pressTarget()
        panel._button_press = { down = true, target = pill, region = region }
        panel:paintTo(screen.bb, 0, 0)
    end
    local d = panel.dimen
    print(string.format("KOBO_GEOM %s panel=%d,%d,%d,%d pages=%s/%s rows=%d title=%q pill=%s", name, d.x, d.y,
        d.w, d.h, tostring(panel.page), tostring(panel.page_num), panel.perpage, panel:pageTitle(),
        pill and (pill.solo and "solo" or "full") .. string.format("@%d,%d,%dx%d", pill.dimen.x + pill.pill_x,
            panel.top + pill.pill_y, pill.pill_w, pill.pill_h) or "none"))
    if d.y + d.h > H then print("KOBO_BAD " .. name .. ": panel taller than the screen") end
    local want = opts.pill or "full"
    local got = pill and (pill.solo and "solo" or "full") or "none"
    if got ~= want then print("KOBO_BAD " .. name .. ": pill " .. got .. ", want " .. want) end
    if opts.more then
        local rows = panel.parts.rows
        local last = rows[panel.perpage].widget.item
        if last.text ~= opts.more or panel.page ~= (opts.page or 1) then
            print("KOBO_BAD " .. name .. ": expected " .. opts.more .. " at the end of this More page")
        end
        if opts.more == "About Fern" and rows[panel.perpage - 1].widget.item.text ~= "Power options" then
            print("KOBO_BAD " .. name .. ": About Fern is not directly below Power options")
        end
        if d.h > panel.max_h then print("KOBO_BAD " .. name .. ": More stretched") end
    end
    if panel.item_table.kobo_about then
        local used = 0
        for _, part in ipairs(panel.parts.rows) do
            if part.widget.build then used = math.max(used, part.y + part.widget.height) end
        end
        local avail = math.min(panel.max_h, H - panel.top) - Kobo.u(12)
        print(string.format("KOBO_ABOUT %s content_bottom=%d panel_h=%d avail_bottom=%d pages=%d", name, used, d.h,
            avail, panel.page_num))
        if panel.page_num ~= 1 then print("KOBO_BAD " .. name .. ": About needs " .. panel.page_num .. " pages") end
    end
    screen.bb:setInverse(0)
    emit(name)
    if opts.zoom then
        screen.bb:setInverse(opts.night and 1 or 0)
        zoom(name, panel)
        screen.bb:setInverse(0)
    end
    panel._button_press = nil
    panel:freeWidgets()
end

local MORE_ABOUT = { "About Fern" }
local NONE = "none"
scene("about-home-sage", panelScene, "home", 3, MORE_ABOUT, { pill = NONE })
scene("about-home-sage-night", panelScene, "home", 3, MORE_ABOUT, { night = true, pill = NONE })
scene("about-home-sage-night-hues", panelScene, "home", 3, MORE_ABOUT,
    { look = { night_hues = true }, night = true, pill = NONE })
scene("about-home-sage-gray", panelScene, "home", 3, MORE_ABOUT, { color = false, pill = NONE })
scene("about-home-rose", panelScene, "home", 3, MORE_ABOUT,
    { look = { palette = "rose", intensity = "strong" }, pill = NONE })
scene("about-home-teal-vivid", panelScene, "home", 3, MORE_ABOUT,
    { look = { palette = "teal", intensity = "vivid" }, pill = NONE })
scene("about-reader", panelScene, "reader", 1, { function(panel) panel:openAbout() end }, { pill = NONE })
scene("help-about", panelScene, "home", 3, { "Help", "About" }, { pill = NONE })
scene("home-more", panelScene, "home", 3, nil, { more = "About Fern" })
scene("reader-more-p1", panelScene, "reader", 5, nil, { more = "About Fern" })
scene("reader-more-p2", panelScene, "reader", 5, nil, { page = 2, more = "Storyteller" })
scene("home-settings", panelScene, "home", 2, nil, {})
scene("home-settings-night", panelScene, "home", 2, nil, { night = true })
scene("reader-settings-p1", panelScene, "reader", 4, nil, {})
scene("reader-settings-p2", panelScene, "reader", 4, nil, { page = 2 })
scene("pill-home-library", panelScene, "home", 1, nil, { zoom = true })
scene("pill-home-library-pressed", panelScene, "home", 1, nil, { zoom = true, pressed = true })
scene("pill-reader-book", panelScene, "reader", 1, nil, { zoom = true })
scene("pill-reader-book-pressed", panelScene, "reader", 1, nil, { zoom = true, pressed = true })
-- The mockup's long title fits beside the full pill in the device's serif; a
-- longer one gets the frond alone.
scene("pill-language-title", panelScene, "home", 2, { "Language, time & units" }, { zoom = true })
scene("pill-long-title", panelScene, "reader", 5, { "Dictionaries & translation" }, { zoom = true, pill = "solo" })
scene("pill-long-title-pressed", panelScene, "reader", 5, { "Dictionaries & translation" },
    { zoom = true, pill = "solo", pressed = true })
scene("pill-home-library-night", panelScene, "home", 1, nil, { zoom = true, night = true })
scene("pill-home-library-rose", panelScene, "home", 1, nil,
    { zoom = true, look = { palette = "rose", intensity = "strong" } })
look()
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
