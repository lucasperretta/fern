-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: forks/audiobook.koplugin/headphonepicker.lua forks/audiobook.koplugin/main.lua
-- tier: read-along
-- rounds: checkout installed
-- Automatic Bluetooth: when it reconnects, when it stays away, and what an open Bluetooth menu shows meanwhile.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local R, manager = T.use("reconnect"), k.ui.manager
local App, saved = R.App, R.saved

-- pair: the only headphones BlueZ knows here. listed: what the plugin gets as the list of devices.
-- powers: how often the radio was turned on.
local state, bt, ui, plugin, settings, pair, listed, powers
local function setup()
    state, bt, ui, plugin, settings = R.setup()
    settings.bt_device_addr = nil
    state.devices[R.other] = nil
    pair, listed, powers = state.devices[saved], {}, 0
    bt.listAudioDevices = function() return listed end
    bt.powerOn = function() powers = powers + 1; return state.powered end
    bt.powerOff = function() return true end
    bt.disconnect = function() return true end
    bt.connect = function() error("manual connect retry used") end
    bt.pair = function() error("unexpected pairing") end
end
local function profiles()
    local count = 0
    for _, request in ipairs(state.commands) do if request.profile then count = count + 1 end end
    return count
end

-- Cold entry powers on without pairing or connecting an unknown headset.
setup()
bt:restoreSavedDevice(plugin)
R.drain(16)
eq(#state.commands, 0, "no Connect without a saved pair")

-- Saved headset plus explicit false leaves the radio alone.
setup()
settings.bt_device_addr = saved
settings.bt_auto_enable_readalong = false
bt:restoreSavedDevice(plugin)
R.drain(16)
check(powers == 0 and #state.commands == 0, "the radio stays off and nothing is sent")

-- Coalesced startup and active wake use ordinary Connect and wait for audio before resuming.
setup()
settings.bt_device_addr = saved
state.powered = false
bt.powerOn = function() state.powered = true; powers = powers + 1; return true end
bt:restoreSavedDevice(plugin)
R.wake()
R.step()
check(#state.commands == 1 and state.resumes == 0, "one Connect, and narration waits")
plugin:onResume()
k.ui.tick()
pair.connected = true
R.step()
eq(state.resumes, 0, "a link without sound is not enough")
pair.sink = true
R.drain(16)
check(state.resumes == 1 and #state.commands == 1 and powers == 1,
    "the sound resumes narration once, after one Connect and one power-on")
check(profiles() == 0 and state.uuid_probes == 0, "an ordinary Connect, with no question about profiles")

-- Unavailable headphones leave narration paused after one bounded attempt.
setup()
settings.bt_device_addr = saved
R.wake()
R.drain(16)
check(#state.commands == 1 and state.resumes == 0 and not plugin._paused_by_suspend,
    "one attempt, and narration stays paused")

-- Manually paused wake reconnects once and leaves narration paused.
setup()
settings.bt_device_addr = saved
plugin._paused_by_suspend, plugin._media_was_playing = true, false
plugin.media_sync = {resume = function() error("resumed manually paused audio") end}
plugin:onResume()
k.ui.tick()
R.drain(16)
check(#state.commands == 1 and profiles() == 0, "one ordinary Connect")

-- Automatic startup waits on an existing link without requesting a profile.
setup()
pair.connected = true
settings.bt_device_addr = saved
bt:restoreSavedDevice(plugin)
R.step()
eq(#state.commands, 0, "a pair that is linked is not connected again")
pair.sink = true
R.drain(16)
check(#state.commands == 0 and profiles() == 0, "and nothing is sent when its sound comes")

-- No saved device resumes only with a confirmed audio output.
setup()
R.wake()
R.drain(16)
check(#state.commands == 0 and state.resumes == 0, "nothing sent, nothing resumed")

-- Manual power-off preserves selection and suppresses wake and queued work.
setup()
settings.bt_device_addr = saved
bt:restoreSavedDevice(plugin)
ui.buildBluetoothMenu(plugin)[1].callback()
R.drain(16)
check(settings.bt_device_addr == saved and powers == 0, "the saved pair stays, and the radio is not turned on")
eq(T.upvalue(App.holdReadAlongBluetooth, "bluetooth_hold_origin"), "off", "Turn Bluetooth off holds as an Off")
R.wake()
R.drain(16)
check(state.resumes == 0 and powers == 0, "a wake does not turn it back on")

-- Deliberate disconnect and intervening off cancel reconnection.
setup()
settings.bt_device_addr = saved
ui.btQuickConnect(plugin, {name = "headset", address = saved, connected = true, paired = true})
eq(T.upvalue(App.holdReadAlongBluetooth, "bluetooth_hold_origin"), "disconnect", "Disconnect holds as a Disconnect")
bt:restoreSavedDevice(plugin)
R.drain(16)
check(powers == 0 and settings.bt_device_addr == saved, "no radio, and the saved pair stays")
ui.btQuickConnect(plugin, {name = "other", address = R.other, paired = false})
plugin:holdReadAlongBluetooth(true)
R.drain(16)

-- Explicit headset selection enables the radio even with automatic Bluetooth off.
setup()
state.powered = false
settings.bt_auto_enable_readalong = false
plugin:holdReadAlongBluetooth(true)
bt.powerOn = function()
    powers, state.powered = powers + 1, true
    return true
end
local selected
ui.btQuickConnect(plugin, {name = "headset", address = saved, paired = true}, nil,
    function(address) selected = address end, true)
R.step()
R.step()
check(powers == 1 and #state.commands == 1 and not selected,
    "the radio goes on and the pair is asked, and the choice waits for its sound")
pair.connected, pair.sink = true, true
R.drain(16)
check(selected == saved and settings.bt_device_addr == saved, "the sound settles the choice, and the pair is saved")

-- Closing the book cancels deferred audio resume.
setup()
settings.bt_device_addr = saved
R.wake()
R.step()
plugin._bt_closed = true
pair.connected = true
pair.sink = true
R.drain(16)
eq(state.resumes, 0, "no narration in a closed book")

-- Explicit compact-player pause cancels deferred audio resume.
setup()
settings.bt_device_addr = saved
R.wake()
R.step()
plugin:notifyAudioPaused()
pair.connected = true
pair.sink = true
R.drain(16)
eq(state.resumes, 0, "the user's pause holds")

-- Malformed preference never reaches a shell command.
setup()
settings.bt_device_addr = "corrupt address"
R.wake()
R.drain(16)
check(powers == 0 and state.resumes == 0, "the radio stays off and nothing resumes")

-- Stale menu metadata, BlueZ-only links, and stale Pulse sinks do not show connected.
setup()
settings.bt_device_addr, settings.bt_device_name = saved, "headset"
listed = {{name = "headset", address = saved, connected = true, paired = true}}
pair.connected, pair.sink = true, true
local row = ui.buildBluetoothMenu(plugin)[4]
check(row.checked_func() and row.text_func() == "[*] headset", "the row shows a connected pair")
pair.connected = false -- The cached list and Pulse still show the old connection.
row = ui.buildBluetoothMenu(plugin)[4]
check(not row.checked_func() and row.text_func() == "✓ headset", "the row shows that the pair is gone")
eq(ui.btMenuLabel(plugin), "BT: headset (not connected)", "the menu label says so too")
check(not bt:readAlongPulseSink(saved, true), "the sound output of a pair that is gone does not count")
pair.connected, pair.sink = true, false
check(not bt:readAlongPulseSink(saved, true), "BlueZ only is not an audio route")
pair.sink, pair.mono = true, true
check(not bt:readAlongPulseSink(saved, true), "mono headset is not the stereo output")
pair.mono = false
check(not bt:readAlongPulseSink("22:34:56:78:9A:BC", true), "another headset cannot satisfy an exact request")
check(bt:readAlongPulseSink(saved, true), "idle stereo sink is a valid route")

-- Open menu refreshes remote disconnects and honors the shown action.
setup()
listed = {{name = "headset", address = saved, connected = true, paired = true}}
pair.connected, pair.sink = true, true
local items = ui.buildBluetoothMenu(plugin)
local repaints = 0
local open_menu = {{item_table = items, updateItems = function()
    repaints = repaints + 1
    check(not items[4].checked_func() and items[4].text_func() == "✓ headset", "the open menu draws the change")
end}}
manager:show(open_menu)
R.step()
eq(repaints, 0, "nothing changed, nothing drawn")
pair.connected = false
R.step()
eq(repaints, 1, "one drawing for the change")
manager:close(open_menu)
R.step()
eq(R.waiting(), 0, "closed menu left a route poll running")

setup()
listed = {{name = "headset", address = saved, connected = true, paired = true}}
pair.connected, pair.sink = true, true
local shown_connected = ui.buildBluetoothMenu(plugin)[4]
check(shown_connected.checked_func(), "the row shows a connected pair")
pair.connected = false
local disconnects = 0
bt.disconnect = function() disconnects = disconnects + 1; return true end
shown_connected.callback()
R.drain(16)
check(disconnects == 1 and #state.commands == 0, "a tap on the shown Disconnect action tried to reconnect")

-- Scan enables Bluetooth and cancels discovery across suspend.
setup()
state.powered = false
local starts, stops = 0, 0
bt.powerOn = function() state.powered, powers = true, powers + 1; return true end
ui._bluetoothctl = false -- Scan then asks BlueZ itself; kobo-bluetooth-pairing.lua scans with the tool
bt.startDiscovery = function() starts = starts + 1; return true end
bt.stopDiscovery = function() stops = stops + 1; return true end
ui.btScanAndShow(plugin, function() error("stale scan reopened picker") end)
eq(powers, 0, "Scan does not turn the radio on before its window is up")
R.step()
eq(powers, 1, "then it does")
plugin:onSuspend()
R.drain(16)
check(starts == 1 and stops == 1, "sleep ends the discovery that ran")
setup()
bt.startDiscovery = function() error("scan started after suspend") end
ui.btScanAndShow(plugin)
plugin:onSuspend()
R.drain(16)

-- Back refreshes immediately, polling shares one visible route snapshot, and held Disconnect keeps its action.
setup()
listed = {{name = "headset", address = saved, connected = true, paired = true}}
for i = 1, 4 do
    listed[#listed + 1] = {
        name = "other " .. i, address = string.format("22:34:56:78:9A:%02X", i), paired = true,
    }
end
pair.connected, pair.sink = true, true
local rows = ui.buildBluetoothMenu(plugin)
local paints = 0
local touchmenu = {item_table = rows, item_table_stack = {}, page = 1, perpage = 10,
    updateItems = function()
        paints = paints + 1
        for i = 4, #rows do
            rows[i].text_func()
            rows[i].checked_func()
        end
    end}
local open_menu = {touchmenu}
manager:show(open_menu)
eq(state.probes, 1, "initial render did not share a route snapshot")
R.step()
check(state.probes == 2 and paints == 0, "one more question for the sound output, and nothing to draw")
table.insert(touchmenu.item_table_stack, rows)
touchmenu.item_table = ui.buildBTDisconnectMenu(plugin)
pair.connected = false
R.step()
check(state.probes == 2 and paints == 0, "probed a menu behind its submenu")
-- Mirror the pinned TouchMenu's Back order, including its refresh hook.
touchmenu.item_table = table.remove(touchmenu.item_table_stack)
if touchmenu.item_table.needs_refresh then touchmenu.item_table = touchmenu.item_table.refresh_func() end
touchmenu:updateItems()
check(rows[4].text_func() == "✓ headset" and state.probes == 3, "Back shows the change at once, after one question")
pair.connected = true
R.step()
check(rows[4].text_func() == "[*] headset" and state.probes == 4 and paints == 2,
    "the next look shows it back, after one question")
touchmenu.page, touchmenu.perpage = 1, 3
R.step()
eq(state.probes, 4, "probed a page with no device rows")
touchmenu.page, touchmenu.perpage = 1, 10
rows[4].hold_callback(touchmenu)
local button = plugin._bt_dialog.buttons[1][1]
eq(button.text, "Disconnect", "the held row offers Disconnect")
pair.connected = false
R.step()
eq(state.probes, 4, "probed a menu behind a dialog")
manager:close(plugin._bt_dialog)
R.step()
check(rows[4].text_func() == "✓ headset" and state.probes == 5 and paints == 3,
    "once the dialog is gone the change shows")
local disconnected_address
bt.disconnect = function(_, address) disconnected_address = address; return true end
button.callback()
check(disconnected_address == saved and #state.commands == 0, "Disconnect goes to the held pair, with no Connect")
manager:close(open_menu)
R.drain(16)
eq(state.probes, 5, "closing the menu ends the questions")

-- Held dialog keeps the original device address.
setup()
local dev = {name = "held headset", address = saved, connected = true, paired = true}
ui.btDeviceHoldMenu(plugin, dev)
local held_button = plugin._bt_dialog.buttons[1][1]
dev.address, dev.connected = "22:34:56:78:9A:BC", false
bt.disconnect = function(_, address) eq(address, saved, "the held pair is disconnected"); disconnected_address = address; return true end
disconnected_address = nil
held_button.callback()
check(disconnected_address == saved and #state.commands == 0, "Disconnect goes to the pair that was held")

-- BlueZ busy keeps the tapped sentence queued until the selected route appears.
setup()
pair.connect_reply, pair.profile_reply = R.busy, R.busy
listed = {{name = "headset", address = saved, connected = false, paired = true}}
local played
plugin:_startReaderAudiobook(function() played = (played or 0) + 1 end, true)
R.advance(R.clock())
local window = R.top()
eq(window.item_table[1].device.address, saved, "the saved pair is the first row")
window:onMenuSelect(window.item_table[1])
eq(#state.commands, 0, "nothing is sent before the connection starts")
R.advance(R.clock() + 1)
check(profiles() == 1 and #state.commands == 1 and not played and plugin._audiobook_pending_start,
    "busy leaves the sentence waiting, after one request for the sound profile")
pair.connected, pair.sink = true, true
R.drain(16)
check(played == 1 and #state.commands == 1 and not plugin._audiobook_pending_start,
    "the sound starts the sentence once")
T.finish()
