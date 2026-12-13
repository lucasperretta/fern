-- Render scene: the audiobook plugin's real corner player (its open button,
-- R79, drawn like the play circle since R85; the pill and its play/pause
-- circle) and the volume indicator, over a reading page, in portrait and
-- landscape, color, grayscale (an 8-bit buffer) and night. The image packs
-- only patches/, so stage the plugin's audiobookplayer.lua, playerbar.lua,
-- miniicon.lua, volumeindicator.lua, speedprefs.lua, icons/lucide-fine/ and
-- icons/player-bar/ in <patches>/audiobook/ and pass that copy as
-- KOBO_PATCHES; run with
-- KOBO_RENDER_SCRIPT=scene-corner-player.lua and a private KOBO_RENDER_OUT.
-- Each state is drawn the way UIManager draws it: the page, then the
-- player's own paintTo (which blends a translucent corner and paints the
-- indicator over it). The page is a stand-in: a status line and serif text.
-- Prints KOBO_GEOM lines with the pill and indicator boxes, and KOBO_BAD for a
-- state that failed to draw.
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
local SpeedPrefs = assert(Player.speedModule("speedprefs"), "speedprefs.lua staged")
assert(Player.speedModule("volumeindicator"), "volumeindicator.lua staged")
assert(Player.speedModule("playerbar"), "playerbar.lua staged (the open button needs the bar it opens)")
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
-- A crop around the player, enlarged, to judge the pill's details. The blit
-- reads what was painted, so a night crop is inverted back to the panel.
local function emitCrop(name, x, y, w, h, factor)
    x, y = math.max(0, x), math.max(0, y)
    w, h = math.min(w, W - x), math.min(h, H - y)
    local crop = BB.new(w, h, screen.bb:getType())
    crop:blitFrom(screen.bb, 0, 0, x, y, w, h)
    if screen.night_mode then crop:invertRect(0, 0, w, h) end
    local big = crop:scale(w * factor, h * factor)
    emitBB(name, big)
    crop:free(); big:free()
end

local PAGE = "The lighthouse keeper wrote the weather into the log every morning at six, whether or not "
    .. "anyone would read it. Wind from the west, steady. Sea moderate. A line of cloud along the horizon "
    .. "that might become rain by evening, or might not. She had kept the log for eleven winters, and in "
    .. "all that time the inspector had come only twice, and both times he had looked at the brass before "
    .. "he looked at the pages. Still she wrote. The habit had become a kind of company. On the morning the "
    .. "supply boat failed to come she wrote that too, and underlined it, and then sat for a while with the "
    .. "pen in her hand, listening to the gulls argue over something on the rocks below the tower."

