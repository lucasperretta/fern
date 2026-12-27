-- Render scene: the listening lock screen (R75 12.3, lockscreen.lua) with
-- the real taller player bar in lock-screen mode (playerbar.lua): controls
-- unlocked, controls locked, mid hold-to-unlock (half filled); in color,
-- grayscale (an 8-bit buffer) and landscape; then without a cover, where
-- Light mode has to show, pixel for pixel, what Night mode shows. The cover
-- is a synthetic drawing (bands of green and a sun, as the mock's), never a real book's.
-- The image packs only patches/, so stage the plugin's lockscreen.lua,
-- audiobookplayer.lua, playerbar.lua, miniicon.lua, volumeindicator.lua,
-- speedprefs.lua, speeddial.lua, icons/lucide-fine/ and icons/player-bar/
-- in <patches>/audiobook/ (run-lock-screen.sh does) and pass that copy as
-- KOBO_PATCHES; run with KOBO_RENDER_SCRIPT=scene-lock-screen.lua and a
-- private KOBO_RENDER_OUT.
-- Each state is drawn the way UIManager draws it: the lock window's
-- paintTo, then the player's above it. Prints KOBO_GEOM lines and KOBO_BAD
-- for a state that failed to draw.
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
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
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
local TextBoxWidget = require("ui/widget/textboxwidget")
package.loaded.audiobook_gettext = function(s) return s end
local Player = dofile("/patches/audiobook/audiobookplayer.lua")
assert(Player.speedModule("speedprefs"), "speedprefs.lua staged")
local PlayerBar = assert(Player.speedModule("playerbar"), "playerbar.lua staged")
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
-- Night mode paints into an inverted buffer: the PNG shows the panel.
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
local function emitCrop(name, x, y, w, h)
    x, y = math.max(0, x), math.max(0, y)
    w, h = math.min(w, W - x), math.min(h, H - y)
    local crop = BB.new(w, h, screen.bb:getType())
    crop:blitFrom(screen.bb, 0, 0, x, y, w, h)
    if screen.night_mode then crop:invertRect(0, 0, w, h) end
    emitBB(name, crop)
    crop:free()
end


local LockScreen = dofile("/patches/audiobook/lockscreen.lua")
LockScreen.deps.now = function() return 0 end
LockScreen.deps.clockText = function() return "9:41" end
step("lock screen module")

-- The synthetic cover: the mock's drawing at 700 x 1040 (its 350 x 520 CSS
-- px box), a gradient sky, a sun, two hills.
local function syntheticCover()
    local cw, ch = 700, 1040
    local bb = BB.new(cw, ch, BB.TYPE_BBRGB32)
    local function rgb(r, g, b)
        if KOBO_COLOR then return BB.ColorRGB32(r, g, b, 0xFF) end
        return BB.Color8(math.floor(0.299 * r + 0.587 * g + 0.114 * b))
    end
    local function rect(x, y, w, h, c)
        if KOBO_COLOR then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
    end
    for yy = 0, ch - 1, 8 do
        local t = yy / ch
        rect(0, yy, cw, 8, rgb(math.floor(0x3e - 0x1d * t), math.floor(0x6a - 0x33 * t), math.floor(0x5a - 0x2b * t)))
    end
    bb:paintCircle(math.floor(cw * 0.70), math.floor(ch * 0.28), 140, rgb(0xef, 0xe3, 0xc2))
    bb:paintCircle(math.floor(cw * 0.70), math.floor(ch * 0.28), 92, rgb(0xd8, 0xb2, 0x5a))
    -- Hills: rounded tops drawn as wide circles, clipped by the frame.
    local hill1, hill2 = rgb(0x5b, 0x81, 0x70), rgb(0x1b, 0x2e, 0x27)
    for yy = math.floor(ch * 0.50), ch - 1, 2 do
        local d = (yy - ch * 0.50) / (ch * 0.12)
        local half = math.min(cw, math.floor(cw * 0.75 * math.sqrt(math.max(0, d))))
        rect(math.floor(cw / 2 - half), yy, 2 * half, 2, hill1)
    end
    for yy = math.floor(ch * 0.69), ch - 1, 2 do
        local d = (yy - ch * 0.69) / (ch * 0.10)
        local half = math.min(cw, math.floor(cw * 0.80 * math.sqrt(math.max(0, d))))
        rect(math.floor(cw * 0.42 - half), yy, 2 * half, 2, hill2)
    end
    return bb
end

