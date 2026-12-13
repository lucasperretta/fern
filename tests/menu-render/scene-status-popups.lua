-- Render scene: the status popups (KoboStatusPopups.lua on KoboPopup.lua)
-- over a reading page: Wi-Fi joined without a network address, Bluetooth
-- with an error row, Screen settings (frontlight) and Storyteller Sync
-- (kobo-bottom-panel.lua), each in Light, grayscale and hardware-style night
-- (painted inverted, saved with the inverse flag cleared, as the panel and
-- speed dial scenes do). Fixtures only: the network, headphones and their
-- address are made up, and nothing touches a radio.
-- Run with KOBO_RENDER_SCRIPT=scene-status-popups.lua and a private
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
-- Frontlight fixture: on at 40 %, warmth 60 % on a mixer (no Calibrate row).
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end,
    fl_min = 0, fl_max = 100, fl_intensity = 40, fl_warmth_min = 0, fl_warmth_max = 100 }
function power:isFrontlightOn() return true end
function power:frontlightIntensity() return self.fl_intensity end
function power:frontlightWarmth() return 60 end
function power:toNativeWarmth(w) return w end
function power:fromNativeWarmth(w) return w end
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    hasNaturalLight = true, hasNaturalLightMixer = true, canUseWAL = true, isKobo = true, hasGSensor = true }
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

-- Nothing is shown or scheduled for real: the scene paints each popup itself.
local shown_widget
UIManager.show = function(_, widget) shown_widget = widget end
UIManager.close = function() end
UIManager.setDirty = function() end
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.unschedule = function() end
UIManager.broadcastEvent = function() end

-- Wi-Fi fixture: on and joined to a made-up network, no address yet.
local Net = { pending_connection = false }
function Net:isWifiOn() return true end
function Net:getCurrentNetwork() return { ["ssid"] = "Example network" } end
function Net:isConnected() return false end
package.loaded["ui/network/manager"] = Net
package.loaded["ui/widget/networksetting"] = {}

dofile("/patches/KoboThemeLoad.lua")
local Popups = dofile("/patches/KoboStatusPopups.lua")
step("status popups module")

-- Bluetooth fixture: powered, one paired pair of headphones, not connected.
local bt = { _restore_request = nil }
function bt:getStackType() return "bluez" end
function bt:isPowered() return true end
function bt:clearAudioDeviceCache() end
function bt:listAudioDevices()
    return { { address = "AA:00:00:00:00:01", name = "Headphones", paired = true, connected = false } }
end
function bt:readAlongPulseRoutes() return {} end
local plugin = { bt_manager = bt, path = "/nonexistent" }
function plugin:getSetting(_, default) return default end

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

local PAGE = "The tide had gone out further than anyone in the village could remember. Boats lay on "
    .. "their sides in the grey mud, and the gulls walked between them as if they owned the harbour now. "
    .. "Mara stood at the end of the pier with her hands in her pockets and counted the posts that had "
    .. "never been dry in her lifetime. Seventeen. Eighteen. The last one was green to the top, furred "
    .. "with weed that hung limp in the still air."
local function underlay()
    screen.bb:fill(BB.COLOR_WHITE)
    screen.bb:paintRect(0, 126, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "100%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 45)
    local text = TextBoxWidget:new{ text = PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE,
        face = Font:getFace("NotoSerif-Regular.ttf", 21), width = W - 200, alignment = "justify" }
    text:paintTo(screen.bb, 100, 200)
    text:free()
end

-- The Sync popup is local to the bottom panel; Panel.attach holds it.
local showSync
do
    local got, Panel = pcall(dofile, "/patches/kobo-bottom-panel.lua")
    if got and type(Panel) == "table" and Panel.attach then
        for i = 1, 60 do
            local name, value = debug.getupvalue(Panel.attach, i)
            if not name then break end
            if name == "showSync" then showSync = value end
        end
    end
    step(showSync and "sync popup found" or "sync popup not found: skipped")
end
local function controller(status, message)
    local c = {}
    function c:catalogStatus() return status, message end
    function c:refresh() end
    return c
end

local POPUPS = {
    { "wifi-joined", function() return Popups.openWifi({}) end },
    { "bluetooth-error", function()
        local popup = Popups.openBluetooth({ audiobook = plugin, bluetoothUI = {} })
        -- The scan timeout's own wording (KoboStatusPopups.lua watchBluetooth).
        popup.bt_error = "Couldn’t scan for headphones. Try again."
        popup:rebuild()
        return popup
    end },
    { "screen", function() return Popups.openScreen({}) end },
    { "sync-failed", function()
        if not showSync then return end
        shown_widget = nil
        showSync(controller("error", "The server didn’t answer."))
        return shown_widget
    end },
    { "sync-signed-out", function()
        if not showSync then return end
        shown_widget = nil
        showSync(controller("signed_out"))
        return shown_widget
    end, light_only = true },
}
local MODES = {
    { "", {} },
    { "-gray", { color = false } },
    { "-night", { night = true } },
}
for _, m in ipairs(MODES) do
    KOBO_COLOR = m[2].color ~= false
    screen.night_mode = m[2].night or false
    G_reader_settings:saveSetting("night_mode", screen.night_mode)
    for _, entry in ipairs(POPUPS) do
        if not (entry.light_only and m[1] ~= "") then
            local name = "status-" .. entry[1] .. m[1]
            local done, why = pcall(function()
                local popup = entry[2]()
                if not popup then return end
                if screen.night_mode then screen.bb:setInverse(1) end
                underlay()
                popup:paintTo(screen.bb, 0, 0)
                screen.bb:setInverse(0)
                emit(name)
                step("rendered " .. name)
                popup.visible = true
                pcall(popup.close, popup)
                if popup.onCloseWidget then pcall(popup.onCloseWidget, popup) end
            end)
            screen.bb:setInverse(0)
            if not done then print("KOBO_STEP failed " .. name .. ": " .. tostring(why)) end
        end
    end
end
screen.night_mode = false
G_reader_settings:saveSetting("night_mode", false)
step("status popups done")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
