-- run-host: {patches}
local patches = assert(arg[1])
local shown, ticks, timers = {}, {}, {}
local powered, connected, progress, needs_picker, radio_fault
local painted
local ui = {}
function ui:show(widget) shown[#shown + 1] = widget end
function ui:isWidgetShown(widget) return widget == self.host end
function ui:close(widget)
    assert(shown[#shown] == widget)
    table.remove(shown)
    if widget.onCloseWidget then widget:onCloseWidget() end
end
function ui:nextTick(fn) ticks[#ticks + 1] = fn end
function ui:scheduleIn(_, fn) timers[fn] = true end
function ui:unschedule(fn) timers[fn] = nil end
function ui:setDirty() end
function ui:forceRePaint() painted = shown[#shown] end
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
        picker.popup = {}
        function picker:onCloseWidget() self.closed = true end
        return picker
    end,
}
local Network = {
    quietWifi = { radioFault = function() return radio_fault end },
    isWifiOn = function() return powered end,
    isConnected = function() return connected end,
    getCurrentNetwork = function() return connected and { ["ssid"] = "Fixture" } end,
    getNetworkList = function() return { { signal_quality = 50 } } end,
    enableWifi = function(_, complete, interactive)
        local scanning = { text = "Scanning for networks…" }
        ui:show(scanning)
        ui:forceRePaint()
        assert(painted == scanning, "the native scan notice is painted before the blocking scan")
        ui:close(scanning)
        if needs_picker and not powered then
            -- Stock closes the notice before retrying the scan or waiting for a saved network.
            assert(shown[#shown] == scanning, "the notice survives the blocking saved-network wait")
        end
        if radio_fault then
            if interactive then ui:show{ text = "Wi-Fi isn’t responding. Restart the Kobo to fix it." } end
            return false
        end
        if needs_picker then
            if not interactive then return false end
            powered = true
            ui:show(require("ui/widget/networksetting"):new{ network_list = {} })
        else
            progress = complete
        end
        return true
    end,
    promptWifi = function(self, complete, long_press, interactive)
        assert(not long_press and interactive)
        local prompt = { connect = function() self:enableWifi(complete, interactive) end }
        ui:show(prompt)
    end,
    disableWifi = function(_, complete)
        powered, connected = false, false
        progress = nil
        complete()
    end,
    toggleWifiOn = function()
        ui:show{ text = "Turning on Wi-Fi…" }
        local scanning = { text = "Scanning for networks…" }
        ui:show(scanning)
        ui:forceRePaint()
        assert(painted == scanning, "Choose network paints the native scan notice while powering on")
        ui:close(scanning)
        ui:show(require("ui/widget/networksetting"):new{ network_list = {} })
    end,
}
package.loaded["ui/network/manager"] = Network
local original = dofile
_G.dofile = function(path)
    if path:match("KoboPopup%.lua$") then
        return { new = function(_, popup)
            popup.actions = {}
            popup.bounds = function() return {} end
            popup.row = function() end
            popup.refreshSoon = function() popup.refreshes = (popup.refreshes or 0) + 1 end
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

-- A tap on Choose network opens the native list. Either way it was opened,
-- dismissing the list returns to the Wi-Fi popup in one action.
ui.host = {}
for _, was_powered in ipairs{ true, false } do
    powered = was_powered
    local popup = Popups.openWifi{ ui = ui.host }
    popup.actions["Choose network…"]()
    assert(#shown == 1 and shown[1].network_list, "the native list replaced Wi-Fi in one tap")
    local picker = shown[1]
    ui:close(picker)
    assert(#shown == 0 and #ticks == 1 and picker.closed)
    table.remove(ticks, 1)()
    assert(#shown == 1 and shown[1].kind == "wifi", "closing the list returns to Wi-Fi")
    ui:close(shown[1])
end

-- The panel has its own row feedback and cancel. Both use the original radio
-- actions, and the native scanning notice leaves the panel when the scan ends.
local panel = { visible = true, item_table = {}, refreshSoon = function(self)
    self.refreshes = (self.refreshes or 0) + 1
end }
Popups.toggleWifiFromPanel(panel)
assert(Popups.wifiRowValue() == "Turning on… · Cancel" and progress and #shown == 0,
    "the row shows the cancel action when the pending connection can be canceled")
Popups.toggleWifiFromPanel(panel)
assert(Popups.wifiRowValue() == "Off" and not progress and #shown == 0)
Popups.toggleWifiFromPanel(panel)
powered, connected = true, true
progress()
assert(Popups.wifiRowValue() == "Connected · Fixture" and #shown == 0)
assert(panel.visible and panel.refreshes > 0)

powered, connected, needs_picker = false, false, true
Popups.toggleWifiFromPanel(panel)
assert(#shown == 1 and shown[1].network_list and panel.visible, "Wi-Fi On can open the native network picker")
assert(next(timers) == nil, "the native picker has no competing panel timeout")
local before_close = panel.refreshes
ui:close(shown[1])
assert(powered and panel.refreshes > before_close and #ticks == 0, "the picker returns to the same panel")

Popups.toggleWifiFromPanel(panel)
assert(powered and #shown == 1 and shown[1].connect, "disconnected Wi-Fi offers the native Connect action")
local prompt = shown[1]
ui:close(prompt)
prompt.connect()
assert(#shown == 1 and shown[1].network_list and panel.visible, "native Connect opens the network picker")
ui:close(shown[1])

powered, connected, radio_fault = false, false, true
Popups.toggleWifiFromPanel(panel)
assert(#shown == 0 and Popups.wifiRowValue() == "Wi-Fi isn’t responding. Restart the Kobo to fix it.",
    "the interactive attempt still reports the radio fault only in the row")
print("Panel Wi-Fi keeps native network selection and Connect, with the panel underneath.")
