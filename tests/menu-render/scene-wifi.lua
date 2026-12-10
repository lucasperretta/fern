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
local level, charging, charged = 100, false, false
local power = { getCapacity = function() return level end, isCharging = function() return charging end,
    isCharged = function() return charged end, getBatterySymbol = function() return "" end }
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
step("uimanager")

local Net = {}
package.loaded["ui/network/manager"] = Net
package.loaded["ui/widget/networksetting"] = {}
require("datetime").secondsToHour = function() return "19:42" end
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local Theme = assert(package.loaded.kobo_theme, "theme")
print("KOBO_GEOM blitter c=" .. tostring(BB:getUseCBB()))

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
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end
local wifi, bt = "connected", "ready"
local radios = { status = function() return { wifi = wifi, bluetooth = bt } end, open = function() end }
local dirty = {}
UIManager.setDirty = function(_, widget, mode, region) if region then dirty[#dirty + 1] = region end end
UIManager.isWidgetShown = function() return true end
local function bar(reader)
    local window = { handleEvent = function() end }
    return StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = reader,
        back = function() end, search = function() end }
end
local BAR_H = StatusBar.height()
local WIFI = { "connected", "joining", "idle", "off" }
local MODES = {
    { "color", {} }, { "gray", { color = false } }, { "night", { night = true } },
    { "bars", { bars = true } }, { "bars-night", { bars = true, night = true } }, { "bars-gray", { bars = true, color = false } },
}
local function mode(opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night or false
    Theme.set("palette", "rose"); Theme.set("intensity", "strong"); Theme.set("bars", opts.bars or false)
end
-- Sheets: every Wi-Fi state, reader and home, per mode.
for _, m in ipairs(MODES) do
    mode(m[2])
    local canvas = BB.new(W, BAR_H * 8, BB.TYPE_BBRGB32)
    if m[2].night then canvas:setInverse(1) end
    canvas:fill(BB.COLOR_WHITE)
    local row = 0
    for _, kind in ipairs({ "reader", "home" }) do
        for _, w in ipairs(WIFI) do
            wifi = w
            local s = bar(kind == "reader")
            s:paintTo(canvas, 0, row * BAR_H)
            local sl = s.slots[3]
            print(string.format("KOBO_GEOM wifi %s %s %s x=%d ink=%d..%d region=%d+%d bt_x=%d", m[1], kind, w,
                sl.icon_x, sl.icon_ink.left, sl.icon_ink.right, sl.region.x, sl.region.w, s.slots[4].icon_x))
            s:free()
            row = row + 1
        end
    end
    canvas:setInverse(0)
    emit("wifi-" .. m[1], canvas)
    canvas:free()
end
-- Transitions: what the screen shows after only the dirty rects are refreshed.
local function frame(s)
    local bb = BB.new(W, BAR_H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); s:paintTo(bb, 0, 0); return bb
end
local function stale(before, after, rects)
    local shown = before:copy()
    for _, r in ipairs(rects) do shown:blitFrom(after, r.x, r.y, r.x, r.y, r.w, r.h) end
    local n = 0
    for y = 0, BAR_H - 1 do for x = 0, W - 1 do
        local a, b = shown:getPixel(x, y):getColorRGB32(), after:getPixel(x, y):getColorRGB32()
        if a.r ~= b.r or a.g ~= b.g or a.b ~= b.b then n = n + 1 end
    end end
    return n, shown
end
local sheet = BB.new(W, BAR_H * 24, BB.TYPE_BBRGB32); sheet:fill(BB.COLOR_WHITE)
local row = 0
for _, m in ipairs({ MODES[1], MODES[4] }) do
    mode(m[2])
    for _, how in ipairs({ "event", "minute" }) do
        for _, a in ipairs(WIFI) do for _, b in ipairs(WIFI) do if a ~= b then
            wifi = a
            local s = bar(true)
            local before = frame(s)
            wifi = b; dirty = {}
            if how == "event" then
                s:refreshRadios(true)
            else
                s:refresh(true)
            end
            local after = frame(s)
            local n, shown = stale(before, after, dirty)
            print(string.format("KOBO_STALE %s %s %s->%s stale=%d rects=%d", m[1], how, a, b, n, #dirty))
            if n > 0 and row < 24 then sheet:blitFrom(shown, 0, row * BAR_H, 0, 0, W, BAR_H); row = row + 1 end
            before:free(); after:free(); shown:free(); s:free()
        end end end
    end
end
emit("wifi-stale", sheet)
-- Zoomed marks: each radio icon at the bar size, 4x.
mode({})
local IconWidget = require("ui/widget/iconwidget")
local size = StatusBar.pixels(21)
local names = { "wifi", "wifi-pending", "wifi-idle", "wifi-off", "bluetooth", "bluetooth-ready", "light_mode", "search" }
local z = BB.new(size * 4 * #names, size * 4, BB.TYPE_BBRGB32); z:fill(BB.COLOR_WHITE)
for i, n in ipairs(names) do
    local icon = IconWidget:new{ icon = "lucide-fine/" .. n, width = size, height = size, alpha = true }
    local t = BB.new(size, size, BB.TYPE_BBRGB32); t:fill(BB.COLOR_WHITE); icon:paintTo(t, 0, 0)
    local top, bottom, left, right = size, -1, size, -1
    for y = 0, size - 1 do for x = 0, size - 1 do
        local c = t:getPixel(x, y):getColorRGB32()
        if c.r < 250 then top = math.min(top, y); bottom = math.max(bottom, y); left = math.min(left, x); right = math.max(right, x) end
        for dy = 0, 3 do for dx = 0, 3 do z:setPixel((i - 1) * size * 4 + x * 4 + dx, y * 4 + dy, c) end end
    end end
    print(string.format("KOBO_GEOM icon %s size=%d ink x=%d..%d y=%d..%d", n, size, left, right, top, bottom))
    t:free(); icon:free()
end
emit("wifi-zoom", z)
step("wifi done")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
