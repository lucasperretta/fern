-- KOBO_RENDER_SCRIPT=phase9/li.lua. Render Frontlight with native widgets.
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
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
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
local UIManager = require("ui/uimanager")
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
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
local brightness, warmth
function power:frontlightIntensity() return brightness end
function power:frontlightWarmth() return warmth end
local auto = { activate = 2, control_warmth = true, sched_warmth_index = 1,
    sched_times_s = { 20*3600 }, sched_warmths = { 80 } }
local host = {}
G_reader_settings:saveSetting("twelve_hour_clock", true)
local gettext = require("gettext")
require("datetime")
local function noop() end
UIManager.show, UIManager.setDirty = noop, noop
dofile("/patches/FernWindow.lua")
dofile("/patches/FernNumber.lua")
local original = gettext.translation
local Light = dofile("/patches/FernLightWindow.lua")
local english = { Brightness = "Screen brightness level", Warmth = "Frontlight color temperature",
    ["Night mode"] = "Night mode for reading", Advanced = "Advanced settings" }
-- The VM omits l10n. These are the pinned Spanish catalog entries.
-- Missing keys use the same English fallback as on the reader.
local spanish = { Frontlight = "Iluminación", Brightness = "Brillo",
    Warmth = "Temperatura del color", ["Night mode"] = "Modo nocturno",
    On = "Encendido", Off = "Apagado", ["%-I:%M PM"] = "%-I:%M p. m." }
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        G_reader_settings:saveSetting("night_mode", night)
        Theme.set("palette", "sage")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-")..(night and "night-" or "light-")
        for _, state in ipairs({
            { "on", 40, 50 }, { "off", 0, 60 }, { "min", 0, 0 }, { "max", 100, 100 },
            { "schedule", 25, 60, auto }, { "english", 51, 40, auto, english },
            { "spanish", 0, 100, auto, spanish }, { "brightness", 40, 50 }, { "warmth", 40, 50 },
        }) do
            local name = prefix..state[1]
            brightness, warmth, host.autowarmth = state[2], state[3], state[4]
            gettext.translation = state[5] or original
            screen.bb:setInverse(night and 1 or 0)
            screen.bb:fill(BB.COLOR_WHITE)
            local win = Light.open({ ui = host }, noop, noop)
            local d = win.dimen
            step(name.." "..d.x.." "..d.y.." "..d.w.." "..d.h)
            assert(d.w <= W and d.h <= (land and 1180 or 1553), name.." exceeds design bounds")
            if state[5] == spanish then
                local values = { ["0%"] = true, ["100%"] = true }
                for _, track in pairs(win.tracks) do
                    for _, item in ipairs(track.row.items) do
                        local box = item.widget
                        if box and values[box.text] then
                            assert(box:getAllLineCount() == 1, name.." wrapped "..box.text)
                            values[box.text] = nil
                        end
                    end
                end
                assert(not next(values), name.." missing or scrolling percentage")
            end
            win:paintTo(screen.bb, 0, 0)
            if state[1] == "brightness" or state[1] == "warmth" then
                win:activate(state[1])
                local editor = assert(next(win.children))
                assert(editor.dimen.h <= H)
                editor:paintTo(screen.bb, 0, 0)
                editor:free()
            end
            screen.bb:setInverse(0)
            emit(name)
            win:free()
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
