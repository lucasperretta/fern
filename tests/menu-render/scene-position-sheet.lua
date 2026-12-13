-- Render scene: the reading-position Verdict sheet (2-fern-position-sheet.lua,
-- R73) over a reading page with a page-number footer: Storyteller ahead, Kobo
-- ahead, both at the same tenth and no side named (the jump's direction
-- unknown or against the percentages), in color, grayscale and hardware-style
-- night (painted inverted, saved with the inverse flag cleared), plus the
-- Storyteller-ahead case in two other palettes. Made-up filler text only.
-- Run with KOBO_RENDER_SCRIPT=scene-position-sheet.lua and a private
-- KOBO_RENDER_OUT; it needs only patches/.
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
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasKeys = true, isKobo = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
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
UIManager.show = function() end
UIManager.close = function() end
UIManager.setDirty = function() end
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.unschedule = function() end

-- The reader's footer as the sheet reads it: shown, 110 px (the mock's).
local FOOTER = 110
package.loaded["apps/reader/readerui"] = { instance = { view = {
    footer_visible = true, footer = { getHeight = function() return FOOTER end } } } }

dofile("/patches/KoboThemeLoad.lua")
pcall(dofile, "/patches/KoboPopup.lua")
local Theme = package.loaded.kobo_theme
local Sheet = dofile("/patches/2-fern-position-sheet.lua")
step("sheet module")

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

local PAGE = "The shore was closer than it had seemed from the hill. She rested a hand on the gate and "
    .. "listened. In the stillness before dawn she heard the rain moving across the water.\n\n"
    .. "A narrow path followed the water. The gray stones shone in the light; somewhere across the bay a "
    .. "boat eased away from its mooring.\n\n"
    .. "By the time the lamps went out along the quay she had counted the boats twice, and still the one "
    .. "she waited for had not come in. The wind turned, carrying salt and woodsmoke up the lane.\n\n"
    .. "She told herself the tide was late, and that tides were often late in this season, and that none "
    .. "of it meant anything at all."
local function underlay()
    screen.bb:fill(BB.COLOR_WHITE)
    TextWidget:new{ text = "100%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 46, 55)
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    local text = TextBoxWidget:new{ text = PAGE, face = Font:getFace("NotoSerif-Regular.ttf", 22),
        width = W - 220, alignment = "left", line_height = 0.5 }
    text:paintTo(screen.bb, 110, 260)
    text:free()
    screen.bb:paintRect(0, H - FOOTER, W, 2, BB.COLOR_GRAY)
    local number = TextWidget:new{ text = "62 / 318", face = Font:getFace("cfont", 16) }
    local size = number:getSize()
    number:paintTo(screen.bb, math.floor((W - size.w) / 2), H - math.floor(FOOTER / 2) - math.floor(size.h / 2))
    number:free()
end

local function locator(part) return { href = "ch1", locations = { totalProgression = part } } end
local noop = function() end
-- where(): the page now and the page Use Storyteller lands on, in the
-- percentages' order unless `unknown` (no landing page: no side named).
local function make(kobo, storyteller, unknown)
    return Sheet:new{
        title = "Choose a reading position", dismissable = true, tap_close_callback = noop,
        kobo_locator = locator(kobo), storyteller_locator = locator(storyteller),
        where = function() return 62, not unknown and (storyteller > kobo and 70 or 50) or nil end,
        buttons = { { { text = "Keep Kobo", callback = noop }, { text = "Use Storyteller", callback = noop } },
            { { text = "Decide later", id = "close", callback = noop } } },
    }
end

local CASES = {
    { "storyteller-ahead", 0.413, 0.478 },
    { "kobo-ahead", 0.478, 0.413 },
    { "equal", 0.4781, 0.4779 },
    { "no-side", 0.413, 0.478, true },
}
local MODES = {
    { "", {} },
    { "-gray", { color = false } },
    { "-night", { night = true } },
}
local function render(name, kobo, storyteller, unknown)
    local done, why = pcall(function()
        Theme.invalidate()
        local sheet = make(kobo, storyteller, unknown)
        assert(sheet.geom, "the sheet fell back to the stock dialog")
        if screen.night_mode then screen.bb:setInverse(1) end
        underlay()
        sheet:paintTo(screen.bb, 0, 0)
        screen.bb:setInverse(0)
        local L = sheet.geom
        if L.y + L.h + L.shadow > H - FOOTER then print("KOBO_BAD " .. name .. ": the sheet covers the footer") end
        emit(name)
        step("rendered " .. name)
    end)
    screen.bb:setInverse(0)
    if not done then print("KOBO_SCENE_ERROR " .. name .. ": " .. tostring(why)) end
end

for _, m in ipairs(MODES) do
    KOBO_COLOR = m[2].color ~= false
    screen.night_mode = m[2].night or false
    G_reader_settings:saveSetting("night_mode", screen.night_mode)
    for _, case in ipairs(CASES) do render("position-" .. case[1] .. m[1], case[2], case[3], case[4]) end
end
KOBO_COLOR, screen.night_mode = true, false
G_reader_settings:saveSetting("night_mode", false)
for _, palette in ipairs({ "rose", "sky" }) do
    Theme.set("palette", palette)
    render("position-storyteller-ahead-" .. palette, 0.413, 0.478)
end
Theme.set("palette", "sage")
step("position sheet done")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
