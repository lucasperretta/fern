-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernWifiScan.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- tier: everyday
-- Wi-Fi from the status bar's popup, the Fern panel's row and stock's own entry points: they share one scan that
-- can be canceled at any moment, by the notice, a tap outside, sleep, exit, Off or its own time limit. A canceled
-- scan never touches a connection that worked, and a late result never opens a list over another page. The list
-- returns to its owner when it closes. The Wi-Fi worker and the network list are stand-ins, the popup is real.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ color = false })
T.use("widgets")
local UI = k.ui.manager
-- Stock closes a window wherever it is, and lets a close of one that is gone pass. Here every close is for the
-- window on top, so a window closed twice, or under another one, fails.
local closeWindow = UI.close
function UI:close(widget, ...)
    local windows = k.ui.windows()
    check(widget and windows[#windows] == widget, "a window is closed once, while it is on top")
    return closeWindow(self, widget, ...)
end

-- ── Wi-Fi ───────────────────────────────────────────────────────────────
local powered, connected, saved, radio_fault, explicit_off, empty
local scans, off, reloads = 0, 0, 0
local HOME, OTHER, PASSPHRASE = "Fixture", "Other", "fixture-only"
-- The worker is run by the test (finish), so a tap, sleep or exit can come before its result.
local quiet = { generation = 0 }
local Network = T.module("ui/network/manager", { quietWifi = quiet, wpa_supplicant = {} })
function quiet:start(kind, seconds, work, complete)
    assert(not self[kind] and seconds > 0 and seconds <= 65, "one worker of a kind, with a limit")
    self[kind] = { work = work, complete = complete, callbacks = {} }
    return true
end
function quiet:cancel() self.connection, self.cleanup, self.generation = nil, nil, self.generation + 1 end
function quiet:radioFault() return radio_fault end
function quiet:restartDidNotHelp() self.checked_guard = true end
function quiet.enable_radio()
    if radio_fault then return false end
    powered = true
    return true
end
function quiet:retryAfterCleanup() end
function quiet:runCallbacks(callbacks) for _, callback in ipairs(callbacks) do callback() end end
local function finish(kind)
    kind = kind or "connection"
    local job = assert(quiet[kind], "a running " .. kind)
    local success = job.work()
    quiet[kind] = nil
    job.complete(job.callbacks, success)
end

function Network:isWifiOn() return powered end
function Network:isConnected() return connected end
function Network:queryNetworkState() end
function Network:getCurrentNetwork()
    check(not quiet.cleanup, "nothing asks wpa_supplicant while a canceled worker is cleaned up")
    if connected then return { ssid = HOME, id = 3, bssid = "any" } end
end
function Network:getAllSavedNetworks()
    return { readSetting = function(_, name)
        if saved and name == HOME then return { password = PASSPHRASE } end
    end }
end
function Network:getNetworkList()
    scans = scans + 1
    if empty then return {} end
    return { { ssid = OTHER, signal_quality = 12 },
        { ssid = HOME, signal_quality = 50, password = saved and PASSPHRASE or nil,
          connected = connected, wpa_supplicant_id = connected and 3 or nil } }
end
function Network:getConfiguredNetworks() return {} end
function Network:reloadNetworks() reloads = reloads + 1 end
function Network:authenticateNetwork(entry, silent)
    check(saved and entry.ssid == HOME and silent, "only the saved network is joined, without a dialog")
    connected = true
    return true
end
function Network:obtainIP() check(connected, "an address is asked for only once joined"); return 0 end
function Network:unscheduleConnectivityCheck() self.pending_connectivity_check, self.check = false, nil end
function Network:scheduleConnectivityCheck(callback)
    self.pending_connectivity_check = true
    self.check = function()
        callback()
        self.pending_connectivity_check, self.pending_connection = false, false
        self.check = nil
        local waiting = quiet.manual_callbacks
        quiet.manual_callbacks = nil
        if waiting then quiet:runCallbacks(waiting.callbacks) end
    end
end
function Network:setWifiTurnedOffByUser(value) explicit_off = value end
local prompt
function Network:promptWifi(complete, long_press, interactive)
    check(not long_press and interactive, "the choice dialog is stock's own")
    prompt = { connect = function() self:toggleWifiOn(complete, long_press, interactive) end }
    UI:show(prompt)
end
function Network:turnOffWifi() powered, connected, off = false, false, off + 1 end
function Network:disableWifi(complete, interactive)
    quiet:cancel()
    self.pending_connection, self.pending_connectivity_check, self.check = false, false, nil
    self:turnOffWifi()
    if interactive then explicit_off = true end
    if complete then complete() end
end
T.module("ui/widget/networksetting", { new = function(_, picker)
    check(not picker.connect_callback, "opening the list does not repeat DHCP")
    picker.popup = {}
    function picker:onCloseWidget()
        self.closed = true
        if not Network.pending_connectivity_check then Network.pending_connection = false end
    end
    return picker
end })

-- ── What is on screen ───────────────────────────────────────────────────
local Popups = T.patch("KoboStatusPopups")
local host = {}
UI:show(host)
-- What is open over the host, bottom first.
local function over()
    local list = {}
    for _, widget in ipairs(k.ui.windows()) do if widget ~= host then list[#list + 1] = widget end end
    return list
end
local function timers()
    local count = 0
    for _, task in ipairs(UI._task_queue) do if task.time > k.clock then count = count + 1 end end
    return count
end
-- Callbacks for the next turn of the loop.
local function pending() return #UI._task_queue - timers() end
-- A control of the popup by its name, after the rebuilds that are due.
local function control(popup, id)
    k.ui.tick()
    for _, row in ipairs(popup.layout) do
        for _, target in ipairs(row) do if target.id == id then return target end end
    end
end
local function press(popup, id)
    local target = control(popup, id)
    assert(target, "the popup has " .. id)
    target.callback()
end
local show, close, cancelWorker = UI.show, UI.close, quiet.cancel
local function notice()
    local list = over()
    local scan = list[#list]
    check(scan.text == "Scanning for networks…" and scan.fern_wifi_scan and scan.fern_close and scan.fern_cancel,
        "the scan's notice, with its Cancel")
    check(UI.show == show and UI.close == close, "the window functions are untouched during a scan")
    return scan
end
local function cancel()
    local scan, late = notice(), quiet.connection.complete
    local count, before = #over(), scans
    scan.fern_cancel()
    check(#over() == count - 1 and not quiet.connection and not Network.pending_connection, "Cancel ends the scan")
    check(quiet.cancel == cancelWorker and timers() == 0 and scans == before, "Cancel leaves no hook, timer or scan")
    late({}, true)
    scan.fern_cancel()
    check(#over() == count - 1 and not Network.check, "a late result and a second Cancel do nothing")
    if quiet.cleanup then finish("cleanup") end
end
-- The list of networks that is open, alone over the host.
local function picker(message)
    local list = over()
    check(#list == 1 and list[1].network_list, message)
    return list[1]
end

-- ── From the popup ──────────────────────────────────────────────────────
for _, was_powered in ipairs{ true, false } do
    local where = was_powered and "Wi-Fi on: " or "Wi-Fi off: "
    powered, connected, saved = was_powered, was_powered, true
    local popup = Popups.openWifi{ ui = host, onChanged = function() Popups.status() end }
    local before = off
    press(popup, "Choose network…")
    if was_powered then
        -- Cancel while the worker is still being stopped.
        function quiet.connection.cancelScan(reaped)
            quiet.connection = nil
            quiet.cleanup = { work = function() end, complete = reaped }
            return true
        end
        notice().fern_cancel()
        check(quiet.cleanup and control(popup, "Disconnect") and Popups.status().wifi == "connected",
            "the popup still shows the connection during the cleanup")
        check(Popups.wifiRowValue():match("^Connected"), "and so does the panel's row")
        finish("cleanup")
        press(popup, "Choose network…")
    end
    cancel()
    check(over()[1] == popup and connected == was_powered, where .. "a canceled scan keeps the popup and the connection")
    if was_powered then eq(off, before, "a canceled scan does not turn Wi-Fi off") end
    press(popup, "Choose network…")
    notice()
    finish()
    local list = picker(where .. "the scan ends with the list")
    eq(timers(), 0, where .. "no time limit is left")
    local first = list.network_list[1]
    check(first.connected and first.wpa_supplicant_id == 3 and first.password == PASSPHRASE,
        where .. "the strongest network first, connected, with its saved password")
    if not was_powered then
        eq(quiet.manual_callbacks.expected_ssid, HOME, "requests wait for the saved network")
        list.disconnect_callback()
        check(not Network.check and not Network.lease_ssid, "Disconnect in the list drops the check and the address")
        list.connect_callback()
        check(not quiet.manual_callbacks.expected_ssid, "a network chosen by hand is the one to wait for")
        Network.check()
    end
    k.ui.tick()
    UI:close(list)
    check(#over() == 0 and list.closed, where .. "the list closed")
    eq(pending(), 1, where .. "one callback waits, the return to Wi-Fi")
    k.ui.tick()
    local back = over()
    check(#back == 1 and back[1].kind == "wifi", where .. "closing the list returns to Wi-Fi")
    UI:close(back[1])
end

-- ── From the Fern panel's row ───────────────────────────────────────────
local panel = { visible = true, item_table = {}, refreshes = 0 }
function panel:refreshSoon() self.refreshes = self.refreshes + 1 end
Popups.toggleWifiFromPanel(panel)
check(explicit_off and not powered, "a connected row turns Wi-Fi off, and it stays off")
Popups.toggleWifiFromPanel(panel)
check(not explicit_off and Popups.wifiRowValue() == "Turning on… · Cancel", "the row turns it on and offers Cancel")
cancel()
check(Popups.wifiRowValue() == "Off" and not explicit_off, "Cancel is not a choice of Off")
Popups.toggleWifiFromPanel(panel)
finish()
Network.check()
check(Popups.wifiRowValue() == "Connected · Fixture" and panel.refreshes > 0, "the row names the network")
Popups.toggleWifiFromPanel(panel)
saved = false
Popups.toggleWifiFromPanel(panel)
finish()
check(picker("without a saved network the list opens") and panel.visible and timers() == 0, "the panel stays open under it")
local before = panel.refreshes
UI:close(over()[1])
eq(pending(), 0, "over the panel nothing waits: there is no popup to return to")
check(powered and panel.refreshes > before and #over() == 0, "closing the list returns to the panel, Wi-Fi stays on")
Popups.toggleWifiFromPanel(panel)
UI:close(prompt)
prompt.connect()
notice()
finish()
check(picker("Connect in stock's choice dialog scans too") and panel.visible, "over the panel")
eq(reloads, 1, "the saved networks are read again once")
UI:close(over()[1])

-- ── Connect, the time limit and Off ─────────────────────────────────────
local popup = Popups.openWifi{ ui = host }
press(popup, "Connect")
cancel()
press(popup, "Connect")
UI:close(notice())
check(not quiet.connection and not Network.pending_connection and timers() == 0, "a tap outside the notice cancels")
press(popup, "Connect")
local late = quiet.connection.complete
k.ui.advance(64)
check(quiet.connection, "a scan may take 64 s")
k.ui.advance(1)
check(#over() == 1 and control(popup, "Retry") and timers() == 0, "after 65 s it fails and offers Retry")
press(popup, "Retry")
late({}, true)
cancel()
press(popup, "power")
check(not powered and explicit_off, "the switch turns Wi-Fi off")
press(popup, "power")
cancel()
check(not explicit_off, "turning it on again is remembered, also when canceled")
empty = true
before = scans
press(popup, "power")
finish()
check(scans == before + 2 and control(popup, "Retry") and not quiet.connection, "an empty scan is tried twice")
finish("cleanup")
empty = false

-- While Home is connecting, browsing waits. Cancel leaves its worker alone.
local background = {}
for _, from_panel in ipairs{ false, true } do
    local where = from_panel and "panel: " or "popup: "
    quiet.connection, Network.pending_connection, explicit_off = background, true, false
    popup:refreshSoon()
    local cancel_request = control(popup, "Cancel").callback
    if from_panel then Popups.toggleWifiFromPanel(panel) else cancel_request() end
    check(not explicit_off and not quiet.connection and not Network.pending_connection, where .. "Cancel ends the connection")
    local count = off
    cancel_request()
    eq(off, count, where .. "a second Cancel does not turn Wi-Fi off")
end
quiet.connection, Network.pending_connection = background, true
popup:refreshSoon()
press(popup, "Choose network…")
notice().fern_cancel()
check(quiet.connection == background and Network.pending_connection and timers() == 0,
    "canceling a scan that waited keeps the connection it waited for")
quiet.connection, Network.pending_connection = nil, false
popup:refreshSoon()

for _, action in ipairs{ "sleep", "exit", "off" } do
    press(popup, "Choose network…")
    notice()
    late = quiet.connection.complete
    quiet.suspended = action == "sleep"
    if action == "off" then Network:disableWifi(nil, true) else quiet:cancel() end
    late({}, true)
    check(#over() == 1 and timers() == 0 and not Network.pending_connection and not quiet.connection,
        action .. " ends the scan and its notice")
    quiet.suspended = false
end
check(explicit_off, "Off during a scan is remembered")
UI:close(popup)

-- ── From stock: the hold, a gesture, an action that waits ───────────────
local callbacks, cancelled = 0, 0
local function connectedOnce() callbacks = callbacks + 1 end
Network.wifi_toggle_long_press = true
check(Network:fernScan(connectedOnce, true, true), "stock's long press uses the same scan")
check(not Network.wifi_toggle_long_press, "and its flag is taken back")
finish()
local held = picker("a long press shows the list")
eq(callbacks, 0, "the waiting action has not run")
held.connect_callback()
Network.check()
UI:close(held)
eq(callbacks, 1, "it runs once connected")
Network:disableWifi(nil, true)
check(Network:fernScan(connectedOnce, false, false, function() cancelled = cancelled + 1 end, true), "an action can wait for a scan")
cancel()
check(explicit_off and cancelled == 1 and callbacks == 1, "canceled, the action is told and the choice of Off stays")
check(Network:fernScan(connectedOnce, false, false, nil, true), "without a cancel function too")
finish()
check(explicit_off and callbacks == 1 and not Network.pending_connection, "no known network: the action does not run")
check(#over() == 1 and over()[1].text == "Couldn’t connect to Wi-Fi.", "and a message says why, got " .. tostring(over()[1] and over()[1].text))
UI:close(over()[1])
finish("cleanup")

-- ── From Settings ───────────────────────────────────────────────────────
powered = true
Popups.chooseNetworkFromPanel(panel)
notice()
finish()
UI:close(picker("Settings starts the same scan"))
local connections = panel.item_table
Popups.chooseNetworkFromPanel(panel)
notice()
panel.item_table = {}
finish()
check(#over() == 0 and not quiet.manual_callbacks, "a late result stays with the page that asked")
panel.item_table = connections
connected, empty = false, true
Popups.chooseNetworkFromPanel(panel)
notice()
panel.visible = false
finish()
eq(#over(), 0, "a failed scan cannot open a dialog over a different page")
panel.visible, empty = true, false

-- ── Late results ────────────────────────────────────────────────────────
popup = Popups.openWifi{ ui = host }
press(popup, "Choose network…")
closeWindow(UI, host) -- the page goes away under its popup
finish()
check(#over() == 1 and over()[1] == popup, "no list opens once the popup's owner is gone")
UI:close(popup)
UI:show(host)
popup = Popups.openWifi{ ui = host }
UI.insertZMQ = function() end
local deliver
function quiet:afterInputPoll(_, fn) deliver = fn end
press(popup, "Choose network…")
finish()
notice().fern_cancel()
deliver()
check(#over() == 1 and over()[1] == popup and not quiet.manual_callbacks, "a tap on Cancel that was waiting wins over the result")
-- A powered scan can still be offline. Requests made before and after the worker exits stay with the list, and
-- are dropped when it closes.
for _, select_network in ipairs{ false, true } do
    local where = select_network and "network chosen: " or "list closed: "
    local ran = 0
    press(popup, "Choose network…")
    local job = quiet.connection
    job.callbacks[1] = function() ran = ran + 1 end
    finish()
    eq(quiet.manual_callbacks, job, where .. "the requests wait with the list")
    table.insert(quiet.manual_callbacks.callbacks, function() ran = ran + 1 end)
    deliver()
    local list = picker(where .. "the list opens")
    check(Network.pending_connection and quiet.manual_callbacks == job and ran == 0, where .. "nothing ran yet")
    if select_network then
        connected = true
        list.connect_callback()
    end
    UI:close(list)
    list.connect_callback()
    if select_network then Network.check() end
    check(ran == (select_network and 2 or 0) and not Network.check, where .. "both requests run once connected, or neither")
    check(not Network.pending_connection and not quiet.manual_callbacks, where .. "nothing is left waiting")
    k.ui.tick()
    popup = over()[1]
end
UI:close(popup)

-- ── A working address, and a radio that does not answer ─────────────────
-- A local connection can have a matching address without Internet: releasing it during another On would lose it.
Network.lease_ssid = HOME
local obtainIP = Network.obtainIP
Network.obtainIP = function() check(false, "a working address is not released") end
before = scans
check(Network:fernScan(connectedOnce, true), "On while connected")
finish()
Network.check()
check(scans == before and callbacks == 2 and connected, "the action runs on the connection that is there")
Network.obtainIP = obtainIP
Network:disableWifi(nil, true)
radio_fault = true
quiet.restarting = true
Popups.toggleWifiFromPanel(panel)
check(quiet.restarting and not quiet.connection and #over() == 0, "nothing starts while the radio is being restarted")
quiet.restarting = nil
Popups.toggleWifiFromPanel(panel)
finish()
check(quiet.checked_guard and quiet.fault_noticed, "a restart that did not help is noted, without another notice")
check(#over() == 0 and Popups.wifiRowValue() == "Wi-Fi isn’t responding. Restart the Kobo to fix it.", "the row says what to do")
finish("cleanup")

-- ── The first tap on the icon ───────────────────────────────────────────
-- The same scan without its notice: the page stays free until a list comes up.
Network:disableWifi(nil, true)
UI.insertZMQ, quiet.afterInputPoll = nil, nil
radio_fault, saved, empty = false, true, false
local draws = 0
local function drawn() draws = draws + 1 end
local base = #over()
check(Popups.tapWifi(drawn), "a tap with Wi-Fi off starts it")
check(#over() == base and quiet.fern_scan and Network.pending_connection, "it connects without covering the page")
check(not explicit_off, "and the reader's Off is over")
check(not Popups.tapWifi(drawn), "a second tap is for the popup")
finish()
Network.check()
check(connected and #over() == base and not quiet.fern_scan, "it joins the saved network without a word")
Network:disableWifi()
saved = false
check(Popups.tapWifi(drawn), "a tap where no saved network is")
finish()
local found = over()[#over()]
check(#over() == base + 1 and found.network_list and #found.network_list == 2, "the list comes up")
UI:close(found)
check(powered, "the list closes first")
k.ui.tick()
check(not powered and not quiet.fern_scan and not Network.pending_connection, "closed without a choice, Wi-Fi goes off")
check(not Popups.tapWifi(drawn), "the next tap is for the popup")
check(Popups.tapWifi(drawn), "and the one after it turns Wi-Fi on")
popup = Popups.openWifi{ ui = host }
press(popup, "Choose network…")
notice()
finish()
found = over()[#over()]
check(found.network_list and popup ~= over()[#over()], "Choose network… meanwhile shows the notice, then the list")
UI:close(found)
k.ui.tick()
check(not powered and #over() == base, "closed without a choice, Wi-Fi goes off and the page is free")
Popups.tapWifi(drawn)
check(Popups.tapWifi(drawn), "once more")
quiet:cancel() -- as sleep and exit do
check(#over() == base and not quiet.fern_scan, "sleep ends it, and no list comes later")
check(draws >= 5, "the icon follows")
T.finish()
