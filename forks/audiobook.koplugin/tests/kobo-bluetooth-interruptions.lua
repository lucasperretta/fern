-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: forks/audiobook.koplugin/headphonepicker.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- rounds: checkout installed
-- What comes in between while saved headphones reconnect: Play, Cancel, sleep and wake, Bluetooth switched off,
-- another pair, a late answer from BlueZ, a Wi-Fi retry at startup.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local R = T.use("reconnect")
local root, App, advance = T.plugin() .. "/", R.App, R.advance
local saved, other, busy, rejected = R.saved, R.other, R.busy, R.rejected
local function noop() end
local state, bt, ui, plugin, settings
local function setup() state, bt, ui, plugin, settings = R.setup() end

-- Play from the minified player before its first track, during an
-- automatic reconnect or after it has left the saved AirPods alone.
for _, during in ipairs({true, false}) do
    setup()
    plugin.media_sync = {}
    plugin.ui.document.file = "fixture.epub"
    plugin._audioOutputReady = function() return true end
    plugin._startMediaPlaybackForDocument = function() state.starts = state.starts + 1 end
    if during then bt:restoreSavedDevice(plugin) else bt._airpods_busy_addr = saved end
    plugin:startMediaPlayback()
    advance(0.2)
    check(plugin._headphone_picker and plugin._audiobook_pending_start, "Play opens the dialog and waits for headphones")
    check(bt._restore_request and bt._restore_request.explicit and #state.commands == 1,
        "the reconnect counts as asked for, and Connect went out once")
    state.devices[saved].connected, state.devices[saved].sink = true, true
    advance(5)
    check(state.starts == 1 and not plugin._headphone_picker and not plugin._audiobook_pending_start,
        "the sound starts narration once and closes the dialog")
end

