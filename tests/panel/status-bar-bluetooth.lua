-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/main.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/KoboBatteryIcon.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboStatusPopups.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-status-bar.lua patches/kobo-status-popups.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- tier: everyday
-- The status bar's Bluetooth mark when the screen changes. Home and every open book have a Bluetooth manager of
-- their own, and each new one checks the saved headphones two seconds after it loads; a wake checks them too. That
-- check alone doesn't change the mark of headphones that BlueZ reports as connected. In every other case the mark
-- follows the readings, also when BlueZ gives no list of devices: then it shows not connected until the next one.
-- A first picture and the one of a wake start no program: they show the mark as last seen, with what Fern itself did
-- since, and Bluetooth is asked right after them.
-- The bar, its readings and the plugin's manager are Fern's own; only the Kobo's shell is scripted here.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local bar = T.use("status-bar")
require("logger").warn = function() end
local BLUETOOTH, SAVED, OTHER = 4, "12:34:56:78:9A:BC", "22:34:56:78:9A:BC"
local refreshes = bar.refreshes
local root = T.plugin() .. "/"
T.module("audiobook_gettext", require("gettext"))
function bar.network:isWifiOn() return true end
function bar.network:isConnected() return true end
local NETWORK = "Fixture"
function bar.network:getCurrentNetwork() return { ssid = NETWORK } end
k.device.powerd.isCharging = function() return true end

