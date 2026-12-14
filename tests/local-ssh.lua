local root = assert(arg[1])

-- control.sh itself, run by the host's POSIX shell with the Kobo parts stubbed (the lock, the
-- address, the listener). A Stop counts before the lock, waits for a control in progress and
-- wins over it: a restart that binds after a Stop at Kobo Home, or a start Fern queued.
do
    local function read(path)
        local file = io.open(path)
        if not file then return nil end
        local text = file:read("*a")
        file:close()
        return text
    end
    local function write(path, text)
        local file = assert(io.open(path, "w"))
        file:write(text)
        file:close()
    end
    local shell = io.popen("command -v dash || echo /bin/sh"):read("*l")
    local dir = io.popen("mktemp -d"):read("*l")
    write(dir .. "/stubs.sh", (([[
id() { echo 0; }
flock() { mkdir "$T/lock" 2>/dev/null || return 1; trap 'rmdir "$T/lock"' EXIT; }
wifi_address() { echo "wlan0 $(cat "$T/address")"; }
listening() { [ "$(cat "$T/bound" 2>/dev/null)" = "$2" ]; }
all_pids() { if [ -e "$T/bound" ]; then echo 1; fi; }
stop_server() { rm -f "$T/bound"; echo "SSH is off. Its listener and connections are closed."; }
start_server() {
    link=$(wifi_address)
    address=${link#* }
    if listening x "$address"; then echo "SSH is on at $address:$port."; return; fi
    [ ! -e "$T/bound" ] || fail "Tap Stop SSH, then Start SSH to use the current Wi-Fi address."
    echo "$address" >"$T/bound"
    while [ -e "$T/gate" ]; do sleep 0.05; done
    echo "SSH is on at $address:$port."
}
]]):gsub("%$T", dir)))
    local source = assert(read(root .. "/../ssh/control.sh"))
    local hook = source:find('\ncase "${1:-}" in start|', 1, true)
    assert(hook, "control.sh's action check")
    source = source:sub(1, hook) .. ". " .. dir .. "/stubs.sh\n" .. source:sub(hook + 1)
    local state
    source, state = source:gsub("\nstate=/home/root/%.local%-ssh\n", "\nstate=" .. dir .. "/state\n")
    assert(state == 1, "control.sh's state folder")
    write(dir .. "/control.sh", source)
    local marker, bound = dir .. "/state/stopped", dir .. "/bound"
    local function control(action, name)
        local command = ("%s %s/control.sh %s >%s/%s.out 2>&1; echo $? >%s/%s.status")
            :format(shell, dir, action, dir, name or action, dir, name or action)
        if name then os.execute("(" .. command .. ") </dev/null >/dev/null 2>&1 &"); return end
        os.execute(command)
        return tonumber(read(dir .. "/" .. action .. ".status")), read(dir .. "/" .. action .. ".out")
    end
    local function waitFor(...)
        for _ = 1, 200 do
            for _, path in ipairs({...}) do
                if read(path) then return true end
            end
            os.execute("sleep 0.05")
        end
    end
    local function finished(name)
        assert(waitFor(dir .. "/" .. name .. ".status"), name .. " ends")
        return tonumber(read(dir .. "/" .. name .. ".status"))
    end
    write(dir .. "/address", "192.0.2.5\n")
    -- The actions one after another, as before.
    assert(control("stop") == 0 and read(marker), "Stop writes its marker")
    assert(control("resume") == 3 and not read(bound), "a restart obeys a Stop")
    assert(control("pause") == 0 and control("resume") == 3, "a pause is not a Stop")
    assert(control("start") == 0 and not read(marker) and read(bound) == "192.0.2.5\n", "Start clears it")
    local status, output = control("resume")
    assert(status == 0 and output == "SSH is on at 192.0.2.5:2222.\n", output)
    write(dir .. "/address", "192.0.2.6\n")
    assert(control("resume") == 0 and read(bound) == "192.0.2.6\n", "a stale listener makes way")
    -- Kobo Home's Stop while Fern's restart holds the lock with its listener bound.
    assert(control("pause") == 0)
    for _, action in ipairs({"resume", "start"}) do
        write(dir .. "/gate", "")
        control(action, "run")
        assert(waitFor(bound), action .. " binds")
        control("stop", "home")
        waitFor(marker, dir .. "/home.status")
        os.execute("sleep 0.2")
        os.remove(dir .. "/gate")
        local ran, stopped = finished("run"), finished("home")
        assert(stopped == 0, "a Stop during " .. action .. " waits for it instead of failing")
        assert(not read(bound) and read(marker), "a Stop during " .. action .. " ends with the access off")
        assert(ran == (action == "resume" and 3 or 0), "the restart reports the Stop it obeyed")
        for _, name in ipairs({"run", "home"}) do
            os.remove(dir .. "/" .. name .. ".status")
            os.remove(dir .. "/" .. name .. ".out")
        end
    end
    os.execute("rm -rf '" .. dir .. "'")
    print("control.sh: a Stop counts before the lock, waits for a control in progress and wins over it.")
end

local patches, tasks, notices, events = {}, {}, {}, {}
local clock, holds, resets, stops, wifi_resets = 0, 0, 0, 0, 0
local listening, connected, wireless = false, false, true
-- The listener binds one address (control.sh -p address:port); a wake can bring a new one.
local address, bound, stop_fails = "192.0.2.5", nil, false
-- control.sh's Stop marker (written by stop, removed by start), runs on Fern's thread,
-- background runs not yet finished, their result files, and starts made to fail.
local marker, sync_actions, pending, results, start_fails = false, {}, {}, {}, 0
local radio_callback, cancel_wait, timer_held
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
    assert(not items.ssh, "stock SSH must be removed before sorting")
    return {{id = "main"}, {id = "tools", {id = "other_tool"}}}
end}
local listener = {
    onSuspend = function() end,
    onNetworkConnected = function() end,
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
    show = function(_, item) notices[#notices + 1] = item end,
    broadcastEvent = function(_, event) events[#events + 1] = event end,
    isWidgetShown = function(_, widget) return widget ~= nil and widget.on_screen == true end,
    scheduleIn = function(_, delay, task) tasks[task] = clock + delay end,
    nextTick = function(_, task) tasks[task] = clock end,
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
package.loaded["ui/event"] = {new = function(_, name) return name end}
package.loaded["ui/time"] = {s = function(seconds) return seconds end}
package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/infomessage"] = {new = function(_, item) return item end}
G_reader_settings = {isTrue = function(_, k) assert(k == "auto_disable_wifi"); return true end}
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
io.popen = function(command)
    local action = assert(command:match("control%.sh (%a+) "))
    sync_actions[#sync_actions + 1] = action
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
    local path = command:match("; mv %S+ ([^%s)]+)%)")
    if action == "stop" then marker = true end
    if #pending > 0 and action ~= "stop" then
        results[path] = refused
    else
        pending[#pending + 1] = {action = action, path = path}
    end
    return 0
end
io.open = function(path)
    local output = results[path]
    if output then return {read = function() return output end, close = function() end} end
end
os.remove = function(path) results[path] = nil end
-- Kobo Home's Stop (NickelMenu runs control.sh stop, which Fern does not see).
local function homeStop()
    marker = true
    if #pending > 0 then pending[#pending + 1] = {action = "stop"} else simulate("stop") end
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
    -- Every due task, earliest first, so the order never depends on table hashing.
    while true do
        local first, first_at
        for task, at in pairs(tasks) do
            if at <= clock and (not first_at or at < first_at) then first, first_at = task, at end
        end
        if not first then return end
        tasks[first] = nil; first()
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

-- From the Tools rows a success shows nothing: the row's check and its
-- value (the address) say it, and the rows redraw. Errors stay until tapped.
local function last() return notices[#notices] end
local menu = { show_parent = { on_screen = true }, redraws = 0 }
function menu:updateItems() self.redraws = self.redraws + 1 end
wireless = true
local count = #notices
other.sub_item_table[1].callback(menu)
assert(#notices == count, "a start from the menu shows no notice")
assert(menu.redraws == 1 and other.checked_func(), "the rows redraw with the check")
assert(other.mandatory_func() == "192.0.2.5:2222", "the SSH access row shows the address")
other.sub_item_table[2].callback(menu)
assert(#notices == count and menu.redraws == 2, "a stop from the menu shows no notice")
assert(other.mandatory_func() == nil, "no address once stopped")
-- Without the menu or the status bar, a successful Start has a short confirmation.
other.sub_item_table[1].callback()
assert(last().text == "SSH is on at 192.0.2.5:2222." and last().timeout == 4, "a confirmation closes itself")
failing = "stop"
other.sub_item_table[2].callback(menu)
assert(last().text == "Couldn’t stop local SSH." and last().timeout == nil, "a failed stop stays until tapped")
failing = nil
local before_quiet_stop = #notices
other.sub_item_table[2].callback()
assert(#notices == before_quiet_stop and not listening, "a successful Stop is quiet without the status bar")
failing = "start"
other.sub_item_table[1].callback(menu)
assert(last().text == "Couldn’t start local SSH." and last().timeout == nil, "a failed start stays until tapped")
failing = nil
wireless = false
local turn_on = manager.turnOnWifiAndWaitForConnection
manager.turnOnWifiAndWaitForConnection = function() return false end
other.sub_item_table[1].callback()
assert(last().text:find("Connect the Kobo to Wi-Fi", 1, true) and last().timeout == nil,
    "the Wi-Fi instruction stays until tapped")
manager.turnOnWifiAndWaitForConnection = turn_on
wireless = true
other.sub_item_table[3].callback()
assert(last().timeout == 4, "a status answer closes itself")
print("SSH from the menu shows its state on the row; errors stay until tapped; other answers close after 4 s.")

-- The rows keep the menu open (stock closes it after a callback otherwise,
-- and the feedback would be lost) and show the state in place.
for i = 1, 3 do assert(other.sub_item_table[i].keep_menu_open == true, "row " .. i .. " keeps the menu open") end
failing = nil
wireless = true
local status = other.sub_item_table[3]
-- The Wi-Fi refusal above left its failure on the row until the next Start or Stop.
assert(status.mandatory_func() == "No Wi-Fi", "a refused Wi-Fi start says No Wi-Fi")
other.sub_item_table[2].callback(menu)
assert(status.mandatory_func() == "Off", "status row says Off when stopped")
assert(other.sub_item_table[1].enabled_func() and not other.sub_item_table[2].enabled_func(),
    "Start lit and Stop dimmed when off")
count = #notices
other.sub_item_table[1].callback(menu)
assert(#notices == count and status.mandatory_func() == "192.0.2.5:2222", "status row shows the address")
assert(not other.sub_item_table[1].enabled_func() and other.sub_item_table[2].enabled_func(),
    "Start dimmed and Stop lit when on")
local before = menu.redraws
status.callback(menu)
assert(#notices == count and menu.redraws == before + 1, "a status tap in the menu redraws the row, no popup")
other.sub_item_table[2].callback(menu)
-- Starting while Wi-Fi comes up: the row says so, and the menu redraws.
wireless = false
before = menu.redraws
other.sub_item_table[1].callback(menu)
assert(status.mandatory_func() == "Starting…" and menu.redraws == before + 1, "Starting… while Wi-Fi comes up")
assert(not other.sub_item_table[1].enabled_func(), "Start dimmed while starting")
wireless = true
radio_callback()
assert(status.mandatory_func() == "192.0.2.5:2222" and #notices == count, "connected: the address, no popup")
other.sub_item_table[2].callback(menu)
-- A Start outside the menu shows the sign that Stop clears quietly.
local signs, cleared = {}, {}
package.loaded.kobo_status_sign = {
    show = function(spec) signs[#signs + 1] = spec end,
    clear = function(kind) cleared[#cleared + 1] = kind end,
}
other.sub_item_table[1].callback()
assert(#notices == count and signs[1] and signs[1].kind == "ssh-on" and signs[1].text == "SSH on"
    and signs[1].detail == "SSH is on at 192.0.2.5:2222.", "started elsewhere: the SSH on sign with the address")
other.sub_item_table[2].callback()
assert(#notices == count and #signs == 1 and #cleared == 1 and cleared[1] == "ssh-on",
    "stopped elsewhere: clear the SSH on sign quietly")
failing = "start"
other.sub_item_table[1].callback()
assert(#notices == count + 1 and last().timeout == nil, "errors still stay until tapped")
failing = nil
package.loaded.kobo_status_sign = nil
print("SSH rows keep the menu open and show Off, Starting…, the address; elsewhere a sign; errors stay.")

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
    assert(status.mandatory_func() == "Starting…" and not start_row.enabled_func())
    local before = menu.redraws
    assert(radio_callback, "stock began an asynchronous Wi-Fi attempt")
    for _ = 1, 10 do advance() end
    assert(status.mandatory_func() == "No Wi-Fi", "a Wi-Fi wait that runs out says No Wi-Fi")
    assert(start_row.enabled_func(), "Start lights again after the Wi-Fi wait runs out")
    assert(menu.redraws == before + 1 and #notices == count, "the rows redraw once, no popup")
    -- A late callback after the wait is ignored.
    wireless = true
    if radio_callback then radio_callback() end
    assert(not listening and status.mandatory_func() == "No Wi-Fi", "a late Wi-Fi callback starts nothing")
    -- Wi-Fi refused at once, in the menu: the row says it, no popup.
    wireless = false
    local turn_on = manager.turnOnWifiAndWaitForConnection
    manager.turnOnWifiAndWaitForConnection = function() return false end
    other.sub_item_table[1].callback(menu)
    assert(status.mandatory_func() == "No Wi-Fi" and start_row.enabled_func() and #notices == count,
        "Wi-Fi refused in the menu: No Wi-Fi on the row, no popup")
    manager.turnOnWifiAndWaitForConnection = turn_on
    -- The control fails: the row says Not started, Start lights, the reason stays until tapped.
    wireless = true
    failing = "start"
    other.sub_item_table[1].callback(menu)
    assert(status.mandatory_func() == "Not started" and start_row.enabled_func(), "a failed start: Not started, Start lit")
    assert(#notices == count + 1 and last().timeout == nil, "the reason stays until tapped")
    failing = nil
    -- The next start clears the failure.
    other.sub_item_table[1].callback(menu)
    assert(status.mandatory_func() == "192.0.2.5:2222", "a later start clears the failure")
    other.sub_item_table[2].callback(menu)
    assert(status.mandatory_func() == "Off", "a stop clears it too")
    wireless = false
    start_row.callback(menu)
    assert(cancel_wait, "the Wi-Fi wait offers cancellation back to its SSH request")
    cancel_wait()
    assert(status.mandatory_func() == "Off" and start_row.enabled_func(),
        "cancel puts the visible SSH panel back to its original state")
    radio_callback()
    assert(not listening, "a late successful connect after cancellation cannot start SSH")
    start_row.callback(menu)
    local closed_redraws = menu.redraws
    menu.show_parent.on_screen = false
    for _ = 1, 10 do advance() end
    assert(menu.redraws == closed_redraws, "a closed panel is never redrawn")
end
print("SSH failure path: the status row says No Wi-Fi or Not started, Start lights again, nothing stays on Starting….")

-- The Kobo Home rows dispatch to the action that refreshes the native list.
do
    local file = assert(real_open(root .. "/../ssh/.local-ssh-native-actions", "r"))
    local actions = {}
    for line in file:lines() do
        if line:match("%S") and not line:match("^%s*#") then
            local label, verb = line:match(
                "^menu_item%s*:%s*main%s*:%s*(.-)%s*:%s*fern_ssh%s*:%s*(%a+):/mnt/onboard/%.adds/local%-ssh/control%.sh%s*$")
            assert(label, "each SSH row must dispatch to the native hold-list action")
            actions[#actions + 1] = { label = label, verb = verb }
        end
    end
    file:close()
    assert(#actions == 2 and actions[1].label == "▶ Start SSH" and actions[1].verb == "start"
        and actions[2].label == "■ Stop SSH" and actions[2].verb == "stop", "the native hold list has both SSH actions")
end
print("Fern tab SSH rows use the native hold-list action and the existing control script.")

-- A restart that development tooling asks for (the keep flag, exit code 85) keeps the listener
-- for the next Fern to adopt; every other exit or restart still stops it.
local function startOwned()
    wireless = true
    UI._exit_code = nil
    if not listening then other.sub_item_table[1].callback() end
    assert(listening and other.checked_func())
end
startOwned()
sharing.local_ssh_keep_on_restart = true
local before = stops
UI:quit(85)
UI._exit_code = 85 -- as the stock quit records it
UI:quit(nil, true) -- the run loop's implicit quit once the window stack is empty
assert(listening and stops == before, "a flagged restart keeps the listener")
UI._exit_code = nil
UI:quit(0)
assert(not listening and stops == before + 1, "a flagged exit to Kobo Home still stops it")
startOwned()
UI:quit()
assert(not listening and stops == before + 2, "a flagged plain exit still stops it")
sharing.local_ssh_keep_on_restart = nil
startOwned()
UI:quit(85)
assert(not listening and stops == before + 3, "a restart without the flag still stops it")
print("SSH keeps its listener only across a restart that sets the keep flag.")

-- Sleep (or a lost connection) stops the access it owns. When it was on, the first
-- connection after the wake starts it again by itself, at the address the network gave
-- this time, with no popup (seen on the Kobo 2026-12-11: Stop and Start by hand were needed).
local function runDue()
    for task, at in pairs(tasks) do
        if at <= clock then tasks[task] = nil; task(); return runDue() end
    end
end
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
assert(listening and bound == address and other.checked_func())
local shown = #notices
listener:onSuspend()
assert(not listening and not other.checked_func())
wake("192.0.2.6")
assert(listening and bound == "192.0.2.6" and other.checked_func(),
    "an access that was on comes back by itself after a wake, at the new address")
assert(#notices == shown, "the restart shows no popup")
assert(holds == 1, "the restart gives a client the same grace as Start")

-- A listener that sleep could not stop is replaced, not left at the old address.
stop_fails = true
listener:onSuspend()
assert(listening and bound == "192.0.2.6")
wake("192.0.2.7")
assert(listening and bound == "192.0.2.7" and other.checked_func(),
    "a listener left at an earlier address is replaced at the new one")

-- Wi-Fi switched off and on again while the access was on brings it back too.
wake("192.0.2.8")
assert(listening and bound == "192.0.2.8" and other.checked_func())

-- Off before the sleep stays off after it, and a Stop after the sleep wins over the restart.
other.sub_item_table[2].callback()
listener:onSuspend()
wake("192.0.2.9")
assert(not listening and not other.checked_func(), "an access that was off stays off after a wake")
other.sub_item_table[1].callback()
listener:onSuspend()
other.sub_item_table[2].callback()
wake("192.0.2.10")
assert(not listening and not other.checked_func(), "Stop after the sleep keeps the access off")
listener:onNetworkConnected()
runDue()
assert(not listening, "a later connection does not restart a stopped access")
print("SSH that was on comes back by itself after a wake or a reconnect, also at a new address; off stays off.")

-- The restart waits for no listener on the screen's thread: control.sh start sleeps 1 to 3 s,
-- and page turns and the narration highlight would queue behind it right after a wake.
assert(not listening and holds == 0 and #pending == 0)
other.sub_item_table[1].callback()
listener:onSuspend()
local ran = #sync_actions
reconnect("192.0.2.11")
for i = ran + 1, #sync_actions do
    assert(sync_actions[i] ~= "start" and sync_actions[i] ~= "resume",
        "the restart does not run the start on the screen's thread")
end
assert(not listening and #pending == 1, "the restart runs in the background")
settle()
assert(listening and bound == "192.0.2.11" and other.checked_func() and holds == 1,
    "its result is read when the background run ends")

-- A failed start keeps the restart wanted for the next connection.
listener:onSuspend()
start_fails = 1
wake("192.0.2.12")
assert(not listening and not other.checked_func())
listener:onNetworkConnected()
runDue()
settle()
assert(listening and bound == "192.0.2.12", "a failed restart is tried again at the next connection")

-- A Stop made at Kobo Home (control.sh stop, which Fern does not see) stays a Stop:
-- before a sleep that comes ahead of the next status poll, and during the sleep.
homeStop()
assert(not listening)
listener:onSuspend()
wake("192.0.2.13")
assert(not listening and not other.checked_func(), "a Kobo Home Stop before the sleep stays a Stop")
other.sub_item_table[1].callback()
listener:onSuspend()
homeStop()
wake("192.0.2.14")
assert(not listening and not other.checked_func(), "a Kobo Home Stop during the sleep stays a Stop")
other.sub_item_table[1].callback()
listener:onSuspend()
wake("192.0.2.15")
assert(listening and bound == "192.0.2.15", "a later Start brings the restart back")

-- Stop tapped in Fern while a restart runs wins once that run ends.
listener:onSuspend()
reconnect("192.0.2.16")
other.sub_item_table[2].callback()
settle()
assert(not listening and not other.checked_func(), "Stop during a restart keeps the access off")
assert(holds == 0)

-- A hold taken at the restart always has a poll to release it: here the access was
-- started at Kobo Home during the sleep and a client is connected at the wake.
other.sub_item_table[1].callback()
listener:onSuspend()
wireless = false
listener:onNetworkDisconnected()
address, wireless = "192.0.2.17", true
simulate("start")
connected = true
listener:onNetworkConnected()
runDue()
assert(listening and holds == 1)
connected = false
for _ = 1, 3 do
    clock = clock + 5
    runDue()
end
assert(holds == 0, "the hold ends when the client leaves")
print("SSH restarts in the background, retries a failed restart, obeys a Stop made anywhere, and every hold has a poll.")

-- A sleep or a lost connection during a restart wins once that restart ends: no listener and no
-- hold are left (not even at the address the restart bound), and the restart is still wanted.
local function restarting(new_address)
    listener:onSuspend()
    reconnect(new_address)
    assert(#pending == 1 and pending[1].action == "resume" and not listening)
end
assert(listening and holds == 0 and blocked == 0)
restarting("192.0.2.18")
listener:onSuspend()
settle(); settle()
assert(not listening and not other.checked_func() and holds == 0, "a sleep during a restart wins")
wake("192.0.2.19")
assert(listening and bound == "192.0.2.19", "after a sleep during a restart, the next connection restarts it")
restarting("192.0.2.20")
wireless = false
listener:onNetworkDisconnected()
settle(); settle()
assert(not listening and holds == 0, "a lost connection during a restart wins")
address, wireless = "192.0.2.21", true
listener:onNetworkConnected()
runDue(); settle(); settle()
assert(listening and bound == "192.0.2.21", "after Wi-Fi off during a restart, the next connection restarts it")
-- A wake that comes before the restart ends gets its own restart at its address.
restarting("192.0.2.22")
listener:onSuspend()
reconnect("192.0.2.23")
settle(); settle(); settle()
assert(listening and bound == "192.0.2.23" and other.checked_func())
assert(blocked == 0, "a sleep or a lost connection during a restart doesn't wait for it")

-- A Stop from Fern or Kobo Home during a restart always ends with the access off, whatever
-- the restart's result, and a later connection doesn't restart it.
restarting("192.0.2.24")
other.sub_item_table[2].callback()
settle(); settle()
assert(not listening and not other.checked_func() and holds == 0, "Fern's Stop during a restart that works")
other.sub_item_table[1].callback()
restarting("192.0.2.25")
start_fails, start_alive = 1, true
other.sub_item_table[2].callback()
settle(); settle()
start_alive = false
assert(not listening and not other.checked_func() and holds == 0,
    "Fern's Stop during a restart that fails and leaves its process")
other.sub_item_table[1].callback()
restarting("192.0.2.26")
homeStop()
settle(); settle()
assert(not listening and not other.checked_func() and holds == 0, "Kobo Home's Stop during a restart")
listener:onNetworkConnected()
runDue(); settle()
assert(not listening, "a Stop during a restart stays a Stop")
assert(blocked == 0, "Fern's Stop during a restart doesn't wait for it")

-- A Start tapped during a restart isn't refused and doesn't drop the restart: here both fail,
-- and the next connection brings the access back.
other.sub_item_table[1].callback()
restarting("192.0.2.27")
start_fails = 2
other.sub_item_table[1].callback()
settle(); settle()
assert(not listening and start_fails == 0, "the Start ran after the restart")
listener:onNetworkConnected()
runDue(); settle()
assert(listening and bound == "192.0.2.27", "a Start during a restart keeps the restart wanted")
-- Stop then Start after the restart's run ended but before Fern read its result: the last wins.
restarting("192.0.2.28")
finish()
other.sub_item_table[2].callback()
other.sub_item_table[1].callback()
settle(); settle()
assert(listening and bound == "192.0.2.28" and other.checked_func(),
    "a Stop queued for an old run never stops a later Start")
assert(blocked == 0, "Fern's Start during a restart doesn't wait for it")
print("SSH: what is asked last during a restart wins once it ends, and Fern's thread never waits for it.")

-- Fern exits while a restart runs: it doesn't wait for it, and the access ends stopped.
restarting("192.0.2.29")
ran = #sync_actions
UI:quit()
for i = ran + 1, #sync_actions do
    assert(sync_actions[i] == "status" or sync_actions[i] == "ownership", "exit doesn't wait for the restart")
end
finish()
assert(not listening and marker, "an exit during a restart leaves the access stopped")
assert(blocked == 0)
print("SSH: an exit during a restart leaves the access stopped.")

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
assert(not listening and menu.redraws > redraws and #notices == count, "a queued Stop in the rows shows no popup")
other.sub_item_table[1].callback(menu)
settle()
restarting("192.0.2.31")
count, redraws = #notices, menu.redraws
start_fails = 2
other.sub_item_table[1].callback(menu)
settle(); settle()
assert(not listening and menu.redraws > redraws, "a queued Start redraws the rows")
assert(#notices == count + 1 and notices[#notices].timeout == nil, "its failure stays until tapped")
assert(other.sub_item_table[3].mandatory_func() == "Not started", "the status row says Not started")
start_fails = 0
other.sub_item_table[1].callback(menu)
settle()
count = #notices
restarting("192.0.2.32")
other.sub_item_table[1].callback(menu)
settle(); settle()
assert(listening and bound == "192.0.2.32" and #notices == count, "a queued Start that works shows no popup")
print("SSH: a Start or Stop queued behind a restart answers in the open rows, with no popup.")

-- Drive the same enabled gate as the Fern panel before tapping Stop.
local start_row, stop_row, status_row = unpack(other.sub_item_table)
local function tapStop()
    assert(stop_row.enabled_func(), "Stop is enabled while a reconnection is pending")
    stop_row.callback(menu)
end
local function disconnect()
    wireless = false
    listener:onNetworkDisconnected()
    assert(status_row.mandatory_func() == "Resume pending", "the row shows the pending reconnect")
end
disconnect()
tapStop()
wake("192.0.2.33")
assert(not listening and #pending == 0, "Stop before reconnect prevents a restart")

start_row.callback(menu)
restarting("192.0.2.34")
assert(status_row.mandatory_func() == "Starting…", "the row shows the in-flight reconnect")
tapStop()
settle(); settle()
assert(not listening and status_row.mandatory_func() == "Off")

start_row.callback(menu)
restarting("192.0.2.35")
start_row.callback(menu)
assert(stop_row.enabled_func() and status_row.mandatory_func() == "Starting…", "a queued Start is visible and cancellable")
tapStop()
settle(); settle()
assert(not listening, "Stop supersedes a queued Start")

start_row.callback(menu)
restarting("192.0.2.36")
local before = #events
settle()
assert(events[before + 1] == "FernSSHStatusChanged", "the background reconnect refreshes an open SSH page")
assert(listening and status_row.mandatory_func() == "192.0.2.36:2222")
print("SSH: Stop covers a pending resume and a queued Start, and a background reconnect updates the status.")
