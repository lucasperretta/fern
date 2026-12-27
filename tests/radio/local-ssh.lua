-- run-host:
-- covers: patches/2-local-ssh.lua ssh/.local-ssh-native-actions ssh/control.sh
-- tier: everyday
-- SSH access in Fern's Tools: the rows, the hold that keeps the Kobo awake for a client, the restart after a
-- sleep or a lost connection, what a Stop or an exit during a restart does, and that Fern never waits for the status
-- check. The control script is a stand-in that answers as ssh/control.sh does (tests/radio/ssh-control.py runs the
-- script itself). No command runs, except the status check's own in the last part, with a small script of the test's.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check = T.check
local real_popen, real_execute, real_remove = io.popen, os.execute, os.remove
local running = T.use("running")

local patches, tasks, task_args, notices, events = {}, {}, {}, {}, {}
local clock, holds, resets, stops, wifi_resets = 0, 0, 0, 0, 0
local round, warnings = 0, {}
local listening, connected, wireless = false, false, true
-- The listener binds one address (control.sh -p address:port); a wake can bring a new one.
local address, bound, stop_fails = "192.0.2.5", nil, false
-- control.sh's Stop marker (written by stop, removed by start), runs on Fern's thread,
-- background runs not yet finished, their result files, and starts made to fail.
local marker, sync_actions, pending, results, start_fails = false, {}, {}, {}, 0
local radio_callback, cancel_wait, timer_held, decides, wifi_decides
local sharing = {}
local manager = {
    isWifiOn = function() return wireless end,
    isConnected = function() return wireless end,
    getNetworkInterfaceName = function() return "wlan0" end,
    turnOnWifiAndWaitForConnection = function(self, cb)
        radio_callback = cb
        cancel_wait = self.fern_wifi_wait_cancel
    end,
    getBeforeActionFlag = function() return true end,
    clearBeforeActionFlag = function() end,
    afterWifiAction = function() return "stock behavior" end,
}
local sorter = {mergeAndSort = function(_, prefix, items)
    if prefix == "unrelated" then return items end
    check(not items.ssh, "stock SSH must be removed before sorting")
    return {{id = "main"}, {id = "tools", {id = "other_tool"}}}
end}
local listener = {
    onSuspend = function() end,
    onNetworkConnected = function() end,
    onNetworkDisconnected = function() end,
    _getTxPackets = function() return 52 end,
    _unscheduleActivityCheck = function() wifi_resets = wifi_resets + 1 end,
    _scheduleActivityCheck = function() wifi_resets = wifi_resets + 1; if wifi_decides then wifi_decides() end end,
}
local timer = {
    task = function() end,
    onInputEvent = function() end,
    _unschedule = function() end,
    _start = function() resets = resets + 1 end,
    _schedule = function(_, only) timer_held = sharing.pause_auto_suspend; if decides then decides(only) end end,
}
-- Of two tasks due at the same time, the one scheduled first runs first.
local task_number = 0
local function schedule(at, task, ...)
    task_number = task_number + 1
    tasks[task], task_args[task] = at, { number = task_number, ... }
