-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/headphonepicker.lua
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/headphonedialog.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua
-- covers: forks/audiobook.koplugin/main.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, UI = T.check, T.eq, k.ui.manager
local fork = T.plugin()
T.module("audiobook_gettext", require("gettext"))
widgets.plain("ui/widget/infomessage")
local names = dofile(fork .. "/btnames.lua")
local A, B = "AA:00:00:00:00:01", "AA:00:00:00:00:02"
local settings = G_reader_settings
function settings:flush() return self, true end
eq(names.set(A, "Studio", "Speakers"), "Studio")
function settings:flush() return self, false end
eq(names.set(A, "Guest", "Speakers"), nil)
eq(names.nickname(A), "Studio")
function settings:flush() error("out of space") end
eq(names.reset(A, "Speakers"), nil)
eq(names.nickname(A), "Studio")
local Picker = dofile(fork .. "/headphonepicker.lua")
local valid, answer, reason = true
local picker = Picker.new{ queued = true, valid = function() return valid end,
    connect = function(_, reply) answer = reply end, on_close = function(r) reason = r end }
picker:open()
picker:select{ address = A }
valid = false
answer(true)
eq(reason, "stale")
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local Field = T.module("ui/widget/inputtext", widgets.class{})
function Field:getSize() return require("ui/geometry"):new{ w = self.width, h = self.height } end
function Field:getText() return self.text end
function Field:setText(t) self.text = t end
function Field:onCloseWidget() end
function Field:getKeyboardDimen()
    if k.screen:getWidth() == 1680 then return require("ui/geometry"):new{ x = 0, y = 589, w = 1680, h = 675 } end
    return require("ui/geometry"):new{ x = 0, y = 1180, w = 1264, h = 500 }
end
function Field:isKeyboardVisible() return self.visible end
function Field:onShowKeyboard() self.visible = true end
function Field:onCloseKeyboard() self.visible = false end
local btui = dofile(fork.."/btui.lua")
local M = T.patch("FernBluetoothPopup")
local function noop() end
local function textIn(c, text)
    for _, item in ipairs(c.items) do
        if item.widget and item.widget.text == text then return item.widget end
    end
