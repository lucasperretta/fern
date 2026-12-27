-- Use tests/menu-render/run.sh with this scene and a private KOBO_RENDER_OUT.
-- Real widgets and the KOReader ARM blitter, with an invented book and cover.
io.stdout:setvbuf("line")
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")

local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local device = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = device, debug = function() end }
device.screen = screen
local yes = { isTouchDevice = true, hasColorScreen = true, isKobo = true }
setmetatable(device, { __index = function(_, key)
    return function() return yes[key] or false end
end })
package.loaded.device = device

local Geom = require("ui/geometry")
function screen:getSize() return Geom:new{ w = self:getWidth(), h = self:getHeight() } end
local in_color = true
function screen:isColorEnabled() return in_color end
require("document/canvascontext"):init(device)

local root = "/patches/"
local function loadPainters(stock)
    local read = dofile
    if stock then
        dofile = function(path)
            if path == root .. "FernRoundedCorners.lua" then error("helper removed") end
            return read(path)
        end
    end
    local api = dofile(root .. "KoboMenuPanel.lua")
    local home = dofile(root .. "FernCurrentBook.lua")
    dofile = read
    return { api = api, home = home, screens = read(root .. "kobo-menu-screens.lua")(api) }
end
local stock, optimized = loadPainters(true), loadPainters(false)
local Theme = assert(package.loaded.kobo_theme)
local Hardcover = dofile(root .. "FernHardcover.lua")
local cover = BB.new(240, 360, BB.TYPE_BBRGB32)
cover:paintRectRGB32(0, 0, 240, 360, BB.ColorRGB32(24, 60, 90, 255))
cover:paintRectRGB32(27, 40, 186, 100, BB.ColorRGB32(240, 223, 150, 255))
cover:paintRectRGB32(50, 220, 140, 100, BB.ColorRGB32(40, 180, 130, 255))
local art = { _bb = cover }
local item = {
    _storyteller_frame = { art }, menu = { _fern_hardcover = Hardcover },
    entry = { storyteller_sort = { title = "Across the inlet", author = "Iris Alder" },
        _fern_audio_time_left = "2 h 18 min left" },
}
package.loaded.bookinfomanager = {
    getBookInfo = function() return { has_cover = true, cover_bb = cover } end,
}
local configurable = require("frontend/configurable"):new()
local options = require("ui/data/creoptions")
configurable:loadDefaults(options)
function configurable:getValue(name) return self[name] end
local ui = {
    document = { configurable = configurable, file = "/inlet.epub" },
    config = { options = options },
    doc_props = { display_title = item.entry.storyteller_sort.title },
    audiobook = {
        _init_ok = true,
        _hasMediaOverlays = function() return true end,
        getSetting = function(_, _, default) return default end,
        media_sync = { state = "playing", playback_bar = { chapter_title = "Lanterns" } },
    },
}
local panel
local function getPanel() return panel end
local function newPanel(painters)
    local tabs, exit = painters.api.build("reader", ui, {{ { id = "exit", text = "Exit", callback = function() end } }},
        { tabs = painters.screens.reader(ui, getPanel), panel_ref = getPanel })
    panel = painters.api.Panel:new{ host = "reader", ui = ui, top = 129,
        tab_item_table = tabs, exit_item = exit, last_index = 3, not_shown = true }
    panel.not_shown = nil
    panel.visible = true
    panel:switchMenuTab(3)
    for _, part in ipairs(panel.parts.rows) do
        if part.widget.item and part.widget.item.kobo_narration then return part end
    end
    error("Original narration is missing from Audio")
end

-- Force the two setters to remain interpreted. Count without timing the debug hook.
local setters = { screen.bb.setPixelClamped, screen.bb.setPixel }
for _, fn in ipairs(setters) do jit.off(fn) end
local function count(paint)
    local counts = { [setters[1]] = 0, [setters[2]] = 0 }
    debug.sethook(function()
        local fn = debug.getinfo(2, "f").func
        if counts[fn] then counts[fn] = counts[fn] + 1 end
    end, "c")
    paint()
    debug.sethook()
    return counts[setters[1]], counts[setters[2]]
end

local function drawFrame(paint)
    screen.bb:fill(BB.COLOR_LIGHT_GRAY)
    paint()
    return ffi.string(screen.bb.data, screen.bb.stride * screen.bb.h)
end

local function render(painters, measure)
    local function paintHome() assert(painters.home.paint(item, screen.bb, 52, 160)) end
    local home_image = drawFrame(paintHome)
    local card = newPanel(painters)
    local function paintAudio() panel:paintTo(screen.bb, 0, 0) end
    local audio_image = drawFrame(paintAudio)
    local counts
    if measure then
        local home, home_set = count(paintHome)
        local full, full_set = count(paintAudio)
        local card_only, card_set = count(function()
            card.widget:paintTo(screen.bb, card.x, panel.top + card.y)
        end)
        local heading, heading_set = count(function()
            for _, part in ipairs(panel.parts.head) do
                part.widget:paintTo(screen.bb, part.x, panel.top + part.y)
            end
        end)
        counts = { home, home_set, card_only, card_set, full - card_only, full_set - card_set,
            heading, heading_set }
    end
    panel:freeWidgets()
    return home_image, audio_image, counts
end

screen.bb:free()
local checks = 0
for rotation = 0, 3 do
    for _, night in ipairs{ false, true } do
        for _, color in ipairs{ true, false } do
            for _, palette in ipairs{ "sage", "terracotta", "indigo" } do
                in_color, screen.night_mode = color, night
                screen.bb = BB.new(1264, 1680, color and BB.TYPE_BBRGB32 or BB.TYPE_BB8)
                screen.bb:setRotation(rotation)
                screen.bb:setInverse(night and 1 or 0)
                Theme.set("palette", palette)
                Theme.invalidate()
                item.width = screen:getWidth() - 104
                item.height = rotation % 2 == 0 and 402 or 196
                local measure = color and rotation == 0 and not night and palette == "sage"
                local home, audio, before = render(stock, measure)
                local new_home, new_audio, after = render(optimized, measure)
                local case = table.concat({ rotation, tostring(night), tostring(color), palette }, " ")
                assert(home == new_home, "current book differs at " .. case)
                assert(audio == new_audio, "Audio page differs at " .. case)
                if measure then
                    local format = " Home %d/%d | Audio card %d/%d | surrounding panel %d/%d | heading %d/%d"
                    print("KOBO_COUNTS stock" .. format:format(unpack(before)))
                    print("KOBO_COUNTS cached" .. format:format(unpack(after)))
                    for i = 1, 6 do
                        assert(after[i] == 0, "warmed color painters still call the pixel setters")
                    end
                end
                screen.bb:free()
                checks = checks + 2
            end
        end
    end
    print("KOBO_STEP matched rotation " .. rotation)
end
print("KOBO_CASES " .. checks)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
