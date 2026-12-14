local root = assert(arg[1])
local queue, events = {}, {}
local finish
local UI = {
    forceRePaint = function() events[#events + 1] = "paint" end,
    show = function(_, widget)
        events[#events + 1] = "show " .. widget.text
    end,
    close = function(_, widget)
        events[#events + 1] = "close " .. widget.text
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    scheduleIn = function(_, _, task) queue[#queue + 1] = task end,
}
package.loaded.device = {isKobo = function() return true end}
package.loaded.logger = {warn = function() end}
package.loaded["ui/widget/infomessage"] = {new = function(_, options) return options end}
package.loaded["ui/uimanager"] = UI
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = {template = function(s, value) return (s:gsub("%%1", value)) end}
local BtUI = dofile(root .. "/btui.lua")
local function setup()
    queue, events, finish = {}, {}, nil
    return {
        bt_manager = {
            supportsAutoReadAlongBluetooth = function() return true end,
            restoreReadAlongBluetooth = function(_, _, callback) finish = callback end,
        },
        holdReadAlongBluetooth = function() return 1 end,
        allowReadAlongBluetooth = function(self) return not self.canceled end,
        setSetting = function() end,
    }
end
local function start(plugin, on_connected)
    BtUI.btQuickConnect(plugin, {name = "Headphones", address = "AA:BB:CC:DD:EE:FF", paired = true}, nil, on_connected)
    return assert(plugin._bt_connect_notice)
end
local function lastConnectionClosed(notice)
    assert(events[1] == "show " .. notice.text and events[2] == "close " .. notice.text and events[3] == "paint")
end

local plugin = setup()
local notice = start(plugin)
table.remove(queue, 1)()
finish(true)
lastConnectionClosed(notice)
assert(not plugin._bt_connect_notice and events[4] == "show Connected to Headphones.")

plugin = setup()
notice = start(plugin)
table.remove(queue, 1)()
finish(false, "No audio route")
lastConnectionClosed(notice)
assert(not plugin._bt_connect_notice and events[4] == "show No audio route")

plugin = setup()
notice = start(plugin)
plugin.canceled = true
table.remove(queue, 1)()
lastConnectionClosed(notice)
assert(not plugin._bt_connect_notice and not events[4] and not finish)

plugin = setup()
notice = start(plugin)
table.remove(queue, 1)()
local first = finish
local newer = start(plugin)
first(true)
assert(plugin._bt_connect_notice == newer and not events[4])
table.remove(queue, 1)()
finish(true)
assert(not plugin._bt_connect_notice and events[6] == "show Connected to Headphones.")

plugin = setup()
notice = start(plugin, function()
    events[#events + 1] = "play queued sentence"
    return true
end)
table.remove(queue, 1)()
finish(true)
lastConnectionClosed(notice)
assert(events[4] == "play queued sentence" and not events[5], "loading should replace the success notice")

plugin = setup()
start(plugin, function() error("connection failure must not resume playback") end)
table.remove(queue, 1)()
finish(false, "No audio route")

local signs = {}
package.loaded.kobo_status_sign = { show = function(sign) signs[#signs + 1] = sign end }
plugin = setup()
notice = start(plugin)
table.remove(queue, 1)()
finish(true)
lastConnectionClosed(notice)
assert(#signs == 0 and not events[4], "the Fern status bar indicates the connection")

plugin = setup()
local connected = true
plugin.bt_manager.getStackType = function() return "bluez" end
plugin.bt_manager.anyAudioDeviceConnected = function() return connected end
plugin.getSetting = function(_, _, default) return default end
BtUI.startWatcher(plugin)
table.remove(queue, 1)()
connected = false
table.remove(queue, 1)()
assert(events[1] == "show Bluetooth audio device disconnected." and #signs == 0,
    "the configured disconnect warning is available in Fern")
connected = true
table.remove(queue, 1)()
assert(#events == 1 and #signs == 0, "a background reconnect has no separate notice in Fern")

local function startFromStatus(plugin, device, feedback)
    BtUI.btQuickConnect(plugin, device, nil, nil, nil, device, nil, feedback)
end

plugin = setup()
local result, reason
local count = #signs
local headphones = { name = "Headphones", address = "AA:BB:CC:DD:EE:FF", paired = true }
startFromStatus(plugin, headphones, function(ok, err) result, reason = ok, err end)
assert(plugin._bt_connect_attempt and not plugin._bt_connect_notice and #events == 0)
table.remove(queue, 1)()
finish(false, "No audio route")
assert(result == false and reason == "No audio route" and #events == 0 and #signs == count)

startFromStatus(plugin, headphones, function(ok) result = ok end)
table.remove(queue, 1)()
finish(true)
assert(result == true and #events == 0 and #signs == count, "the initiating row is the only feedback")
plugin.bt_manager.disconnect = function() return false end
plugin.bt_manager.readAlongPulseSink = function() return true end
plugin.getSetting = function() end
startFromStatus(plugin, headphones, function(ok, err) result, reason = ok, err end)
assert(result == false and reason:find("Could not disconnect", 1, true) and #events == 0)

print("The status popup receives connect and disconnect results without a message or sign.")
print("Connecting notice closes before results and canceled starts. Older attempts leave the current notice alone.")