end
local function top() local stack = k.ui.windows(); return stack[#stack] end
local saved, removals, denied = A, 0, false
local list = { { address = B, name = "Studio", paired = true },
    { address = A, name = "Speakers", paired = true, connected = true, ready = true } }
local bt = { listAudioDevices = function() return list end, clearAudioDeviceCache = noop,
    supportsAutoReadAlongBluetooth = function() return true end,
    isPowered = function() return true end, readAlongPulseRoutes = function() return {} end,
    remove = function(_, addr) eq(addr, A); removals = removals+1; return not denied end }
local plugin = { bt_manager = bt, getSetting = function() return saved end,
    setSetting = function(_, key, value) if key == "bt_device_addr" then saved = value end end,
    holdReadAlongBluetooth = function() return 1 end, allowReadAlongBluetooth = function() return true end,
    deviceListClosed = noop }
local connects, target, disconnected = 0
local api = { state = function() return { bt = bt, devices = list, powered = true } end,
    request = noop, power = noop, settings = noop, scan = noop, connect = function(_, d, disconnect)
        connects, target, disconnected = connects+1, d.address, disconnect
    end }
local win = M.new({ plugin = plugin, bt_ui = btui, context = {} }, api)
UI:show(win)
eq(win.list.controls[1].id, A)
win.list:activate(B, true)
eq(connects, 0)
win.list:activate(B)
eq(target, B); check(not disconnected)
win.list:activate(A.."-primary")
eq(target, A); check(disconnected)
win:chooseDevice()
eq(#top().list.controls, 3)
local function ink(c, label)
    local t = textIn(c, label)
    check(t and t.face.orig_font == "cfont" and tostring(t.fgcolor) == tostring(c:color("ink")), label.." in regular ink")
end
ink(top().list, "Cancel")
top().list:activate(A)
ink(top().list, "Rename…")
top().list:activate("forget")
local ask = top()
check(textIn(ask, "Forget Studio?") and ask:control("close") and ask.dimen.w == 1120, "Device list question")
ask:onBack()
ask:activate("primary")
eq(removals, 0)
win.list:activate(A.."-actions")
top().list:activate("rename")
local editor = top()
local field = editor[1]
check(editor:control("close") and editor.dimen.w == 1120 and textIn(editor, "Rename device"), "Device list editor")
field:setText("My headphones")
editor:activate("primary")
eq(top(), editor)
check(textIn(editor, "Couldn’t save this name.") and textIn(editor, "Check the name and try again."), "two-part error")
eq(field:getText(), "My headphones")
eq(names.nickname(A), "Studio")
do
    local width, height = k.screen.getWidth, k.screen.getHeight
    k.screen.getWidth, k.screen.getHeight = height, width
    editor:onSetDimensions()
    local cancel, save, reset = editor:control("cancel"), editor:control("primary"), editor:control("reset")
    check(cancel.x >= editor.dimen.w/2 and save.x > cancel.x+cancel.w and save.y == cancel.y, "buttons below field")
    check(editor.dimen.y+editor.dimen.h <= editor[1]:getKeyboardDimen().y, "Save above keyboard")
    editor:onGesture{ ges = "tap", pos = require("ui/geometry"):new{ x = 2, y = 1, w = 1, h = 1 } }
    check(editor.keyboardHidden and not editor[1]:isKeyboardVisible(), "keyboard hidden after rotation")
    editor[1]:onShowKeyboard()
    check(not editor.keyboardHidden and editor.dimen.y+editor.dimen.h <= editor[1]:getKeyboardDimen().y,
        "Save remains above reopened keyboard")
    local border
    for _, item in ipairs(editor.items) do
        if item.line and item.radius == 18 and item.w > editor[1].width and item.w < editor.dimen.w/2 then border = item end
    end
    check(editor[1].bordersize == 0 and border, "rounded field with no stock border")
    local label = assert(textIn(editor, "Reset to original name"))
    for _, item in ipairs(editor.items) do
        if item.widget == label then eq(item.x, reset.x, "Reset stays on its own target") end
    end
    k.screen.getWidth, k.screen.getHeight = width, height
    editor:onSetDimensions()
    field = editor[1]
    eq(field:getText(), "My headphones")
end
function settings:flush() return self, true end
editor:activate("primary")
eq(names.nickname(A), "My headphones")
field:setText("stale"); field.enter_callback()
eq(names.nickname(A), "My headphones")
win.list:activate(A.."-actions")
top().list:activate("forget")
denied = true
top():activate("primary")
eq(removals, 1); eq(saved, A)
k.ui.tick()
check(top() == win and win:control("power") and win:control("settings") and win:control("scan")
    and win.model.hint == "Couldn’t forget it. Check that it is still saved.", "refusal belongs to the device list")
if top() == win then win:activate("retry"); eq(removals, 1); check(textIn(top(), "Forget My headphones?")) end
top():onBack()
win.bt_device_error = { kind = "pairing", name = "Nearby", address = "C", device = { address = "C", name = "Nearby" } }
win:refresh()
win:activate("retry")
eq(target, "C")
eq(connects, 3)
check(win:control("settings").y >= win:control("retry").y+win:control("retry").h)
win.bt_device_error = { disconnect = true }
win:refresh()
eq(win.model.hint, "Still connected. Try again.")
check(win.list:control(A.."-primary"))
local function dismissAbove()
    local dismiss = win:control("dismiss")
    local y
    for _, item in ipairs(win.items) do if item.widget == win[1] then y = item.y end end
    check(dismiss and y and dismiss.y+dismiss.h <= y, "Dismiss above devices")
end
dismissAbove()
win.bt_device_error, win.bt_error = nil, "off"
win:refresh()
dismissAbove()
win.bt_error, list[2].ready = nil, false
win:refresh()
check(win.list:control(A.."-disconnect").y > win.list:control(B).y, "Disconnect after all devices")
list[2].ready = true
local request, cancelled = { pending = true }, 0
api.request = function() return request end
api.cancelPower = function(_, job) eq(job, request); cancelled = cancelled+1 end
win:refresh()
local stale = win:control("dismiss").run
request = { pending = true }
stale()
eq(cancelled, 0)
win:refresh()
win:activate("dismiss")
eq(cancelled, 1)
request = nil
local function endScan() cancelled = cancelled+1 end
plugin._bt_scan = endScan
win.bt_scanning = { cancel = endScan }
win:refresh()
win:activate("dismiss")
eq(cancelled, 2)
plugin._bt_scan = noop
win:activate("dismiss")
eq(cancelled, 2)
win:close()
eq(cancelled, 2)
plugin._bt_scan = nil
local held = btui.btDeviceHoldMenu(plugin, list[2])
check(held:control("connection") and textIn(held, A) and textIn(held, "My headphones"), "distinct device address and connection button")
held.list:activate("forget")
check(textIn(top(), "Forget My headphones?"))
denied = false
top():activate("primary")
eq(removals, 2); eq(saved, nil); eq(names.nickname(A), "My headphones")
eq(plugin._bt_dialog, nil)
local function forgotten(label)
    local notice = top()
    check(notice and notice.spec and notice.spec.title == "Device forgotten" and notice.spec.body == label
        and notice.spec.actions[1].label == "Close" and not notice.timeout, "explicit close after Forget")
    if notice and notice.onBack then notice:onBack() end
end
forgotten("My headphones")
do
    local old, previous = package.loaded.kobo_reader_chrome, plugin.ui
    plugin.ui = { audiobook = plugin }
    package.loaded.kobo_reader_chrome = { StatusPopups = { open = function(which, ui)
        eq(which, "bluetooth"); eq(ui, plugin.ui)
        local popup = M.new({ plugin = plugin, bt_ui = btui, context = {} }, api)
        UI:show(popup)
        return popup
    end } }
    denied = true
    btui.btDeviceHoldMenu(plugin, list[2]).list:activate("forget")
    top():activate("primary")
    k.ui.tick()
    local popup = top()
    check(popup:control("power") and popup:control("settings") and popup:control("scan") and popup:control("retry"),
        "settings refusal opens the device list")
    popup:activate("retry")
    check(textIn(top(), "Forget My headphones?"))
    top():activate("close")
    popup:close()
    eq(removals, 3)
    package.loaded.kobo_reader_chrome, plugin.ui, denied = old, previous, false
    for _, d in ipairs(list) do
        local calls = 0
        local sheet = M.hold(plugin, btui, d, function() calls = calls+1 end, noop)
        check(textIn(sheet, d.connected and "Disconnect" or "Connect"))
        sheet:activate("connection")
        eq(calls, 1)
    end
end
-- Rebuild the actual device rows in place, including a settings page after removal.
do
    local original = bt.remove
    local menu = btui.buildBluetoothMenu(plugin)
    local page = require("ui/widget/container/widgetcontainer"):new{ item_table = menu, page = 2, updateItems = noop }
    UI:show(page)
    menu[5].hold_callback(page)
    top().list:activate("rename")
    top()[1]:setText("Den")
    top():activate("primary")
    eq(menu[5].kobo_panel_label, "Den")
    function bt:remove(addr) eq(addr, A); table.remove(list, 2); return true end
    menu[5].hold_callback(page)
    top().list:activate("forget")
    top():activate("primary")
    forgotten("Den")
    eq(menu[5], nil)
    eq(page.item_table, menu); eq(page.page, 2)
    UI:close(page)
    bt.remove = original
    win = M.new({ plugin = plugin, bt_ui = btui, context = {} }, api)
    UI:show(win)
    win.list:activate(B.."-actions")
    top().list:activate("forget")
    function bt:remove(addr) eq(addr, B); return true end
    top():activate("primary")
    forgotten("Studio")
    win:close()
end
-- Drive the real dialog through both targets. A late Pair must neither
-- request a connection nor start a sentence, even when the book changed.
local starts, links, stops = 0, 0, 0
function bt:restoreReadAlongBluetooth() links = links+1 end
local worker, pairDone = btui.pairInBackground
btui.pairInBackground = function(pl, _, done)
    pairDone = done
    pl._bt_connect_attempt.stop_pairing = function() stops = stops+1 end
    return true
end
list = { { name = "Nearby", address = B } }
for _, how in ipairs({ "cancel", "close", "off", "suspend", "book", "new", "disconnect" }) do
    valid = true
    local pick, dialog = btui.showPlaybackDevicePicker(plugin, function() starts = starts+1 end,
        { valid = function() return valid end })
    assert(pick, "picker did not open")
    pick:select(list[1])
    k.ui.advance(0.4)
    eq(pick.state, "pairing")
    eq(#dialog.targets, 2)
    local late = assert(pairDone)
    if how == "cancel" or how == "close" then
        local hit = dialog.targets[how == "close" and 1 or 2]
        dialog:onTapDialog(nil, { pos = { x = dialog.dimen.x+hit.x+1, y = dialog.dimen.y+hit.y+1 } })
    elseif how == "new" then
        btui.showPlaybackDevicePicker(plugin, nil):cancel()
    elseif how == "book" then
        valid = false
    elseif how == "disconnect" then
        bt.disconnect = function() return true end
        btui.btQuickConnect(plugin, { address = B, connected = true }, nil, nil, nil, nil, nil, noop)
    else pick:invalidate(how) end
    late(true)
    eq(pick.state, "closed")
    eq(starts, 0); eq(links, 0)
end
eq(stops, 6)
-- A cancelled worker may have sent Pair already. Ask the same device to
-- stop without blocking the event loop, even if its reply never arrives.
btui.pairInBackground = worker
btui._bluetoothctl = true
function bt:getStackType() return "bluez" end
local command, stopped
T.upvalue(worker, "backgroundSession", function()
    return function() stopped = true end
end)
btui.runInBackground = function(cmd, deadline)
    check(stopped)
    eq(deadline, 2)
    command = cmd
    return true
end
local pick = btui.showPlaybackDevicePicker(plugin, nil)
pick:select(list[1])
k.ui.advance(0.4)
pick:cancel()
check(command and command:find("dev_AA_00_00_00_00_02 org.bluez.Device1.CancelPairing", 1, true))
eq(plugin._bt_connect_attempt, nil)
-- The picker can receive the close reason before the plugin's cleanup.
for _, why in ipairs({ "suspend", "closed" }) do
    command, stopped = nil, false
    local p = btui.showPlaybackDevicePicker(plugin, nil)
    p:select(list[1])
    k.ui.advance(0.4)
    btui.closeHeadphonePicker(plugin, why)
    check(stopped and command and command:find("Device1.CancelPairing", 1, true), why.." withdraws Pair")
end
-- Both asynchronous property queries retain BlueZ cancellation until a result.
for _, phase in ipairs({ "Paired", "Connected", "done", "confirmed", "refused", "InProgress", "NoReply", "rejected" }) do
    command, stopped = nil, false
    local finish, query, which
    T.upvalue(worker, "backgroundSession", function(_, _, done)
        finish = done
        return noop
    end)
    btui.queryDeviceProperty = function(_, _, property, reply)
        which, query = property, reply
        return true, function() stopped = true end
    end
    local item = { name = "Nearby", address = B }
    local p = btui.showPlaybackDevicePicker(plugin, nil)
    p:select(item)
    k.ui.advance(0.4)
    local result = phase == "confirmed" and "Pairing successful" or phase == "refused" and "Failed to pair: Refused"
    if phase == "rejected" then result = "Failed to pair: org.bluez.Error.AuthenticationRejected" end
    local unclear = phase == "InProgress" and "Failed to pair: org.bluez.Error.InProgress"
        or phase == "NoReply" and "Failed to pair: org.freedesktop.DBus.Error.NoReply"
    finish(result or unclear or "")
    if phase == "Connected" or phase == "done" then query(false) end
    if phase == "done" then query(true) else eq(which, (result or unclear) and "Paired" or phase) end
    p:cancel()
    eq(stopped, phase ~= "done")
    eq(command ~= nil, not result and phase ~= "done", "Cancel during "..phase)
    query(true)
end
-- Neither strategy settled Pair. Withdraw once when giving up, before
-- the reader dismisses the failure, unless the last device list confirms it.
for _, paired in ipairs({ false, true }) do
    local finish, reply, sends = nil, nil, 0
    T.upvalue(worker, "backgroundSession", function(_, _, done) finish = done; return noop end)
    btui.queryDeviceProperty = function(_, _, _, done) reply = done; return true, noop end
    btui.runInBackground = function(cmd)
        check(cmd:find("dev_AA_00_00_00_00_02 org.bluez.Device1.CancelPairing", 1, true))
        sends = sends+1
        return true
    end
    local p = btui.showPlaybackDevicePicker(plugin, nil)
    p:select(list[1])
    k.ui.advance(0.4)
    for i = 1, 2 do
        finish("Failed to pair: org.bluez.Error.InProgress")
        reply(nil) -- Paired
        eq(sends, 0, "still waiting for Connected")
        if i == 2 then list[1].paired = paired end
        reply(nil) -- Connected
    end
    eq(p.state, paired and "connecting" or "failed")
    eq(sends, paired and 0 or 1, "withdraw only when abandoning an unanswered Pair")
    p:cancel()
    reply(nil)
    eq(sends, paired and 0 or 1, "no repeated withdrawal on Close or late reply")
    list[1].paired = nil
end
links = 0
-- Missing worker, refused Pair, then Retry. No blocking Pair, no duplicate
-- connect, and a manual choice has no queued narration.
function bt:pair() error("blocking pair") end
btui.pairInBackground = function() return false end
pick = btui.showPlaybackDevicePicker(plugin, nil)
pick:select(list[1])
k.ui.advance(0.4)
eq(pick.failure_kind, "pairing")
local tries = 0
btui.pairInBackground = function(_, addr, done)
    tries = tries+1
    eq(addr, B)
    done(tries == 2, "Refused")
    return true
end
pick:retry()
k.ui.advance(0.4)
eq(pick.failure_kind, "pairing")
eq(links, 0)
pick:retry()
check(not pick:retry())
k.ui.advance(0.4)
eq(links, 1)
eq(starts, 0)
pick:cancel()

-- Exercise the real Play, list ownership, suspend and wake rules. Only the
-- driver, BlueZ answers and connection worker are simulated.
package.loaded.kobo_theme = nil
function k.device.powerd:isCharging() return false end
-- A Play can join the preferred reconnect before the reader selects
-- anything. Disconnect only the requested address, even with the list open.
do
    k.ui.reset()
    local app = dofile(fork.."/main.lua")
    local audio = setmetatable({ ui = { document = {} }, bt_manager = bt,
        getSetting = function(_, key) if key == "bt_device_addr" then return A end end }, { __index = app })
    T.upvalue(app._startReaderAudiobook, "InfoMessage", require("ui/widget/container/widgetcontainer"):extend{})
    T.upvalue(app._startReaderAudiobook, "UIManager", UI)
    T.upvalue(app._startReaderAudiobook, "BtUI", btui)
    bt.readAlongPulseSink = noop
    local calls = 0
    function bt:disconnect() calls = calls+1; return true end
    function bt:cancelReadAlongBluetooth()
        if self._restore_request and self._restore_request.owns_link then self:disconnect(self._restore_request.addr) end
        self._restore_request = nil
    end
    local reconnect = { addr = A, callbacks = { noop }, reconnect_saved = true }
    bt._restore_request = reconnect
    audio:_startReaderAudiobook(function() error("late start") end, true)
    k.ui.advance(0.1)
    local p = assert(audio._headphone_picker)
    check(not p.selected and p.state == "choose")
    local function disconnect(addr)
        btui.btQuickConnect(audio, { address = addr, connected = true }, nil, nil, nil, nil, nil, noop)
    end
    disconnect(B)
    eq(bt._restore_request, reconnect, "another device keeps its reconnect")
    disconnect(A)
    eq(bt._restore_request, nil, "Disconnect stops the preferred reconnect before selection")
    eq(audio._headphone_picker, p, "the list can still choose a different device")
    bt._restore_request = { addr = B, owns_link = true }
    disconnect(B)
    eq(bt._restore_request, nil, "Disconnect stops the matching manual request")
    eq(calls, 3, "one Disconnect per tap")
    p:cancel()
    -- The status popup has a connection token even before the manager
    -- starts Connect. Disconnecting the old output must not cancel it.
    btui.btQuickConnect(audio, { address = B, paired = true }, nil, nil, nil, nil, nil, noop)
    local token = assert(audio._bt_connect_attempt)
    disconnect(A)
    eq(audio._bt_connect_attempt, token, "another device keeps its pending Connect")
    disconnect(B)
    eq(audio._bt_connect_attempt, nil, "same address cancels the pending Connect")
end
for _, how in ipairs({ "early", "cancel", "close", "back", "sleep", "connected", "on", "shared", "scan", "unknown",
        "book", "exit", "failed", "another", "linkFailure", "beforeConnect", "connecting", "sent", "otherDisconnect", "sameDisconnect", "off" }) do
    k.ui.reset()
    local app = dofile(fork.."/main.lua")
    local audio = setmetatable({ ui = { document = {} }, bt_manager = bt, _init_ok = true }, { __index = app })
    local powered = how == "on"
    local started, withdrawn = false, false
    local info = require("ui/widget/container/widgetcontainer"):extend{}
    T.upvalue(app._startReaderAudiobook, "InfoMessage", info)
    T.upvalue(app._startReaderAudiobook, "UIManager", UI)
    T.upvalue(app._startReaderAudiobook, "BtUI", btui)
    T.upvalue(app.onSuspend, "Device", k.device)
    T.upvalue(app.bluetoothGivenUp, "bluetoothAdapterPresent", function() return powered end)
    T.upvalue(T.upvalue(app.bluetoothGivenUp, "deviceMayBeConnected"), "askBlueZ", function()
        if how == "unknown" then return "" end
        return how == "connected" and 'method return "Connected" variant boolean true' or "method return"
    end)
    bt.readAlongPulseSink = noop
    bt.hasNativePulse = function() return true end
    bt.isPowered = function() return powered end
    bt.powerOff = function() powered = false; return true end
    bt.powerOnReadAlong = function(_, active, done) if active() then powered = true; done(true) end end
    bt.autoReadAlongBluetoothEnabled = function() return true end
    local finish, sends = nil, 0
    btui.pairInBackground = worker
    T.upvalue(worker, "backgroundSession", function(_, _, done)
        started, finish = true, done
        return function() withdrawn = true end
    end)
    btui.runInBackground = function(cmd, deadline)
        check(withdrawn and powered, "stop and request withdrawal before shutdown")
        check(cmd:find("dev_AA_00_00_00_00_02 org.bluez.Device1.CancelPairing", 1, true))
        eq(deadline, 2)
        sends = sends+1
        return true -- no reply while sleep or Exit continues
    end
    btui.queryDeviceProperty = function(_, _, _, reply) reply(false); return true, noop end
    function bt:restoreReadAlongBluetooth(_, reply, manual)
        if how == "sent" or how == "connecting" then
            self._restore_request = { addr = B, manual = manual, sent = how == "sent" }
        elseif reply then reply(false, "Failed") end
    end
    function bt:cancelReadAlongBluetooth() self._restore_request = nil end
    function bt:disconnect(addr)
        eq(addr, how == "otherDisconnect" and A or B)
        return true
    end
    function audio:getSetting(key, default)
        if key == "bt_device_addr" and how == "otherDisconnect" then return A end
        return default
    end
    local paired = how == "linkFailure" or how == "beforeConnect" or how == "sent" or how == "connecting"
    list = { { name = "Nearby", address = B, paired = paired } }
    audio:_takeUpBluetoothSleep()
    if not powered then audio:holdReadAlongBluetooth(true, "off") end
    audio:_startReaderAudiobook(function() error("late start") end, true)
    k.ui.advance(0.1)
    local pending = assert(audio._headphone_picker, how)
    pending:select(pending.devices[1])
    k.ui.advance((how == "early" or how == "beforeConnect") and 0.1 or 0.4)
    eq(started, how ~= "early" and not paired)
    eq(pending.state, how == "linkFailure" and "failed" or paired and "connecting" or "pairing")
    if how == "failed" or how == "another" then
        finish("Failed to pair: org.bluez.Error.AuthenticationFailed")
        finish("Failed to pair: org.bluez.Error.AuthenticationFailed")
        eq(pending.state, "failed")
        if how == "another" then pending:chooseAnother(); eq(pending.state, "choose") end
    end
    if how == "otherDisconnect" or how == "sameDisconnect" then
        local token = audio._bt_connect_attempt
        btui.btQuickConnect(audio, { address = how == "otherDisconnect" and A or B, connected = true },
            nil, nil, nil, nil, nil, noop)
        if how == "otherDisconnect" then
            eq(audio._headphone_picker, pending, "other disconnect keeps Choose a device")
            eq(audio._bt_connect_attempt, token, "other disconnect keeps the pairing")
            check(not withdrawn and pending.state == "pairing" and audio._audiobook_pending_start)
        else
            check(withdrawn and not audio._headphone_picker, "same device withdraws the pairing")
        end
    end
    local action = audio:currentReadAlongBluetoothAction()
    if how == "shared" then audio:keepBluetoothOn(true) end
    if how == "scan" then audio._bt_scan = function() audio._bt_scan = nil end end
    if how == "sleep" then
        audio:onSuspend()
        check(not powered and sends == 1, "withdrawal requested and radio off before sleep")
        check(not audio._bt_off_for_sleep, "no borrowed power scheduled for wake")
        audio:onResume()
    elseif how == "book" or how == "exit" then
        audio.stopReadAlong, audio._setSleepTimerAside, audio._removeSleepCoverOverride = noop, noop, noop
        if how == "book" then
            audio:onCloseDocument()
            eq(sends, 1, "book closure requests withdrawal immediately")
        end
        audio:onCloseWidget()
        eq(sends, 1, "Exit requests withdrawal exactly once before further UI work")
    elseif how == "off" then
        audio:holdReadAlongBluetooth(true, "off")
        check(withdrawn and not audio._headphone_picker, "Off stops the active pairing")
        bt:powerOff()
    elseif how == "back" then top():onClose()
    elseif how == "close" then top().targets[1].run()
    else pending:cancel() end
    k.ui.advance(1)
    local unfinished = started and how ~= "failed" and how ~= "another"
    eq(withdrawn, unfinished, how.." stops only a pending worker")
    if how ~= "off" then eq(sends, unfinished and 1 or 0, how.." withdraws only a pending pairing") end
    if how == "shared" then eq(audio:currentReadAlongBluetoothAction(), action, "new On remains valid") end
    if how == "scan" then check(audio._bt_scan, "the new scan survives") end
    local keep = how == "connecting" or how == "sent" or how == "scan" or how == "connected" or how == "on" or how == "shared" or how == "unknown"
    eq(powered, keep, how.." returns only borrowed Bluetooth")
    if not keep then check(audio:bluetoothTurnedOffByUser(), how.." keeps the original Off") end
    eq(audio._audiobook_pending_start, nil)
end
T.finish()
