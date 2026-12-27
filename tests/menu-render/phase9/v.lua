-- Stage the player as in run-corner-player.sh. The pinch scene uses
-- this same setup from /patches/phase9-v.lua with its own draw function.
local drawPinch = ...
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
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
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
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
local Theme = dofile("/patches/KoboTheme.lua")
local Window = dofile("/patches/FernWindow.lua")
package.loaded.audiobook_gettext = function(s) return s end
local Player = dofile("/patches/audiobook/audiobookplayer.lua")
local SpeedPrefs = assert(Player.speedModule("speedprefs"), "speedprefs.lua staged")
assert(Player.speedModule("volumeindicator"), "volumeindicator.lua staged")
assert(Player.speedModule("playerbar"), "playerbar.lua staged (the up-chevron button needs the bar it opens)")
step("player module")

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
local function emitBB(name, bb)
    local path = "/tmp/" .. name .. ".png"
    bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
-- Night mode paints into an inverted buffer, which holds what the panel
-- shows: the PNG is that buffer as stored (a dark page), as in
-- scene-battery.lua.
local function emit(name)
    if screen.night_mode then
        local copy = screen.bb:copy()
        copy:setInverse(0)
        emitBB(name, copy)
        copy:free()
    else
        emitBB(name, screen.bb)
    end
end

local function underlay(size)
    screen.bb:fill(BB.COLOR_WHITE)
    local line = TextWidget:new{ text = "By the time she reached the door, the tide had turned.",
        face = Font:getFace("NotoSerif-Regular.ttf", size), max_width = W - 100 }
    for y = 48, H - 100, line:getSize().h do line:paintTo(screen.bb, 50, y) end
    line:free()
end
local settings = {}
local plugin = {
    getSetting = function(_, k, default) if settings[k] == nil then return default end return settings[k] end,
    setSetting = function(_, k, v) settings[k] = v end,
}
local function newPlayer(form, level)
    settings.player_opens_as = form
    settings.corner_player_opacity = 100
    SpeedPrefs.setCornerShown(plugin, true)
    local p = Player:new{
        plugin = plugin, start_minimized = true, is_playing = true,
        title = "Chapter eight", chapter_title = "Chapter eight", current_time_str = "12:04 / 41:10",
        playback_speed = 1.15, volume_pct = level,
        on_play_pause = function() end, on_skip_back = function() end, on_skip_forward = function() end,
        on_speed = function() end, on_refocus = function() end, on_volume = function() end,
        on_close = function() end, on_chapter_list = function() end,
    }
    p.visible = true
    if form == "classic" then
        p._tiny, p._tall = false, false
        p:_applyMinimizedGeometry()
    end
    p:refreshCornerOpacity()
    return p
end


-- Compare the same real player with and without the Night accent.
-- Only Play or Pause and the center of the progress dot can differ.
local function checkAccent(prefix)
    local ffi = require("ffi")
    local Bar = Player.speedModule("playerbar")
    local function original(_, accent) return accent end
    local active = Bar.activeAccent
    local function pixels(bb) return ffi.string(bb.data, bb.stride * H) end
    for _, mode in ipairs{"play", "pause", "locked", "loading", "listening", "minified"} do
        local p = newPlayer(mode == "minified" and mode or "bottom", 50)
        p.is_playing = mode ~= "play"
        if mode == "locked" then p:setControlsLocked(true) end
        if mode == "loading" then p:setLoadingText("2 / 8") end
        if mode == "listening" then p:setLockScreenMode(true) end
        local function paint()
            screen.bb:fill(BB.COLOR_WHITE)
            p:paintTo(screen.bb, 0, 0)
        end
        Bar.activeAccent = original
        paint()
        local before = screen.bb:copy()
        Bar.activeAccent = active
        paint()
        local bb = screen.bb
        if screen.night_mode and (mode == "play" or mode == "pause") then
            local prior = pixels(before)
            local bar = p:getTallBar()
            local play, track = bar.L.play, bar.L.track
            local function allow(x,y,w,h)
                y = y+p.dimen.y
                before:blitFrom(bb,x,y,x,y,w,h)
            end
            allow(play.x,play.y,play.w,play.h)
            assert(prior ~= pixels(before), "unchanged " .. mode)
            assert(pixels(before) ~= pixels(bb), "unchanged dot")
            local radius = bar.L.knob_r
            allow(track.x+bar._painted_fill-radius,track.y+math.floor(track.h/2)-radius,2*radius+1,2*radius+1)
        end
        assert(pixels(before) == pixels(bb), "unexpected pixel change in " .. mode)
        step(prefix .. mode .. " pixels checked")
        before:free()
        p:free()
    end
end

for _, land in ipairs{false, true} do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs{false, true} do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        if not drawPinch then checkAccent(prefix) end
        if drawPinch then
            drawPinch(screen, newPlayer, underlay, function(name) emit(prefix .. name) end)
        else
            for _, form in ipairs{"minified", "none", "bottom", "classic"} do
                for _, level in ipairs{0, 50, 100} do
                    local p = newPlayer(form, level)
                    assert(p:showVolumeIndicator() == (form ~= "bottom"))
                    underlay(21)
                    p:paintTo(screen.bb, 0, 0)
                    local r = p._volume_hud_rect
                    if r then
                        assert(r.h == Window.metrics("volume").pillHeight and r.y + r.h < p.dimen.y)
                        print("KOBO_GEOM", form, level, r.x, r.y, r.w, r.h)
                    end
                    emit(prefix .. form .. "-" .. level)
                    p:hideVolumeIndicator(true)
                    p:free()
                end
            end
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
