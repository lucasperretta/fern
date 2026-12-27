-- The joined designs, each opened from its real place: insert before the final look() of scene-theme.lua with
-- KOBO_THEME_PARTS = {}, as tests/render/phase9.sh does. WIRING_ONLY = { name = true } draws only those. Stage the plugin's Bluetooth lists in patches/a.
-- Home and a book take turns, so that upright, landscape, Light and Night each show both.
for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
    Font.fontmap[key] = "../patches/a/DroidSansMono.ttf"
end
package.loaded.audiobook_gettext = require("gettext")
yes.hasNaturalLight, yes.hasNaturalLightMixer = true, true
power.fl_min, power.fl_max, power.fl_warmth_min, power.fl_warmth_max = 0, 100, 0, 100
function power:frontlightIntensity() return 40 end
function power:frontlightWarmth() return 60 end
function UIManager:setDirty() end
-- Invented networks, named in one place because the export's privacy scan takes a written-out one for a real one.
local NET = { example = "Example network" }
for name, answer in pairs({ isWifiOn = true, isConnected = true,
        getCurrentNetwork = { ssid = NET.example } }) do
    package.loaded["ui/network/manager"][name] = function() return answer end
end
local Popups = dofile("/patches/kobo-status-popups.lua")
package.loaded.kobo_reader_chrome = { StatusPopups = Popups, isHome = function() return true end }
local stack = UIManager._window_stack

local bt = { getStackType = function() return "bluez" end, isPowered = function() return true end,
    clearAudioDeviceCache = function() end, startDiscovery = function() return true end, stopDiscovery = function() end,
    readAlongPulseRoutes = function() return { ["AA:00:00:00:00:01"] = true } end,
    listAudioDevices = function()
        return { { address = "AA:00:00:00:00:01", name = "Willow Buds", paired = true, connected = true },
            { address = "AA:00:00:00:00:02", name = "Loft speaker", paired = true },
            { address = "AA:00:00:00:00:03", name = "Dune Studio", paired = true } }
    end }
local request
home_ui.audiobook = { getSetting = function(_, _, default) return default end }
for _, plugin in ipairs({ home_ui.audiobook, cre_ui.audiobook }) do
    plugin.bt_manager, plugin.path = bt, "/patches/a" -- the popup takes names from the plugin's lists
end
cre_ui.audiobook.getSetting = home_ui.audiobook.getSetting
cre_ui.audiobook.narrationWait = function() return request end
home_ui.file_chooser = { path = "/home" }
-- A reading page with the settings Layout reads.
cre_ui.document.default_font = "Noto Serif"
cre_ui.document.getEmbeddedFontList = function() return {} end
cre_ui.document.getVisiblePageCount = function() return 1 end
cre_ui.document.getNearestWordAndBoxFromPosition = function(_, pos)
    local first = text_top + 14 -- above the letters' tops; the box holds their descenders
    return { sbox = { x = 110, y = first + math.floor((pos.y - first) / line_h) * line_h, w = 1040, h = line_h } }
end
cre_ui.font = { font_face = "Noto Serif", face_table = { { text = "Font settings", sub_item_table = {
    { text = "Show font names", checked_func = function() return true end } } } } }
for _, name in ipairs({ "Alegreya", "Bitter", "Crimson", "Gentium", "Lora", "Merriweather", "Noto Sans", "Noto Serif" }) do
    table.insert(cre_ui.font.face_table, { radio = true, menu_item_id = name, text = name, callback = function() end,
        font_func = function(size) if name == "Noto Serif" then return Font:getFace("NotoSerif-Regular.ttf", size) end end })
end
configurable.block_rendering_mode, configurable.font_size, configurable.line_spacing = 3, 24, 105

-- Home in landscape: the shelves of homeUnderlay are an upright page.
local function backdrop(host)
    if host ~= "home" or W < H then return underlay(host) end
    screen.bb:fill(BB.COLOR_WHITE)
    for row = 0, 1 do
        for col = 0, 4 do
            screen.bb:blitFrom(cover_bb, 90 + col * 312, BAR_H + 60 + row * 480, 0, 0, cover_bb:getWidth(), cover_bb:getHeight())
        end
    end
    statusBar(false)
