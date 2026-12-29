-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/btmediacontrol.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/pausedsleep.lua
-- tier: read-along
-- rounds: checkout installed
-- Sleep and wake with Bluetooth headphones.
--   * The radio goes off for sleep whenever its adapter is there, whatever the read-along settings: the kernel's
--     suspend hook would switch Bluetooth off behind BlueZ. Not while charging: then the kernel does not sleep.
--   * The wake turns it back on: with a reconnect when automatic Bluetooth is on, else without a Connect, after a
--     Disconnect too, but never after Bluetooth was turned off by hand.
--   * A power-off that failed is tried again at the wake, before any Bluetooth traffic.
--   * A wake without the headphones ends read-along with the place saved, unless they return, the reader taps Play
--     or the Kobo sleeps again.
--   * Paused under the listening lock screen, the Kobo sleeps after 5 minutes without headphones and after 15 with
--     them, or when nothing can say whether they are connected.
--   * The plugin notes the last sleep that turned the radio off, and the headphones its wake reconnected, for
--     the status bar's Bluetooth mark.
-- What the plugin decides is checked here; what the radio does needs the Kobo.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local W = T.use("sleep")
local advance, logged, Media = W.advance, W.logged, W.Media
local state, plugin, playback, settings, bt
local function setup(options) state, plugin, playback, settings, bt = W.setup(options) end

-- The headphones' button node is the plugin's while a session runs.
setup()
check(Media._evdev_opened_by_us and state.opens == 1, "button node opened by the plugin")
Media.start(plugin)
check(Media._evdev_opened_by_us and state.opens == 1, "a second start keeps the node ours")

-- The repro: playing at sleep, the same headset on wake.
setup()
plugin:onSuspend()
eq(playback.state, "paused", "sleep pauses narration")
check(state.power_offs == 1 and not state.powered, "radio goes off for sleep")
check(state.closes == 1 and not Media._evdev_active, "button node closed before the radio goes off")
W.sleep()
plugin:onResume()
advance(1)
eq(state.resumes, 0, "no resume before a fresh route")
advance(20)
check(state.power_ons == 1 and #state.commands == 1 and not state.commands[1].profile,
    "one power-on and one ordinary Connect")
check(state.resumes == 1 and state.stale_resumes == 0, "resumed once, into the fresh route")
check(logged("wake Bluetooth route ok"), "wake result logged")
check(state.stops == 0 and plugin._wake_readalong == nil, "read-along goes on, and nothing of the wake is left")
local slept = plugin:lastBluetoothSleep()
check(slept and slept.restored == plugin:getSetting("bt_device_addr"), "the sleep and the reconnected headphones are noted")
check(Media._evdev_active and Media._evdev_opened_by_us and state.opens == 2,
    "the new button node is opened by the plugin")

-- Paused at sleep: no resume, the route comes back, read-along stays.
setup({ paused = true })
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(20)
check(state.power_offs == 1 and #state.commands == 1 and state.dev.sink,
    "the radio cycled, one Connect, and the sound is back")
check(state.resumes == 0 and state.stops == 0 and playback.state == "paused",
    "still paused, nothing resumed or ended")
check(Media._evdev_active and state.opens == 2, "buttons work after wake while paused")