end
local UI = {
    quit = function() return 0 end,
    getTime = function() return round end, -- the time of the last task round, as in KOReader
    preventStandby = function() holds = holds + 1 end,
    allowStandby = function() holds = holds - 1; check(holds >= 0, "no hold is released twice") end,
    show = function(_, item) notices[#notices + 1] = item end,
    broadcastEvent = function(_, event) events[#events + 1] = event end,
    isWidgetShown = function(_, widget) return widget ~= nil and widget.on_screen == true end,
    scheduleIn = function(_, delay, task, ...) schedule(clock + delay, task, ...) end,
    nextTick = function(_, task, ...) schedule(clock, task, ...) end,
    unschedule = function(_, task) tasks[task] = nil end,
}
T.module("device", { isKobo = function() return true end })
T.module("gettext", function(s) return s end)
T.module("logger", {info = function() end, warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end})
T.module("pluginloader", {getPluginInstance = function() return timer end})
T.module("pluginshare", sharing)
T.module("userpatch", {registerPatchPluginFunc = function(name, patch) patches[name] = patch end})
T.module("ui/network/manager", manager)
T.module("ui/menusorter", sorter)
T.module("ui/network/networklistener", listener)
T.module("ui/event", {new = function(_, name) return name end})
T.module("ui/time", {s = function(seconds) return seconds end, now = function() return clock end})
T.module("ui/uimanager", UI)
T.module("ui/widget/infomessage", {new = function(_, item) return item end})
G_reader_settings = {isTrue = function(_, k) check(k == "auto_disable_wifi",
    "the patch asks for the stock Wi-Fi setting only"); return true end}
-- The real file reader, for the NickelMenu file the Fern tab tests read.
local real_open = io.open
local failing
-- Fern's thread never runs a control while a background run holds the script's lock.
local blocked, start_alive = 0, false
local refused = "Another SSH control is running. Try again.\nRESULT:1\n"
-- One control with the script's lock held.
local function simulate(action)
    if action == "resume" then
        if marker then return "SSH was stopped.\nRESULT:3\n" end
        if listening and bound ~= address then
            local output = simulate("pause")
            if not output:find("RESULT:0") then return output end
        end
        action = "start"
    end
    if action == "start" then
        marker = false
        if start_fails > 0 then
            start_fails = start_fails - 1
            -- A start that fails can leave its process behind (its own stop failed).
            if start_alive then listening, bound = true, address end
            return "SSH could not listen at <address>:2222. Check the Kobo system log.\nRESULT:1\n"
        elseif listening and bound ~= address then
            return "Tap Stop SSH, then Start SSH to use the current Wi-Fi address.\nRESULT:1\n"
        end
        listening, bound = true, address
        return "SSH is on at " .. address .. ":2222.\nRESULT:0\n"
    elseif action == "stop" or action == "pause" then
        if action == "stop" then marker = true end
        if stop_fails then return "A dedicated SSH process is still running.\nRESULT:1\n" end
        stops = stops + 1
        listening, connected, bound = false, false, nil
        return "SSH is off.\nRESULT:0\n"
    elseif action == "ownership" then
        return (listening and "owned" or "off") .. "\nRESULT:0\n"
    elseif listening and wireless and bound == address then
        return address .. ":2222 " .. (connected and "connected" or "idle") .. "\nRESULT:0\n"
    end
    return "\nRESULT:1\n"
end
-- Background runs end in order when the test lets them; each holds the lock while it runs.
local function finish()
    while #pending > 0 do
        local run = table.remove(pending, 1)
        local output = simulate(run.action)
        if run.path then results[run.path] = output end
    end
end
-- Status checks. `script_time` is how long the script takes; Fern's thread waits that long for each control
-- it runs itself (`waited`). A check in the background answers what was true when it ran, `script_time` later.
local script_time, waited = 0, 0
local checks, check_fails = {}, nil
-- What a check leaves in its files, from the command Fern gave: its status, then the owner without an address.
local function look()
    if check_fails == "no result" then return "sh: a fault\n" end
    local output = simulate("status")
    if output:find("RESULT:1", 1, true) then output = output .. simulate("ownership") end
    return output
end
local function deliver(run)
    if run.done or clock < run.at then return end
    run.done = true
    if check_fails == "never" then return end
    -- The script's last step renames the file it wrote; without that file there is nothing to rename.
    if results[run.part] then results[run.part], results[run.path] = nil, run.output end
end
io.popen = function(command)
    local action = assert(command:match("control%.sh (%a+) "))
    sync_actions[#sync_actions + 1] = action
    waited = waited + script_time
    -- A control made to fail (the menu tests): no change, no output.
    if action == failing then return {read = function() return "\nRESULT:1\n" end, close = function() end} end
    if action ~= "status" and action ~= "ownership" and #pending > 0 then
        -- The screen's thread would be refused, or wait for the lock (a Stop).
        blocked = blocked + 1
        if action ~= "stop" then return {read = function() return refused end, close = function() end} end
        marker = true
        finish()
    end
    local output = simulate(action)
    return {read = function() return output end, close = function() end}
end
-- A background run: the shell returns at once; the script's output appears when it ends.
-- A Stop writes its marker before the lock and then waits for it; anything else is refused.
os.execute = function(command)
    local action = assert(command:match("control%.sh (%a+)"))
    local part, path = command:match("mv (%S+%.part) ([^%s;)]+)")
    if action == "status" then
        if check_fails == "no shell" then return nil end
        local run = {part = part, path = path, output = look(), at = clock + script_time}
        checks[#checks + 1], results[part] = run, ""
        deliver(run)
        return 0
    end
    if action == "stop" then marker = true end
    if #pending > 0 and action ~= "stop" then
        results[path] = refused
    else
        pending[#pending + 1] = {action = action, path = path}
    end
    return 0
end
io.open = function(path)
    for _, run in ipairs(checks) do deliver(run) end
    local output = results[path]
    if output then return {read = function() return output end, close = function() end} end
end
os.remove = function(path) results[path] = nil end
-- A Stop from outside Fern while Fern is open, over the cable or from a computer: control.sh stop, which Fern does not
-- see. Not from Kobo Home, whose software ends when Fern opens.
local function outsideStop()
    marker = true
    if #pending > 0 then pending[#pending + 1] = {action = "stop"} else simulate("stop") end
end
T.patch("2-local-ssh")
patches.autosuspend(timer)
check(holds == 0 and resets == 0, "loading takes no hold and resets no timer")
local function entries(prefix)
    local tabs = sorter:mergeAndSort(prefix, {ssh = {text = "Stock SSH"}})
    local tools = tabs[2]
    check(#tools == 2 and tools[1].id == "ssh" and tools[1].text == "SSH access",
        "SSH access comes first in Tools")
    check(tools[2].id == "other_tool", "the rest of Tools stays")
    return tools[1]
end
local ssh = entries("filemanager")
local other = entries("reader")
check(ssh.sub_item_table[1].enabled_func() and other.sub_item_table[1].enabled_func(),
    "Start is lit in Home and in a book")
check(not sorter:mergeAndSort("unrelated", {}).ssh, "another menu gets no SSH row")

local function runDue()
    round = clock
    -- Every due task, earliest first, so the order never depends on table hashing.
    while true do
        local first, first_at
        for task, at in pairs(tasks) do
            if at <= clock and (not first_at or at < first_at
                    or at == first_at and task_args[task].number < task_args[first].number) then
                first, first_at = task, at
            end
        end
        if not first then return end
        tasks[first] = nil; first(unpack(task_args[first]))
    end
end
-- The next status check, and the moment after it in which Fern reads the answer.
local function advance()
    clock = clock + 5
    runDue()
    clock = clock + 0.2
    runDue()
end

ssh.sub_item_table[1].callback()
check(holds == 1 and ssh.checked_func() and listener:_getTxPackets() == nil,
    "a Start holds the Kobo awake, checks the row and hides the idle network")
timer:_schedule()
check(timer_held and sharing.pause_auto_suspend == nil, "the sleep timer is held for its own call only")
local called = false
manager:afterWifiAction(function() called = true end)
check(called, "a Wi-Fi action keeps Wi-Fi on for a held access")
connected = true
advance()
-- Switching between book and library instances must not stack holds.
other = entries("reader")
check(holds == 1 and other.checked_func(), "a second menu takes no second hold")
connected = false
advance()
check(holds == 0 and resets == 1 and wifi_resets == 2 and other.checked_func(),
    "a client that leaves gives the hold back and restarts both timers")
check(listener:_getTxPackets() == 52 and manager:afterWifiAction() == "stock behavior",
    "without a hold the stock Wi-Fi answers are back")
timer:_schedule()
check(not timer_held, "without a hold the sleep timer runs")
connected = true
advance()
check(holds == 1, "a client that comes back holds again")
other.sub_item_table[2].callback()
check(holds == 0 and resets == 2 and wifi_resets == 4 and stops == 1 and not other.checked_func(),
    "Stop releases the hold, restarts both timers and stops the listener once")

other.sub_item_table[1].callback()
check(holds == 1, "a new Start holds during its grace")
for _ = 1, 18 do advance() end
check(holds == 0 and resets == 3 and other.checked_func(), "grace expires without a client")
listener:onNetworkDisconnected()
check(not other.checked_func() and stops == 2, "a lost connection stops the listener")
wireless = false
other.sub_item_table[1].callback()
check(radio_callback and not other.checked_func(), "without Wi-Fi a Start asks for it and waits")
listener:onSuspend()
wireless = true
radio_callback()
check(not other.checked_func(), "sleep cancels an unfinished Wi-Fi start")
wireless = false
other = entries("reader")
check(other.sub_item_table[1].enabled_func(), "Start stays visible offline")
other.sub_item_table[1].callback()
wireless = true
radio_callback()
check(other.checked_func(), "Start brings Wi-Fi up before starting SSH")
other.sub_item_table[2].callback()

-- Losing the address releases the hold before KOReader reports a disconnect.
for _, shutdown in ipairs({
    function() UI:quit() end,
    function() listener:onSuspend() end,
    function() listener:onNetworkDisconnected() end,
}) do
    wireless = true
    other.sub_item_table[1].callback()
    check(listening and holds == 1, "on, with its grace")
    wireless = false
    advance()
    check(listening and not other.checked_func() and holds == 0,
        "without an address the access shows as off and holds nothing")
    UI:quit(false)
    check(listening, "UI loop interruption must keep the listener available")
    local before = stops
    shutdown()
    check(not listening and stops == before + 1, "shutdown must stop the owned listener")
end

-- From the Tools rows a success shows nothing: the row's check and its
-- value (the address) say it, and the rows redraw. Errors stay until tapped.
local function last() return notices[#notices] end
local menu = { show_parent = { on_screen = true }, redraws = 0 }
function menu:updateItems() self.redraws = self.redraws + 1 end
wireless = true
local count = #notices
other.sub_item_table[1].callback(menu)
check(#notices == count, "a start from the menu shows no notice")
check(menu.redraws == 1 and other.checked_func(), "the rows redraw with the check")
check(other.mandatory_func() == "192.0.2.5:2222", "the SSH access row shows the address")
other.sub_item_table[2].callback(menu)
check(#notices == count and menu.redraws == 2, "a stop from the menu shows no notice")
check(other.mandatory_func() == nil, "no address once stopped")
-- Without the menu or the status bar, a successful Start has a short confirmation.
other.sub_item_table[1].callback()
check(last().text == "SSH is on at 192.0.2.5:2222." and last().timeout == 4, "a confirmation closes itself")
failing = "stop"
other.sub_item_table[2].callback(menu)
check(last().text == "Couldn’t stop local SSH." and last().timeout == nil, "a failed stop stays until tapped")
failing = nil
local before_quiet_stop = #notices
other.sub_item_table[2].callback()
check(#notices == before_quiet_stop and not listening, "a successful Stop is quiet without the status bar")
failing = "start"
other.sub_item_table[1].callback(menu)
check(last().text == "Couldn’t start local SSH." and last().timeout == nil, "a failed start stays until tapped")
failing = nil
wireless = false
local turn_on = manager.turnOnWifiAndWaitForConnection
manager.turnOnWifiAndWaitForConnection = function() return false end
other.sub_item_table[1].callback()
check(last().text:find("Connect the Kobo to Wi-Fi", 1, true) and last().timeout == nil,
    "the Wi-Fi instruction stays until tapped")
manager.turnOnWifiAndWaitForConnection = turn_on
wireless = true
other.sub_item_table[3].callback()
check(last().timeout == 4, "a status answer closes itself")

-- The rows keep the menu open (stock closes it after a callback otherwise,
-- and the feedback would be lost) and show the state in place.
for i = 1, 3 do check(other.sub_item_table[i].keep_menu_open == true, "row " .. i .. " keeps the menu open") end
failing = nil
wireless = true
local status = other.sub_item_table[3]
-- The Wi-Fi refusal above left its failure on the row until the next Start or Stop.
check(status.mandatory_func() == "No Wi-Fi", "a refused Wi-Fi start says No Wi-Fi")
other.sub_item_table[2].callback(menu)
check(status.mandatory_func() == "Off", "status row says Off when stopped")
check(other.sub_item_table[1].enabled_func() and not other.sub_item_table[2].enabled_func(),
    "Start lit and Stop dimmed when off")
count = #notices
other.sub_item_table[1].callback(menu)
check(#notices == count and status.mandatory_func() == "192.0.2.5:2222", "status row shows the address")
check(not other.sub_item_table[1].enabled_func() and other.sub_item_table[2].enabled_func(),
    "Start dimmed and Stop lit when on")
local before = menu.redraws
status.callback(menu)
check(#notices == count and menu.redraws == before + 1, "a status tap in the menu redraws the row, no popup")
other.sub_item_table[2].callback(menu)
-- Starting while Wi-Fi comes up: the row says so, and the menu redraws.
wireless = false
before = menu.redraws
other.sub_item_table[1].callback(menu)
check(status.mandatory_func() == "Starting…" and menu.redraws == before + 1, "Starting… while Wi-Fi comes up")
check(not other.sub_item_table[1].enabled_func(), "Start dimmed while starting")
wireless = true
radio_callback()
check(status.mandatory_func() == "192.0.2.5:2222" and #notices == count, "connected: the address, no popup")
other.sub_item_table[2].callback(menu)
-- A Start outside the menu shows the sign that Stop clears quietly.
local signs, cleared = {}, {}
package.loaded.kobo_status_sign = {
    show = function(spec) signs[#signs + 1] = spec end,
    clear = function(kind) cleared[#cleared + 1] = kind end,
}
other.sub_item_table[1].callback()
check(#notices == count and signs[1] and signs[1].kind == "ssh-on" and signs[1].text == "SSH on"
    and signs[1].detail == "SSH is on at 192.0.2.5:2222.", "started elsewhere: the SSH on sign with the address")
other.sub_item_table[2].callback()
check(#notices == count and #signs == 1 and #cleared == 1 and cleared[1] == "ssh-on",
    "stopped elsewhere: clear the SSH on sign quietly")
failing = "start"
other.sub_item_table[1].callback()
check(#notices == count + 1 and last().timeout == nil, "errors still stay until tapped")
failing = nil
package.loaded.kobo_status_sign = nil

-- The failure path: a start that fails or never gets Wi-Fi shows it on the
-- status row and lights Start again, with no stuck "Starting…".
do
    local status = other.sub_item_table[3]
    local start_row = other.sub_item_table[1]
    if listening then other.sub_item_table[2].callback(menu) end
    local count = #notices
    -- Wi-Fi never comes up: stock gives up without a callback.
    wireless = false
    radio_callback = nil
    other.sub_item_table[1].callback(menu)
    check(status.mandatory_func() == "Starting…" and not start_row.enabled_func(),
        "Starting… while Wi-Fi comes up, Start dimmed")
    local before = menu.redraws
    check(radio_callback, "stock began an asynchronous Wi-Fi attempt")
    for _ = 1, 10 do advance() end
    check(status.mandatory_func() == "No Wi-Fi", "a Wi-Fi wait that runs out says No Wi-Fi")
    check(start_row.enabled_func(), "Start lights again after the Wi-Fi wait runs out")
    check(menu.redraws == before + 1 and #notices == count, "the rows redraw once, no popup")
    -- A late callback after the wait is ignored.
    wireless = true
    if radio_callback then radio_callback() end
    check(not listening and status.mandatory_func() == "No Wi-Fi", "a late Wi-Fi callback starts nothing")
    -- Wi-Fi refused at once, in the menu: the row says it, no popup.
    wireless = false
    local turn_on = manager.turnOnWifiAndWaitForConnection
    manager.turnOnWifiAndWaitForConnection = function() return false end
    other.sub_item_table[1].callback(menu)
    check(status.mandatory_func() == "No Wi-Fi" and start_row.enabled_func() and #notices == count,
        "Wi-Fi refused in the menu: No Wi-Fi on the row, no popup")
    manager.turnOnWifiAndWaitForConnection = turn_on
    -- The control fails: the row says Not started, Start lights, the reason stays until tapped.
    wireless = true
    failing = "start"
    other.sub_item_table[1].callback(menu)
    check(status.mandatory_func() == "Not started" and start_row.enabled_func(),
        "a failed start: Not started, Start lit")
    check(#notices == count + 1 and last().timeout == nil, "the reason stays until tapped")
    failing = nil
    -- The next start clears the failure.
    other.sub_item_table[1].callback(menu)
    check(status.mandatory_func() == "192.0.2.5:2222", "a later start clears the failure")
    other.sub_item_table[2].callback(menu)
    check(status.mandatory_func() == "Off", "a stop clears it too")
    wireless = false
    start_row.callback(menu)
    check(cancel_wait, "the Wi-Fi wait offers cancellation back to its SSH request")
    cancel_wait()
    check(status.mandatory_func() == "Off" and start_row.enabled_func(),
        "cancel puts the visible SSH panel back to its original state")
    radio_callback()
    check(not listening, "a late successful connect after cancellation cannot start SSH")
    start_row.callback(menu)
    local closed_redraws = menu.redraws
    menu.show_parent.on_screen = false
    for _ = 1, 10 do advance() end
    check(menu.redraws == closed_redraws, "a closed panel is never redrawn")
end

-- The Kobo Home rows dispatch to the action that refreshes the native list.
do
    local file = assert(real_open(T.repo .. "/ssh/.local-ssh-native-actions", "r"))
    local actions = {}
    for line in file:lines() do
        if line:match("%S") and not line:match("^%s*#") then
            local label, verb = line:match(
                "^menu_item%s*:%s*main%s*:%s*(.-)%s*:%s*fern_ssh%s*:%s*(%a+):/mnt/onboard/%.adds/local%-ssh/control%.sh%s*$")
            check(label, "each SSH row must dispatch to the native hold-list action")
            actions[#actions + 1] = { label = label, verb = verb }
        end
    end
    file:close()
    check(#actions == 2 and actions[1].label == "▶ Start SSH" and actions[1].verb == "start"
        and actions[2].label == "■ Stop SSH" and actions[2].verb == "stop",
        "the native hold list has both SSH actions")
end

-- A restart that development tooling asks for (the keep flag, exit code 85) keeps the listener
-- for the next Fern to adopt; every other exit or restart still stops it.
local function startOwned()
    wireless = true
    UI._exit_code = nil
    if not listening then other.sub_item_table[1].callback() end
    check(listening and other.checked_func(), "the access is on")
end
startOwned()
sharing.local_ssh_keep_on_restart = true
local before = stops
UI:quit(85)
UI._exit_code = 85 -- as the stock quit records it
UI:quit(nil, true) -- the run loop's implicit quit once the window stack is empty
check(listening and stops == before, "a flagged restart keeps the listener")
UI._exit_code = nil
UI:quit(0)
check(not listening and stops == before + 1, "a flagged exit to Kobo Home still stops it")
startOwned()
UI:quit()
check(not listening and stops == before + 2, "a flagged plain exit still stops it")
sharing.local_ssh_keep_on_restart = nil
startOwned()
UI:quit(85)
check(not listening and stops == before + 3, "a restart without the flag still stops it")

-- Sleep (or a lost connection) stops the access it owns. When it was on, the first
-- connection after the wake starts it again by itself, at the address the network gave
-- this time, with no popup.
local function settle()
    for _ = 1, 3 do
        finish()
        clock = clock + 1
        runDue()
    end
end
local function reconnect(new_address)
    wireless = false
    listener:onNetworkDisconnected()
    stop_fails = false
    address, wireless = new_address, true
    listener:onNetworkConnected()
    runDue()
end
local function wake(new_address)
    reconnect(new_address)
    settle()
end
wireless, address = true, "192.0.2.5"
other.sub_item_table[1].callback()
check(listening and bound == address and other.checked_func(), "on at the first address")
local shown = #notices
listener:onSuspend()
check(not listening and not other.checked_func(), "a sleep stops the access")
wake("192.0.2.6")
check(listening and bound == "192.0.2.6" and other.checked_func(),
    "an access that was on comes back by itself after a wake, at the new address")
check(#notices == shown, "the restart shows no popup")
check(holds == 1, "the restart gives a client the same grace as Start")

-- A listener that sleep could not stop is replaced, not left at the old address.
stop_fails = true
listener:onSuspend()
check(listening and bound == "192.0.2.6", "the sleep could not stop this listener")
wake("192.0.2.7")
check(listening and bound == "192.0.2.7" and other.checked_func(),
    "a listener left at an earlier address is replaced at the new one")

-- Wi-Fi switched off and on again while the access was on brings it back too.
wake("192.0.2.8")
check(listening and bound == "192.0.2.8" and other.checked_func(),
    "Wi-Fi off and on brings the access back")

-- Off before the sleep stays off after it, and a Stop after the sleep wins over the restart.
other.sub_item_table[2].callback()
listener:onSuspend()
wake("192.0.2.9")
check(not listening and not other.checked_func(), "an access that was off stays off after a wake")
other.sub_item_table[1].callback()
listener:onSuspend()
other.sub_item_table[2].callback()
wake("192.0.2.10")
check(not listening and not other.checked_func(), "Stop after the sleep keeps the access off")
listener:onNetworkConnected()
runDue()
check(not listening, "a later connection does not restart a stopped access")

-- The restart waits for no listener on the screen's thread: control.sh start sleeps 1 to 3 s,
-- and page turns and the narration highlight would queue behind it right after a wake.
check(not listening and holds == 0 and #pending == 0, "the access is off and nothing runs")
other.sub_item_table[1].callback()
listener:onSuspend()
local ran = #sync_actions
reconnect("192.0.2.11")
for i = ran + 1, #sync_actions do
    check(sync_actions[i] ~= "start" and sync_actions[i] ~= "resume",
        "the restart does not run the start on the screen's thread")
end
check(not listening and #pending == 1, "the restart runs in the background")
settle()
check(listening and bound == "192.0.2.11" and other.checked_func() and holds == 1,
    "its result is read when the background run ends")

-- A failed start keeps the restart wanted for the next connection.
listener:onSuspend()
start_fails = 1
wake("192.0.2.12")
check(not listening and not other.checked_func(), "a failed restart leaves the access off")
listener:onNetworkConnected()
runDue()
settle()
check(listening and bound == "192.0.2.12", "a failed restart is tried again at the next connection")

-- A Stop made from outside Fern (control.sh stop, which Fern does not see) stays a Stop:
-- before a sleep that comes ahead of the next status poll, and during the sleep.
outsideStop()
check(not listening, "stopped from outside Fern")
listener:onSuspend()
wake("192.0.2.13")
check(not listening and not other.checked_func(), "a Stop from outside Fern before the sleep stays a Stop")
other.sub_item_table[1].callback()
listener:onSuspend()
outsideStop()
wake("192.0.2.14")
check(not listening and not other.checked_func(), "a Stop from outside Fern during the sleep stays a Stop")
other.sub_item_table[1].callback()
listener:onSuspend()
wake("192.0.2.15")
check(listening and bound == "192.0.2.15", "a later Start brings the restart back")

-- Stop tapped in Fern while a restart runs wins once that run ends.
listener:onSuspend()
reconnect("192.0.2.16")
other.sub_item_table[2].callback()
settle()
check(not listening and not other.checked_func(), "Stop during a restart keeps the access off")
check(holds == 0, "no hold is left")

-- A hold taken at the restart always has a poll to release it: here the access was
-- started from outside Fern during the sleep and a client is connected at the wake.
other.sub_item_table[1].callback()
listener:onSuspend()
wireless = false
listener:onNetworkDisconnected()
address, wireless = "192.0.2.17", true
simulate("start")
connected = true
listener:onNetworkConnected()
runDue()
check(listening and holds == 1, "the restart finds the listener on and holds for its client")
connected = false
for _ = 1, 3 do
    clock = clock + 5
    runDue()
end
check(holds == 0, "the hold ends when the client leaves")

-- A sleep or a lost connection during a restart wins once that restart ends: no listener and no
-- hold are left (not even at the address the restart bound), and the restart is still wanted.
local function restarting(new_address)
    listener:onSuspend()
    reconnect(new_address)
    check(#pending == 1 and pending[1].action == "resume" and not listening,
        "one restart runs in the background")
end
check(listening and holds == 0 and blocked == 0, "the access is on, and Fern's thread waited for no lock")
restarting("192.0.2.18")
listener:onSuspend()
settle(); settle()
check(not listening and not other.checked_func() and holds == 0, "a sleep during a restart wins")
wake("192.0.2.19")
check(listening and bound == "192.0.2.19", "after a sleep during a restart, the next connection restarts it")
restarting("192.0.2.20")
wireless = false
listener:onNetworkDisconnected()
settle(); settle()
check(not listening and holds == 0, "a lost connection during a restart wins")
address, wireless = "192.0.2.21", true
listener:onNetworkConnected()
runDue(); settle(); settle()
check(listening and bound == "192.0.2.21", "after Wi-Fi off during a restart, the next connection restarts it")
-- A wake that comes before the restart ends gets its own restart at its address.
restarting("192.0.2.22")
listener:onSuspend()
reconnect("192.0.2.23")
settle(); settle(); settle()
check(listening and bound == "192.0.2.23" and other.checked_func(),
    "a wake before the restart ended gets its own restart")
check(blocked == 0, "a sleep or a lost connection during a restart doesn't wait for it")

-- A Stop from Fern or from outside it during a restart always ends with the access off, whatever
-- the restart's result, and a later connection doesn't restart it.
restarting("192.0.2.24")
other.sub_item_table[2].callback()
settle(); settle()
check(not listening and not other.checked_func() and holds == 0, "Fern's Stop during a restart that works")
other.sub_item_table[1].callback()
restarting("192.0.2.25")
start_fails, start_alive = 1, true
other.sub_item_table[2].callback()
settle(); settle()
start_alive = false
check(not listening and not other.checked_func() and holds == 0,
    "Fern's Stop during a restart that fails and leaves its process")
other.sub_item_table[1].callback()
restarting("192.0.2.26")
outsideStop()
settle(); settle()
check(not listening and not other.checked_func() and holds == 0, "a Stop from outside Fern during a restart")
listener:onNetworkConnected()
runDue(); settle()
check(not listening, "a Stop during a restart stays a Stop")
check(blocked == 0, "Fern's Stop during a restart doesn't wait for it")

-- A Start tapped during a restart isn't refused and doesn't drop the restart: here both fail,
-- and the next connection brings the access back.
other.sub_item_table[1].callback()
restarting("192.0.2.27")
start_fails = 2
other.sub_item_table[1].callback()
settle(); settle()
check(not listening and start_fails == 0, "the Start ran after the restart")
listener:onNetworkConnected()
runDue(); settle()
check(listening and bound == "192.0.2.27", "a Start during a restart keeps the restart wanted")
-- Stop then Start after the restart's run ended but before Fern read its result: the last wins.
restarting("192.0.2.28")
finish()
other.sub_item_table[2].callback()
other.sub_item_table[1].callback()
settle(); settle()
check(listening and bound == "192.0.2.28" and other.checked_func(),
    "a Stop queued for an old run never stops a later Start")
check(blocked == 0, "Fern's Start during a restart doesn't wait for it")

-- Fern exits while a restart runs: it doesn't wait for it, and the access ends stopped.
restarting("192.0.2.29")
ran = #sync_actions
UI:quit()
for i = ran + 1, #sync_actions do
    check(sync_actions[i] == "status" or sync_actions[i] == "ownership", "exit doesn't wait for the restart")
end
finish()
check(not listening and marker, "an exit during a restart leaves the access stopped")
check(blocked == 0, "the exit waited for no lock")

-- A Start or Stop tapped in the open rows during a restart answers as one made at once:
-- the rows redraw with the state and no popup; a failed Start says Not started and its
-- reason stays until tapped.
settle()
wireless = true
menu.show_parent.on_screen = true
other.sub_item_table[1].callback()
settle()
restarting("192.0.2.30")
local count, redraws = #notices, menu.redraws
other.sub_item_table[2].callback(menu)
settle(); settle()
check(not listening and menu.redraws > redraws and #notices == count, "a queued Stop in the rows shows no popup")
other.sub_item_table[1].callback(menu)
settle()
restarting("192.0.2.31")
count, redraws = #notices, menu.redraws
start_fails = 2
other.sub_item_table[1].callback(menu)
settle(); settle()
check(not listening and menu.redraws > redraws, "a queued Start redraws the rows")
check(#notices == count + 1 and notices[#notices].timeout == nil, "its failure stays until tapped")
check(other.sub_item_table[3].mandatory_func() == "Not started", "the status row says Not started")
start_fails = 0
other.sub_item_table[1].callback(menu)
settle()
count = #notices
restarting("192.0.2.32")
other.sub_item_table[1].callback(menu)
settle(); settle()
check(listening and bound == "192.0.2.32" and #notices == count, "a queued Start that works shows no popup")

-- Drive the same enabled gate as the Fern panel before tapping Stop.
local start_row, stop_row, status_row = unpack(other.sub_item_table)
local function tapStop()
    check(stop_row.enabled_func(), "Stop is enabled while a reconnection is pending")
    stop_row.callback(menu)
end
local function disconnect()
    wireless = false
    listener:onNetworkDisconnected()
    check(status_row.mandatory_func() == "Resume pending", "the row shows the pending reconnect")
end
disconnect()
tapStop()
wake("192.0.2.33")
check(not listening and #pending == 0, "Stop before reconnect prevents a restart")

start_row.callback(menu)
restarting("192.0.2.34")
check(status_row.mandatory_func() == "Starting…", "the row shows the in-flight reconnect")
tapStop()
settle(); settle()
check(not listening and status_row.mandatory_func() == "Off", "Stop during a restart shows Off")

start_row.callback(menu)
restarting("192.0.2.35")
start_row.callback(menu)
check(stop_row.enabled_func() and status_row.mandatory_func() == "Starting…",
    "a queued Start is visible and cancellable")
tapStop()
settle(); settle()
check(not listening, "Stop supersedes a queued Start")

start_row.callback(menu)
restarting("192.0.2.36")
local before = #events
settle()
check(events[before + 1] == "FernSSHStatusChanged", "the background reconnect refreshes an open SSH page")
check(listening and status_row.mandatory_func() == "192.0.2.36:2222", "the row shows the new address")

-- ---- The status check, with a script that takes a second to answer: Fern never waits for it.
local function pass(seconds)
    local target = clock + seconds
    while clock < target - 0.001 do
        clock = clock + 0.05
        runDue()
    end
end
-- On or off, with nothing under way. A Start's own grace is over unless `grace` is asked for.
local function begin(on, grace)
    script_time, check_fails, start_fails, stop_fails = 0, nil, 0, false
    wireless, connected, marker = true, false, false
    settle(); settle()
    if stop_row.enabled_func() then stop_row.callback(menu) end
    settle(); settle()
    if on then
        start_row.callback(menu)
        if not grace then pass(95) end
    end
    check(listening == on and (ssh.checked_func() == true) == on and holds == (on and grace and 1 or 0),
        "the scene: " .. (on and "on" or "off"))
    -- An answer Fern is about to read has its file; every other one is gone.
    for _ = 1, 4 do if next(results) then pass(0.05) end end
    check(next(results) == nil, "no check leaves a file behind")
    checks, script_time, waited = {}, 1, 0
end
-- Until the next check has been asked, and not yet answered.
local function untilAsked()
    local asked = #checks
    for _ = 1, 120 do
        if #checks > asked then return true end
        pass(0.05)
    end
    return check(false, "a check runs in the background within 6 s")
end

-- The check every five seconds.
begin(true)
connected = true
pass(5.1)
check(waited == 0, "the check every five seconds: Fern waited " .. waited .. " s for the script")
pass(1.1)
check(holds == 1, "a client that came holds the Kobo awake")
local kept = resets
connected = false
pass(6.2)
check(holds == 0 and resets == kept + 1, "a client that left gives the hold back within one check, and the sleep timer restarts")
connected = true
pass(20)
check(holds == 1 and waited == 0, "a client that stays keeps it")
check(#checks <= 8, "one check every five seconds, not more: " .. #checks)
-- The menu built for the first time, access off.
begin(false)
entries("filemanager")
check(waited == 0, "the first menu: Fern waited " .. waited .. " s for the script")
check(not ssh.checked_func(), "it shows off")
pass(20)
check(#checks == 1 and waited == 0, "with the access off, one check for the menu and no more")
-- The answer finds an access Fern didn't know: the open panel shows it, and its client holds the Kobo awake.
begin(false)
simulate("start")
connected = true
local told = #events
entries("filemanager")
check(#events == told, "nothing to show yet")
pass(1.2)
check(ssh.checked_func() and ssh.mandatory_func() == address .. ":2222" and holds == 1, "the menu's check finds the access")
check(#events == told + 1 and events[#events] == "FernSSHStatusChanged", "and the open panel shows it")
connected = false
pass(6.2)
check(holds == 0, "that hold has its poll too")
told = #events
entries("filemanager")
pass(1.2)
check(#events == told, "an answer that changes nothing draws nothing")
-- Nobody is connected when the menu's check finds the access: the checks go on for a client that comes later.
begin(false)
simulate("start")
entries("filemanager")
pass(1.2)
check(ssh.checked_func() and holds == 0, "the menu's check finds an access without a client")
connected = true
pass(6.2)
check(holds == 1 and waited == 0, "a client that comes later holds the Kobo awake")

-- A menu built while the check of every five seconds runs gets that answer.
begin(true)
wireless = false
untilAsked()
told = #events
entries("filemanager")
pass(1.5)
check(#checks == 1 and #events == told + 1 and not ssh.checked_func(), "the open panel shows what that check found")

-- The sleep timer and the Wi-Fi idle timer come due while a check runs that finds a client. When Fern waited for the
-- script, they decided after its answer; they still do, and once.
timer.task = function(only) timer:_schedule(only) end
for _, case in ipairs({ { true, "a client just came" }, { false, "nobody is there" } }) do
    begin(true)
    local slept, off = {}, {}
    connected = case[1]
    untilAsked()
    decides = function(only) slept[#slept + 1] = { held = timer_held == true, only = only } end
    wifi_decides = function() off[#off + 1] = listener:_getTxPackets() ~= nil end
    timer:_schedule(true)
    listener._scheduleActivityCheck()
    pass(0.8)
    check(#slept == 0 and #off == 0, "both timers wait for the answer: " .. case[2])
    check(listener._activity_check_scheduled == true, "stock can still cancel the Wi-Fi idle timer")
    listener._activity_check_scheduled = nil
    pass(0.5)
    check(#slept == 1 and slept[1].held == case[1] and slept[1].only == true, "then the sleep timer decides once: " .. case[2])
    check(#off == 1 and off[1] == not case[1], "and so does the Wi-Fi idle timer: " .. case[2])
    decides, wifi_decides = nil, nil
end
-- They wait for one check, not for the next ones: a script that never answers doesn't keep the Kobo awake.
begin(true)
check_fails = "never"
untilAsked()
pass(0.05) -- the timer never looks in the moment between two checks
local decided = 0
decides = function() decided = decided + 1 end
timer:_schedule()
local from = clock
while decided == 0 and clock < from + 90 do
    pass(0.05)
    sorter:mergeAndSort("filemanager", {}) -- a new check begins as soon as Fern gives up on this one
end
check(decided == 1 and clock - from < 31, "after 30 s without an answer the sleep timer decides: " .. clock - from)
decides = nil

-- A menu built after a long wait without a task: its check has its full time from now on.
begin(false)
simulate("start")
connected = true
clock = clock + 40
entries("filemanager")
pass(1.2)
check(ssh.checked_func() and holds == 1, "the answer of a check asked after a long wait is read")

-- One check at a time, also when the script takes longer than five seconds.
begin(true)
script_time = 12
connected = true
untilAsked()
entries("reader"); entries("filemanager")
pass(11)
check(#checks == 1 and holds == 0, "no second check while one runs")
pass(1.3)
check(holds == 1 and waited == 0, "its answer counts when it comes")
pass(5)
check(#checks == 2, "the next one follows within five seconds")

-- The 90 seconds of a Start end with the first answer after them, and a client that came by then keeps the hold.
begin(true, true)
pass(88)
check(holds == 1, "the grace of a Start holds")
pass(9)
check(holds == 0, "it ends without a client")
begin(true, true)
pass(80)
connected = true
pass(30)
check(holds == 1, "a client that came in the grace keeps the Kobo awake after it")

-- An answer that was on its way when something else happened never counts.
begin(true)
connected = true
untilAsked()
stop_row.callback(menu)
check(not listening and holds == 0 and not ssh.checked_func(), "Stop asks afresh, at once")
pass(8)
check(holds == 0 and not ssh.checked_func() and #checks == 1, "an old answer after a Stop changes nothing, and no check follows")
begin(false)
entries("filemanager")
start_row.callback(menu)
check(ssh.checked_func() and holds == 1, "Start asks afresh, at once")
pass(1.5)
check(ssh.checked_func() and holds == 1, "an old “off” after a Start changes nothing")
begin(true)
connected = true
untilAsked()
local before_status = waited
status_row.callback(menu)
check(waited > before_status and holds == 1, "a tap on SSH status reads the state now")
for _, way in ipairs({
    { "a sleep", function() listener:onSuspend() end },
    { "a lost connection", function() wireless = false; listener:onNetworkDisconnected() end },
}) do
    local name, leave = way[1], way[2]
    begin(true)
    connected = true
    untilAsked()
    ran = #sync_actions
    leave()
    check(table.concat(sync_actions, " ", ran + 1):find("^pause status") and #sync_actions - ran <= 3,
        name .. " runs what it ran before, and no more: " .. table.concat(sync_actions, " ", ran + 1))
    check(not listening and holds == 0, name .. " stops the access")
    pass(8)
    check(holds == 0 and not ssh.checked_func() and status_row.mandatory_func() == "Resume pending" and #checks == 1,
        "an old answer after " .. name .. " takes no hold")
    -- The same while a restart runs, whose own end reads the state.
    begin(true)
    restarting("192.0.2.40")
    checks = {}
    simulate("start")
    connected = true
    entries("filemanager")
    leave()
    pass(2)
    check(#checks == 1 and holds == 0, "an old answer after " .. name .. " during a restart takes no hold")
    settle(); settle()
    -- The menu's check is still on its way, and Fern knows of no access: it doesn't wait for the answer.
    begin(false)
    simulate("start")
    connected = true
    entries("filemanager")
    leave()
    check(waited == 0, name .. " doesn't wait for the menu's check")
    pass(8)
    check(not listening and holds == 0 and not ssh.checked_func(), "an access that check finds after " .. name .. " is stopped")
    -- And one that finds none stops nothing.
    begin(false)
    entries("filemanager")
    ran = #sync_actions
    leave()
    pass(8)
    check(#sync_actions == ran and status_row.mandatory_func() == "Off", "an access that was off stays off after " .. name)
    -- Wi-Fi is back before the answer, at the old address or at a new one: no later connection would restart the access.
    local function backBefore(new_address, off)
        begin(false)
        if not off then simulate("start"); connected = true end
        entries("filemanager")
        leave()
        pass(0.3)
        address, wireless = new_address, true
        listener:onNetworkConnected()
        pass(0.2)
        check(#checks == 1 and waited == 0 and #pending == 0, name .. ", Wi-Fi back: nothing happens before the answer")
        ran = #sync_actions
    end
    for _, new_address in ipairs({ address, "192.0.2.50" }) do
        backBefore(new_address)
        pass(1)
        check(sync_actions[ran + 1] == "pause" and not listening and holds == 0, "the answer after " .. name .. " still stops the access")
        check(table.concat(sync_actions, " ", ran + 1) == "pause status ownership",
            "one stop and one read of the state on Fern's thread: " .. table.concat(sync_actions, " ", ran + 1))
        check(#pending == 1 and pending[1].action == "resume", "and it restarts in the background, as Wi-Fi is back")
        settle()
        check(listening and bound == new_address and ssh.checked_func() and holds == 1,
            "after " .. name .. " with Wi-Fi back before the answer, SSH is on at " .. new_address)
        script_time = 0
        pass(95)
        check(listening and holds == 0, "without a client its hold ends with the grace")
        listener:onNetworkConnected()
        pass(1)
        check(#pending == 0, "and a later connection restarts nothing")
    end
    -- The stop fails and SSH still answers at the address: the same one read says so, and nothing is left to restart.
    backBefore(address)
    stop_fails = true
    pass(1)
    check(table.concat(sync_actions, " ", ran + 1) == "pause status" and #pending == 0 and listening and ssh.checked_func()
        and status_row.mandatory_func() == address .. ":2222", "a listener that didn't stop shows as on, without a restart")
    -- What was stopped or off stays so.
    backBefore(address)
    outsideStop()
    pass(1); settle(); settle()
    check(not listening and holds == 0 and status_row.mandatory_func() == "Off", "a Stop from outside Fern before that answer stays a Stop")
    backBefore(address)
    stop_row.callback(menu)
    pass(1); settle(); settle()
    check(not listening and holds == 0 and status_row.mandatory_func() == "Off", "a Stop before that answer stays a Stop")
    backBefore(address, true)
    pass(1); settle()
    check(#sync_actions == ran and not listening and status_row.mandatory_func() == "Off", "an access that was off isn't started")
    -- Another one of either before the answer: the access waits for the connection after it.
    for _, again in ipairs({ function() listener:onSuspend() end, function() listener:onNetworkDisconnected() end }) do
        backBefore(address)
        again() -- a sleep begins with Wi-Fi still on
        pass(1); settle()
        check(not listening and holds == 0 and #pending == 0 and status_row.mandatory_func() == "Resume pending",
            "gone again before that answer: no restart on the way to sleep")
        listener:onNetworkConnected()
        pass(0.1); settle()
        check(listening and ssh.checked_func(), "the next connection brings it back")
    end
end
-- A Stop or a Start tapped while a restart runs waits for it, but what a check found before the tap doesn't count.
for _, tap in ipairs({ { "Stop", stop_row }, { "Start", start_row } }) do
    begin(true)
    restarting("192.0.2.41")
    checks, waited, script_time = {}, 0, 1
    simulate("start")
    connected = true
    entries("filemanager")
    tap[2].callback(menu)
    pass(1.5)
    check(#checks == 1 and holds == 0 and not ssh.checked_func() and waited == 0,
        "an old answer after a " .. tap[1] .. " during a restart changes nothing")
    settle(); settle()
end
-- Nor does one from before that Stop's own run began.
begin(true)
restarting("192.0.2.42")
stop_row.callback(menu)
checks, script_time = {}, 3
simulate("start")
connected = true
entries("filemanager")
local restart = table.remove(pending, 1)
results[restart.path] = "SSH is on at 192.0.2.42:2222.\nRESULT:0\n" -- the restart ends, and the Stop begins
pass(3.5)
check(#pending == 1 and pending[1].action == "stop" and holds == 0 and not ssh.checked_func(),
    "an old answer while the Stop runs changes nothing")
settle(); settle()
check(not listening, "and the Stop stops the access")
-- A sleep or a lost connection while that Stop runs has nothing more to stop, and what a check found before doesn't count.
for _, leave in ipairs({ function() listener:onSuspend() end, function() listener:onNetworkDisconnected() end }) do
    begin(true)
    restarting("192.0.2.43")
    stop_row.callback(menu)
    checks, script_time = {}, 1
    simulate("start")
    connected = true
    entries("filemanager")
    leave()
    pass(1.5)
    check(#checks == 1 and holds == 0 and not ssh.checked_func(), "an old answer after a sleep during a Stop takes no hold")
    settle(); settle()
end
-- Exit.
begin(true)
untilAsked()
UI:quit()
check(not listening, "an exit stops the access")
check(next(results) == nil, "and leaves no file behind")
pass(8)
check(holds == 0 and next(results) == nil, "nor does the check that was on its way")
begin(false)
simulate("start")
entries("filemanager")
UI:quit()
check(not listening, "an exit stops an access that the menu's check was about to find")
begin(true)
untilAsked()
sharing.local_ssh_keep_on_restart = true
UI:quit(85)
sharing.local_ssh_keep_on_restart = nil
check(listening and waited == 0 and next(results) == nil, "a restart that keeps the listener keeps it, and leaves no file")

-- No answer: the hold ends, the access isn't forgotten, and the next check brings both back.
begin(true)
connected = true
pass(7)
check(holds == 1, "a client holds")
check_fails = "never"
pass(40)
check(holds == 0 and waited == 0, "a check that never answers holds the Kobo awake for 30 s at most")
check(stop_row.enabled_func(), "Stop can still be tapped")
check_fails = nil
pass(36)
check(holds == 1 and ssh.checked_func(), "the next answer takes the hold again")
-- An answer after Fern gave up on it.
begin(true)
connected = true
untilAsked()
checks[1].at = clock + 33
pass(31)
connected = false
pass(8)
check(holds == 0 and next(results) == nil, "an answer after 30 s is not read, and its file is gone")
-- Without the background, Fern asks as it did before: a client never loses its hold over that. The log says so once.
check(#warnings == 0, "no line in the log while the background works")
for _, reason in ipairs({ "no shell", "no result" }) do
    begin(true)
    connected = true
    check_fails = reason
    pass(7)
    check(holds == 1 and waited > 0, "a check that can't run in the background is asked directly: " .. reason)
    connected = false
    pass(8)
    check(holds == 0, "and releases as well: " .. reason)
end
check(#warnings == 1 and warnings[1]:find("Local SSH: the status check didn't start in the background", 1, true),
    "one line in the log for all of them: " .. table.concat(warnings, " | "))
begin(false)

-- ---- The command itself, in a real shell: Fern's words, a script that takes a moment, and what is left after it.
do
    local folder = T.folder()
    local function put(name, text)
        local file = assert(real_open(folder .. "/" .. name, "w"))
        file:write(text)
        file:close()
    end
    -- The commands of the check, and no other: this Kobo's firmware has no `timeout`. Fern's command names its path,
    -- the one of control.sh; Fern's own leads nowhere here.
    local script = assert(real_open(T.repo .. "/ssh/control.sh"))
    local control_path = assert(script:read("*a"):match("\n(PATH=%S+\nexport PATH\n)"), "control.sh sets its path")
    script:close()
    local function found(name)
        local pipe = real_popen("command -v " .. name)
        local path = pipe:read("*l")
        pipe:close()
        return assert(path and path:match("^/.*"), name .. " is missing on this computer")
    end
    T.run("mkdir " .. T.quote(folder .. "/bin"))
    for _, name in ipairs({ "sleep", "mv" }) do
        T.run("ln -s " .. T.quote(found(name)) .. " " .. T.quote(folder .. "/bin/" .. name))
    end
    local python = found("python3")
    -- A session of its own, as the Kobo's setsid gives. Its number is noted: every process of the check is in it.
    put("bin/setsid", "#!/bin/sh\nexec " .. python .. " -I -S -c 'import os, sys; os.setsid(); "
        .. "print(os.getpid(), file=open(sys.argv[1], \"a\")); os.execvp(sys.argv[2], sys.argv[2:])' "
        .. folder .. "/sessions \"$@\"\n")
    put("python3", "#!/bin/sh\necho limit >>" .. folder .. "/limits\nexec " .. python .. " \"$@\"\n")
    T.run("chmod +x " .. T.quote(folder .. "/bin/setsid") .. " " .. T.quote(folder .. "/python3"))
    -- The gate holds the script until the test opens it. Its process number is noted first.
    put("control.sh", ([[
echo $$ >>"%s/pids"
while [ -d "%s" ] && [ ! -e "%s/gate" ]; do sleep 0.02; done
. "%s/answer"
]]):gsub("%%s", folder))
    -- What hangs is a program the script runs, and one that takes no polite signal.
    put("hangs.sh", ([[
trap "" TERM HUP INT
echo $$ >>"%s/pids"
while [ -d "%s" ]; do sleep 0.05; done
]]):gsub("%%s", folder))
    local shell, limit
    local function here(text)
        local from, to = text:find(control_path, 1, true)
        if from then text = text:sub(1, from - 1) .. "PATH=" .. folder .. "/bin\nexport PATH\n" .. text:sub(to + 1) end
        return (text:gsub("/tmp/local%-ssh%-status", folder .. "/status"):gsub("/mnt/onboard/%.adds/local%-ssh", folder)
            :gsub("/usr/bin/python3", folder .. "/python3"):gsub("/bin/sh", shell):gsub("sleep 30", "sleep " .. limit))
    end
    local tries = 400
    local function until_(what, message)
        for _ = 1, tries do
            if what() then return check(true, message) end
            real_execute("sleep 0.02")
        end
        tries = 20 -- the rest doesn't take long to fail too
        check(false, message)
    end
    local function text(name)
        local file = real_open(folder .. "/" .. name)
        local content = file and file:read("*a") or ""
        if file then file:close() end
        return content
    end
    local function there(name) return text(name) ~= "" end
    local function files()
        local pipe = real_popen("ls " .. T.quote(folder) .. " | grep -c '^status'")
        local count = tonumber(pipe:read("*a"))
        pipe:close()
        return count
    end
    -- The script and what it runs, by number; and whatever is left in the check's own session, its watchdog too.
    local function alive()
        for pid in text("pids"):gmatch("%d+") do
            if running(pid) then return true end
        end
        for pid in text("sessions"):gmatch("%d+") do
            if running(-pid) then return true end
        end
        return false
    end
    local mock_execute, mock_open, mock_remove = os.execute, io.open, os.remove
    local function shellExecute(command)
        if not command:find("control.sh status", 1, true) then return mock_execute(command) end
        checks[#checks + 1] = {done = true}
        -- A program keeps ignoring what its parent ignored: the check doesn't depend on a polite signal.
        return real_execute("trap '' TERM; PATH=" .. folder .. "/nowhere " .. shell .. " -c " .. T.quote(here(command)))
    end
    local function is_status(path) return path:find("/tmp/local-ssh-status", 1, true) end
    local function shellOpen(path, mode)
        if is_status(path) then return real_open(here(path), mode) end
        return mock_open(path)
    end
    local function shellRemove(path)
        if is_status(path) then return real_remove(here(path)) end
        return mock_remove(path)
    end
    local function standIns() os.execute, io.open, os.remove = mock_execute, mock_open, mock_remove end
    local function scene(answer)
        until_(function() return not alive() end, "nothing runs from the scene before")
        status_row.callback(menu) -- a check of the scene before is forgotten in the real folder
        standIns()
        begin(false)
        os.execute, io.open, os.remove = shellExecute, shellOpen, shellRemove
        simulate("start")
        put("answer", answer)
        for _, name in ipairs({ "gate", "pids", "sessions", "limits" }) do real_remove(folder .. "/" .. name) end
        entries("filemanager")
        check(files() == 1, "the check's file is there as soon as Fern goes on")
        until_(function() return there("pids") end, "the script runs")
    end
    local ON = 'case $1 in status) echo "192.0.2.5:2222 connected" ;; esac\n'

    -- The Kobo's shell is BusyBox ash, and dash is closest to it.
    local shells = { "/bin/sh" }
    if real_execute("[ -x /bin/dash ]") == 0 then shells[2] = "/bin/dash" end
    for _, name in ipairs(shells) do
        shell, limit = name, "30"
        scene(ON)
        check(not there("gate") and alive() and waited == 0, "Fern goes on while the script runs")
        pass(1)
        check(not ssh.checked_func() and waited == 0, "no answer yet")
        put("gate", "open")
        until_(function() pass(0.05); return ssh.checked_func() end, "its answer is read")
        check(ssh.mandatory_func() == "192.0.2.5:2222" and holds == 1 and waited == 0, "the address and the client")
        until_(function() return not alive() end, "the check ends, and its watchdog with it")
        check(files() == 0 and not there("limits"), "no file is left, and nothing had to be ended")

        -- Without an address, however the script ends: who owns the listener.
        for _, code in ipairs({ 1, 2 }) do
            scene("case $1 in status) exit " .. code .. " ;; ownership) echo owned ;; esac\n")
            put("gate", "open")
            until_(function() pass(0.05); return status_row.mandatory_func() == "No address" end,
                "a listener without an address, after a result of " .. code)
            check(holds == 0 and waited == 0 and files() == 0, "two answers in one check")
        end

        -- An exit while it runs: it ends by itself, and its file doesn't come back.
        scene(ON)
        UI:quit()
        check(files() == 0, "an exit leaves no file")
        put("gate", "open")
        until_(function() return not alive() end, "the check ends")
        check(files() == 0, "a check that ends after the exit leaves no file")
        pass(1)
        check(holds == 0, "and takes no hold")
    end

    -- A program of the script that hangs: at the limit nothing of the check is left, also when it hangs in the
    -- second question. One limit covers both.
    limit = "1"
    scene('case $1 in status) exit 1 ;; esac\n"' .. shell .. '" "' .. folder .. '/hangs.sh"\n')
    put("gate", "open")
    until_(function() return select(2, text("pids"):gsub("%d+", "")) == 3 end, "it hangs in the second question")
    tries = math.max(tries, 100) -- also after a failure longer than the limit
    until_(function() return not alive() end, "the script, what hangs in it and the watchdog are gone at the limit")
    check(text("limits") == "limit\n" and waited == 0, "the limit ended it, once")
    pass(31)
    check(files() == 0 and holds == 0 and not ssh.checked_func(), "it counts as no answer, and leaves no file")
    until_(function() return not alive() end, "nothing runs at the end")
    -- Without setsid nothing starts in the background, and Fern asks directly.
    real_remove(folder .. "/bin/setsid")
    status_row.callback(menu)
    waited = 0
    script_time = 1
    connected = true
    entries("filemanager")
    check(waited == 1 and holds == 1 and files() == 0, "without setsid Fern asks directly")
    standIns()
end

io.open, io.popen, os.execute, os.remove = real_open, real_popen, real_execute, real_remove
T.finish()
