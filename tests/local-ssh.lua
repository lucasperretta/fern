local root = assert(arg[1])
local patches, tasks, notices = {}, {}, {}
local clock, holds, resets, stops, wifi_resets = 0, 0, 0, 0, 0
local listening, connected, wireless = false, false, true
local radio_callback, timer_held
local sharing = {}
local manager = {
    isWifiOn = function() return wireless end,
    isConnected = function() return wireless end,
    getNetworkInterfaceName = function() return "wlan0" end,
    turnOnWifiAndWaitForConnection = function(_, cb) radio_callback = cb end,
    getBeforeActionFlag = function() return true end,
    clearBeforeActionFlag = function() end,
    afterWifiAction = function() return "stock behavior" end,
}
local sorter = {mergeAndSort = function(_, prefix, items)
    if prefix == "unrelated" then return items end
    assert(not items.ssh, "stock SSH must be removed before sorting")
    return {{id = "main"}, {id = "tools", {id = "other_tool"}}}
end}
local listener = {
    onSuspend = function() end,
    onNetworkDisconnected = function() end,
    _getTxPackets = function() return 52 end,
    _unscheduleActivityCheck = function() wifi_resets = wifi_resets + 1 end,
    _scheduleActivityCheck = function() wifi_resets = wifi_resets + 1 end,
}
local timer = {
    task = function() end,
    onInputEvent = function() end,
    _unschedule = function() end,
    _start = function() resets = resets + 1 end,
    _schedule = function() timer_held = sharing.pause_auto_suspend end,
}
local UI = {
    quit = function() return 0 end,
    getTime = function() return clock end,
    preventStandby = function() holds = holds + 1 end,
    allowStandby = function() holds = holds - 1; assert(holds >= 0) end,
    show = function(_, item) notices[#notices + 1] = item.text end,
    scheduleIn = function(_, delay, task) tasks[task] = clock + delay end,
    unschedule = function(_, task) tasks[task] = nil end,
}
package.loaded.device = { isKobo = function() return true end }
package.loaded.gettext = function(s) return s end
package.loaded.logger = {info = function() end}
package.loaded.pluginloader = {getPluginInstance = function() return timer end}
package.loaded.pluginshare = sharing
package.loaded.userpatch = {registerPatchPluginFunc = function(name, patch) patches[name] = patch end}
package.loaded["ui/network/manager"] = manager
package.loaded["ui/menusorter"] = sorter
package.loaded["ui/network/networklistener"] = listener
package.loaded["ui/time"] = {s = function(seconds) return seconds end}
package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/infomessage"] = {new = function(_, item) return item end}
G_reader_settings = {isTrue = function(_, k) assert(k == "auto_disable_wifi"); return true end}
io.open = function() return {close = function() end} end
io.popen = function(command)
    local action = assert(command:match("control%.sh (%a+) "))
    local output
    if action == "start" then
        listening = true
        output = "SSH is on at 192.0.2.5:2222.\nRESULT:0\n"
    elseif action == "stop" then
        stops = stops + 1
        listening, connected = false, false
        output = "SSH is off.\nRESULT:0\n"
    elseif action == "ownership" then
        output = (listening and "owned" or "off") .. "\nRESULT:0\n"
    elseif listening and wireless then
        output = "192.0.2.5:2222 " .. (connected and "connected" or "idle") .. "\nRESULT:0\n"
    else
        output = "\nRESULT:1\n"
    end
    return {read = function() return output end, close = function() end}
end
dofile(root .. "/2-local-ssh.lua")
patches.autosuspend(timer)
assert(holds == 0 and resets == 0)
local function entries(prefix)
    local tabs = sorter:mergeAndSort(prefix, {ssh = {text = "Stock SSH"}})
    local tools = tabs[2]
    assert(#tools == 2 and tools[1].id == "ssh" and tools[1].text == "SSH access")
    assert(tools[2].id == "other_tool")
    return tools[1]
end
local ssh = entries("filemanager")
local other = entries("reader")
assert(ssh.sub_item_table[1].enabled_func() and other.sub_item_table[1].enabled_func())
assert(not sorter:mergeAndSort("unrelated", {}).ssh)

local function advance()
    clock = clock + 5
    for task, at in pairs(tasks) do
        if at <= clock then tasks[task] = nil; task(); return end
    end
end

ssh.sub_item_table[1].callback()
assert(holds == 1 and ssh.checked_func() and listener:_getTxPackets() == nil)
timer:_schedule()
assert(timer_held and sharing.pause_auto_suspend == nil)
local called = false
manager:afterWifiAction(function() called = true end)
assert(called)
connected = true
advance()
-- Switching between book and library instances must not stack holds.
other = entries("reader")
assert(holds == 1 and other.checked_func())
connected = false
advance()
assert(holds == 0 and resets == 1 and wifi_resets == 2 and other.checked_func())
assert(listener:_getTxPackets() == 52 and manager:afterWifiAction() == "stock behavior")
timer:_schedule()
assert(not timer_held)
connected = true
advance()
assert(holds == 1)
other.sub_item_table[2].callback()
assert(holds == 0 and resets == 2 and wifi_resets == 4 and stops == 1 and not other.checked_func())

other.sub_item_table[1].callback()
assert(holds == 1)
for _ = 1, 18 do advance() end
assert(holds == 0 and resets == 3 and other.checked_func(), "grace expires without a client")
listener:onNetworkDisconnected()
assert(not other.checked_func() and stops == 2)
wireless = false
other.sub_item_table[1].callback()
assert(radio_callback and not other.checked_func())
listener:onSuspend()
wireless = true
radio_callback()
assert(not other.checked_func(), "sleep cancels an unfinished Wi-Fi start")
wireless = false
other = entries("reader")
assert(other.sub_item_table[1].enabled_func(), "Start stays visible offline")
other.sub_item_table[1].callback()
wireless = true
radio_callback()
assert(other.checked_func(), "Start brings Wi-Fi up before starting SSH")
other.sub_item_table[2].callback()
print("SSH holds timers only during connection/grace, releases on disconnect and Stop, restores stock behavior.")

-- Losing the address releases the hold before KOReader reports a disconnect.
for _, shutdown in ipairs({
    function() UI:quit() end,
    function() listener:onSuspend() end,
    function() listener:onNetworkDisconnected() end,
}) do
    wireless = true
    other.sub_item_table[1].callback()
    assert(listening and holds == 1)
    wireless = false
    advance()
    assert(listening and not other.checked_func() and holds == 0)
    UI:quit(false)
    assert(listening, "UI loop interruption must keep the listener available")
    local before = stops
    shutdown()
    assert(not listening and stops == before + 1, "shutdown must stop the owned listener")
end
print("SSH stops the owned listener on exit, suspend and disconnect after address loss.")
