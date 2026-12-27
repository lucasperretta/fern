-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua patches/*.lua
-- tier: everyday
-- Which window a tap in the status bar, a row in Settings and the assigned gesture open: Frontlight and the
-- Bluetooth popup, both loaded at startup. Each new file can be deleted on its own: the light then opens stock's
-- dialog and Bluetooth its page in Settings, and nothing fails.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, load = T.check, T.eq, dofile
widgets.plain("ui/widget/infomessage", "ui/widget/notification")
T.module("ui/network/manager", { isWifiOn = function() return false end })
T.module("audiobook_gettext", require("gettext"))
T.patch("KoboTheme").tintedIcon = function(file, size)
    return widgets.IconWidget:new{ file = file, width = size, height = size }
end
local stock_dialogs = 0
function k.device.showLightDialog() stock_dialogs = stock_dialogs + 1 end
function k.device.hasNaturalLightMixer() return true end
k.device.model = "Kobo_monza"
local power = require("device/generic/powerd"):new{
    device = k.device, fl_max = 100, fl_warmth_max = 10,
    frontlightIntensityHW = function() return 40 end, frontlightWarmthHW = function() return 50 end,
    setIntensityHW = function(self, v) self.is_fl_on = v > 0 end,
}
function k.device.getPowerDevice() return power end
local listener = require("device/devicelistener")
local stock_gesture = listener.onShowFlDialog

local asked = 0
local bt = { getStackType = function() return "bluez" end, isPowered = function() asked = asked + 1; return true end,
    clearAudioDeviceCache = function() end, listAudioDevices = function() return {} end }
local plugin = { bt_manager = bt, path = T.plugin(), getSetting = function() end,
    currentReadAlongBluetoothAction = function() end }
local went
package.loaded.kobo_menu_panel = { openAt = function(ui, id) went = { ui = ui, id = id }; return true end }
local host = { audiobook = plugin, menu = { tab_item_table = { {
    { id = "screen" }, { id = "autowarmth" }, { id = "audiobook_bluetooth" }, { id = "network" },
} } } }

-- The adapter as it loads at startup, with some files gone; which files it read, and which an opening reads.
local reads
local function startup(...)
    local gone = { ... }
    for _, name in ipairs({ "fern_bluetooth_popup", "fern_window", "fern_number" }) do package.loaded[name] = nil end
    listener.onShowFlDialog = stock_gesture
    function dofile(path)
        reads = reads + 1
        for _, name in ipairs(gone) do
            if path:find("/" .. name .. ".lua", 1, true) then error("cannot open " .. path) end
        end
        return load(path)
    end
    reads, asked = 0, 0
    local popups = T.patch("kobo-status-popups")
    eq(asked, 0, "loading asks no radio")
    return popups
end
local function top() local list = k.ui.windows(); return list[#list] end
local function openedAt(id, why)
    check(went and went.ui == host and went.id == id, why)
    eq(#k.ui.windows(), 0, why .. ", and the window is gone")
    went = nil
end

local popups = startup()
reads = 0
for _, way in ipairs({ "status bar", "gesture" }) do
    local function open()
        if way == "gesture" then listener.onShowFlDialog({ ui = host }) else popups.open("screen", host) end
        local window = top()
        check(window and window.kind == "screen" and window:control("brightness") and window:control("warmth"),
            "the " .. way .. " opens Frontlight")
        return window
    end
    open():activate("advanced")
    openedAt("screen", "Advanced goes to Screen & light")
    host.autowarmth = { activate = 1, control_warmth = true, sched_warmth_index = 1, sched_times_s = { 72000 },
        sched_warmths = { 60 } }
    open():activate("schedule")
    openedAt("autowarmth", "the next scheduled Warmth goes to its page")
    host.autowarmth = nil
    open():activate("close")
end
eq(reads, 0, "Frontlight opens without reading a file")
eq(stock_dialogs, 0, "stock's dialog stays away")

local changes = 0
local window = popups.open("bluetooth", host, function() changes = changes + 1 end)
check(window.kind == "bluetooth" and top() == window and window:control("power") and window:control("settings"),
    "the status bar opens the Bluetooth popup")
eq(reads, 2, "it reads only the plugin's btui.lua and btnames.lua, and only the first time")
popups.open("screen", host)
check(window.closed and top().kind == "screen", "one status window at a time")
top():activate("close")
popups.open("bluetooth", host):activate("settings")
openedAt("audiobook_bluetooth", "Bluetooth settings")
eq(reads, 2, "opened again without a file")

for _, name in ipairs({ "FernBluetoothPopup", "FernConnectionActions", "FernWindow" }) do
    popups = startup(name)
    check(popups.open("bluetooth", host) == nil, name .. " gone")
    openedAt("audiobook_bluetooth", name .. " gone: Bluetooth opens its settings")
end
for i, name in ipairs({ "FernLightWindow", "FernNumber", "FernWindow" }) do
    popups = startup(name)
    popups.open("screen", host)
    eq(stock_dialogs, i, name .. " gone: stock's light dialog")
    eq(listener.onShowFlDialog, stock_gesture, "and stock's gesture")
end
k.device.model = "Kobo_io"
popups = startup()
popups.open("screen", host)
eq(stock_dialogs, 4, "another Kobo keeps stock's light dialog")
dofile = load
T.finish()
