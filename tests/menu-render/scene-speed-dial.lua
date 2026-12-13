-- Render scene: the audiobook plugin's Playback speed sheet (speeddial.lua),
-- states "Speed dial" and "Quick speeds" of docs/menu-redesign/speed.html,
-- over a reading page with a stand-in narration bar or corner player.
-- The image packs only patches/, so stage the plugin's speeddial.lua and
-- speedprefs.lua (and its icons/kobo-menu) in <patches>/audiobook/ and pass that
-- copy as KOBO_PATCHES; run with KOBO_RENDER_SCRIPT=scene-speed-dial.lua and a
-- private KOBO_RENDER_OUT. The bar and corner are drawn here, not the player's;
-- scene-corner-player.lua renders the real corner player and its speed label.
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
local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
step("uimanager")

-- The shared theme, as Fern loads it.
dofile("/patches/KoboThemeLoad.lua")
package.loaded.audiobook_gettext = function(s) return s end
local SpeedDial = dofile("/patches/audiobook/speeddial.lua")
local SpeedPrefs = package.loaded.audiobook_speedprefs
step("speed dial module")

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

-- Reading page with the status bar and a stand-in narration bar or corner player.
local PAGE = "The tide had gone out further than anyone in the village could remember. Boats lay on "
    .. "their sides in the grey mud, and the gulls walked between them as if they owned the harbour now. "
    .. "Mara stood at the end of the pier with her hands in her pockets and counted the posts that had "
    .. "never been dry in her lifetime. Seventeen. Eighteen. The last one was green to the top, furred "
    .. "with weed that hung limp in the still air. Behind her the bell of the chapel began to ring, slow "
    .. "and uneven, the way it did when old Tomas was the one pulling the rope. She did not turn around. "
    .. "Out past the harbour wall, where the sea should have been, something long and dark was lying "
    .. "across the sand, and it had not been there yesterday."
