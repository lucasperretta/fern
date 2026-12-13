-- Render scene: the audiobook plugin's real taller player bar (R75,
-- playerbar.lua, the approved D2 mock) in the narration player: over a
-- reading page; with the controls locked; mid hold-to-unlock (half filled);
-- in lock-screen mode over a stand-in cover; in color, grayscale (an 8-bit
-- buffer), night mode and landscape.
-- The image packs only patches/, so stage the plugin's audiobookplayer.lua,
-- playerbar.lua, miniicon.lua, volumeindicator.lua, speedprefs.lua,
-- speeddial.lua, icons/lucide-fine/ and icons/player-bar/ in
-- <patches>/audiobook/ (run-player-bar.sh does) and pass that copy as
-- KOBO_PATCHES; run with KOBO_RENDER_SCRIPT=scene-player-bar.lua and a
-- private KOBO_RENDER_OUT.
-- Each state is drawn the way UIManager draws it: the page, then the
-- player's own paintTo. Prints KOBO_GEOM lines with the bar's rows and
-- controls, and KOBO_BAD for a state that failed to draw.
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

local PAGE = "The lighthouse keeper wrote the weather into the log every morning at six, whether or not "
    .. "anyone would read it. Wind from the west, steady. Sea moderate. A line of cloud along the horizon "
    .. "that might become rain by evening, or might not. She had kept the log for eleven winters, and in "
    .. "all that time the inspector had come only twice, and both times he had looked at the brass before "
    .. "he looked at the pages. Still she wrote. The habit had become a kind of company. On the morning the "
    .. "supply boat failed to come she wrote that too, and underlined it, and then sat for a while with the "
    .. "pen in her hand, listening to the gulls argue over something on the rocks below the tower."

local function page()
    screen.bb:fill(BB.COLOR_WHITE)
    screen.bb:paintRect(0, 126, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "72%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 45)
    local text = TextBoxWidget:new{ text = PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE,
        face = Font:getFace("NotoSerif-Regular.ttf", 21), width = W - 200, alignment = "justify" }
    text:paintTo(screen.bb, 100, 170)
    text:free()
end

-- The lock screen's stand-in: a dark page with a drawn cover (bands of
-- green and a sun), not a real book's cover.
local function lockScreen()
    screen.bb:fill(BB.COLOR_WHITE)
    TextWidget:new{ text = "9:41", face = Font:getFace("cfont", 14) }:paintTo(screen.bb, 48, 40)
    local cw, ch = math.floor(W * 0.55), math.floor(W * 0.55 * 1.48)
    local cx, cy = math.floor((W - cw) / 2), 120
    local function rect(x, y, w, h, r, g, b)
        if KOBO_COLOR then screen.bb:paintRectRGB32(x, y, w, h, BB.ColorRGB32(r, g, b, 0xFF))
        else screen.bb:paintRect(x, y, w, h, BB.Color8(math.floor(0.299 * r + 0.587 * g + 0.114 * b))) end
    end
    rect(cx, cy, cw, ch, 0x3a, 0x6b, 0x5a)
    rect(cx, cy + math.floor(ch * 0.52), cw, math.floor(ch * 0.48), 0x5c, 0x87, 0x74)
    rect(cx, cy + math.floor(ch * 0.74), cw, ch - math.floor(ch * 0.74), 0x1c, 0x2e, 0x2a)
    local sun = KOBO_COLOR and BB.ColorRGB32(0xd9, 0xb3, 0x5c, 0xFF) or BB.Color8(0xb4)
    if KOBO_COLOR then
        screen.bb:paintCircle(cx + math.floor(cw * 0.7), cy + math.floor(ch * 0.28), math.floor(cw * 0.14), sun)
    end
end

local settings = {}
local plugin = {
    getSetting = function(_, k, default) if settings[k] == nil then return default end return settings[k] end,
    setSetting = function(_, k, v) settings[k] = v end,
}
local function newPlayer(opts)
    settings.corner_audio_player = false
    local p = Player:new{
        plugin = plugin, start_minimized = true, is_playing = opts.playing ~= false,
        title = "The Harbour", chapter_title = "8. Chapter Eight", current_time_str = "12:04 / 41:10",
        progress = 29, playback_speed = 1.15, volume_pct = 60,
        chapter_position = function() return 8, 31 end,
        on_play_pause = function() end, on_skip_back = function() end, on_skip_forward = function() end,
        on_speed = function() end, on_refocus = function() end, on_volume = function() end,
        on_close = function() end, on_chapter_list = function() end,
    }
    p.visible = true
    if opts.sleep ~= false then p:updateSleepTimer(28 * 60, true) end
    if opts.loading then p:setLoadingText(opts.loading) end
    if opts.lock_screen then p:setLockScreenMode(true) end
    if opts.locked then p:setControlsLocked(true) end
    if opts.fill then p:getTallBar()._fill = opts.fill end
    if opts.return_hint then p._return_hint_active = true end
    return p
end

local function geom(name, p)
    local bar = p:getTallBar()
    local L = bar.L
    local function r(t) return t and ("%d,%d %dx%d"):format(t.x, t.y, t.w, t.h) or "-" end
    print(("KOBO_GEOM %s bar %d,%d %dx%d rows %d/%d/%d/%d play %s speed %s sleep %s volume %s lock %s collapse %s"):format(
        name, p.dimen.x, p.dimen.y, p.dimen.w, p.dimen.h, L.r1.h, L.r2.h, L.r3.h, L.r4.h,
        r(L.play), r(L.speed), r(L.sleep), r(L.volume), r(L.lock), r(L.collapse)))
    if p.dimen.h ~= 416 then print(("KOBO_BAD %s bar is %d px, not 416"):format(name, p.dimen.h)) end
end

local function state(name, opts)
    local good, why = pcall(function()
        local p = newPlayer(opts)
        assert(p:isExpanded(), "the taller bar shows")
        if opts.lock_screen then lockScreen() else page() end
        p:paintTo(screen.bb, 0, 0)
        geom(name, p)
        emit(name)
        emitCrop(name .. "-bar", 0, p.dimen.y - 16, W, p.dimen.h + 16)
        p:free()
    end)
    if not good then print("KOBO_BAD " .. name .. " " .. tostring(why)) end
end

state("bar-book", {})
state("bar-locked", { lock_screen = true, locked = true })
state("bar-hold", { lock_screen = true, locked = true, fill = 0.5 })
state("bar-lockscreen", { lock_screen = true })
state("bar-paused-return", { playing = false, sleep = false, return_hint = true })
state("bar-loading", { loading = "Loading 2 / 8" })

-- Grayscale: an 8-bit buffer, as with color rendering off.
KOBO_COLOR = false
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BB8)
state("bar-book-gray", {})
state("bar-locked-gray", { lock_screen = true, locked = true })
state("bar-hold-gray", { lock_screen = true, locked = true, fill = 0.5 })
KOBO_COLOR = true
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)

-- Night mode: the framebuffer inverts what is painted.
screen.night_mode = true
screen.bb:setInverse(1)
state("bar-book-night", {})
screen.bb:setInverse(0)
screen.night_mode = false

-- Landscape.
W, H = 1680, 1264
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
state("bar-book-landscape", {})
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