-- Home queues Play after half a second. Reader startup tries the saved
-- headphones two seconds after opening, when Play may already be waiting.
for _, outcome in ipairs({"play", "cancel", "other book", "quick sleep"}) do
    setup()
    plugin.media_sync = {}
    plugin.ui.document.file = "fixture.epub"
    plugin._startMediaPlaybackForDocument = function() state.starts = state.starts + 1 end
    App._pending_aligned_start = {path = plugin.ui.document.file, action = "start"}
    R.bind(bt.cancelReadAlongBluetooth, "airpods_state", {gate = function(request)
        if request.explicit then return "go" end
        request.airpods = "busy"
        return "busy"
    end})
    k.ui.manager:scheduleIn(2, function() bt:restoreSavedDevice(plugin) end)
    plugin:_checkPendingAlignedStart()
    if outcome == "quick sleep" then
        state.charging = true
        plugin.media_sync = {isPlaying = function() return false end, isPaused = function() return false end}
        advance(0.1)
        plugin:onSuspend()
        advance(0.4)
        plugin:onResume()
        check(state.powered, "the radio stays on through a sleep on the charger")
        advance(1)
        check(not plugin._audiobook_pending_start and not plugin._headphone_picker,
            "sleep before the delayed Play must cancel it even after a quick wake")
    else
        advance(1)
        check(plugin._audiobook_pending_start and plugin._headphone_picker and #state.commands == 0,
            "Play waits in the dialog before anything is sent")
    end
    if outcome == "cancel" then plugin._headphone_picker:cancel() end
    if outcome == "other book" then plugin.ui.document = {file = "other.epub"} end
    advance(2.4)
    if outcome == "play" then
        eq(#state.commands, 1, "Play from Home must override the later automatic AirPods check")
        state.devices[saved].connected, state.devices[saved].sink = true, true
        advance(6)
        check(state.starts == 1 and not plugin._headphone_picker and not plugin._audiobook_pending_start,
            "the sound starts narration once and closes the dialog")
    else
        check(state.starts == 0 and #state.commands == 0 and bt._airpods_busy_addr == saved,
            "no start, no Connect, and the AirPods stay marked as in use elsewhere")
    end
end

-- Suspend before the reader receives a Play, including a metadata prompt.
for _, source in ipairs({"Home", "selection"}) do
    for _, sleep in ipairs({false, true}) do
        setup()
        plugin.media_sync = {isPlaying = function() return false end, isPaused = function() return false end}
        plugin._powerOffBluetoothForSleep = noop
        plugin._audioOutputReady = function() return true end
        plugin._documentHasMediaOverlays = function() return true end
        plugin._hasMediaOverlays = function() return true end
        plugin._startMediaPlaybackForDocument = function() state.starts = state.starts + 1 end
        plugin._startSmilPlaybackFromSelection = plugin._startMediaPlaybackForDocument
        R.bind(bt.cancelReadAlongBluetooth, "airpods_state", {gate = function(request)
            if request.explicit then return "go" end
            request.airpods = "busy"
            return "busy"
        end})
        if source == "Home" then
            plugin.ui.document = nil
            plugin:_startAlignedPlaybackFromBrowserPath({openFile = noop}, "fixture.epub")
        else
            plugin.ui.document.file = "fixture.epub"
            local play
            plugin.ui.dictionary = {addToDictButtons = function(_, options)
                if options.id == "audiobook_play_aligned" then play = options.callback end
            end}
            plugin:_registerDictButtons()
            play({highlight = {selected_text = {text = "a passage", pos0 = "start"}}})
        end
        if sleep then
            advance(0.1)
            plugin:onSuspend()
            advance(0.2)
            plugin:onResume()
        end
        if source == "Home" then
            plugin.ui.document = {file = "fixture.epub"}
            plugin:_checkPendingAlignedStart()
        end
        advance(1)
        bt:restoreSavedDevice(plugin)
        advance(2)
        eq(#state.commands, (sleep and 0 or 1), source .. " must not take busy AirPods after sleep")
        state.devices[saved].connected, state.devices[saved].sink = true, true
        advance(5)
        eq(state.starts, (sleep and 0 or 1), source .. " starts once only without sleep")
    end
end

-- Cancel during the pause between the AirPods result and Connect.
for _, canceled in ipairs({true, false}) do
    setup()
    R.bind(bt.cancelReadAlongBluetooth, "airpods_state", {gate = function(request, _, resume)
        if request.explicit then return "go" end
        if request.airpods == "busy" then return "busy" end
        request.airpods = "busy"
        k.ui.manager:scheduleIn(1, resume)
        return "wait"
    end})
    bt:restoreSavedDevice(plugin)
    advance(0.2)
    plugin:_startReaderAudiobook(function() state.starts = state.starts + 1 end, true)
    advance(0.3)
    if canceled then plugin._headphone_picker:cancel() end
    advance(2)
    eq(#state.commands, (canceled and 0 or 1), "Cancel must withdraw the Play override before Connect")
end

-- Interrupt an active listen, cancel Play before Connect, then retry.
setup()
R.bind(bt.cancelReadAlongBluetooth, "airpods_state", {
    gate = function(request, _, resume)
        if request.explicit then return "go" end
        request.airpods, request.listen = "listening", resume
        return "wait"
    end,
    skip = function(request)
        local resume = request.listen
        request.listen, request.airpods = nil, "unknown"
        k.ui.manager:scheduleIn(1, resume)
    end,
})
bt:restoreSavedDevice(plugin)
advance(0.2)
local function playAgain() plugin:_startReaderAudiobook(function() state.starts = state.starts + 1 end, true) end
playAgain()
advance(0.3)
plugin._headphone_picker:cancel()
advance(2)
check(not bt._restore_request and #state.commands == 0 and state.starts == 0,
    "Cancel ends the request: nothing sent, nothing started")
playAgain()
advance(2.5)
eq(#state.commands, 1, "a fresh Play after Cancel retries the saved AirPods")
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(6)
check(state.starts == 1 and not plugin._headphone_picker, "the sound starts narration once and closes the dialog")

-- Play waits, and a pair is tapped in the dialog: it is that same Play that goes on waiting.
local function choose(address)
    local pending = R.choose(address)
    check(plugin._audiobook_pending_start == pending, "the tapped row belongs to the Play that waits")
    return pending
end

for _, ordinary_reply in ipairs({"__EXIT:0", busy}) do
    for _, outcome in ipairs({"profile", "route first", "off", "suspend", "deadline", "profile timeout"}) do
        setup()
        local dev = state.devices[saved]
        dev.connect_reply, dev.missing, dev.sink = ordinary_reply, true, true
        bt:restoreSavedDevice(plugin)
        advance(1)
        eq(#state.commands, 0, "no Connect to headphones BlueZ does not know yet")
        dev.missing = false
        advance(1.2)
        check(#state.commands == 1 and not state.commands[1].profile, "then one ordinary Connect")
        advance(outcome == "deadline" and 12 or 1.3)
        local pending = choose(saved)
        dev.sink = false
        local joined_at = R.clock()
        advance(joined_at + 0.5)
        dev.connected = true
        if outcome == "route first" then
            dev.sink = true
        elseif outcome == "off" then
            ui.buildBluetoothMenu(plugin)[1].callback()
            dev.sink = true
        elseif outcome == "suspend" then
            plugin:onSuspend()
            dev.sink = true
        elseif outcome == "profile" or outcome == "profile timeout" then
            dev.profile_reply = ordinary_reply == busy and rejected or busy
            advance(6.3)
            check(#state.commands == 2 and state.commands[2].profile and state.commands[2].address == saved,
                "the tap asks the saved pair for its sound profile")
            check(plugin._audiobook_pending_start == pending and state.starts == 0, "the same Play still waits")
            if outcome == "profile" then dev.sink = true end
        end
        advance(14.2)
        local played = outcome == "route first" or outcome == "profile"
        eq(state.starts, (played and 1 or 0), outcome)
        check(not bt._restore_request, "original deadline extended")
        local promoted = outcome == "profile" or outcome == "profile timeout"
        eq(#state.commands, (promoted and 2 or 1), outcome)
        eq(state.disconnects, 0, "manual join claimed the automatic link")
    end
end

-- Rejected profile on an existing link waits for the queued Play within the original deadline; a later route still
-- plays once.
for _, route_arrives in ipairs({true, false}) do
    setup()
    local dev = state.devices[saved]
    dev.connected, dev.profile_reply, dev.connect_reply = true, rejected, rejected
    local pending = choose(saved)
    advance(4)
    check(#state.commands == 1 and state.commands[1].profile, "a linked pair is asked for its sound profile only")
    check(bt._restore_request and plugin._audiobook_pending_start == pending and state.starts == 0,
        "a refused profile leaves Play waiting for the sound")
    dev.sink = route_arrives
    local deadline = state.commands[1].at - 3 + 14
    advance(deadline - 0.1)
    if not route_arrives then check(bt._restore_request, "the request lives until its deadline") end
    advance(deadline + 0.1)
    check(not bt._restore_request and state.starts == (route_arrives and 1 or 0),
        "at the deadline the request is over, and only sound started narration")
    if not route_arrives then eq(plugin._headphone_picker.state, "failed", "without sound the dialog says that it failed") end
    dev.sink = true
    advance(16)
    check(#state.commands == 1 and state.disconnects == 0, "nothing more is sent, and the link stays")
    -- A route that comes later still reaches the open dialog, which starts the sentence once.
    check(state.starts == 1 and not plugin._headphone_picker, "sound that comes later starts the sentence once")
end

-- Explicit Play supersedes active wake and keeps the shared reconnect.
setup()
R.wake()
advance(0.2)
local shared = assert(bt._restore_request)
choose(saved)
advance(0.7)
eq(bt._restore_request, shared, "a tap on the saved pair joins the reconnect of the wake")
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
check(state.resumes == 0 and state.starts == 1 and #state.commands == 1,
    "Play took the wake's place: one start, no resume, one Connect")

-- Media fallback reconnects the saved device with ordinary Connect.
setup()
require("ffi/util").runInSubProcess = function() error("unexpected audio process") end
local engine = dofile(root .. "mediaengine.lua"):new{}
engine.plugin = plugin
engine.commandExists = function() return false end
engine.backend_cmd = "ffmpeg"
engine.current_path = "track.m4b"
local message
engine._on_fail = function(reason) message = reason end
eq(engine:_playFfmpegPipe(1), false, "no sound output: the player does not start")
advance(2)
eq(message, "Reconnecting the audio device. Try Play again once connected.", "the notice says what happens now")
check(#state.commands == 1 and not state.commands[1].profile and state.commands[1].address == saved,
    "one ordinary Connect to the saved pair")
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
check(#state.commands == 1 and not bt._restore_request, "it is not sent again, and the request ends")
setup()
engine.plugin = plugin
R.bind(bt.cancelReadAlongBluetooth, "airpods_state", {gate = function(request)
    if request.explicit then return "go" end
    request.airpods = "busy"
    return "busy"
end})
eq(engine:_playFfmpegPipe(2), false, "no sound output: the player does not start")
advance(2)
check(#state.commands == 0 and bt._airpods_busy_addr == saved, "automatic track advance respects busy AirPods")

-- A different explicit target rejects automatic takeover; the waiting dialog plays the ready headset once.
setup()
bt:restoreSavedDevice(plugin)
advance(0.2)
state.devices[saved].connected = true
choose(other)
advance(0.8)
check(#state.commands == 2 and state.commands[2].profile and state.commands[2].address == other,
    "the other pair is asked for its sound profile")
check(not bt:restoreReadAlongBluetooth(plugin, nil, nil, true),
    "an automatic reconnect cannot take over from a pair the user chose")
state.devices[saved].sink = true
advance(2)
-- The Choose a device dialog, still waiting on the other pair, takes the headset
-- that became ready: it withdraws its own attempt as Cancel does (dropping the
-- link it opened) and starts the sentence once on the ready headset.
check(state.starts == 1 and not plugin._headphone_picker and not bt._restore_request,
    "the ready pair starts the sentence, and the dialog and its request end")
check(state.disconnects == 1 and settings.bt_device_addr == saved,
    "the link to the other pair is dropped, and the saved pair stays")
state.devices[other].connected, state.devices[other].sink = true, true
advance(16)
check(state.starts == 1 and #state.commands == 2 and settings.bt_device_addr == saved,
    "the other pair's late sound changes nothing")

-- With no waiting Play, a late route must leave an explicit Connect alone.
setup()
bt:restoreSavedDevice(plugin)
advance(0.2)
state.devices[saved].connected = true
ui.btQuickConnect(plugin, state.devices[other])
advance(0.8)
check(bt._restore_request and bt._restore_request.manual and bt._restore_request.addr == other,
    "the Connect asked for by hand is the current request")
state.devices[saved].sink = true
advance(2)
check(bt._restore_request and bt._restore_request.addr == other and state.starts == 0,
    "late sound from the saved pair leaves it alone")
state.devices[other].connected, state.devices[other].sink = true, true
advance(16)
check(not bt._restore_request and settings.bt_device_addr == other, "the other pair is connected and saved")
check(state.starts == 0 and state.disconnects == 0 and #state.commands == 2,
    "nothing started, nothing dropped, one Connect for each pair")

-- Repeated wake preserves a shared resume, and disabling auto cancels resume while manual Connect continues.
for _, manual in ipairs({false, true}) do
    setup()
    R.wake()
    advance(0.2)
    local marker = assert(plugin._bt_wake_request)
    if manual then
        ui.btQuickConnect(plugin, state.devices[saved])
        advance(0.6)
        check(bt._restore_request.manual, "the tapped Connect is the current request")
    end
    plugin:onResume()
    eq(plugin._bt_wake_request, marker, "a second wake keeps the resume that waits")
    ui.buildBluetoothMenu(plugin)[2].callback()
    check(not plugin._bt_wake_request, "switching automatic Bluetooth off drops the resume")
    state.devices[saved].connected = true
    advance(5.5)
    eq(#state.commands, (manual and 2 or 1), "only the Connect asked for by hand goes on")
    state.devices[saved].sink = true
    plugin:onResume()
    advance(16)
    check(state.resumes == 0 and not bt._restore_request and not plugin._bt_wake_request,
        "no resume, and nothing is left waiting")
end

setup()
R.wake()
advance(0.2)
ui.btQuickConnect(plugin, state.devices[saved])
advance(0.6)
plugin:onResume()
state.devices[saved].connected, state.devices[saved].sink = true, true
advance(16)
check(state.resumes == 1 and #state.commands == 1 and not plugin._bt_wake_request,
    "the sound resumes narration once, with the one Connect of the wake")

setup()
local tts_starts = 0
plugin._powerOffBluetoothForSleep = noop
plugin.tts_engine = { forceKillAll = noop }
plugin.sync_controller = {
    parsed_data = {}, reading_sentence_idx = 27,
    state = "playing", STATE = { PLAYING = "playing", PAUSED = "paused" },
    isPlaying = function(self) return self.state == "playing" end,
    isPaused = function(self) return self.state == "paused" end,
    readNextSentence = function() tts_starts = tts_starts + 1 end,
}
plugin:onSuspend()
state.devices[saved].connected, state.devices[saved].sink = true, true
plugin:onResume()
advance(0.2)
check(plugin._bt_wake_request and not bt._restore_request, "the wake waits to read on, with no reconnect needed")
ui.buildBluetoothMenu(plugin)[2].callback()
advance(3)
check(not plugin._bt_wake_request and tts_starts == 0,
    "switching automatic Bluetooth off drops the restart of text-to-speech")

-- These cases keep the radio on through sleep, as while charging (the MTK Kobo
-- then skips the kernel sleep). kobo-sleep-bluetooth.lua covers the
-- radio going off for sleep.
for _, menu_state in ipairs({"open", "closed", "reopened", "submenu"}) do
    setup()
    state.charging = true
    local dev = state.devices[saved]
    dev.connected, dev.sink = true, true
    local menu = ui.buildBluetoothMenu(plugin)
    local paints = 0
    local touchmenu = {item_table = menu, updateItems = function() paints = paints + 1 end}
    local window = {touchmenu}
    k.ui.manager:show(window)
    plugin:onSuspend()
    local probes = state.probes
    advance(4)
    check(state.probes == probes and R.waiting() == 0, "nothing asks for the sound output during sleep")
    dev.connected = false
    if menu_state == "closed" then
        k.ui.manager:close(window)
    elseif menu_state == "reopened" then
        touchmenu.item_table = ui.buildBluetoothMenu(plugin)
    elseif menu_state == "submenu" then
        touchmenu.item_table, touchmenu.item_table_stack = {}, {menu}
    end
    probes = state.probes
    plugin:onResume()
    plugin:onResume()
    eq(state.probes, probes + (menu_state == "open" and 1 or 0), "only a menu still open asks at the wake")
    eq(paints, (menu_state == "open" and 1 or 0), "only a menu still open is drawn at the wake")
    if menu_state == "submenu" then
        touchmenu.item_table = table.remove(touchmenu.item_table_stack)
        touchmenu.item_table = touchmenu.item_table.refresh_func()
    end
    if menu_state ~= "closed" then
        check(not touchmenu.item_table[4].checked_func(), "the row shows that the pair is gone")
        dev.connected = true
        advance(7.1)
        check(touchmenu.item_table[4].checked_func() and R.waiting() == 1,
            "the open menu sees it come back, and one timer goes on")
    end
    k.ui.manager:close(window)
    advance(11)
    if menu_state == "closed" then
        check(bt._restore_request and R.waiting() == 1, "with the menu closed only the reconnect waits")
        check(#state.commands == 1 and not state.commands[1].profile, "one ordinary Connect")
        advance(20)
        check(not bt._restore_request and #state.commands == 1, "the reconnect ends without another")
    end
    check(R.waiting() == 0 and not plugin._bt_menu_refreshes, "closing the menu ends its timers")
end

-- Exercise init's real two-second callback with the same device and queue
-- as Play and Connect. Skip unrelated modules and menu registration.
local function startup(player)
    player.ui.menu = {registerToMainMenu = noop}
    player.onDispatcherRegisterActions, player._initSubmodules = noop, noop
    player._installSleepCoverOverride = noop
    local load = dofile
    dofile = function(path) if path:match("/btui.lua$") then return ui end end
    player:init()
    dofile = load
    check(not player._init_error and player._init_ok, player._init_error)
end
local network = "ui/network/manager"
local function opening(quiet, on_home)
    setup()
    if on_home then plugin.ui.document = nil end
    package.loaded[network] = quiet and {quietWifi = quiet} or nil
    state.powered, state.powers, state.restores = false, 0, 0
    local radio = plugin.bt_manager
    radio.powerOn = function()
        state.powered, state.powers = true, state.powers + 1
        return true
    end
    local restore = radio.restoreSavedDevice
    function radio:restoreSavedDevice(owner)
        state.restores = state.restores + 1
        return restore(self, owner)
    end
    startup(plugin)
end

local loads = 0
package.preload[network] = function() loads = loads + 1 end
for _, quiet in ipairs({false, {connection = {}}}) do
    opening(quiet)
    advance(1.99)
    eq(state.restores, 0, "not before two seconds")
    advance(2)
    check(state.restores == 1 and loads == 0, "at two seconds, without loading the network manager")
    advance(2.2)
    check(state.powers == 1 and #state.commands == 1, "the radio goes on and one Connect is sent")
end

-- Only the new book restores saved headphones after the Wi-Fi retry and Bluetooth power-on.
local shared = { bluetooth = { pending = {} } }
function shared:joinBluetoothPower(manager)
    manager._readalong_power = self.bluetooth.pending
end
opening(shared)
plugin.bt_manager:powerOnReadAlong(function() return true end, noop)
check(state.powers == 0 and #shared.bluetooth.pending == 1, "On must join the ongoing power operation")
plugin.bt_manager._readalong_power = nil

local quiet = {}
opening(quiet, true)
local home = plugin
quiet.recovery = {player = home, radio = home.bt_manager}
advance(2.2)
check(state.powers == 0 and state.restores == 0, "automatic startup powered Bluetooth during the Wi-Fi retry")
local reader = setmetatable({ui = {document = {}}, bt_manager = dofile(root .. "btmanager.lua"),
    getSetting = home.getSetting}, {__index = App})
local radio = reader.bt_manager
R.bind(radio.powerOn, "bt_stack", "bluez")
radio.powerOn, radio.isPowered = home.bt_manager.powerOn, home.bt_manager.isPowered
startup(reader)
advance(5)
check(not radio._restore_request and state.powers == 0, "the new book waits while Wi-Fi recovers")
quiet.recovery, quiet.bluetooth = nil, {player = home}
advance(7)
check(not radio._restore_request and state.powers == 0 and #state.commands == 0,
    "and while the launcher's Bluetooth work goes on")
quiet.bluetooth, state.powered = nil, true
advance(9)
check(state.restores == 0 and state.powers == 0 and #state.commands == 1, "then the new book alone sends one Connect")
check(state.commands[1].address == saved and not state.commands[1].profile,
    "it is an ordinary Connect to the saved pair")

-- Sleep, close, book changes, Off, Disconnect and Exit cancel delayed startup, and current settings apply.
for _, event in ipairs({"sleep", "close", "book", "manager", "Off", "Disconnect", "Exit", "disabled"}) do
    quiet = {bluetooth = {}}
    opening(quiet)
    advance(3)
    eq(state.restores, 0, "no reconnect while Bluetooth work goes on")
    if event == "sleep" then
        settings.bt_auto_enable_readalong = false
        plugin:onSuspend()
        plugin:onResume()
        settings.bt_auto_enable_readalong = true
    elseif event == "close" then plugin._bt_closed = true
    elseif event == "book" then plugin.ui.document = {}
    elseif event == "manager" then plugin.bt_manager = nil
    elseif event == "Off" then plugin:holdReadAlongBluetooth(true)
    elseif event == "Disconnect" then plugin:holdReadAlongBluetooth(true, "disconnect")
    elseif event == "Exit" then quiet.exiting = true
    else settings.bt_auto_enable_readalong = false end
    quiet.bluetooth = nil
    advance(8)
    check(state.powers == 0 and #state.commands == 0 and R.waiting() == 0, event)
    eq(state.restores, (event == "disabled" and 1 or 0), event)
end

-- Play and Connect work during the retry and the old automatic request stays canceled.
quiet = {recovery = {}}
opening(quiet)
advance(3)
plugin:_startReaderAudiobook(function() state.starts = state.starts + 1 end, true)
advance(3.1)
check(state.powers == 1 and plugin._headphone_picker and state.restores == 0,
    "Play turns the radio on and opens the dialog during the Wi-Fi retry")
ui.btQuickConnect(plugin, state.devices[other])
advance(3.5)
check(#state.commands == 1 and state.commands[1].address == other and state.restores == 0,
    "Connect goes to the tapped pair only")
quiet.recovery = nil
state.devices[other].connected, state.devices[other].sink = true, true
advance(8)
check(state.restores == 0 and #state.commands == 1 and state.starts == 1,
    "the canceled automatic start stays canceled, and narration starts once")

-- Narration is paused, the Kobo sleeps and wakes. Then a double tap on a word and the saved pair in the dialog queue
-- that sentence, and before the headphones have sound one of these happens.
for _, case in ipairs({
    { "the sound comes", starts = 1 },
    { "Bluetooth is turned off in the menu", starts = 0 },
    { "the Kobo sleeps again", starts = 0 },
    { "the reconnect gives up, and the sound comes later", starts = 1 },
}) do
    local what = case[1]
    setup()
    local dev = state.devices[saved]
    dev.connected, dev.sink = true, true
    bt.powerOn = function() state.powered = true; return true end
    local playing, released = true, 0
    plugin.media_sync = {
        isPlaying = function() return playing end,
        isPaused = function() return not playing end,
        pause = function() playing = false end,
        resume = function() state.resumes = state.resumes + 1 end,
        media_engine = {releasePausedPulse = function() released = released + 1 end},
    }
    local pointer = "/body/DocFragment[2]/body/p[7]/span/text().1"
    local selected = {text = "The selected sentence.", pos0 = pointer}
    plugin.ui.document.file = "example.epub"
    plugin.ui.document.getWordFromPosition = function()
        return {word = selected.text, pos0 = pointer, pos1 = pointer, sbox = {contains = function() return true end}}
    end
    plugin.ui.view = {screenToPageTransform = function(_, pos) return pos end}
    plugin.ui.registerTouchZones = function(self, zones) self.tap = zones[1].handler end
    plugin._hasMediaOverlays = function() return true end
    local started = 0
    plugin._startSmilPlaybackFromSelection = function(_, path, selection, allow_resume)
        check(path == "example.epub" and selection.tapped_word and selection.pos0 == pointer
            and selection.text == selected.text and allow_resume == false, what .. ": the tapped sentence starts, not a resume")
        started = started + 1
    end
    settings.double_tap_aligned_play = true
    plugin:onReaderReady()
    plugin.media_sync:pause()
    plugin:onSuspend()
    check(not playing, what .. ": narration stays paused")
    eq(released, 1, what .. ": sleep lets go of the paused sound once")
    dev.connected, dev.sink = false, false
    advance(1)
    plugin:onResume()
    advance(2)
    check(state.resumes == 0 and started == 0, what .. ": the wake plays nothing")
    eq(#state.commands, 1, what .. ": the wake reconnects once")
    check(state.commands[1].address == saved and not state.commands[1].profile,
        what .. ": with an ordinary Connect to the saved pair")

    check(plugin.ui.tap({pos = {x = 4, y = 8}}), what .. ": the double tap is taken")
    advance(2)
    local pending = assert(plugin._audiobook_pending_start, "the sentence does not wait")
    local window, row = assert(R.top()), nil
    -- The picker sorts by connection, pairing, then name: take the saved pair by its address.
    for _, item in ipairs(window.item_table) do
        if item.device and item.device.address == saved then row = item end
    end
    window:onMenuSelect(assert(row))
    check(plugin._audiobook_pending_start == pending, what .. ": the row belongs to the sentence that waits")
    advance(3)
    eq(#state.commands, 1, what .. ": the tap joins the Connect of the wake")
    check(state.resumes == 0 and started == 0, what .. ": nothing plays yet")
    dev.connected = true
    advance(12)
    check(started == 0 and state.resumes == 0, what .. ": nothing plays without sound")
    if what:find("menu", 1, true) then
        ui.buildBluetoothMenu(plugin)[1].callback()
        check(not state.powered and settings.bt_device_addr == saved, what .. ": the saved pair stays")
    elseif what:find("sleeps", 1, true) then
        plugin:onSuspend()
    elseif what:find("gives up", 1, true) then
        advance(17)
        check(not bt._restore_request, what .. ": the request ended")
    end
    dev.sink = true
    advance(20)
    eq(started, case.starts, what .. ": how often the sentence started")
    eq(state.resumes, 0, what .. ": the paused narration never resumes by itself")
    local ordinary, profiles = 0, 0
    for _, request in ipairs(state.commands) do
        eq(request.address, saved, what .. ": only the saved pair is asked")
        if request.profile then
            check(request.at > 2, "profile requested before the explicit picker selection")
            profiles = profiles + 1
        else
            ordinary = ordinary + 1
        end
    end
    eq(ordinary, 1, what .. ": ordinary Connects")
    eq(profiles, 1, what .. ": requests for the sound profile")
    eq(state.disconnects, 0, what .. ": the link was the wake's, so it is never dropped")
end
T.finish()
