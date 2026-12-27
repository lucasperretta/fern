-- KOBO_RENDER_SCRIPT=phase9/f.lua. The two halves show the same covers
-- with Hardcover off and on. The current book shows Reading progress.
io.stdout:setvbuf("line")
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.isColorEnabled = function() return KOBO_COLOR end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, isKobo = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = {}, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Theme = dofile("/patches/KoboTheme.lua")
local Tile = dofile("/patches/storyteller-home/StorytellerHomeTile.lua")
local Progress = dofile("/patches/2-fern-home-progress.lua")
local Current = dofile("/patches/FernCurrentBook.lua")
local Hardcover = dofile("/patches/FernHardcover.lua")
package.loaded.kobo_reader_chrome = { homePath = function() return "/books" end }
local states = { "0%", "9%", "10%", "42%", "99%", "100%", "2M", true, false, "read", "finished" }
local function paint(bb, item, state)
    local bounds = item._storyteller_frame.dimen
    if state == "read" or state == "finished" then
        Progress.paint(bb, bounds, { part = 0.42, done = state == "finished" },
            { hardcover_rise = item._fern_ribbon_rise })
    else
        local region
        Tile.paintBadge(item, {
            downloadBadge = function() return state end,
            recordBadge = function(_, _, box) region = box end,
        }, bb)
        if bounds.w < 36 then
            assert(not region)
        else
            assert(region and region.w <= bounds.w and region.x + region.w <= bounds.x + bounds.w)
        end
    end
end

local function page(landscape, night)
    W, H = landscape and 1680 or 1264, landscape and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    local bb = screen.bb
    screen.night_mode = night
    Theme.invalidate()
    if night then bb:setInverse(1) end
    bb:fill(BB.COLOR_WHITE)
    local entry = { storyteller_uuid = "sample", storyteller_book = {
        title = landscape and "Los últimos días de la expedición a las islas del archipiélago del norte"
            or "The Illustrated Field Guide to the Birds and Wildflowers of the Northern Islands",
        author = "María Rivera" } }
    local art = BB.new(212, 318, BB.TYPE_BBRGB32)
    art:paintRectRGB32(0, 0, 212, 318, BB.ColorRGB32(32, 56, 96, 255))
    local height = landscape and 230 or 340
    for _, hard in ipairs({ false, true }) do
        local top = hard and H / 2 or 0
        local frame = { { _bb = art } }
        local item = { entry = { is_file = true, storyteller_local = true, storyteller_book = entry.storyteller_book },
            _storyteller_frame = frame, width = W - 80, height = height,
            _fern_progress = { part = 0.42, done = false },
            menu = { name = "filemanager", display_mode_type = "mosaic", path = "/books",
                _do_cover_images = true, _fern_hardcover = hard and Hardcover } }
        assert(Current.paint(item, bb, 40, top + 30))
        -- Keep the upper-right corner at native scale for each size.
        local tiny = landscape and (hard and 34 or 48) or (hard and 66 or 80)
        for row, width in ipairs({ tiny, 212, frame.dimen.w }) do
            local h = math.floor(width * 1.5)
            local dx, dy = 0, 0
            if hard then dx, dy = Hardcover.depth(width, h) end
            local w = math.min(width, 92)
            for i, state in ipairs(states) do
                local x = math.floor(W * (i - 0.5) / #states - w / 2)
                local y = top + height + 64 + (row - 1) * (landscape and 106 or 136)
                local tile = BB.new(width + dx, h + dy, BB.TYPE_BBRGB32)
                if night then tile:setInverse(1) end
                if hard then Hardcover.back(tile, 0, dy, width, h, dx, dy) end
                local color = BB.ColorRGB32(60 + i * 12, 50 + row * 29, 105, 255)
                tile:paintRectRGB32(0, dy, width, h, night and color:invert() or color)
                if hard then Hardcover.front(tile, 0, dy, width, h, dx, dy) end
                paint(tile, { entry = entry, _storyteller_frame = { dimen = { x = 0, y = dy, w = width, h = h } },
                    _fern_ribbon_rise = dy }, state)
                bb:blitFrom(tile, x, y, width - w, 0, w + dx, math.min(h, 95) + dy)
                tile:free()
            end
        end
    end
    art:free()
    bb:setInverse(0)
    local name = (landscape and "landscape" or "portrait") .. (night and "-night" or "-light")
    bb:writePNG("/tmp/f.png")
    local file = assert(io.open("/tmp/f.png", "rb"))
    local data = require("mime").b64(file:read("*a"))
    file:close()
    print("KOBO_PNG_BEGIN " .. name)
    for i = 1, #data, 4000 do print(data:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end
for _, landscape in ipairs({ false, true }) do
    for _, night in ipairs({ false, true }) do page(landscape, night) end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
