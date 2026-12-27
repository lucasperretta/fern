-- KOBO_RENDER_SCRIPT=phase9/a.lua. The Sleep timer, Playlist and Reading timer windows with invented tracks.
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
UIManager.setDirty = function() end
local NOW = os.time{ year = 2026, month = 12, day = 26, hour = 15, min = 20, sec = 0 }
local real_time, real_date = os.time, os.date
os.time = function(t) return t and real_time(t) or NOW end
os.date = function(format, t) return real_date(format, t or NOW) end
G_reader_settings:saveSetting("twelve_hour_clock", true)
-- The render image omits l10n. These stand in for a longer language.
local spanish, words = nil, { ["Sleep timer"] = "Temporizador de apagado de la narración",
    ["Narration pauses at %1"] = "La narración se pondrá en pausa a las %1", ["Start timer"] = "Iniciar el temporizador",
    ["Stop timer"] = "Detener el temporizador", ["Cancel"] = "Cancelar", ["%1 h %2 min"] = "%1 h y %2 min",
    ["Playlist"] = "Lista de reproducción", ["Shuffle"] = "Orden aleatorio", ["Loop"] = "Repetir la lista",
    ["Interval"] = "Intervalo del temporizador de lectura", ["Auto-reschedule"] = "Volver a programar automáticamente",
    ["Show timer in alt status bar"] = "Mostrar el temporizador en la barra de estado alternativa",
    ["Show timer in status bar"] = "Mostrar el temporizador en la barra de estado", ["Repeat"] = "Repetir", ["Done"] = "Hecho" }
local gettext = require("gettext")
local function say(text) return spanish and words[text] or text end
package.loaded.audiobook_gettext = say
getmetatable(gettext).__call = function(_, text) return say(text) end
dofile("/patches/FernWindow.lua")
dofile("/patches/FernNumber.lua")
local Timer = dofile("/patches/audiobook/ferntimer.lua")
dofile("/patches/2-fern-read-timer.lua")
local Font = require("ui/font")
local TextBox = require("ui/widget/textboxwidget")
local page = ("The harbor woke slowly. A single lamp burned at the end of the pier, and the water held its light without a ripple. "):rep(40)
local prefix
local function clear()
    while #UIManager._window_stack > 0 do UIManager:close(UIManager._window_stack[#UIManager._window_stack].widget) end
end
local function shoot(name)
    screen.bb:fill(BB.COLOR_WHITE)
    local text = TextBox:new{ text = page, face = Font:getFace("NotoSerif-Regular.ttf", 17), width = W - 80, height = H - 80 }
    text:paintTo(screen.bb, 40, 40)
    text:free()
    for _i, window in ipairs(UIManager._window_stack) do
        local d = window.widget.dimen
        assert(not d or d.x + d.w <= W and d.y + d.h <= H, name .. " exceeds screen")
        window.widget:paintTo(screen.bb, window.x, window.y)
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    clear()
end
local function plugin(last, left)
    return { _sleep_timer_end = left and NOW + left, getSetting = function() return last end,
        getSleepTimerRemaining = function() return left or 0 end, _startSleepTimer = function() end,
        _resumeSleepTimer = function() end, _stopSleepTimerWithUndo = function() end }
end
local function playlist(count, at, long)
    local files = {}
    for i = 1, count do
        files[i] = { name = long and ("%03d - The Keeper of the Ninth Marker Counts Every Boat That Never Came Back.mp3"):format(i)
            or ({ "The Pier.mp3", "Harbor.mp3", "At Sea.mp3" })[i] }
    end
    Timer.playlist{ playlist_files = files, current_playlist_idx = at, loop_enabled = true, _closeModalMenu = function() end }
end
local plugins = dofile("/patches/stock-plugin.lua")()
local ReadTimer = plugins.load("readtimer", "/patches/plugins")
local function reader()
    local none = function() end
    local made = plugins.new(ReadTimer, { registerPostInitCallback = none, menu = { registerToMainMenu = none },
        bookinfo = { expandString = function(_, text) return text end }, view = { footer = { settings = {} } } })
    assert(made.fern_windows)
    return made
end
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "sage")
        Theme.invalidate()
        prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        for _, long in ipairs({ false, true }) do
            spanish = long
            local tail = long and "-long" or ""
            Timer.show(plugin(15)); shoot("off" .. tail)
            Timer.show(plugin(235)); shoot("longest" .. tail)
            Timer.show(plugin(15, 12 * 60)); shoot("running" .. tail)
            Timer.show(plugin(15, 235 * 60)); shoot("full" .. tail)
            playlist(long and 120 or 3, long and 60 or 1, long); shoot("playlist" .. tail)
            reader():onShowTimer(); shoot("interval" .. tail)
            reader():onShowAlarm(); shoot("alarm" .. tail)
            local timer = reader()
            timer.last_interval_time, timer.time = 1800, 1
            timer.settings.expiry_message_text = long and "Stretch, look out of the window for a while and drink some water before the next chapter" or "Time for a break"
            timer.alarm_callback(); shoot("end" .. tail)
        end
    end
end
end)
if not ok then print("KOBO_ERROR " .. tostring(err)) end
print("KOBO_TEST_EXIT=" .. (ok and 0 or 1))
