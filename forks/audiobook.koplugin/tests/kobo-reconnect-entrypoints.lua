-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: forks/audiobook.koplugin/main.lua
-- tier: read-along
-- rounds: checkout installed
-- Every way to the saved headphones: opening a book, a wake, the two Bluetooth switches. Each sends one ordinary
-- Connect at most, never asks for the sound profile, and starts no narration. Only a pair tapped by hand gets the
-- profile request.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()
local R = T.use("reconnect")
local advance, wake, saved = R.advance, R.wake, R.saved
local state, bt, ui, plugin, settings
local function setup() state, bt, ui, plugin, settings = R.setup() end

local ON, AUTOMATIC = 1, 2 -- rows of the Bluetooth menu: Turn Bluetooth on or off, connect by itself
local function menu(row) ui.buildBluetoothMenu(plugin)[row].callback() end

local function sent(ordinary, profile, what)
    local connects, profiles = 0, 0
    for _, request in ipairs(state.commands) do
        eq(request.address, saved, what .. ": only the saved pair is asked")
        if request.profile then profiles = profiles + 1 else connects = connects + 1 end
    end
    eq(connects, ordinary, what .. ": ordinary Connects")
    eq(profiles, profile, what .. ": requests for the sound profile")
end

for _, case in ipairs({
    { "opening a book", function() bt:restoreSavedDevice(plugin) end, 1, true },
    { "a wake that owes narration waits for the sound", function() wake(true) end, 1, true },
    { "a wake after a manual pause", function() state.powered = false; wake(false) end, 1, true },
    { "switching automatic Bluetooth on", function()
        settings.bt_auto_enable_readalong = false
        plugin:holdReadAlongBluetooth(true)
        state.powered = false
        menu(AUTOMATIC)
        check(settings.bt_auto_enable_readalong, "the switch is on")
    end, 1, true },
    { "Turn Bluetooth on, with automatic Bluetooth", function()
        plugin:holdReadAlongBluetooth(true)
        state.powered = false
        menu(ON)
    end, 1, true },
    { "Turn Bluetooth on, when nobody turned it off", function() state.powered = false; menu(ON) end, 1, true },
    { "Turn Bluetooth on, without automatic Bluetooth", function()
        plugin:holdReadAlongBluetooth(true)
        settings.bt_auto_enable_readalong, state.powered = false, false
        menu(ON)
    end, 0, true },
    { "a wake and a book without automatic Bluetooth", function()
        settings.bt_auto_enable_readalong, state.powered = false, false
        wake(false)
        bt:restoreSavedDevice(plugin)
    end, 0, false },
    { "Turn Bluetooth off cancels the reconnect of a wake", function()
        wake(false)
        menu(ON)
        eq(settings.bt_device_addr, saved, "the saved pair stays")
    end, 0, false },
    { "a wake that finds the sound there", function()
        state.devices[saved].connected, state.devices[saved].sink = true, true
        wake(false)
    end, 0, true },
    { "a wake that finds the link without sound", function()
        state.devices[saved].connected = true
        wake(false)
        advance(16)
    end, 0, true },
    { "a wake without a saved pair", function()
        settings.bt_device_addr, state.powered = nil, false
        wake(false)
    end, 0, true },
}) do
    local what, action, connects, powered = unpack(case)
    setup()
    bt.powerOn = function() state.powered = true; return true end
    action()
    advance(math.max(R.clock(), 2))
    sent(connects, 0, what)
    eq(state.powered, powered, what .. ": the radio")
    check(state.resumes == 0 and state.disconnects == 0, what .. ": no narration, no dropped link")
end

setup() -- Turn Bluetooth on while the wake turns the radio on: one of each. Turn Bluetooth off ends the wait.
state.powered = false
local powers = 0
bt.powerOn = function(_, yield)
    powers = powers + 1
    yield(0.5)
    state.powered = true
    return true
end
wake(false)
advance(0.2)
local active = assert(bt._restore_request, "the wake does not reconnect")
menu(ON)
advance(2)
check(bt._restore_request == active and powers == 1, "On joins the wake: one request, one power-on")
sent(1, 0, "On during a wake")
menu(ON)
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
check(not bt._restore_request and not state.powered, "Off ends the request and the radio is off")
check(state.disconnects == 0 and state.resumes == 0, "Off drops no link and starts no narration")
sent(1, 0, "Off after a wake")

setup() -- The same with a Connect that BlueZ refuses: no second one, and the radio stays on.
state.powered = false
state.devices[saved].connect_reply = "Error org.bluez.Error.Failed: rejected\n__EXIT:1"
bt.powerOn = function(_, yield)
    yield(0.5)
    state.powered = true
    return true
end
wake(false)
advance(0.2)
menu(ON)
advance(3)
check(not bt._restore_request and state.powered and state.resumes == 0, "a refused Connect ends the request, not the radio")
sent(1, 0, "On during a refused wake")

setup() -- A pair tapped by hand keeps its own request through the switch and a wake.
settings.bt_auto_enable_readalong = false
ui.btQuickConnect(plugin, state.devices[saved])
advance(0.5)
local manual = assert(bt._restore_request, "the tap does not connect")
local grant = assert(manual.manual, "the tap does not count as asked for").action
sent(0, 1, "a tapped pair")
menu(AUTOMATIC)
wake(false)
advance(2)
check(bt._restore_request == manual and manual.manual.action == grant, "the switch and a wake leave the tapped request alone")
sent(0, 1, "a tapped pair after a wake")
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(3)
check(not bt._restore_request and state.resumes == 0 and state.disconnects == 0, "the sound ends the request and nothing else")

setup() -- Turn Bluetooth off, then an On that fails: Bluetooth still counts as turned off by hand.
menu(ON)
check(not state.powered and not plugin:allowReadAlongBluetooth(), "Turn Bluetooth off holds automatic Bluetooth back")
bt.powerOn = function() return false end
menu(ON)
advance(1)
check(not state.powered and #state.commands == 0, "On failed: no radio, no Connect")
check(not plugin:allowReadAlongBluetooth(), "a failed On does not lift the hold")
bt.powerOn = function() state.powered = true; return true end
wake(false)
advance(3)
check(not state.powered, "the next wake leaves the radio off")
eq(#state.commands, 0, "and sends no Connect")
T.finish()