local bar_h = math.floor(44 * 2.107 + 0.5)
local function underlay(w, h, corner)
    screen.bb:fill(BB.COLOR_WHITE)
    screen.bb:paintRect(0, 0, w, 127, BB.COLOR_WHITE)
    screen.bb:paintRect(0, 126, w, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "100%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 45)
    local text = TextBoxWidget:new{ text = PAGE .. "\n\n" .. PAGE, face = Font:getFace("NotoSerif-Regular.ttf", 21),
        width = w - 200, alignment = "justify" }
    text:paintTo(screen.bb, 100, 200)
    text:free()
    if corner then
        local s = math.floor(30 * 2.107 + 0.5)
        local inset = math.floor(6 * 2.107 + 0.5)
        local x = w - inset - 4 * s - 3 * 8
        for i = 0, 3 do
            local bx = x + i * (s + 8)
            screen.bb:paintRoundedRect(bx, h - inset - s, s, s, BB.COLOR_WHITE, 13)
            screen.bb:paintBorder(bx, h - inset - s, s, s, 2, BB.COLOR_DARK_GRAY, 13)
            local label = TextWidget:new{ text = ({ "1.15×", "-15", "+15", "II" })[i + 1],
                face = Font:getFace("cfont", 12) }
            label:paintTo(screen.bb, bx + math.floor((s - label:getSize().w) / 2), h - inset - s + 20)
        end
        return h - inset - s
    end
    screen.bb:paintRect(0, h - bar_h, w, bar_h, BB.COLOR_WHITE)
    screen.bb:paintRect(0, h - bar_h, w, 2, BB.COLOR_BLACK)
    TextWidget:new{ text = "II     ≡     −     +          Chapter eight  12:04 / 41:10          −   +   1.15×   ⌄   ×",
        face = Font:getFace("cfont", 19) }:paintTo(screen.bb, 40, h - bar_h + 26)
    return h - bar_h
end

local function store(list)
    local s = { data = { quick_speeds = list } }
    function s:getSetting(key, default) if self.data[key] ~= nil then return self.data[key] end return default end
    function s:setSetting(key, value) self.data[key] = value end
    return s
end
local function tapAt(dial, id)
    for _, t in ipairs(dial.targets) do
        if t.id == id then
            return dial:onTapDial(nil, { pos = { x = t.screen.x + math.floor(t.screen.w / 2),
                y = t.screen.y + math.floor(t.screen.h / 2) } })
        end
    end
    error("no target " .. id)
end
local changes = {}
local function open(opts)
    opts.on_change = function(v) changes[#changes + 1] = v end
    return SpeedDial:new(opts)
end
local function render(name, dial, w, h, corner)
    underlay(w, h, corner)
    dial:paintTo(screen.bb, 0, 0)
    emit(name)
    step("rendered " .. name)
end
local function chapter_left(speed) return (29 * 60 + 6) / speed, "chapter" end

-- Speed dial: 1.15× set on the dial, default quick speeds, time left known.
local dial = open{ store = store(nil), speed = 1.15, time_left_func = chapter_left }
render("speed-dial", dial, W, H)
-- A tap on + (a partial refresh in the player; here the whole sheet repaints).
tapAt(dial, "plus")
render("speed-dial-plus", dial, W, H)
UIManager:close(dial)

-- Quick speeds: Edit with 1.25× just added (eight chips, Add off).
dial = open{ store = store(nil), speed = 1.25, time_left_func = chapter_left }
tapAt(dial, "edit")
tapAt(dial, "save")
render("speed-quick-edit", dial, W, H)
-- At two quick speeds: no remove marks, and the chips take no press (no
-- message any more, so there is nothing to tap for).
local two = store{ 1, 1.5 }
UIManager:close(dial)
dial = open{ store = two, speed = 1 }
tapAt(dial, "edit")
render("speed-quick-minimum", dial, W, H)
UIManager:close(dial)

-- Limits: at 3×, + off with "max" under it, no time-left line.
dial = open{ store = store(nil), speed = 3 }
tapAt(dial, "plus")
render("speed-dial-max", dial, W, H)
UIManager:close(dial)
-- The end stops with the time-left line known: "max" / "min" under the off
-- button and the line under the value share the readout without touching.
dial = open{ store = store(nil), speed = 3, time_left_func = chapter_left }
render("speed-dial-max-time-left", dial, W, H)
UIManager:close(dial)
dial = open{ store = store(nil), speed = 0.5, time_left_func = chapter_left }
render("speed-dial-min-time-left", dial, W, H)
UIManager:close(dial)

-- Opened from the corner player: the caller passes the corner's top edge.
local corner_top = underlay(W, H, true)
dial = open{ store = store(nil), speed = 1.15, bottom = corner_top, time_left_func = chapter_left }
render("speed-dial-corner", dial, W, H, true)
UIManager:close(dial)

-- Grayscale (the theme turns the accent to its gray).
KOBO_COLOR = false
dial = open{ store = store(nil), speed = 1.15, time_left_func = chapter_left }
render("speed-dial-gray", dial, W, H)
UIManager:close(dial)
KOBO_COLOR = true

-- Night mode: the framebuffer inverts what the sheet paints.
screen.night_mode = true
dial = open{ store = store(nil), speed = 1.15, time_left_func = chapter_left }
-- Paint inverted, then save with the inverse flag cleared, as the panel and
-- Speed page scenes do: saving with the flag still set reads the pixels back
-- through the inversion, which gave a day picture.
screen.bb:setInverse(1)
underlay(W, H)
dial:paintTo(screen.bb, 0, 0)
screen.bb:setInverse(0)
emit("speed-dial-night")
step("rendered speed-dial-night")
UIManager:close(dial)
screen.night_mode = false

-- The primary fill (Theme.primaryFill): Edit with two quick speeds, so "Add
-- 1.15×" is the filled button, in Rose at Strong by day and at night with
-- "Keep palette hues" (Rose is one of the fills that step darker there).
do
    local Theme = package.loaded.kobo_theme
    if Theme and Theme.set and Theme.primaryFill then
        Theme.set("palette", "rose")
        local function edit(name, night)
            screen.night_mode = night
            Theme.set("night_hues", night)
            dial = open{ store = store{ 1, 1.5 }, speed = 1.15, time_left_func = chapter_left }
            tapAt(dial, "edit")
            screen.bb:setInverse(night and 1 or 0)
            underlay(W, H)
            dial:paintTo(screen.bb, 0, 0)
            screen.bb:setInverse(0)
            emit(name)
            step("rendered " .. name)
            UIManager:close(dial)
        end
        edit("speed-dial-add-rose", false)
        edit("speed-dial-add-rose-night-hues", true)
        screen.night_mode = false
        Theme.reset()
    else
        step("primary fill renders skipped: no theme primaryFill")
    end
end

-- The corner player's speed button beside its real neighbors, at three
-- speeds, cropped from the bottom right and enlarged 3×.
local function emitCrop(name, x, y, w, h, factor)
    local crop = BB.new(w, h, BB.TYPE_BBRGB32)
    crop:blitFrom(screen.bb, 0, 0, x, y, w, h)
    local big = crop:scale(w * factor, h * factor)
    local path = "/tmp/" .. name .. ".png"
    big:writePNG(path)
    crop:free(); big:free()
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
do
    local Player = dofile("/patches/audiobook/audiobookplayer.lua")
    local miniIcon = dofile("/patches/audiobook/miniicon.lua")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local s = screen:scaleBySize(30)
    local speed_w = screen:scaleBySize(Player.CORNER_SPEED_WIDTH or 40)
    local font = Player.CORNER_SPEED_FONT or 12
    local gap = screen:scaleBySize(4)
    local inset = screen:scaleBySize(6)
    print(("KOBO_GEOM corner-speed width %d font %d"):format(speed_w, font))
    underlay(W, H, false)
    screen.bb:paintRect(0, H - 4 * (s + 3 * inset), W, 4 * (s + 3 * inset), BB.COLOR_WHITE)
    local right = W - inset
    for i, label in ipairs({ "1×", "1.15×", "1.25×", "2.95×" }) do
        local y = H - inset - s - (i - 1) * (s + 3 * inset)
        local fake = setmetatable({ _speedText = function() return label end,
            _getThemeBackground = function() return BB.COLOR_WHITE end }, { __index = Player })
        local pill = Player._newSpeedPill(fake, speed_w, s, font, false)
        local play = miniIcon("play_arrow", s, s, nil, true, BB.COLOR_WHITE, 21)
        local border = require("ui/size").border.thin -- the player's own skip frame
        local seek = FrameContainer:new{ padding = 0, bordersize = border, radius = screen:scaleBySize(6),
            background = BB.COLOR_WHITE, HorizontalGroup:new{ allow_mirroring = false,
                miniIcon("seek-back-15", s - border, s - 2 * border, nil, false, nil, 21),
                miniIcon("seek-forward-15", s - border, s - 2 * border, nil, false, nil, 21) } }
        local x = right - s
        play:paintTo(screen.bb, x, y)
        x = x - gap - 2 * s
        seek:paintTo(screen.bb, x, y)
        x = x - gap - speed_w
        pill:paintTo(screen.bb, x, y)
    end
    local cw = speed_w + 3 * s + 2 * gap + 2 * inset + screen:scaleBySize(20)
    local ch = 4 * (s + 3 * inset)
    emitCrop("corner-speed", W - cw, H - ch, cw, ch, 3)
end

-- Rotation with the dial open above the corner player: the dial lays itself
-- out again for the landscape screen, above the rebuilt corner.
local portrait_corner = underlay(W, H, true)
local rotating = open{ store = store(nil), speed = 1.15, bottom = function() return portrait_corner end,
    time_left_func = chapter_left }

-- Landscape.
W, H = 1680, 1264
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.getWidth = function() return W end
screen.getHeight = function() return H end
dial = open{ store = store(nil), speed = 1.15, time_left_func = chapter_left }
render("speed-dial-landscape", dial, W, H)
UIManager:close(dial)
if rotating.relayout then
    portrait_corner = underlay(W, H, true)
    rotating:onSetDimensions()
    render("speed-dial-rotated", rotating, W, H, true)
    print(("KOBO_GEOM rotated frame %d %d %d %d corner top %d"):format(rotating.frame.x, rotating.frame.y,
        rotating.frame.w, rotating.frame.h, portrait_corner))
end
UIManager:close(rotating)
print("KOBO_CHANGES " .. table.concat(changes, ","))
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