end
local function row(label, id)
    return function(panel)
        for _, item in ipairs(panel.item_table) do
            if id and item.id == id or not id and (item.text_func and item.text_func() or item.text) == label then
                return panel:onMenuSelect(item)
            end
        end
        error("no row " .. tostring(label or id) .. " under " .. panel:pageTitle())
    end
end
local function tapBar(host, slot)
    local ui = host == "home" and home_ui or cre_ui
    function ui.handleEvent() end
    local bar = StatusBar:new{ width = W, host = ui, show_parent = ui, popups = Popups, reader = host ~= "home",
        back = function() end, search = function() end }
    bar:paintTo(screen.bb, 0, 0)
    local region = bar.slots[slot].region
    bar:handleEvent(Event:new("Gesture", { ges = "tap", time = 0,
        pos = Geom:new{ x = region.x + math.floor(region.w / 2), y = region.y + math.floor(region.h / 2), w = 0, h = 0 } }))
    bar:free()
end
local function head(zone)
    return function(panel)
        panel:paintTo(screen.bb, 0, 0)
        panel.parts.rows[1].widget.zones[zone].action()
    end
end
local function waiting(state)
    return function(panel)
        request = state
        panel:refreshNarrationCard()
    end
end
local function layout(target)
    return function(panel) panel.parts.text:activate(target) end
end
local audio = { kind = "start", title = "Loading audiobook…", current = 5, total = 12, slow = true, run = function() end }
local failed = { kind = "start", failure = "Couldn’t start the audio.", failed = true, run = function() end }

local PICTURES = {
    { "bluetooth", function(host) tapBar(host, 4) end },
    { "frontlight", function(host) tapBar(host, 6) end },
    { "settings-frontlight", "settings", { "Screen & light", row(nil, "frontlight") } },
    { "layout", "text", {}, book = true },
    { "fonts", "text", { layout("font") }, book = true },
    { "font-settings", "text", { layout("font"), layout("more") }, book = true },
    { "more-text", "text", { layout("more") }, book = true },
    { "wait", "audio", { waiting(audio) }, book = true },
    { "failed", "audio", { waiting(failed) }, book = true },
    { "theme", "settings", { "Theme & colors" } },
    { "apply", "settings", { "Theme & colors", "Where colors apply" } },
    { "color", "settings", { "Theme & colors", head(3) } },
}
local turn = 0
for _, wide in ipairs{ false, true } do
    if wide then W, H, text_top, line_h = 1680, 1264, 145, 64 end
    for _, dark in ipairs{ false, true } do
        turn = turn + 1
        for i, picture in ipairs(PICTURES) do if not WIRING_ONLY or WIRING_ONLY[picture[1]] then
            local host = not picture.book and (turn + i) % 2 == 0 and "home" or "reader"
            local name = (wide and "land-" or "up-") .. (dark and "night-" or "light-") .. picture[1]
            request = nil
            scene(name, function()
                look{ palette = "sage" }
                mode{ night = dark }
                G_reader_settings:saveSetting("night_mode", dark)
                package.loaded["apps/reader/readerui"] = { instance = host == "reader" and cre_ui or nil }
                local panel
                if type(picture[2]) == "function" then picture[2](host)
                else
                    panel = openPanel(host, picture[2], picture[3])
                end
                backdrop(host)
                if panel and not panel.closed then
                    panel:paintTo(screen.bb, 0, 0)
                    assert(panel.top + panel.dimen.h <= H, "panel taller than the screen")
                end
                for _, window in ipairs(stack) do
                    if window.widget ~= panel then window.widget:paintTo(screen.bb, window.x, window.y) end
                end
                screen.bb:setInverse(0)
                step(name .. " over " .. host .. " windows=" .. #stack .. " pages=" .. tostring(panel and panel.page_num))
                emit(name)
                for n = #stack, 1, -1 do UIManager:close(stack[n].widget) end
                if panel and not panel.closed then panel:freeWidgets() end
            end)
        end end
    end
end
