-- run-host: {patches} {stock}
local patches = assert(arg[1])
package.path = assert(arg[2]) .. "/?.lua;" .. package.path
local shown, ticks, timers = {}, {}, {}
local powered, connected, saved, radio_fault, explicit_off, empty
local scans, off, reloads = 0, 0, 0
local Network, quiet = {}, {}
local ui = {}
function ui:show(widget) shown[#shown + 1] = widget end
function ui:isWidgetShown(widget) return widget == self.host end
function ui:close(widget)
    assert(shown[#shown] == widget)
    table.remove(shown)
    if widget.onCloseWidget then widget:onCloseWidget() end
    if widget.dismiss_callback then widget.dismiss_callback() end
end
function ui:nextTick(fn) ticks[#ticks + 1] = fn end
function ui:scheduleIn(seconds, fn) timers[fn] = seconds end
function ui:unschedule(fn) timers[fn] = nil end
function ui:setDirty() end
function ui:broadcastEvent() end
package.loaded["ui/uimanager"] = ui
package.loaded["ui/event"] = { new = function(_, event) return event end }
package.loaded["ui/widget/infomessage"] = { new = function(_, widget) return widget end }
package.loaded.gettext = function(s) return s end
package.loaded.util = { fixUtf8 = function(s) return s end }
package.loaded.device = {}
package.loaded["ffi/util"] = { template = function(s, ...)
    local values = { ... }
    return (s:gsub("%%(%d+)", function(i) return values[tonumber(i)] end))
end }
package.loaded["ui/widget/networksetting"] = {
    new = function(_, picker)
        assert(not picker.connect_callback, "opening the list must not repeat DHCP")
        picker.popup = {}
        function picker:onCloseWidget()
            self.closed = true
            if not Network.pending_connectivity_check then Network.pending_connection = false end
        end
        return picker
    end,
}

-- Defer the actual work so a tap, suspend or exit can race its completion.
function quiet:start(kind, seconds, work, complete)
    assert(not self[kind] and seconds > 0 and seconds <= 65)
    self[kind] = { work = work, complete = complete, callbacks = {} }
    return true
end
function quiet:cancel() self.connection, self.cleanup = nil, nil end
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
    local job = assert(quiet[kind])
    local success = job.work()
    quiet[kind] = nil
    job.complete(job.callbacks, success)
end

local fixture_network, other_network, fixture_passphrase = "Fixture", "Other", "fixture-only"
Network.quietWifi, Network.wpa_supplicant = quiet, {}
function Network:isWifiOn() return powered end
function Network:isConnected() return connected end
function Network:queryNetworkState() end
function Network:getCurrentNetwork()
    assert(not quiet.cleanup, "Cancel must not wait for the supplicant")
    if connected then return { ssid = fixture_network, id = 3, bssid = "any" } end
end
function Network:getAllSavedNetworks()
    return { readSetting = function(_, name)
        if saved and name == "Fixture" then return { password = fixture_passphrase } end
    end }
end
function Network:getNetworkList()
    scans = scans + 1
    if empty then return {} end
    return { { ssid = other_network, signal_quality = 12 },
        { ssid = fixture_network, signal_quality = 50, password = saved and fixture_passphrase or nil,
          connected = connected, wpa_supplicant_id = connected and 3 or nil } }
end
function Network:getConfiguredNetworks() return {} end
function Network:reloadNetworks() reloads = reloads + 1 end
function Network:authenticateNetwork(entry, silent)
    assert(saved and entry.ssid == "Fixture" and silent)
    connected = true
    return true
end
function Network:obtainIP() assert(connected); return 0 end
function Network:unscheduleConnectivityCheck()
    self.pending_connectivity_check, self.check = false, nil
end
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
function Network:promptWifi(complete, long_press, interactive)
    assert(not long_press and interactive)
    ui:show{ connect = function() self:toggleWifiOn(complete, long_press, interactive) end }
end
function Network:turnOffWifi()
    powered, connected, off = false, false, off + 1
end
function Network:disableWifi(complete, interactive)
    quiet:cancel()
    self.pending_connection, self.pending_connectivity_check, self.check = false, false, nil
    self:turnOffWifi()
    if interactive then explicit_off = true end
    if complete then complete() end
end
package.loaded["ui/network/manager"] = Network
local original = dofile
_G.dofile = function(path)
    if path:match("KoboPopup%.lua$") then
        return { new = function(_, popup)
            popup.actions = {}
            popup.bounds = function() return {} end
            popup.row = function(self, _, _, controls)
                for _, control in ipairs(controls or {}) do
                    self.actions[control.id or control.text] = control.run
                end
            end
            popup.refreshSoon = function(self)
                self.actions = {}
                self:build()
            end
            popup.action = function(self, label, _, run) self.actions[label] = run end
            popup.close = function(self) ui:close(self) end
            popup.onCloseWidget = popup.closed
            popup:build()
            return popup
        end }
    end
    return original(path)
end
local Popups = dofile(patches .. "/KoboStatusPopups.lua")
_G.dofile = original
local original_show, original_close, original_cancel = ui.show, ui.close, quiet.cancel
local function notice()
    local scan = shown[#shown]
    assert(scan.text == "Scanning for networks…" and scan.fern_wifi_scan and scan.fern_close and scan.fern_cancel)
    assert(ui.show == original_show and ui.close == original_close)
    return scan
end
local function cancel()
    local scan, late = notice(), assert(quiet.connection).complete
    local count, before = #shown, scans
    scan.fern_cancel()
    assert(#shown == count - 1 and not quiet.connection and not Network.pending_connection)
    assert(quiet.cancel == original_cancel and not next(timers) and scans == before)
    late({}, true)
    scan.fern_cancel()
    assert(#shown == count - 1 and not Network.check)
    if quiet.cleanup then finish("cleanup") end
end

ui.host = {}
for _, was_powered in ipairs{ true, false } do
    powered, connected, saved = was_powered, was_powered, true
    local popup = Popups.openWifi{ ui = ui.host, onChanged = function() Popups.status() end }
    local before = off
    popup.actions["Choose network…"]()
    if was_powered then
        function quiet.connection.cancelScan(reaped)
            quiet.connection = nil
            quiet.cleanup = { work = function() end, complete = reaped }
            return true
        end
        notice().fern_cancel()
        assert(quiet.cleanup and popup.actions.Disconnect and Popups.status().wifi == "connected")
        assert(Popups.wifiRowValue():match("^Connected"))
        finish("cleanup")
        popup.actions["Choose network…"]()
    end
    cancel()
    assert(shown[1] == popup and connected == was_powered)
    if was_powered then assert(off == before) end
    popup.actions["Choose network…"]()
    notice()
    finish()
    assert(#shown == 1 and shown[1].network_list and not next(timers))
    local picker = shown[1]
    local first = picker.network_list[1]
    assert(first.connected and first.wpa_supplicant_id == 3 and first.password == "fixture-only")
    if not was_powered then
        assert(quiet.manual_callbacks.expected_ssid == "Fixture")
        picker.disconnect_callback()
        assert(not Network.check and not Network.lease_ssid)
        picker.connect_callback()
        assert(not quiet.manual_callbacks.expected_ssid)
        Network.check()
    end
    ui:close(picker)
    assert(#shown == 0 and #ticks == 1 and picker.closed)
    table.remove(ticks, 1)()
    assert(#shown == 1 and shown[1].kind == "wifi", "closing the list returns to Wi-Fi")
    ui:close(shown[1])
end

local panel = { visible = true, item_table = {}, refreshSoon = function(self)
    self.refreshes = (self.refreshes or 0) + 1
end }
Popups.toggleWifiFromPanel(panel)
assert(explicit_off and not powered)
Popups.toggleWifiFromPanel(panel)
assert(not explicit_off and Popups.wifiRowValue() == "Turning on… · Cancel")
cancel()
assert(Popups.wifiRowValue() == "Off" and not explicit_off)
Popups.toggleWifiFromPanel(panel)
finish()
Network.check()
assert(Popups.wifiRowValue() == "Connected · Fixture" and panel.refreshes > 0)
Popups.toggleWifiFromPanel(panel)
saved = false
Popups.toggleWifiFromPanel(panel)
finish()
assert(#shown == 1 and shown[1].network_list and panel.visible and not next(timers))
local before_close = panel.refreshes
ui:close(shown[1])
assert(powered and panel.refreshes > before_close and #ticks == 0)
Popups.toggleWifiFromPanel(panel)
local prompt = shown[1]
ui:close(prompt)
prompt.connect()
notice()
finish()
assert(#shown == 1 and shown[1].network_list and panel.visible and reloads == 1)
ui:close(shown[1])

local popup = Popups.openWifi{ ui = ui.host }
popup.actions.Connect()
cancel()
popup.actions.Connect()
ui:close(notice())
assert(not quiet.connection and not Network.pending_connection and not next(timers))
popup.actions.Connect()
local timeout, seconds = next(timers)
assert(seconds <= 65)
local late = quiet.connection.complete
timeout()
assert(#shown == 1 and popup.actions.Retry and not next(timers))
popup.actions.Retry()
late({}, true)
cancel()
popup.actions.power()
assert(not powered and explicit_off)
popup.actions.power()
cancel()
assert(not explicit_off)
empty = true
local before = scans
popup.actions.power()
finish()
assert(scans == before + 2 and popup.actions.Retry and not quiet.connection)
finish("cleanup")
empty = false

-- While Home is connecting, browsing waits. Cancel leaves its worker intact.
local background = {}
for _, from_panel in ipairs{ false, true } do
    quiet.connection, Network.pending_connection, explicit_off = background, true, false
    popup:refreshSoon()
    local cancel_request = assert(popup.actions.Cancel)
    if from_panel then Popups.toggleWifiFromPanel(panel) else cancel_request() end
    assert(not explicit_off and not quiet.connection and not Network.pending_connection)
    local count = off
    cancel_request()
    assert(off == count)
end
quiet.connection, Network.pending_connection = background, true
popup.actions["Choose network…"]()
notice().fern_cancel()
assert(quiet.connection == background and Network.pending_connection and not next(timers))
quiet.connection, Network.pending_connection = nil, false

for _, action in ipairs{ "sleep", "exit", "off" } do
    popup.actions["Choose network…"]()
    notice()
    late = quiet.connection.complete
    quiet.suspended = action == "sleep"
    if action == "off" then Network:disableWifi(nil, true) else quiet:cancel() end
    late({}, true)
    assert(#shown == 1 and not next(timers) and not Network.pending_connection and not quiet.connection)
    quiet.suspended = false
end
assert(explicit_off)
ui:close(popup)
-- The native hold, gestures and explicit waits share one cancellable scan.
local callbacks, cancelled = 0, 0
local function connectedOnce() callbacks = callbacks + 1 end
Network.wifi_toggle_long_press = true
assert(Network:fernScan(connectedOnce, true, true))
assert(not Network.wifi_toggle_long_press)
finish()
local held = assert(shown[1])
assert(held.network_list and callbacks == 0)
held.connect_callback()
Network.check()
ui:close(held)
assert(callbacks == 1)
Network:disableWifi(nil, true)
assert(Network:fernScan(connectedOnce, false, false, function() cancelled = cancelled + 1 end, true))
cancel()
assert(explicit_off and cancelled == 1 and callbacks == 1)
assert(Network:fernScan(connectedOnce, false, false, nil, true))
finish()
assert(explicit_off and callbacks == 1 and not Network.pending_connection)
ui:close(shown[1])
finish("cleanup")
powered = true
-- Settings starts the same cancellable scan and a late result stays with its page.
Popups.chooseNetworkFromPanel(panel)
notice()
finish()
assert(#shown == 1 and shown[1].network_list)
ui:close(shown[1])
local connections = panel.item_table
Popups.chooseNetworkFromPanel(panel)
notice()
panel.item_table = {}
finish()
assert(#shown == 0 and not quiet.manual_callbacks)
panel.item_table = connections
connected, empty = false, true
Popups.chooseNetworkFromPanel(panel)
notice()
panel.visible = false
finish()
assert(#shown == 0, "a failed scan cannot open a dialog over a different page")
panel.visible, empty = true, false
-- A replaced owner and a queued tap both suppress the list.
local owner = ui.host
popup = Popups.openWifi{ ui = owner }
popup.actions["Choose network…"]()
ui.host = {}
finish()
assert(#shown == 1 and shown[1] == popup)
ui.host = owner
ui.insertZMQ = function() end
local deliver
function quiet:afterInputPoll(_, fn) deliver = fn end
popup.actions["Choose network…"]()
finish()
notice().fern_cancel()
deliver()
assert(#shown == 1 and shown[1] == popup and not quiet.manual_callbacks)
-- A powered scan can still be offline. Requests before and after the
-- worker exits stay with the list, and disappear on dismissal.
for _, select_network in ipairs{ false, true } do
    local ran = 0
    popup.actions["Choose network…"]()
    local job = quiet.connection
    job.callbacks[1] = function() ran = ran + 1 end
    finish()
    assert(quiet.manual_callbacks == job)
    table.insert(quiet.manual_callbacks.callbacks, function() ran = ran + 1 end)
    deliver()
    local picker = shown[1]
    assert(Network.pending_connection and quiet.manual_callbacks == job and ran == 0)
    if select_network then
        connected = true
        picker.connect_callback()
    end
    ui:close(picker)
    picker.connect_callback()
    if select_network then Network.check() end
    assert(ran == (select_network and 2 or 0) and not Network.check)
    assert(not Network.pending_connection and not quiet.manual_callbacks)
    table.remove(ticks, 1)()
    popup = shown[1]
end
ui:close(popup)
-- A local connection can have a matching address without Internet.
-- Releasing that address during another On would also lose it on Cancel.
Network.lease_ssid = fixture_network
local old_obtain = Network.obtainIP
Network.obtainIP = function() error("released a working lease") end
local attempts = scans
assert(Network:fernScan(connectedOnce, true))
finish()
Network.check()
assert(scans == attempts and callbacks == 2 and connected)
Network.obtainIP = old_obtain
Network:disableWifi(nil, true)
radio_fault = true
quiet.restarting = true
Popups.toggleWifiFromPanel(panel)
assert(quiet.restarting and not quiet.connection and #shown == 0)
quiet.restarting = nil
Popups.toggleWifiFromPanel(panel)
finish()
assert(quiet.checked_guard and quiet.fault_noticed)
assert(#shown == 0 and Popups.wifiRowValue() == "Wi-Fi isn’t responding. Restart the Kobo to fix it.")
finish("cleanup")
print("Foreground Wi-Fi scans cancel, expire, preserve connections and return to their owner.")