-- ── The Kobo's side ─────────────────────────────────────────────────────
-- radio: on; linked, sound: what BlueZ and the sound server say of a pair; mute: BlueZ doesn't answer the question
-- for all devices; busy: the radio is still coming up; connects: how many Connects were sent. asked: the programs
-- started for Bluetooth so far.
local kobo
local asked = 0
local function paired()
    local list = {}
    for _, address in ipairs({ SAVED, OTHER }) do if kobo[address] then list[#list + 1] = address end end
    return list
end
local function up() return kobo.radio and not kobo.busy end
require("ffi/util").writeToSysfs = function(value, path) -- the driver's power switch; every link goes with the radio
    if path ~= "/dev/wmtBluetooth" then return T.gap("no answer for a write to " .. path) end
    kobo.radio = value == "1"
    for _, address in ipairs(kobo.radio and {} or paired()) do kobo[address].linked, kobo[address].sound = false, false end
    return true
end
local present = {
    ["test -c /dev/wmtBluetooth"] = true,
    ["test -S /run/pulse/native && test -x /usr/bin/paplay && test -x /usr/bin/pactl"] = true,
    ["test -x /usr/bin/paplay && test -f /drivers/mt8113t-ntx/mt66xx/wmt_cdev_bt_bluez.ko"] = true,
}
local open = io.open
io.open = function(path, ...) -- the driver takes hci0 away with the radio
    if path == "/sys/class/bluetooth/hci0/uevent" then return up() and open("/dev/null") or nil end
    return open(path, ...)
end
os.execute = function(command)
    asked = asked + 1
    if command == "test -d /sys/class/bluetooth/hci0" then return up() and 0 or 1 end
    return present[command] and 0 or T.gap("no answer for the command: " .. command)
end
io.popen = function(command)
    asked = asked + 1
    local reply, lines = "__EXIT:0", {}
    local path = command:match("dev_(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
    local device = path and kobo[path:gsub("_", ":")]
    if command:find("GetManagedObjects", 1, true) then
        lines = kobo.mute and { "Error org.freedesktop.DBus.Error.NoReply" } or {}
        for _, address in ipairs(kobo.mute and {} or paired()) do
            lines[#lines + 1] = 'object path "/org/bluez/hci0/dev_' .. address:gsub(":", "_") .. '"'
            for name, value in pairs({ Name = 'string "Headphones"', Icon = 'string "audio-headset"',
                    Paired = "boolean true", Connected = "boolean " .. tostring(kobo[address].linked) }) do
                lines[#lines + 1] = 'string "' .. name .. '"'
                lines[#lines + 1] = "variant " .. value
            end
        end
        reply = table.concat(lines, "\n") .. "\n__EXIT:" .. (kobo.mute and 1 or 0)
    elseif command:find('"Powered"', 1, true) then
        reply = "variant boolean " .. tostring(up()) .. "\n__EXIT:0"
    elseif command:find('"Connected"', 1, true) then
        reply = "variant boolean " .. tostring(device.linked) .. "\n__EXIT:0"
    elseif command:find('"Modalias"', 1, true) then -- not AirPods, so nothing listens for them
        reply = 'variant string "bluetooth:v0075p0001d0100"\n__EXIT:0'
    elseif command:find('"UUIDs"', 1, true) then
        reply = "0000110b-0000-1000-8000-00805f9b34fb\n__EXIT:0"
    elseif command:find("pidof bluetoothd", 1, true) then
        reply = "321"
    elseif command:find(".RemoveDevice", 1, true) then
        kobo[path:gsub("_", ":")] = nil
    elseif command:find(".Connect", 1, true) then
        kobo.connects = kobo.connects + 1
    elseif command:find("pactl", 1, true) then
        for _, address in ipairs(paired()) do
            if kobo[address].sound then
                lines[#lines + 1] = "1 bluez_sink." .. address:gsub(":", "_") .. ".a2dp_sink driver s16le 2ch 44100Hz IDLE"
            end
        end
    else
        T.gap("no answer for the command: " .. command)
    end
    local i = 0
    return { close = function() end, read = function() return reply end,
        lines = function() return function() i = i + 1; return lines[i] end end }
end

-- ── Fern's side ─────────────────────────────────────────────────────────
local popups = T.patch("kobo-status-popups")
local App = dofile(root .. "main.lua")
T.upvalue(App.onSuspend, "Device", k.device) -- init() fills these two; the plugins here are running already
T.upvalue(App._resumeAfterSuspend, "UIManager", k.ui.manager)
local plugin, settings, status, marks

-- A new screen's plugin: its own manager, and the check init() plans for two seconds later.
local function load()
    if plugin then plugin:onCloseWidget() end
    local new = setmetatable({ _init_ok = true, ui = { document = {} } }, { __index = App })
    function new:getSetting(key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end
    function new:setSetting(key, value) settings[key] = value end
    function new:stopReadAlong() end
    function new:_removeSleepCoverOverride() end
    new.bt_manager = dofile(root .. "btmanager.lua")
    T.upvalue(new.bt_manager.powerOn, "bt_stack", "bluez")
    k.ui.manager:scheduleIn(2, function()
        if plugin == new and new:allowReadAlongBluetooth() then new.bt_manager:restoreSavedDevice(new) end
    end)
    plugin = new
end
local function mark()
    local slot = status.slots[BLUETOOTH]
    local name = slot.icon_name == "bluetooth" and "connected" or slot.icon_name:gsub("bluetooth%-", "")
    return name .. ((slot.linked == true) ~= (name == "connected") and " with the wrong dot" or "")
end
local function look()
    bar.frame(status):free()
    if marks[#marks] ~= mark() then marks[#marks + 1] = mark() end
end
-- Show a bar (reader: over a book, as the panel does) and note its first mark; the plugin is the one loaded last.
local function show(reader)
    if status then status:free() end
    status = bar.open(reader)
    status.popups = popups
    bar.window.audiobook = plugin
    marks = {}
    look()
end
-- Let time pass and note every mark that is drawn: each new one asks for a refresh.
local function pass(seconds)
    local before = #refreshes
    for _ = 1, seconds * 20 do
        k.ui.advance(0.05)
        if #refreshes > before then before = #refreshes; look() end
    end
    look()
end
local function drawn(want, count, what)
    eq(table.concat(marks, ", "), want, what .. ": the marks drawn")
    eq(#refreshes, count, what .. ": screen refreshes for the mark")
end
-- Everything over: Home with these headphones, its own check long done.
local function home(linked)
    if status then status:free(); status = nil end
    plugin, settings = nil, { bt_device_addr = SAVED }
    k.ui.reset()
    kobo = { radio = true, connects = 0, [SAVED] = { linked = linked, sound = linked }, [OTHER] = { linked = false } }
    load()
    show(false)
    k.ui.advance(20)
    bar.settle()
end
local function link(on) kobo[SAVED].linked, kobo[SAVED].sound = on, on end

-- ── Headphones stay connected: no other mark ────────────────────────────
home(true)
eq(mark(), "connected", "Home with headphones")
load(); show(false); pass(5)
drawn("connected", 0, "a book closes, Home comes back")
load(); show(true); pass(5)
drawn("connected", 0, "a book opens from Home, the panel at once")
for _, seconds in ipairs({ 1, 2.05, 3 }) do
    home(true)
    load(); status:free(); status = nil
    k.ui.advance(seconds)
    show(true); pass(5)
    drawn("connected", 0, "a book opens from Home, the panel after " .. seconds .. " s")
end
show(true); pass(5)
drawn("connected", 0, "the panel opens again in the same book")
load(); show(false); pass(0.5); show(false); pass(5)
drawn("connected", 0, "a folder and back on Home, during the check")
show(false); pass(5)
drawn("connected", 0, "a folder and back on Home, later")

home(true) -- On the charger the radio stays on in sleep, and so does the link.
marks = {}
plugin:onSuspend(); status:onSuspend()
k.ui.advance(60)
status:onResume(); plugin:onResume()
pass(5)
drawn("connected", 0, "a wake on the charger")

home(true) -- The saved pair is off, and another pair plays: the check asks for the saved one until it gives up.
kobo[SAVED], kobo[OTHER] = { linked = false }, { linked = true, sound = true }
load(); show(false); pass(20)
drawn("connected", 0, "another pair stays connected during the check")
eq(kobo.connects, 1, "the check asked for the saved pair")

home(true) -- A link without sound: the check waits for its sound, and the mark needs only the link.
kobo[SAVED].sound = false
load(); show(false); pass(20)
drawn("connected", 0, "a book closes with headphones that are linked without sound")

-- ── Forget device on the only pair ──────────────────────────────────────
-- As the panel's Bluetooth page does it (forget() in btui.lua), with the panel's bar shown in a book.
local function forget()
    home(true)
    kobo[OTHER] = nil
    load(); show(true); pass(5)
    eq(mark(), "connected", "a book with headphones")
    check(plugin.bt_manager:remove(SAVED), "Bluetooth forgets the pair")
    plugin:holdReadAlongBluetooth(nil)
    settings.bt_device_addr = nil
    bar.settle()
end
forget()
show(true); pass(1)
drawn("idle", 0, "the only pair forgotten, the panel opens again")
forget()
load(); show(false); pass(1)
drawn("idle", 0, "the only pair forgotten, the book closes")

-- ── Headphones that go while the screen changes ─────────────────────────
home(true)
link(false)
load(); show(false); pass(1)
drawn("connected, idle", 1, "gone by themselves before the first drawing: right after it")
home(true)
load(); show(false); pass(2)
link(false)
pass(16)
drawn("connected, idle", 1, "gone during the check: right when it ends")
home(true)
load(); show(false); pass(1)
link(false)
pass(2)
drawn("connected, idle", 1, "gone just before the check: right when it starts")

-- ── Today's marks stay ──────────────────────────────────────────────────
home(true)
kobo.radio = false
link(false)
plugin:holdReadAlongBluetooth(true)
load(); show(false); pass(5)
drawn("off", 0, "Bluetooth off")
plugin:holdReadAlongBluetooth(false)

home(false)
load(); show(false); pass(20)
drawn("idle", 0, "on without a device")

home(false) -- The link comes before its sound, and only the sound ends the connecting.
load(); show(false); pass(14) -- the last list of devices is over five seconds old by now
eq(kobo.connects, 2, "each screen's check asked once")
kobo[SAVED].linked = true
status:refresh(true); look()
pass(1)
eq(mark(), "idle", "linked, still waiting for sound: connecting")
kobo[SAVED].sound = true
pass(2)
drawn("idle, connected", 1, "headphones connect")

home(true) -- Connect chosen by hand for the other pair.
kobo[OTHER].linked = false
marks = {}
plugin.bt_manager:restoreReadAlongBluetooth(plugin, nil, { address = OTHER, action = plugin:currentReadAlongBluetoothAction() })
pass(1)
eq(mark(), "idle", "a Connect by hand shows as connecting, also with another pair connected")
kobo[SAVED], kobo[OTHER] = { linked = false }, { linked = true, sound = true }
pass(3)
drawn("idle, connected", 2, "a Connect by hand")

home(true) -- Play finds a link without sound and waits: it joins the check, as _startReaderAudiobook in main.lua does.
kobo[SAVED].sound = false
load(); show(false); pass(4)
eq(mark(), "connected", "the check alone keeps the mark")
plugin.bt_manager:restoreReadAlongBluetooth(plugin, nil, nil, true, function() return true end)
pass(1)
eq(mark(), "idle", "a Play that waits for headphones shows as connecting")
kobo[SAVED].sound = true
pass(2)
drawn("connected, idle, connected", 2, "a Play that waits for headphones")

home(true) -- No answer looks the same as no paired headphones, so the mark follows it.
kobo.mute = true
load(); show(false); pass(1)
kobo.mute = false
pass(3)
drawn("connected, idle, connected", 2, "no answer right after the first drawing")

home(true) -- A sleep on battery turns the radio off, so a wake really connects.
marks = {}
status:onSuspend(); plugin:onSuspend()
kobo.radio = false
link(false)
k.ui.advance(60)
kobo.radio = true
status:onResume(); plugin:onResume()
pass(1)
link(true)
pass(3)
drawn("idle, connected", 2, "a wake on battery")

-- ── The picture first, then the question ────────────────────────────────
-- The first picture's mark, and the programs started for Bluetooth before that picture and after it. What run()
-- returns is the number of programs before the picture that somebody else started.
local function first(run)
    local before = asked
    local others = run() or 0
    local picture, during = mark(), asked - before
    k.ui.advance(0.05)
    return picture, during - others, asked - before - during
end
local function shows(want, what, run)
    local picture, during, after = first(run)
    eq(picture, want, what .. ": the first picture")
    eq(during, 0, what .. ": programs started before it")
    check(after > 0, what .. ": Bluetooth is asked right after it")
end
local function wake() -- the bar hears it before the plugin, as on the Kobo; the picture follows the tick
    status:onResume()
    local before = asked
    plugin:onResume()
    local own = asked - before -- the plugin's own look at which Kobo this is
    k.ui.tick()
    look()
    return own
end

home(true)
load()
shows("connected", "Home after a book", function() show(false) end)
home(true)
load()
shows("connected", "the panel in a book", function() show(true) end)
k.ui.advance(10)
shows("connected", "the panel again, later", function() show(true) end)
home(true)
plugin:onSuspend(); status:onSuspend()
k.ui.advance(60)
shows("connected", "a wake on the charger", wake)

-- Nothing known yet: a Fern that has just started asks first, and only once.
home(true)
local started = popups
popups = T.patch("kobo-status-popups")
load()
local picture, during, after = first(function() show(false) end)
check(picture == "connected" and during > 0 and after == 0, "the first Home after a start asks first, and not again")
popups = started

-- A window soon after the last answer doesn't ask again; one a little later does.
home(true)
load(); show(true); k.ui.advance(0.05)
local before = asked
show(true); k.ui.advance(0.5)
eq(asked, before, "a second window at the same moment asks nothing")
k.ui.advance(1)
shows("connected", "a window a moment later", function() show(true) end)

-- What Fern itself did since is in the first picture.
local function since(want, what, act)
    home(true)
    show(true); k.ui.advance(5)
    status:free(); status = nil
    act()
    load()
    shows(want, what, function() show(false) end)
    k.ui.advance(1)
    eq(mark(), want, what .. ": and the answer is the same")
end
since("off", "Bluetooth turned off by hand", function()
    plugin:holdReadAlongBluetooth(true, "off")
    kobo.radio = false
    link(false)
end)
plugin:holdReadAlongBluetooth(false)
since("idle", "the saved pair disconnected by hand", function()
    plugin:holdReadAlongBluetooth(true, "disconnect")
    link(false)
end)
plugin:holdReadAlongBluetooth(false)
since("connected", "the saved pair disconnected by hand, another one plays", function()
    status = bar.open(true) -- it connects while the last bar is up
    status.popups, bar.window.audiobook = popups, plugin
    kobo[OTHER] = { linked = true, sound = true }
    look(); k.ui.advance(5)
    status:free(); status = nil
    plugin:holdReadAlongBluetooth(true, "disconnect")
    link(false)
end)
plugin:holdReadAlongBluetooth(false)
since("idle", "the only pair forgotten", function()
    kobo[OTHER] = nil
    check(plugin.bt_manager:remove(SAVED), "Bluetooth forgets the pair")
    settings.bt_device_addr = nil
end)

home(true) -- Turned off by hand, then on again without a window.
plugin:holdReadAlongBluetooth(true, "off")
kobo.radio = false
link(false)
load(); show(true); k.ui.advance(5)
eq(mark(), "off", "the panel with Bluetooth off")
status:free(); status = nil
plugin:holdReadAlongBluetooth(false)
kobo.radio = true
shows("idle", "Bluetooth turned on by hand", function() show(true) end)

home(false) -- Play connected the headphones while no window showed a mark.
eq(mark(), "idle", "Home without headphones")
load()
link(true)
plugin.media_engine = { _pulse_sink = "bluez_sink.12_34_56_78_9A_BC.a2dp_sink", isPlaying = function() return true end }
shows("connected", "narration plays through the headphones", function() show(true) end)

for _, reader in ipairs({ false, true }) do -- Sleep turned the radio off, and the wake reconnects.
    home(true)
    load(); show(reader); k.ui.advance(20)
    plugin:onSuspend(); status:onSuspend()
    kobo.radio = false
    link(false)
    k.ui.advance(60)
    marks = {}
    shows("idle", (reader and "the panel" or "Home") .. " at a wake, the radio off for sleep", wake)
    check(plugin.bt_manager._restore_request, "the plugin is reconnecting then")
end

-- A sleep in a book that shows no status bar. On battery the plugin itself turns the radio off and on again.
local function bookSleep(battery, back)
    if status then status:free(); status = nil end
    k.device.powerd.isCharging = function() return not battery end
    plugin:onSuspend()
    eq(kobo.radio, not battery, "the radio during a sleep " .. (battery and "on battery" or "on the charger"))
    k.ui.advance(60)
    plugin:onResume()
    k.ui.advance(5)
    check(kobo.radio, "the wake turned the radio on")
    if back then link(true) end
    k.ui.advance(25)
    k.device.powerd.isCharging = function() return true end
end
local function slept(want, what, sleeps)
    home(true)
    load(); show(true); k.ui.advance(20)
    eq(mark(), "connected", what .. ": the panel before the sleep")
    sleeps()
    marks = {}
    shows(want, what, function() show(true) end)
    pass(1)
    drawn(want, 0, what .. ": the answer is the same")
end
slept("connected", "slept on the charger", function() bookSleep(false) end)
slept("idle", "slept on battery, automatic reconnect off", function()
    settings.bt_auto_enable_readalong = false
    bookSleep(true)
end)
slept("idle", "slept on battery, the reconnect failed", function() bookSleep(true) end)
slept("connected", "slept on battery, the reconnect worked", function() bookSleep(true, true) end)
slept("connected", "slept twice, only the second reconnect worked", function() bookSleep(true); bookSleep(true, true) end)
slept("idle", "slept twice, only the first reconnect worked", function() bookSleep(true, true); bookSleep(true) end)
for _, seconds in ipairs({ 0.05, 5 }) do -- right after the wake the radio is still off
    slept("connected", "the panel shown " .. seconds .. " s after the wake, and again later", function()
        k.device.powerd.isCharging = function() return false end
        status:free(); status = nil
        plugin:onSuspend()
        k.ui.advance(60)
        kobo.busy = seconds < 1
        plugin:onResume()
        k.ui.advance(seconds)
        show(true); k.ui.advance(0.1)
        eq(mark(), "idle", "the panel while the wake reconnects")
        status:free(); status = nil
        kobo.busy = false
        k.ui.advance(5)
        link(true)
        k.ui.advance(25)
        k.device.powerd.isCharging = function() return true end
    end)
end
slept("idle", "the wake reconnected them, then they were disconnected by hand", function()
    bookSleep(true, true)
    plugin:holdReadAlongBluetooth(true, "disconnect")
    link(false)
end)
plugin:holdReadAlongBluetooth(false)
slept("idle", "the wake reconnected them, then an answer said they were gone", function()
    bookSleep(true, true)
    link(false)
    show(true); k.ui.advance(5)
    eq(mark(), "idle", "the answer: gone by themselves")
end)

-- The check asked for the saved pair while no window showed a mark: connecting, though it was connected when last seen.
home(true)
link(false)
load(); status:free(); status = nil
k.ui.advance(2.5)
eq(kobo.connects, 1, "the check asked for the pair")
marks = {}
shows("idle", "the panel while the check connects the pair", function() show(true) end)
drawn("idle", 0, "the panel while the check connects the pair")

-- Within the same moment, a window asks again when its mark is another one.
home(true)
load(); show(true); k.ui.advance(0.05)
kobo.radio = false
link(false)
shows("off", "Bluetooth went off within the same moment", function() show(true) end)

-- Wi-Fi with an address and no network: not connected in the last answer, so not in the next picture either.
local WIFI = 3
local function wifi() return status.slots[WIFI].icon_name end
local getCurrentNetwork, isConnected = bar.network.getCurrentNetwork, bar.network.isConnected
home(true)
eq(wifi(), "wifi", "Wi-Fi with a network")
bar.network.getCurrentNetwork = function() end
k.ui.advance(5)
status:onFernWifiStatusChanged()
k.ui.advance(0)
eq(wifi(), "wifi-idle", "Wi-Fi with an address and no network")
for _, reader in ipairs({ true, false }) do
    k.ui.advance(5)
    bar.settle()
    show(reader)
    eq(wifi(), "wifi-idle", "a new window, nothing changed in Wi-Fi: the first picture")
    k.ui.advance(2)
    eq(wifi() .. " " .. #refreshes, "wifi-idle 0", "a new window, nothing changed in Wi-Fi: no second update")
end
bar.network.isConnected = function() return false end
show(true)
eq(wifi(), "wifi-idle", "the address is gone")
k.ui.advance(5)
bar.network.isConnected, bar.network.getCurrentNetwork = isConnected, getCurrentNetwork
show(true)
eq(wifi(), "wifi", "a new address since the last answer: connected in the first picture")
k.ui.advance(5)
bar.network.isConnected = function() return false end
show(true)
eq(wifi(), "wifi-idle", "the address went since the last answer: not connected in the first picture")
bar.network.isConnected = isConnected

-- A question that waits goes with its window, and at a sleep.
for _, how in ipairs({ "onCloseWidget", "free", "onSuspend" }) do
    home(true)
    load(); show(true)
    local before = asked
    status[how](status)
    k.ui.manager:unschedule(status.poll)
    k.ui.advance(0.05)
    eq(asked, before, how .. ": the question that waited is dropped")
end
home(true)
plugin:onSuspend(); status:onSuspend()
k.ui.advance(60)
wake()
before = asked
status:onSuspend()
k.ui.advance(0.05)
eq(asked, before, "asleep again before the question: it is dropped")
status:free()
T.finish()