local settings = {}
local plugin = {
    getSetting = function(_, k, default) if settings[k] == nil then return default end return settings[k] end,
    setSetting = function(_, k, v) settings[k] = v end,
}
local function newPlayer(opts)
    settings.corner_audio_player = false
    local p = Player:new{
        plugin = plugin, start_minimized = true, is_playing = true,
        title = "The Harbour", chapter_title = "8. Chapter Eight", current_time_str = "12:04 / 41:10",
        progress = 29, playback_speed = 1.15, volume_pct = 60,
        chapter_position = function() return 8, 31 end,
        on_play_pause = function() end, on_skip_back = function() end, on_skip_forward = function() end,
        on_speed = function() end, on_refocus = function() end, on_volume = function() end,
        on_close = function() end, on_chapter_list = function() end,
    }
    p.visible = true
    p:updateSleepTimer(28 * 60, true)
    p:setLockScreenMode(true)
    if opts.locked then p:setControlsLocked(true) end
    if opts.fill then p:getTallBar()._fill = opts.fill end
    return p
end

local function r(t) return t and ("%d,%d %dx%d"):format(t.x, t.y, t.w, t.h) or "-" end
local function state(name, opts)
    local good, why = pcall(function()
        local p = newPlayer(opts)
        assert(p:isExpanded() and p:isLockScreenMode(), "the bar in lock-screen mode")
        local win = LockScreen.LockWindow.new{ plugin = plugin, player = p, cover_bb = not opts.no_cover and syntheticCover() or nil }
        win:paintTo(screen.bb, 0, 0)
        p:paintTo(screen.bb, 0, 0)
        print(("KOBO_GEOM %s bar %s cover %s clock %s battery %s collapse %s"):format(name, r(p.dimen),
            r(win.cover_rect), r(win.clock_rect), r(win.battery_rect), r(p:getTallBar().L.collapse)))
        if p.dimen.h ~= 416 then print(("KOBO_BAD %s bar is %d px, not 416"):format(name, p.dimen.h)) end
        if not win.cover_rect and not opts.no_cover then print("KOBO_BAD " .. name .. " no cover") end
        if p:getTallBar().L.collapse then print("KOBO_BAD " .. name .. " shows the collapse control") end
        emit(name)
        if opts.no_cover then
            -- Night mode on the Kobo: the same buffer, inverted by the panel.
            local night = BB.new(W, H, screen.bb:getType())
            screen.night_mode = true
            win:paintTo(night, 0, 0)
            p:paintTo(night, 0, 0)
            screen.night_mode = false
            night:invertRect(0, 0, W, H)
            local ffi = require("ffi")
            if ffi.string(night.data, night.stride * night.h) ~= ffi.string(screen.bb.data, screen.bb.stride * screen.bb.h) then
                print("KOBO_BAD " .. name .. " differs from Night mode")
            end
            if screen.bb:getPixel(2, 2):getColor8().a ~= 0 or screen.bb:getPixel(2, H - 2):getColor8().a ~= 0 then
                print("KOBO_BAD " .. name .. " is not black")
            end
            emitBB(name .. "-night", night)
            night:free()
        end
        win:free()
        p:free()
    end)
    if not good then print("KOBO_BAD " .. name .. " " .. tostring(why)) end
end

state("lock-screen-default", {})
G_reader_settings:saveSetting("library_grid_radius", 12)
state("lock-screen", {})
state("lock-screen-locked", { locked = true })
state("lock-screen-hold", { locked = true, fill = 0.5 })
state("lock-screen-no-cover", { no_cover = true })
state("lock-screen-no-cover-locked", { no_cover = true, locked = true })
state("lock-screen-no-cover-hold", { no_cover = true, locked = true, fill = 0.5 })
local book_ui = plugin.ui
plugin.ui = { view = { page_bgcolor = BB.Color8(0xDD) } } -- a page color: only the paper with a cover takes it
state("lock-screen-page-color", {})
state("lock-screen-no-cover-page-color", { no_cover = true })
plugin.ui = book_ui

KOBO_COLOR = false
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BB8)
state("lock-screen-gray", {})
state("lock-screen-locked-gray", { locked = true })
state("lock-screen-no-cover-gray", { no_cover = true })
KOBO_COLOR = true
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)

W, H = 1680, 1264
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
state("lock-screen-landscape", {})
G_reader_settings:saveSetting("library_grid_radius_landscape", 0)
state("lock-screen-square", {})
state("lock-screen-no-cover-landscape", { no_cover = true })
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
