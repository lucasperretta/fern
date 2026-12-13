-- Bluetooth with fixture devices only. Stage the fork's main.lua, btui.lua
-- and btnames.lua under KOBO_PATCHES/audiobook. For keyboard symbols, stage
-- fonts as in scene-dialogs-shared.lua. Set KOBO_RENDER_ICONS to icons/.
-- The quick panel opens the real settings menu, including the stock fallback
-- with the earlier patches. Capture the actual dialog constructors and callbacks.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
G_reader_settings:saveSetting("home_dir", "/mnt/onboard/Books")
G_reader_settings:saveSetting("highlight_dialog_position", "center")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", home_dir = "/mnt/onboard/Books",
    screen_saver_mode = false, screen_saver_lock = false, screen_dpi = false }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
-- Power fixture: 72 %, not charging; frontlight on at 40 %, warmth 60 %.
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end,
    fl_min = 0, fl_max = 100, fl_intensity = 40, fl_warmth_min = 0, fl_warmth_max = 100,
    fl_warmth = 60, auto_warmth = false }
function power:isFrontlightOn() return true end
function power:isFrontlightOff() return false end
function power:frontlightIntensity() return self.fl_intensity end
function power:frontlightWarmth() return 60 end
function power:toNativeWarmth(w) return w end
function power:fromNativeWarmth(w) return w end
function power:getDismissBatteryStatus() return false end
function power:setDismissBatteryStatus() end
function power:isAuxBatteryConnected() return false end
setmetatable(power, { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    hasNaturalLight = true, hasNaturalLightMixer = true, canUseWAL = true, isKobo = true, hasGSensor = true,
    hasClipboard = true, canToggleMassStorage = true, canRestart = true, hasBattery = true,
    hasWifiToggle = true, hasWifiManager = true, canPowerOff = true, canSuspend = true, canReboot = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {}, setClipboardText = function() end,
        getClipboardText = function() return "" end, hasClipboardText = function() return false end,
        inhibitInputUntil = function() end } end
    if k == "getPowerDevice" then return function() return power end end
    if k == "powerd" then return power end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local lfs = require("libs/libkoreader-lfs")
local Font = require("ui/font")
step("env")

-- Fonts: the stock monospace (keyboard keys, list page numbers) and symbol
-- fonts, when staged; otherwise Noto Sans stands in.
do
    local dir = "/patches/fern-render-fonts/"
    if lfs.attributes(dir .. "DroidSansMono.ttf", "mode") == "file" then
        local rel = "../patches/fern-render-fonts/"
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = rel .. "DroidSansMono.ttf"
        end
        for i, name in pairs(Font.fallbacks) do
            if name == "nerdfonts/symbols.ttf" and lfs.attributes(dir .. "symbols.ttf", "mode") == "file" then
                Font.fallbacks[i] = rel .. "symbols.ttf"
            elseif name:match("^freefont/") and lfs.attributes(dir .. name:sub(10), "mode") == "file" then
                Font.fallbacks[i] = rel .. name:sub(10)
            end
        end
        step("fonts: stock monospace and symbol fonts staged")
    else
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = "NotoSans-Regular.ttf"
        end
        step("fonts: DroidSansMono not staged, Noto Sans stands in for monospace text")
    end
end

local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.tickAfterNext = function() end
UIManager.unschedule = function() end
UIManager.forceRePaint = function() end
UIManager.broadcastEvent = function() end
UIManager.preventStandby = function() end
UIManager.allowStandby = function() end
UIManager.event_handlers = UIManager.event_handlers or {}
local _ = require("gettext")
local T = require("ffi/util").template

-- Inert host and radios.
local NetworkMgr = require("ui/network/manager")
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

local shown, scheduled = {}, {}
function UIManager:show(w) shown[#shown + 1] = w end
function UIManager:close() end
function UIManager:setDirty() end
function UIManager:scheduleIn(t, fn) scheduled[t] = fn end
NetworkMgr.isWifiOn = function() return false end
require("document/documentregistry")
require("ui/widget/imagewidget")
require("datastorage").getDataDir = function() return "" end
for _, name in ipairs{ "apps/filemanager/filemanager", "apps/filemanager/filemanagermenu",
        "apps/reader/modules/readerconfig", "apps/reader/modules/readermenu", "apps/reader/readerui" } do
    package.loaded[name] = {}
end
dofile("/patches/KoboThemeLoad.lua")
for _, name in ipairs{ "2-fern-consistency-chrome", "2-fern-dialogs-shared", "2-fern-dialogs-quiet",
        "2-kobo-menu-panel" } do
    dofile("/patches/" .. name .. ".lua")
end
local Popups = dofile("/patches/KoboStatusPopups.lua")
package.loaded.kobo_reader_chrome = { isHome = function() return true end, StatusBar = {
    height = function() return 128 end,
    new = function() return {
        getSize = function() return Geom:new{ w = W, h = 128 } end,
        paintTo = function() end, handleEvent = function() end,
    } end,
} }
package.loaded.audiobook_gettext = _
local App = dofile("/patches/audiobook/main.lua")
local BtUI = dofile("/patches/audiobook/btui.lua")
BtUI.holdDiscovery = function() end
local values = { MenuBuilder = {}, BtUI = BtUI, Device = fakeDevice, T = T, UIManager = UIManager }
for i = 1, 80 do
    local k = debug.getupvalue(App.addToMainMenu, i)
    if not k then break end
    if values[k] then debug.setupvalue(App.addToMainMenu, i, values[k]) end
end
local devices = {
    { address = "AA:00:00:00:00:01", name = "Headphones", paired = true },
    { address = "AA:00:00:00:00:02", name = "Speaker", paired = true, connected = true },
    { address = "AA:00:00:00:00:03", name = "Earbuds" },
}
local bt = {}
function bt:getStackType() return "bluez" end
function bt:isPowered() return self.powered end
function bt:clearAudioDeviceCache() end
function bt:cancelReadAlongBluetooth() end
function bt:supportsAutoReadAlongBluetooth() return true end
function bt:autoReadAlongBluetoothEnabled() return true end
function bt:startDiscovery() return true end
function bt:stopDiscovery() end
function bt:listAudioDevices() return devices end
function bt:readAlongPulseRoutes() return { [devices[2].address] = true } end
local function activate(popup, id)
    for _, row in ipairs(popup.layout) do
        for _, button in ipairs(row) do
            if button.id == id then button.callback(); return end
        end
    end
    error("Missing control " .. id)
end
local function run(suffix)
    local function shot(name, ...)
        underlay()
        for _, w in ipairs{ ... } do w:paintTo(screen.bb, 0, 0) end
        -- Apply the display inversion once, like a hardware night refresh.
        if screen.night_mode then screen.bb:invertRect(0, 0, W, H) end
        emit(name .. "-" .. suffix)
        step(name .. "-" .. suffix)
    end
    local plugin = setmetatable({ bt_manager = bt, path = "/patches/audiobook" }, { __index = App })
    local store = { bt_device_addr = devices[1].address, bt_device_name = devices[1].name }
    function plugin:getSetting(k, default) return store[k] or default end
    local items = {}
    plugin:addToMainMenu(items)
    for k, item in pairs(items) do item.id = k end
    local function settings(reader, powered)
        bt.powered = powered
        local ui = { audiobook = plugin, file_chooser = {}, document = reader and {} or nil,
            menu = { tab_item_table = { { items.audiobook, items.audiobook_bluetooth } } } }
        local popup = Popups.openBluetooth{ ui = ui, bluetoothUI = BtUI }
        activate(popup, "Bluetooth settings")
        local window = shown[#shown]
        local menu = ui._kobo_panel or window[1]
        if ui._kobo_panel then window:onShow() end
        step(ui._kobo_panel and "panel" or "stock")
        shot(reader and "reader" or powered and "home" or "off", window)
        return menu, window
    end
    settings(true, true)
    settings(false, false)
    local menu, window = settings(false, true)
    local rows = menu.item_table
    menu:onMenuHold(rows[2])
    shot("help", window, shown[#shown])
    menu:onMenuHold(rows[4])
    shot("options", window, shown[#shown])
    menu:onMenuHold(rows[5])
    shot("connected-options", window, shown[#shown])
    menu:onMenuSelect(rows[4])
    shot("connecting", window, shown[#shown])
    plugin._bt_connect_attempt, plugin._bt_connect_notice = nil, nil
    rows[3].callback()
    shot("scanning", shown[#shown])
    scheduled[0.5]()
    scheduled[8]()
    shot("results", shown[#shown])
    menu:onMenuSelect(rows[#rows])
    shot("alert", window)
    bt.powered = false
    items.audiobook_bluetooth.sub_item_table_func()[1].callback()
    shot("power", shown[#shown])
    bt.powered = true
    local routes = bt.readAlongPulseRoutes
    bt.readAlongPulseRoutes = function() return {} end
    BtUI._showBtSilentDialog(plugin)
    shot("silent", shown[#shown])
    bt.readAlongPulseRoutes = routes
    local popup = Popups.openBluetooth{ audiobook = plugin, bluetoothUI = BtUI }
    shot("quick", popup)
    activate(popup, devices[1].address .. "-actions")
    popup:rebuild()
    shot("actions", popup)
    local paint = popup.paintTo
    for _, state in ipairs{ "rename", "reset" } do
        if state == "reset" then BtUI.names.set(devices[1].address, "My headphones", devices[1].name) end
        shown = {}
        activate(popup, "Rename…")
        assert(shown[1].modal and shown[1].title == "Rename device")
        shot(state, popup, unpack(shown))
        -- UIManager:close is inert here. Deliver the real close event
        -- between captures so each starts with the Bluetooth popup back.
        shown[1]:onCloseWidget()
        assert(popup.paintTo == paint, "Bluetooth paint was not restored")
    end
    BtUI.names.reset(devices[1].address, devices[1].name)
    popup.bt_device, popup.bt_scanning = nil, {}
    popup:rebuild()
    shot("quick-scan", popup)
    popup.bt_scanning, popup.bt_discovered = nil, { devices[3] }
    popup:rebuild()
    shot("discovered", popup)
    popup.bt_discovered, popup.bt_pairing = nil, devices[3]
    popup:rebuild()
    shot("pairing", popup)
end
for _, mode in ipairs(RENDER_MODES or { "day", "night", "gray" }) do
    KOBO_COLOR, screen.night_mode = mode ~= "gray", mode == "night"
    G_reader_settings:saveSetting("night_mode", screen.night_mode)
    package.loaded.kobo_theme.invalidate()
    run(mode)
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