local function underlay()
    screen.bb:fill(BB.COLOR_WHITE)
    screen.bb:paintRect(0, 126, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "100%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 45)
    local text = TextBoxWidget:new{ text = PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE,
        face = Font:getFace("NotoSerif-Regular.ttf", 21), width = W - 200, alignment = "justify" }
    text:paintTo(screen.bb, 100, 170)
    text:free()
end

local settings = {}
local plugin = {
    getSetting = function(_, k, default) if settings[k] == nil then return default end return settings[k] end,
    setSetting = function(_, k, v) settings[k] = v end,
}
local function newPlayer(opts)
    -- "Player opens as" (R79): the corner unless a state asks for the bar.
    settings.player_opens_as = opts.corner == false and "bottom" or "minified"
    settings.corner_player_opacity = opts.opacity or 100
    SpeedPrefs.setCornerShown(plugin, opts.speed ~= false)
    local p = Player:new{
        plugin = plugin, start_minimized = true, is_playing = opts.playing ~= false,
        title = "Chapter eight", chapter_title = "Chapter eight", current_time_str = "12:04 / 41:10",
        playback_speed = opts.rate or 1.15, volume_pct = opts.volume or 50,
        on_play_pause = function() end, on_skip_back = function() end, on_skip_forward = function() end,
        on_speed = function() end, on_refocus = function() end, on_volume = function() end,
        on_close = function() end, on_minimize = function() end, on_chapter_list = function() end,
    }
    p.visible = true
    if opts.return_hint then p:setReturnHint(true) end
    if opts.pending then p._corner_speed:setPending(true) end
    p:refreshCornerOpacity()
    return p
end

local function geom(name, p)
    local layout = p._tiny and p:_cornerLayout()
    local parts = {}
    for _, seg in ipairs(layout and layout.segs or {}) do parts[#parts + 1] = seg.id .. "@" .. seg.x .. "+" .. seg.w end
    local r = p._volume_hud_rect
    print(("KOBO_GEOM %s player %d,%d %dx%d open %s pill %s@%s circle %s segments %s indicator %s"):format(name,
        p.dimen.x, p.dimen.y, p.dimen.w, p.dimen.h, layout and layout.open_w or "-",
        layout and layout.pill_w or "-", layout and layout.pill_x or "-",
        layout and layout.play_x or "-", table.concat(parts, " "),
        r and ("%d,%d %dx%d"):format(r.x, r.y, r.w, r.h) or "-"))
end

-- The open button (R79), drawn like the play circle (R85): as large, and its
-- inside (read just inside its left edge on the vertical middle, clear of
-- the chevron) the same color as the play circle's at the same offset, so
-- it is see-through exactly as much as the play circle (40 % shows the page).
-- A stored night buffer is inverted back to the panel.
local function checkOpen(name, p)
    local layout = p:_cornerLayout()
    if layout.open_w == 0 then print(("KOBO_BAD %s no open button"):format(name)); return end
    local dx, py = math.floor(layout.open_w * 0.15), p.dimen.y + math.floor(p.dimen.h / 2)
    local function rgb(x)
        local c = screen.bb:getPixel(x, py):getColorRGB32()
        local r, g, b = c.r, c.g, c.b
        if screen.night_mode then r, g, b = 255 - r, 255 - g, 255 - b end
        return r, g, b
    end
    local r, g, b = rgb(p.dimen.x + dx)
    local pr, pg, pb = rgb(p.dimen.x + layout.play_x + dx)
    print(("KOBO_GEOM %s open fill %d,%d,%d play fill %d,%d,%d size %d"):format(name, r, g, b, pr, pg, pb,
        layout.open_w))
    if layout.open_w ~= p._corner_button.width then print(("KOBO_BAD %s open button size"):format(name)) end
    if math.abs(r - pr) > 2 or math.abs(g - pg) > 2 or math.abs(b - pb) > 2 then
        print(("KOBO_BAD %s open button not drawn like the play circle"):format(name))
    end
end

-- The play/pause circle's outline must be continuous: walk it a degree at a
-- time, halfway through its thickness, and expect ink at every step.
local function checkRing(name, p, open)
    local layout = p:_cornerLayout()
    local btn = open and p._corner_open or p._corner_button
    local d = math.min(btn.width, btn.height)
    local bw = math.max(1, btn.bordersize)
    local cx = p.dimen.x + (open and 0 or layout.play_x) + btn.width / 2
    local cy = p.dimen.y + btn.height / 2
    local mid = d / 2 - bw / 2
    local gaps = 0
    for deg = 0, 359 do
        local a = math.rad(deg)
        local px = math.floor(cx + mid * math.cos(a))
        local py = math.floor(cy + mid * math.sin(a))
        if screen.bb:getPixel(px, py):getColor8().a > 0x80 then gaps = gaps + 1 end
    end
    name = open and name .. " open" or name
    print(("KOBO_GEOM %s ring d=%d bw=%d gaps=%d"):format(name, d, bw, gaps))
    if gaps > 0 then print(("KOBO_BAD %s ring has %d gaps"):format(name, gaps)) end
end

local function state(name, opts, crop)
    local good, why = pcall(function()
        local p = newPlayer(opts)
        if opts.bar then
            -- The classic full-width bar (playback outside a book).
            p._tiny, p._tall = false, false
            p:_applyMinimizedGeometry()
            p:refreshCornerOpacity()
        end
        if opts.indicator then
            p.volume_pct = opts.indicator
            assert(p:showVolumeIndicator(), "indicator shows")
        end
        underlay()
        p:paintTo(screen.bb, 0, 0)
        geom(name, p)
        if p._minimized and p._tiny and (opts.opacity or 100) == 100 then
            checkRing(name, p)
            if p:_cornerOpenWidth() > 0 then checkRing(name, p, true) end
        end
        if p._minimized and p._tiny then checkOpen(name, p) end
        emit(name)
        if crop then
            local pad = screen:scaleBySize(16)
            emitCrop(name .. "-zoom", p.dimen.x - pad, p.dimen.y - pad, p.dimen.w + 2 * pad, p.dimen.h + 2 * pad, 3)
        end
        if opts.indicator and opts.zoom_indicator then
            local r, pad = p._volume_hud_rect, screen:scaleBySize(12)
            emitCrop(name .. "-indicator-zoom", r.x - pad, r.y - pad, r.w + 2 * pad, r.h + 2 * pad, 2)
        end
        p:hideVolumeIndicator(true)
        p:free()
    end)
    if not good then print("KOBO_BAD " .. name .. " " .. tostring(why)) end
end

local function states(suffix)
    -- The pill: playing and paused, the speed label shown and hidden, the
    -- return control, a speed waiting to apply, 100 % and 40 % opacity.
    state("pill-playing" .. suffix, { speed = false }, true)
    state("pill-paused" .. suffix, { playing = false }, true)
    state("pill-return" .. suffix, { return_hint = true }, true)
    state("pill-pending" .. suffix, { pending = true, rate = 1.25 }, true)
    state("pill-opacity40" .. suffix, { opacity = 40 }, true)
    -- The volume indicator above the corner player, at 0, 50 and 100 %.
    state("volume-0" .. suffix, { indicator = 0, zoom_indicator = true })
    state("volume-50" .. suffix, { indicator = 50, zoom_indicator = true })
    state("volume-100" .. suffix, { indicator = 100, zoom_indicator = true })
    -- Above a 40 % corner and above the full-width bar. (The full-screen
    -- player is gone, R75; the taller bar shows no indicator.)
    state("volume-50-opacity40" .. suffix, { indicator = 50, opacity = 40 })
    state("volume-50-bar" .. suffix, { indicator = 50, corner = false, bar = true })
end

states("")
-- The speed label at its shortest and widest, in the real pill.
state("pill-speed-1", { rate = 1 }, true)
state("pill-speed-2.95", { rate = 2.95 }, true)

-- Grayscale: an 8-bit buffer, as with color rendering off.
KOBO_COLOR = false
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BB8)
state("pill-gray", {}, true)
state("pill-gray-opacity40", { opacity = 40 }, true)
state("volume-50-gray", { indicator = 50, zoom_indicator = true })
KOBO_COLOR = true
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)

-- Night mode: the framebuffer inverts what is painted.
screen.night_mode = true
screen.bb:setInverse(1)
state("pill-night", {}, true)
state("pill-night-opacity40", { opacity = 40 }, true)
state("volume-50-night", { indicator = 50, zoom_indicator = true })
state("volume-100-night-opacity40", { indicator = 100, opacity = 40 })
screen.bb:setInverse(0)
screen.night_mode = false

-- Landscape.
W, H = 1680, 1264
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
state("pill-landscape", {}, true)
state("pill-return-landscape", { return_hint = true, playing = false }, true)
state("volume-0-landscape", { indicator = 0 })
state("volume-50-landscape", { indicator = 50 })
state("volume-100-landscape", { indicator = 100 })
state("volume-50-bar-landscape", { indicator = 50, corner = false, bar = true })
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