-- The saved AirPods play on another device at wake (airpodsstate.lua says
-- "busy"): no Connect, the radio stays on, and read-along ends with the usual
-- notice, as when the headphones can't be reached (the maintainer's choice).
-- Play, explicit, takes them later (tests/kobo-airpods-in-use.lua).
for _, was_paused in ipairs({ false, true }) do
    setup({ paused = was_paused })
    local gates = 0
    T.upvalue(bt.cancelReadAlongBluetooth, "airpods_state", {
        gate = function(request)
            gates = gates + 1
            request.airpods = "busy"
            return "busy"
        end,
        cancel = function() end, skip = function() end,
    })
    plugin:onSuspend()
    W.sleep()
    plugin:onResume()
    advance(30)
    check(gates == 1 and #state.commands == 0, "no Connect while the headphones are in use elsewhere")
    check(state.powered and state.power_ons == 1, "the radio is back on")
    check(state.resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
    check(W.window() ~= nil, "the usual notice")
    check(plugin._wake_readalong == nil and plugin._bt_wake_request == nil and bt._restore_request == nil,
        "no request is left")
    eq(plugin._media_was_playing, nil, "no resume owed later")
    check(logged("left alone: headphones in use elsewhere"), "the log says why")
end

-- Charging: MTK skips the kernel sleep, the radio and link stay.
setup({ charging = true })
local noted = plugin:lastBluetoothSleep()
plugin:onSuspend()
check(state.power_offs == 0 and state.powered and state.closes == 0, "on the charger the radio and the buttons stay")
advance(300)
plugin:onResume()
advance(20)
check(state.power_ons == 0 and #state.commands == 0 and state.resumes == 1 and state.stops == 0,
    "the wake finds the route as it was: one resume, no traffic")
check(plugin:lastBluetoothSleep() == noted, "no new note: the link was never dropped")

-- Asleep on the charger, then unplugged. Stock goes back to sleep without
-- a new Suspend event, so the unplug turns the radio off before the kernel
-- sleep that follows.
setup({ charging = true })
state.charging = false
check(not plugin:onNotCharging() and state.power_offs == 0, "an unplug while awake changes nothing")
state.charging = true
plugin:onSuspend()
check(state.power_offs == 0 and state.powered, "the radio stays on the charger")
advance(60)
state.charging = false
check(not plugin:onNotCharging(), "the event is not consumed")
check(state.power_offs == 1 and not state.powered, "radio off after the unplug")
check(state.closes == 1 and not Media._evdev_active, "button node closed before the radio goes off")
plugin:onNotCharging()
eq(state.power_offs, 1, "a second unplug event changes nothing")
W.sleep()
plugin:onResume()
advance(20)
check(state.power_ons == 1 and #state.commands == 1 and not state.commands[1].profile,
    "one power-on and one ordinary Connect")
check(state.resumes == 1 and state.stale_resumes == 0 and state.stops == 0, "resumed into the fresh route")
check(Media._evdev_active and state.opens == 2, "buttons work after the wake")

-- The charging event can be missed. The kernel sleep check also handles the
-- retry and defers it if the driver still has an adapter.
setup({ charging = true, hci0 = true, off_fails = true })
plugin:onSuspend()
eq(state.power_offs, 0, "the radio stays on the charger")
state.charging = false
local radio = {}
plugin:onFernPrepareBluetoothSleep(radio)
check(radio.blocked and state.power_offs == 1 and state.hci0,
    "the kernel sleep is held back while the adapter is there")
state.off_fails = false
radio = {}
plugin:onFernPrepareBluetoothSleep(radio)
check(radio.handled, "the Kobo still checks the adapter after the plugin answers")
check(not radio.blocked and state.power_offs == 2 and not state.hci0, "off on the second try, and sleep may go on")
plugin:onFernPrepareBluetoothSleep({})
eq(state.power_offs, 2, "off already: not again")
W.sleep()
plugin:onResume()
advance(20)
check(state.power_ons == 1 and state.resumes == 1 and state.stale_resumes == 0,
    "one power-on, one resume into the fresh route")

-- Automatic reconnect off: the radio still goes off for sleep, and the
-- wake turns it back on without connecting the headset. The link is gone, so
-- the one route check ends read-along instead of resuming into a dead link.
setup({ auto = false })
noted = plugin:lastBluetoothSleep()
plugin:onSuspend()
check(state.power_offs == 1 and not state.powered, "radio off for sleep with automatic reconnect off")
W.sleep()
plugin:onResume()
eq(state.power_ons, 0, "the power-on waits for the wake screen to draw")
advance(20)
check(state.power_ons == 1 and state.powered, "radio back on after the wake")
eq(#state.commands, 0, "no Connect: automatic reconnect stays off")
check(state.resumes == 0 and state.stale_resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
check(logged("Bluetooth back on after sleep: ok"), "the power-on is logged")
check(plugin:lastBluetoothSleep() ~= noted and plugin:lastBluetoothSleep().restored == nil,
    "a new note, without reconnected headphones")

-- Bluetooth turned off by hand: no change at sleep or wake.
setup({ manual_off = true, paused = true })
state.powered = false
plugin:onSuspend()
advance(300)
plugin:onResume()
advance(20)
check(state.power_offs == 0 and state.power_ons == 0 and #state.commands == 0, "no radio change and no Connect")
check(state.stops == 0 and state.resumes == 0, "the session is untouched")

-- A sleep right after the wake withdraws the pending power-on.
setup({ auto = false, paused = true })
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(0.2)
plugin:onSuspend()
advance(20)
check(state.power_ons == 0 and not state.powered, "no power-on behind the new sleep")
plugin:onResume()
advance(20)
check(state.power_ons == 1 and state.powered, "the next wake turns the radio back on")
eq(#state.commands, 0, "no Connect")

-- The same without PulseAudio: the next wake writes the 1.
setup({ native = false, hci0 = true, auto = false, paused = true })
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(0.2)
plugin:onSuspend()
advance(20)
check(#state.writes == 1 and not state.hci0, "no power-on behind the new sleep")
plugin:onResume()
advance(20)
check(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the next wake writes the 1")

-- Bluetooth turned off by hand in that window still wins: the carried
-- power-on meets the hold at the next wake.
setup({ auto = false, paused = true })
plugin:onSuspend()
check(not plugin:bluetoothTurnedOffByUser(), "sleep is not an explicit Off")
W.sleep()
plugin:onResume()
plugin:holdReadAlongBluetooth(true, "off")
check(plugin:bluetoothTurnedOffByUser(), "Home recognizes an explicit Off")
advance(0.2)
plugin:onSuspend()
advance(20)
plugin:onResume()
advance(20)
check(state.power_ons == 0 and not state.powered, "turned off by hand: stays off")

-- The next Home tap must see the reader's Off, not a pending wake.
setup({paused=true})
plugin:onSuspend()
W.sleep()
plugin:onResume()
check(plugin._wake_route and bt._restore_request, "wake is waiting for a route")
plugin:holdReadAlongBluetooth(true, "off")
advance(20)
check(plugin:bluetoothTurnedOffByUser() and not plugin._wake_route and not bt._restore_request,
    "Off clears the wake token used by Home")
eq(#state.commands, 0, "no late Connect after Off")

-- The saved headset disconnected in Fern: the radio stays up with the
-- reconnect held. Off for sleep, and back on at wake, still with no Connect.
setup({ hold = "disconnect", paused = true })
check(not plugin:bluetoothTurnedOffByUser(), "Disconnect keeps the normal Home action")
plugin:onSuspend()
check(state.power_offs == 1 and not state.powered, "radio off for sleep")
W.sleep()
plugin:onResume()
advance(20)
check(state.power_ons == 1 and state.powered, "a Disconnect doesn't leave Bluetooth off after the wake")
check(#state.commands == 0 and not plugin:allowReadAlongBluetooth(), "no Connect: the hold stays")
check(state.stops == 0 and state.resumes == 0, "the session is untouched")

-- Off by hand failed and the adapter is up: off for sleep, and it stays off.
setup({ manual_off = true, paused = true })
plugin:onSuspend()
check(state.power_offs == 1 and not state.powered, "radio off for sleep")
W.sleep()
plugin:onResume()
advance(20)
check(state.power_ons == 0 and #state.commands == 0, "the user's off is kept after the wake")

-- hci0 is registered but bluetoothd doesn't answer: still off for sleep.
setup({ hci0 = true })
state.powered = false
plugin:onSuspend()
check(state.power_offs == 1 and state.hci0 == nil, "hci0 decides, not BlueZ")

-- PulseAudio is gone, so btmanager would stop bluetoothd: the plugin
-- writes 0 to the driver itself, after the button node, and 1 after the wake.
setup({ native = false, hci0 = true, auto = false, paused = true })
plugin:onSuspend()
eq(state.power_offs, 0, "btmanager's powerOff is not used")
check(#state.writes == 1 and state.writes[1] == "0" and state.hci0 == nil, "one driver write, hci0 gone")
eq(state.closes, 1, "button node closed first")
check(logged("Bluetooth off for sleep: ok %(no PulseAudio%)"), "the driver write is logged")
W.sleep()
plugin:onResume()
eq(#state.writes, 1, "the power-on waits for the wake screen")
advance(20)
check(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the driver write turns it back on")
check(state.power_ons == 0 and #state.commands == 0, "no other power-on, no Connect")

-- The same with automatic reconnect on: the wake reconnect finds no
-- route without PulseAudio, so the driver write still turns the radio on.
setup({ native = false, hci0 = true })
plugin:onSuspend()
check(#state.writes == 1 and state.writes[1] == "0" and state.hci0 == nil, "one driver write, hci0 gone")
W.sleep()
plugin:onResume()
advance(30)
check(#state.writes == 2 and state.writes[2] == "1" and state.hci0, "the driver write turns it back on")
check(state.power_ons == 0 and #state.commands == 0, "no Connect")
check(state.resumes == 0 and state.stops == 1, "read-along off, nothing resumed")
check(W.window() and W.window().text:find("Read%-along is off"), "the read-along end message")

-- Without PulseAudio and hci0 lingers: bounded, and retried at wake.
setup({ native = false, hci0 = true, hci0_lingers = true, paused = true })
plugin:onSuspend()
check(#state.writes == 1 and state.usleeps == 3 and state.hci0, "three 0.5 s waits, then it gives up")
check(logged("Bluetooth off for sleep: failed %(no PulseAudio%)"), "the failure is logged")
W.sleep()
plugin:onResume()
advance(20)
check(#state.writes == 2 and state.writes[2] == "0", "retried once at wake, never powered on")
check(#state.commands == 0 and state.resumes == 0, "no traffic and no resume")

-- The power-off fails at sleep and again at wake: logged, no power-on.
setup({ auto = false, off_fails = true, paused = true })
plugin:onSuspend()
check(state.power_offs == 1 and state.powered, "one attempt")
check(logged("Bluetooth off for sleep: failed"), "the failure is logged")
advance(300)
plugin:onResume()
advance(20)
eq(state.power_offs, 2, "retried once at wake")
eq(state.power_ons, 0, "no power-on for a radio that never went off")
eq(state.stops, 0, "the session is left as it was")

-- The power-off fails at sleep: the kernel hook may have switched the
-- function off behind hci0. The wake turns the radio off again before any
-- Bluetooth traffic, then reconnects as after a clean sleep.
setup({ off_fails = true })
plugin:onSuspend()
check(state.power_offs == 1 and state.powered and logged("Bluetooth off for sleep: failed"),
    "one attempt, still on, logged")
W.sleep()
state.off_fails = false
plugin:onResume()
check(state.power_offs == 2 and not state.powered and #state.commands == 0, "off again before any traffic")
advance(20)
check(state.power_ons == 1 and #state.commands == 1, "then one power-on and one Connect")
check(state.resumes == 1 and state.stale_resumes == 0, "resumed into the fresh route")
check(logged("on the second try: ok"), "the second try is logged")

-- The same, with another window open by the wake: it knows of the failed power-off.
setup({ off_fails = true })
plugin:onSuspend()
W.sleep()
state.off_fails, plugin._bt_closed = false, true
local other = setmetatable({ _init_ok = true, bt_manager = bt, ui = {}, getSetting = plugin.getSetting }, { __index = W.App })
other:_takeUpBluetoothSleep()
other:onResume()
check(state.power_offs == 2 and not state.powered and #state.commands == 0, "off again before any traffic, in the new window")
advance(20)
check(state.power_ons == 1 and #state.commands == 1, "then its own power-on and Connect")

-- It fails at wake too: no reconnect and no resume into the dead link.
setup({ off_fails = true })
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(20)
check(state.power_offs == 2 and state.power_ons == 0, "one retry, no power-on")
check(#state.commands == 0 and state.resumes == 0, "no Connect and no resume")
check(logged("no reconnect and no resume"), "the log says what is left out")

-- Quick wake before the kernel step: one power-on, one Connect, one resume.
setup()
plugin:onSuspend()
advance(2)
plugin:onResume()
advance(20)
check(state.power_offs == 1 and state.power_ons == 1 and #state.commands == 1,
    "one power-off, one power-on, one Connect")
check(state.resumes == 1 and state.stale_resumes == 0 and state.stops == 0, "one resume, into the fresh route")

-- Wake without the headphones: read-along ends, the position is saved.
setup()
plugin:onSuspend()
state.dev.available = false
W.sleep()
plugin:onResume()
advance(10)
eq(state.stops, 0, "nothing ends before the wake reconnect gives up")
advance(15)
check(state.resumes == 0 and state.stops == 1 and state.saved_positions == 1, "read-along off, position saved")
check(W.window() and W.window().timeout and W.window().text:find("Read%-along is off"), "short notice")
check(logged("wake Bluetooth route failed"), "the failed route is logged")
check(plugin._bt_wake_request == nil and plugin._wake_readalong == nil, "no request is left")

-- The headset comes back within the wake window: read-along stays.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
W.sleep()
plugin:onResume()
advance(5)
-- The headset links again by itself.
state.dev.connected = true
advance(3)
state.dev.sink = true
advance(20)
check(state.stops == 0 and state.dev.sink and playback.state == "paused", "read-along stays, paused")

-- A Play during the wake window is the reader's own choice.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
W.sleep()
plugin:onResume()
advance(3)
plugin:_startReaderAudiobook(function() end, true)
advance(25)
eq(state.pickers, 1, "the Play opens Choose a device")
eq(state.stops, 0, "a Play keeps the session")

-- A newer sleep during the wake window drops the old decision.
setup({ paused = true })
plugin:onSuspend()
state.dev.available = false
W.sleep()
plugin:onResume()
advance(3)
plugin:onSuspend()
advance(30)
check(state.stops == 0 and plugin._wake_readalong == nil, "the old decision is dropped")

-- Automatic reconnect off: one route check on wake.
setup({ auto = false })
plugin:onSuspend()
state.dev.connected, state.dev.sink = false, false
advance(300)
plugin:onResume()
advance(5)
check(state.stops == 1 and state.resumes == 0 and #state.commands == 0,
    "read-along off: no route, nothing resumed, no Connect")
-- On the charger the radio and the link stay, so the route passes.
setup({ auto = false, paused = true, charging = true })
plugin:onSuspend()
advance(300)
plugin:onResume()
advance(5)
check(state.power_offs == 0 and state.stops == 0 and state.resumes == 0,
    "on the charger the route passes: read-along stays")

-- No saved headset and no session: the radio goes off for sleep and the
-- wake turns it back on, without waiting for a route or logging a failure.
setup()
settings.bt_device_addr = nil
plugin.media_sync.stop()
state.stops = 0
plugin:onSuspend()
check(state.power_offs == 1 and not state.powered, "radio off for sleep without a saved headset")
advance(300)
plugin:onResume()
advance(0.2)
local polled = #k.ui.manager._task_queue > 0 or bt._restore_request ~= nil
advance(20)
check(not polled, "no route polling after the wake")
check(state.power_ons == 1 and state.powered, "radio back on after the wake")
check(#state.commands == 0 and state.stops == 0, "no Connect, nothing ended")
check(not logged("wake Bluetooth route failed"), "no failure logged")
check(logged("no saved headset"), "the skipped check is logged")

-- Sleep timer: "put device to sleep" takes the full sleep path.
setup()
settings.sleep_timer_suspend_device = true
plugin._sleep_timer_end = os.time() - 1
plugin._cancelSleepTimer = function(self) self._sleep_timer_end = nil end
for _, step in ipairs({ "_beforeSuspend", "_afterResume" }) do k.device[step] = function() end end -- the timer follows them
plugin:_scheduleSleepTimerCheck()
advance(6)
check(state.ui_suspends == 1 and state.device_suspends == 0, "UIManager:suspend, not Device:suspend")

-- A rotation keeps narration playing; just before sleep, sleep still
-- pauses it, nothing restarts it during sleep, and the wake resumes it.
setup()
plugin.media_sync.playback_bar = { visible = true, onSetDimensions = function() end }
local resyncs = 0
plugin.media_sync.resyncAfterRelayout = function() resyncs = resyncs + 1 end
plugin:onSetRotationMode()
check(playback.state == "playing" and not plugin._rotation_resume, "a rotation does not pause narration")
advance(1)
check(resyncs == 1 and playback.state == "playing", "the highlight follows the new layout")
plugin:onSetRotationMode()
advance(0.2)
plugin:onSuspend()
advance(1)
check(resyncs == 1 and not plugin._rotation_resync, "sleep drops the pending resync")
check(state.resumes == 0 and playback.state == "paused", "no resume behind the sleep screen")
W.sleep()
plugin:onResume()
advance(20)
check(state.resumes == 1 and state.stale_resumes == 0, "the wake resumes audio that was playing")

-- A second sleep inside the wake reconnect window (a jiggling cover, a
-- double press) keeps the resume the first wake still owed: the next wake
-- resumes, as after one sleep. Before the headset links, and after it links
-- but before its sink.
for _, at in ipairs({ 1.5, 2.5 }) do
    setup()
    plugin:onSuspend()
    W.sleep()
    plugin:onResume()
    advance(at)
    check(state.resumes == 0 and plugin._bt_wake_request, "the resume is still pending")
    plugin:onSuspend()
    check(not state.powered, "radio off for the second sleep")
    W.sleep()
    check(state.resumes == 0 and not state.powered, "nothing resumes or powers on while asleep")
    plugin:onResume()
    advance(20)
    check(state.power_ons == 2 and #state.commands == 2, "one reconnect per wake")
    check(playback.state == "playing" and state.resumes == 1 and state.stale_resumes == 0,
        ("resumed once after the second wake (resumes=%d, state=%s)"):format(state.resumes, playback.state))
end
-- Paused at the first sleep: still nothing to resume after the second.
setup({ paused = true })
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(1.5)
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(20)
check(playback.state == "paused" and state.resumes == 0, "paused stays paused")
-- A pause by the reader in the window withdraws the owed resume.
setup()
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(1.5)
plugin:notifyAudioPaused()
plugin:onSuspend()
W.sleep()
plugin:onResume()
advance(20)
check(playback.state == "paused" and state.resumes == 0, "the reader's pause is kept")

-- The listening lock screen keeps the Kobo awake; paused narration lets it sleep after a while. The 5 minutes are only
-- for headphones known to be away: a Bluetooth query that fails, or a plugin without one, leaves the 15.
local Paused = dofile(T.plugin() .. "/pausedsleep.lua")
for _, case in ipairs({
    { "headphones connected", function() return true end, 15 },
    { "no headphones", function() return false end, 5 },
    { "the query fails", function() error("no answer") end, 15 },
    { "no query", nil, 15 },
    { "no Bluetooth", false, 15 },
}) do
    local name, query, minutes = unpack(case, 1, 3)
    setup({ paused = true })
    bt.readAlongPulseSink = false -- exercise the generic query here
    bt.anyAudioDeviceConnected = query or nil
    if query == false then plugin.bt_manager = nil end
    Paused.start(plugin)
    advance(minutes * 60 - 1)
    eq(state.ui_suspends, 0, name .. ": awake until " .. minutes .. " minutes")
    advance(2)
    eq(state.ui_suspends, 1, name .. ": asleep after " .. minutes .. " minutes")
    Paused.stop()
end

-- The pinned manager can report why the output list was empty.
for _, case in ipairs({{"unavailable",900},{"failed",900},{"empty",300},{"recovers",900}}) do
    setup({ paused = true })
    -- The checkout manager lacks the installed diagnostic argument.
    -- Model that argument only there. The installed round runs the real query.
    if debug.getinfo(bt.readAlongPulseSink, "u").nparams == 3 then
        function bt:readAlongPulseSink(_, _, capture)
            capture.short_query = case[1] == "empty" and "ok" or "error"
            if case[1] == "recovers" and state.recovered then capture.short_query = "ok"; return "output" end
            state.recovered = true
        end
    end
    local open = io.popen
    function io.popen(cmd)
        if not cmd:find("short sinks",1,true) then return open(cmd) end
        if case[1] == "unavailable" then return nil end
        if case[1] == "recovers" and state.recovered then return open(cmd) end
        state.recovered = true
        local row = case[1] == "empty" and "__EXIT:0" or "__EXIT:1"
        return {close=function() end, lines=function() return function()
            local line = row
            row = nil
            return line
        end end}
    end
    Paused.start(plugin)
    advance(case[2]-1)
    eq(state.ui_suspends,0,case[1] .. ": no early sleep")
    advance(1)
    eq(state.ui_suspends,1,case[1] .. ": sleep on time")
    Paused.stop()
    io.popen = open
end
for _, off in ipairs({false,true}) do
    setup({paused=true,auto=false,manual_off=off})
    k.device.fern_dialog_bluetooth, state.powered = true,false
    plugin:_takeUpBluetoothSleep()
    advance(2)
    eq(state.power_ons, off and 0 or 1, "the new window takes up dialog sleep unless Off was chosen")
    check(not k.device.fern_dialog_bluetooth, "one window owns the restore")
    k.device.fern_dialog_bluetooth=nil
end
-- A listed stereo output alone is no proof of a live or dead link.
for _, case in ipairs({{"no answer",900},{"disconnected",300},{"connected",900}}) do
    setup({ paused = true })
    local open = io.popen
    function io.popen(cmd)
        if cmd:find("short sinks",1,true) then
            local list = open(cmd)
            local nextLine, last = list:lines(), "__EXIT:0"
            function list:lines() return function()
                local line = nextLine()
                if line then return line end
                line, last = last, nil
                return line
            end end
            return list
        end
        if cmd:find('"Connected"',1,true) then
            local text = case[1] == "no answer" and "Error\n__EXIT:1\n"
                or "variant boolean " .. tostring(case[1]=="connected") .. "\n__EXIT:0\n"
            return {read=function() return text end,close=function() end}
        end
        return open(cmd)
    end
    Paused.start(plugin)
    advance(case[2]-1)
    eq(state.ui_suspends,0,case[1] .. ": wait for the correct pause limit")
    advance(1)
    eq(state.ui_suspends,1,case[1] .. ": sleep on time")
    Paused.stop()
    io.popen = open
end
T.finish()
