-- KOBO_RENDER_SCRIPT=.../phase9/m.lua. Panel widgets on synthetic menu registrations.
-- Use the same dummy framebuffer and PNG transport as render.lua.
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

local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
local Configurable = require("configurable")
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end }
G_reader_settings:saveSetting("lastfile", "/cover.jpg")
local theme = package.loaded.kobo_theme
theme.set("palette", "oak")
theme.set("intensity", "vivid")
theme.set("bars", true)
local art = BB.new(270, 420, BB.TYPE_BBRGB32)
art:fill(BB.ColorRGB32(197, 218, 204, 255))
for i = 1, 5 do art:paintRectRGB32(0, 194 + i * 34, 270, 34, BB.ColorRGB32(70 - 5*i, 133 - 8*i, 126 - 6*i, 255)) end
local title = TextWidget:new{ text = "Quiet Coast", face = Font:getFace("cfont", 18) }
title:paintTo(art, 18, 60)
title:free()
package.loaded.bookinfomanager = { getBookInfo = function()
    return { title = "The Quiet Coast", authors = "Mara Vale", has_cover = true, cover_bb = art }
end }
-- Set M_REPAIRS in the scene wrapper and stage the plugin's speedprefs.lua
-- in /patches/audiobook/ to capture the changed pages alone.
local function host(kind, state)
    local ui = {}
    if kind == "cre" or kind == "kopt" then
        local options = require(kind == "cre" and "ui/data/creoptions" or "ui/data/koptoptions")
        local c = Configurable:new()
        c:loadDefaults(options)
        ui.document = { configurable = c, file = "/cover.jpg", koptinterface = kind == "kopt" and {} or nil,
            info = { has_pages = kind == "kopt" } }
        ui.config = { options = options }
        ui.font = { font_face = "Noto Serif" }
        ui.bookmark = { onToggleBookmark = function() end, isPageBookmarked = function() return false end }
    end
    if kind == "cre" then
        ui.doc_props = { display_title = "The Quiet Coast" }
        ui.audiobook = { _init_ok = true, _hasMediaOverlays = function() return true end,
            media_sync = { state = state, playback_bar = (state == "playing" or state == "paused")
                and { chapter_title = "Chapter 3" } },
            _overlay_job = state == "loading" and {} or nil,
            getSleepTimerRemaining = function() return 0 end }
    end
    if ui.document then
        ui.menu = { onShowCloudStorage = function() end }
        ui.audiobook = ui.audiobook or { media_sync = { state = "stopped" } }
        ui.audiobook.path = "/patches/audiobook"
        ui.audiobook.getSetting = function(_, key, default) return default end
        ui.audiobook.setSetting = function() end
    end
    local name = ui.document and "reader" or "home"
    local items, seen = {}, { find_book_in_calibre_catalog = true, exit_menu = true }
    if state == "absent" then seen.audiobook = true end
    if kind == "kopt" then
        for _, id in ipairs{ "change_font", "storyteller_sync", "typography", "style_tweaks", "set_render_style",
                "typesetfootnotes" } do seen[id] = true end
    else seen.switch_zoom_mode, seen.page_overlap, seen.panel_zoom_options, seen.djvu_render_mode = true,true,true,true end
    for _, group in pairs(Kobo.plan[name].groups) do
        for _, key in ipairs(group) do
            if type(key) == "string" and labels[key] and not seen[key] then
                seen[key] = true
                items[#items + 1] = { id = key, text = labels[key] }
            end
        end
    end
    if name == "home" then items[#items + 1] = { id = "storage", text = "Storage" } end
    items[#items + 1] = { id = "exit", text = "Exit" }
    if state == "long" then
        for i = 1, 15 do
            local text = i % 2 == 0 and "Configure additional reading tools for all documents and collections"
                or "Configuración de las herramientas de lectura y de las colecciones"
            items[#items + 1] = { id = "extra" .. i, text = text .. " " .. i }
        end
    end
    for _, item in ipairs(items) do
        if item.id == "library_grid_layout" then
            item.kobo_panel_sub_item_table_func = function()
                return { { text = "Show current book", checked = true, kobo_icon = "book" },
                    { text = "Hardcover", checked = true }, { text = "Columns" } }
            end
        elseif item.id == "library_reading_progress" then item.checked = true
        elseif M_REPAIRS and item.id == "screensaver" then
            package.loaded["apps/reader/readerui"] = { instance = {} }
            package.loaded["ui/screensaver"] = { isExcluded = function() return false end }
            item.sub_item_table = dofile("frontend/ui/elements/screensaver_menu.lua")
        elseif M_REPAIRS and item.id == "physical_buttons_setup" then
            fakeDevice.canKeyRepeat = function() return true end
            item.sub_item_table = dofile("frontend/ui/elements/physical_buttons.lua").sub_item_table
        elseif M_REPAIRS and item.id == "font_ui_fallbacks" then
            item.sub_item_table_func = function()
                return { { text = "About additional UI fallback fonts" }, { text = "Noto Sans" } }
            end
        elseif item.id == "audiobook" then
            item.sub_item_table = {
                { text = "General settings", sub_item_table = {
                    { text = "Sleep timer" }, { text = "Put device to sleep when timer ends", checked = false },
                    { text = "Keep the audiobook bar" }, { text = "Corner player: Speed button", checked = true },
                    { text = "Follow narration page (aligned)" }, { text = "Page buttons control audio" },
                    { text_func = function() return "Highlight style: Underline" end },
                } },
                { text_func = function()
                    local ms = ui.audiobook and ui.audiobook.media_sync
                    return ms and (ms.state == "paused" or ms.state == "playing") and "Open the player" or "Play aligned/enriched audiobook"
                end },
                { text = "Generate bug report" }, { text = "Start session recorder" },
                { text = "Play unaligned audiobook" }, { text = "Start music playlist" }, { text = "Audiobookshelf" },
            }
        end
    end
    local panel
    local function current() return panel end
    local tabs, exit = Kobo.build(name, ui, { items }, { tabs = Screens[name](ui, current), panel_ref = current })
    panel = Kobo.Panel:new{ host = name, ui = ui, top = kind == "folder" and 145 or StatusBar.height(),
        tab_item_table = tabs, exit_item = exit, not_shown = true }
    panel.not_shown, panel.visible = nil, true
    return panel
end
local function draw(kind, mode, wide)
    W, H = wide and 1680 or 1264, wide and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    screen.night_mode = mode == "night"
    package.loaded.kobo_theme.invalidate()
    local prefix = kind .. (wide and "-wide-" or "-upright-") .. mode .. "-"
    local function render(panel, tag)
        for i = 1, panel.page_num do
            panel:updateItems(i)
            screen.bb:setInverse(screen.night_mode and 1 or 0)
            screen.bb:fill(BB.COLOR_WHITE)
            if kind == "folder" then
                local label = TextWidget:new{ text = "Home / Winter reading", face = Font:getFace("cfont", 18) }
                label:paintTo(screen.bb, math.floor((W - label:getSize().w) / 2), 45)
                label:free()
                for i, glyph in ipairs{ "home", "plus" } do
                    local button = require("ui/widget/iconwidget"):new{ file = i == 1 and "/icons/lucide-fine/home.svg" or "/patches/kobo-menu-icons/ink/plus.svg",
                        width = 44, height = 44 }
                    button:paintTo(screen.bb, i == 1 and 32 or W - 76, 48)
                    button:free()
                end
            else
                local bar = StatusBar:new{ width = W, host = { handleEvent = function() end },
                    show_parent = panel, popups = radios, reader = panel.host == "reader", back = function() end }
                bar:paintTo(screen.bb, 0, 0)
                bar:free()
            end
            panel:paintTo(screen.bb, 0, 0)
            screen.bb:setInverse(0)
            assert(panel.dimen.h + panel.top <= H)
            local name = prefix .. tag .. "-" .. i
            print("KOBO_GEOM " .. name .. " " .. panel:pageTitle() .. " " .. panel.dimen.h)
            emit(name)
        end
    end
    if M_REPAIRS then
        local panel = host(kind, kind == "home" and "absent" or "stopped")
        local function selectRow(label)
            for _, row in ipairs(panel.item_table) do
                if row.text == label then panel:onMenuSelect(row) return end
            end
            error("missing " .. label .. " under " .. panel:pageTitle())
        end
        if kind == "home" then
            panel:switchMenuTab(2)
            render(panel, "absent")
            panel:switchMenuTab(4)
            selectRow("Controls")
            render(panel, "buttons")
            panel:switchMenuTab(4)
            selectRow("System & language")
            render(panel, "fonts")
            G_reader_settings:saveSetting("screensaver_type", "document_cover")
            G_reader_settings:saveSetting("screensaver_document_cover", "/cover.jpg")
            G_reader_settings:saveSetting("screensaver_img_background", "none")
            G_reader_settings:saveSetting("screensaver_stretch_images", false)
            panel:switchMenuTab(4)
            selectRow("Sleep screen")
            selectRow("Wallpaper options")
            render(panel, "border")
            G_reader_settings:saveSetting("screensaver_stretch_images", true)
            render(panel, "stretch")
        elseif kind == "cre" then
            panel:switchMenuTab(1)
            selectRow("Other books")
            render(panel, "other")
            panel.ui.storytellersync = { device_auth_polling = true }
            panel:switchMenuTab(4)
            render(panel, "waiting")
            panel.ui.storytellersync.device_auth_polling = false
            G_reader_settings:saveSetting("storyteller_sync", { server_url = "fixture", auth_token = "fixture" })
            render(panel, "signed")
            G_reader_settings:delSetting("storyteller_sync")
            panel:switchMenuTab(3)
            selectRow("Playback & recordings")
            render(panel, "recordings")
            local ms = panel.ui.audiobook.media_sync
            ms.state, ms.playback_bar = "playing", { chapter_title = "Chapter 3", playback_speed = 1 }
            panel:refreshNarrationCard()
            render(panel, "active")
            selectRow("Playback speed")
            render(panel, "speed")
            selectRow("Speed button")
            render(panel, "mini")
            panel:switchMenuTab(6)
            selectRow("Support & diagnostics")
            selectRow("Session recorder")
            render(panel, "recorder")
        else
            panel:switchMenuTab(4)
            render(panel, "accounts")
            panel:switchMenuTab(3)
            selectRow("Playback & recordings")
            render(panel, "recordings")
            selectRow("Audio cache & support")
            render(panel, "support")
        end
        panel:freeWidgets()
        return
    end
    local panel = host(kind, kind == "cre" and "paused" or "stopped")
    for i, tab in ipairs(panel.tab_item_table) do
        panel:switchMenuTab(i)
        render(panel, tab.kobo_key)
    end
    panel:freeWidgets()
    if kind == "home" then
        panel = host(kind, "long")
        panel:switchMenuTab(5)
        for _, row in ipairs(panel.item_table) do
            if row.text == "Plugins" then panel:onMenuSelect(row) break end
        end
        assert(panel.page_num > 1)
        render(panel, "long")
        panel:freeWidgets()
    elseif kind == "cre" then
        for _, state in ipairs{ "stopped", "playing", "loading" } do
            panel = host(kind, state)
            panel:switchMenuTab(3)
            render(panel, state)
            panel:freeWidgets()
        end
    end
end
for _, kind in ipairs(M_REPAIRS and { "home", "cre", "kopt" } or { "cre", "kopt", "home", "folder" }) do
    for _, mode in ipairs{ "light", "night" } do
        draw(kind, mode, false)
        draw(kind, mode, true)
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
