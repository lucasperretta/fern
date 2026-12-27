-- run-host:
-- covers: forks/audiobook.koplugin/btmanager.lua forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: forks/audiobook.koplugin/main.lua
-- tier: read-along
-- rounds: checkout installed
-- Pairing a new device from Fern, with stand-ins for dbus-send and bluetoothctl that keep BlueZ's rules: a discovery
-- belongs to the client that asked for it and ends when that client leaves (dbus-send leaves at once), and a
-- Disconnect can do its work and still answer NoReply.
--   * A scan keeps BlueZ discovering from start to end, and stops it after.
--   * Pairing never holds the UI thread. It ends as paired, or as failed after two ways to pair, each with its own
--     limit. Cancel, Bluetooth off, sleep, a closed book and an exit end it wherever it is, also a killed Fern.
--   * A Disconnect without an answer is checked before an error is shown.
-- The clock is the test's own, and a session of the plugin runs in one of two ways:
--   * on that clock (the default): a real shell runs the session's script at once, with a `sleep` that only notes its
--     seconds. That gives the lines bluetoothctl reads and when, and BlueZ follows them as the clock moves.
--   * as real processes (realSessions), for what only a process group shows. There `sleep` ends when the test says so,
--     and the test waits for a process to end or a file to appear, never for a time to pass. What Fern promises has
--     its limit in within(), which a busy computer makes longer; the test's own preparations have 20 s.
-- What a UI task takes is real time in both, so any way to hold the UI thread counts.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local Children = T.use("children")
local wall, sh, read = Children.wall, Children.sh, Children.read
T.use("dialogs").plain()
require("logger").warn = function() end
local root, C, UI = T.plugin() .. "/", require("ffi").C, k.ui.manager

-- ── BlueZ's tools, on PATH ──
local dir = T.folder()
local bin, S = dir .. "/bin", dir .. "/bluez"
local function put(name, text) Children.write(S .. "/" .. name, text or "") end
local function file(name) return read(S .. "/" .. name) end
local function on(name) return (file(name) or ""):match("^1") ~= nil end
check(T.run("mkdir -p " .. T.quote(bin) .. " " .. T.quote(S) .. " " .. T.quote(dir .. "/tmp")), "the folders are made")
local function tool(name, text)
    Children.write(bin .. "/" .. name, "#!/bin/sh\nS=" .. T.quote(S) .. "\n" .. text:gsub("@SLEEP@", sh("command -v sleep"):match("%S+"))
        :gsub("@LUAJIT@", T.quote(os.getenv("LUAJIT") or arg[-1])), "+x")
end
-- On the test's clock `sleep` notes its seconds: in `slept`, for a command that holds the UI thread, and in the pipe,
-- for a script that writes to bluetoothctl. In a real session:
--   * a script's own sleep (its output is the pipe) ends at once, or with the file `hold` when it takes the file `go`:
--     one step of the script each;
--   * a longer one (the scan's twelve seconds, a session's limit, noted in `limit`) ends when `deadline` appears;
--   * the check for the owner goes round every 10 ms and notes each round in `watch`, or not at all with `nowatch`.
-- What still waits after 20 s goes on and leaves `outlived`. A pipe is told by a failed seek: on a busy Mac,
-- `[ -p /dev/fd/1 ]` sometimes says no for one.
tool("sleep", [[
@LUAJIT@ -e 'os.exit(io.stdout:seek() and 1 or 0)' && pipe=1 && echo "@sleep $1"
if [ ! -f "$S/real" ]; then echo "$1" >> "$S/slept"; exit 0; fi
wait_for() {
    n=0
    while ! "$@" 2>/dev/null; do
        n=$((n + 1))
        if [ $n -gt 2000 ]; then echo 1 > "$S/outlived"; exit 0; fi
        @SLEEP@ 0.01
    done
}
if [ "$pipe" ] && [ "$1" -lt 10 ]; then
    if [ -f "$S/hold" ]; then wait_for rm "$S/go"; fi
elif [ "$1" != 1 ]; then
    [ "$pipe" ] || echo "$1" > "$S/limit"
    wait_for [ -f "$S/deadline" ]
elif [ -f "$S/nowatch" ]; then
    echo 1 > "$S/watching"
    wait_for [ ! -f "$S/nowatch" ]
else
    echo 1 >> "$S/watch"
    exec @SLEEP@ 0.01
fi
]])
-- As much work as that many rounds of the check for the owner.
tool("rounds", [[
n=0
while [ $n -lt "$1" ]; do
    @LUAJIT@ -e 'os.exit(io.stdout:seek() and 1 or 0)'
    @SLEEP@ 0.01
    n=$((n + 1))
done
]])
tool("bluetoothctl", [[
echo "start $*" >> "$S/ctl.log"
if [ ! -f "$S/real" ]; then exec cat; fi
if [ -f "$S/hang" ]; then
    @SLEEP@ 20 &
    echo $$ > "$S/ctl.pid"
    wait $! && echo 1 > "$S/outlived" # not when the kill reached the sleep first
    exit 0
fi
echo $$ > "$S/ctl.pid"
while IFS= read -r line; do
    case "$line" in @*) echo "$line" >> "$S/steps"; continue ;; esac
    echo "$line" >> "$S/ctl.log"
    case "$line" in
        "scan on") echo $$ > "$S/scanning" ;;
        "scan off") rm -f "$S/scanning" ;;
        "pair "*) if [ -f "$S/pairable" ]; then echo 1 > "$S/paired"; echo "Pairing successful"
                  else echo "Failed to pair: org.bluez.Error.AuthenticationFailed"; fi ;;
        "connect "*) [ "$(cat "$S/paired")" = 1 ] && echo 1 > "$S/connected" ;;
        quit) break ;;
    esac
done
[ "$(cat "$S/scanning" 2>/dev/null)" = $$ ] && rm -f "$S/scanning"
exit 0
]])
tool("dbus-send", [[
echo "$*" >> "$S/dbus.log"
yes() { echo '   variant       boolean true'; }
no() { echo '   variant       boolean false'; }
case "$*" in
    *StartDiscovery*) exit 0 ;;
    *StopDiscovery*) echo 'Error org.bluez.Error.Failed: No discovery started'; exit 1 ;;
    *Device1.Disconnect*)
        [ "$(cat "$S/disconnect")" = refuse ] || echo 0 > "$S/connected"
        echo 'Error org.freedesktop.DBus.Error.NoReply: Did not receive a reply'; exit 1 ;;
    *Discovering*)
        p=$(cat "$S/scanning" 2>/dev/null)
        # On Linux kill -0 also finds a client that has ended, until somebody collects it.
        case $([ -z "$p" ] || cat "/proc/$p/stat" 2>/dev/null || ps -o stat= -p "$p" 2>/dev/null) in
            ""|Z*|X*|*") Z "*|*") X "*) no ;; *) yes ;;
        esac ;;
    *Connected*) if [ "$(cat "$S/connected")" = 1 ]; then yes; else no; fi ;;
    *Paired*) if [ -f "$S/delay" ]; then
                  @SLEEP@ 20 &
                  echo $$ > "$S/query.pid"
                  wait $! && echo 1 > "$S/outlived"
              fi
              if [ "$(cat "$S/paired")" = 1 ]; then yes; else no; fi ;;
    *) echo 'method return' ;;
esac
]])
Children.path(bin)

local DEVICE = "AA:00:00:00:00:01"
local function bluez(state)
    T.run("rm -f " .. T.quote(S) .. "/*")
    put("connected", state.connected and "1" or "0")
    put("paired", state.paired and "1" or "0")
    put("disconnect", state.disconnect or "ok")
    for _, name in ipairs({ "pairable", "hang", "real" }) do if state[name] then put(name) end end
end
local function asked(property) return select(2, (file("dbus.log") or ""):gsub("string:" .. property, "")) end

-- Every notice and dialog shown so far.
local notices, show = 0, UI.show
function UI:show(...) notices = notices + 1; return show(self, ...) end

-- ── The clock ──
-- `longest`: the most seconds one UI task held the UI thread: its real time, and what it spent in `sleep`, which ends
-- at once here. `simulated` is the real time that virtualSession takes itself, in the task that starts a session.
local longest, simulated = 0, 0
local bluez_tasks = {}
local function now() return k.clock / 1e6 end
local function schedule(due, fn, of_bluez)
    if of_bluez then bluez_tasks[fn] = true end
    UI:scheduleIn(due - now(), fn)
end
local function held()
    local seconds = 0
    for n in (file("slept") or ""):gmatch("[%d.]+") do seconds = seconds + tonumber(n) end
    os.remove(S .. "/slept")
    return seconds
end
local function timed(fn)
    held()
    simulated = 0
    local start = wall()
    fn()
    longest = math.max(longest, wall() - start - simulated + held())
end
-- Moves the clock on by `seconds`, task by task, or until `stop()`. With `bluez_only`, Fern is stuck or gone: its tasks
-- stay in the queue.
local before_task
local function pump(seconds, stop, bluez_only)
    local queue, target = UI._task_queue, k.clock + seconds * 1e6
    local function to(time)
        k.clock = math.max(k.clock, time)
        UI._now = k.clock
    end
    while not (stop and stop()) do
        local first = #queue
        while bluez_only and first > 0 and not bluez_tasks[queue[first].action] do first = first - 1 end
        if first == 0 or queue[first].time > target then
            to(target)
            return stop and stop() or false
        end
        local task = table.remove(queue, first)
        to(task.time)
        if before_task then before_task() end
        if bluez_tasks[task.action] then task.action() else timed(task.action) end
    end
    return true
end

-- ── The plugin's processes ──
local gone = {} -- sessions known to have ended, by process ID
local util = require("ffi/util")
function util.runInSubProcess(fn)
    local pid = Children.start(fn, function() return Children.exists(S .. "/late") end)
    put("session.pid", tostring(pid)) -- also the session's process group
    return pid
end
util.isSubProcessDone = Children.collected
local function session() return tonumber(file("session.pid") or "") end
-- The last real session's group has ended: nothing in it can act any more.
local function sessionGone()
    local pid = session() or error("no session was started")
    Children.collected(pid)
    if not Children.groupGone(pid) then return false end
    gone[pid] = true
    return true
end
local function endSession()
    local pid = session()
    if pid and not gone[pid] then C.kill(-pid, 9) end
end
T.atexit(endSession) -- also one that a process of this test started

local bt = dofile(root .. "btmanager.lua")
T.upvalue(bt.powerOn, "bt_stack", "bluez")
T.upvalue(bt.pair, "has_bluetoothctl", true)
-- The radio is on and the read-along path is there.
bt.supportsAutoReadAlongBluetooth = function() return true end
bt.isPowered = function() return true end
bt.hasNativePulse = function() return true end
bt.readAlongPulseSink = function() return on("connected") and "sink" or nil end
bt.restoreReadAlongBluetooth = function(_, _, done)
    if on("connected") then done(true) else done(false, "Headphones unavailable") end
end
local BtUI = dofile(root .. "btui.lua")
BtUI.TMP_DIR = dir .. "/tmp"
check(BtUI.hasBluetoothctl(), "the fake bluetoothctl is found")

-- ── A session on the test's clock ──
local sessions = {} -- ended: "deadline", "quit" or "killed"; script: { second, line } as bluetoothctl gets them
local function virtualSession(cmd, deadline, on_done)
    -- A real shell reads the script; its sleeps come through the pipe. Those are the session's time, not the UI task's.
    local slept, start = file("slept"), wall()
    local output = sh("exec </dev/null 2>&1\nsend() { echo \"$1\"; }\n" .. cmd)
    held()
    if slept then put("slept", slept) end
    local took = wall() - start
    simulated = simulated + took
    local this = { script = {} }
    sessions[#sessions + 1] = this
    local begin, answer = now(), {}
    local function finish(reason)
        if this.ended then return end
        this.ended = reason
        if this.scanning then os.remove(S .. "/scanning") end
    end
    local function when(due, fn)
        schedule(begin + due, function() if not this.ended then fn() end end, true)
    end
    -- What bluetoothctl does with a line it reads.
    local function act(line)
        put("ctl.log", (file("ctl.log") or "") .. line .. "\n")
        if line == "scan on" then
            this.scanning = true
            put("scanning", tostring(C.getpid())) -- a process that lives
        elseif line == "scan off" then
            this.scanning = nil
            os.remove(S .. "/scanning")
        elseif line:find("^connect ") and on("paired") then
            put("connected", "1")
        end
    end
    local function paired()
        if file("pairable") then
            put("paired", "1")
            answer[#answer + 1] = "Pairing successful\n"
        else
            answer[#answer + 1] = "Failed to pair: org.bluez.Error.AuthenticationFailed\n"
        end
    end
    -- When the script is over; bluetoothctl reads no line while it pairs.
    local over, busy = 0, 0
    if not cmd:find("| bluetoothctl", 1, true) then
        answer = { output }
    elseif file("hang") then
        over = math.huge
    else
        for line in output:gmatch("[^\n]+") do
            local seconds = line:match("^@sleep (%d+)$")
            if seconds then
                over = over + tonumber(seconds)
            else
                table.insert(this.script, over .. " " .. line)
                busy = math.max(busy, over)
                when(busy, function() act(line) end)
                if line:find("^pair ") then
                    busy = busy + 2 -- a real pairing takes seconds
                    when(busy, paired)
                end
            end
        end
        over = math.max(over, busy)
    end
    -- Its commands alone, without the sleeps, took all the time it has.
    if took >= deadline then over = math.huge end
    when(math.min(over, deadline), function() finish(over > deadline and "deadline" or "quit") end)
    -- As backgroundSession: polled, and a stop before the last poll drops the answer.
    local stopped, collected
    local function poll()
        if not this.ended then return UI:scheduleIn(0.1, poll) end
        collected = true
        if on_done and not stopped then on_done(table.concat(answer)) end
    end
    UI:scheduleIn(0.1, poll)
    return function()
        if stopped or collected then return end
        stopped = true
        finish("killed")
    end
end
-- What the last bluetoothctl was sent, and in which second of its session.
local function lastScript()
    for i = #sessions, 1, -1 do
        if #sessions[i].script > 0 then return table.concat(sessions[i].script, ", ") end
    end
end
local real_session = T.upvalue(BtUI.holdDiscovery, "backgroundSession")
local function useSessions(fn) T.upvalue(BtUI.holdDiscovery, "backgroundSession", fn) end
useSessions(virtualSession)

-- ── A session as real processes ──
local function waitFor(what, cond)
    if Children.wait(20, cond) then return end
    endSession()
    error("waited 20 s for " .. what, 2)
end
-- Runs fn() with real sessions. With `finish`, a session runs to its end before the clock moves.
local function realSessions(fn, finish)
    useSessions(real_session)
    before_task = finish and function()
        local pid = session()
        if pid then waitFor("a session to end", function() return Children.ended(pid) end) end
    end
    fn()
    before_task = nil
    useSessions(virtualSession)
end
-- Waits until the session is at rest: each of its long waits has begun, and with `name` that file is there. macOS lets
-- a process that is being started slip through the kill of its group.
local function atRest(name)
    waitFor("the session to be at rest" .. (name and ", with " .. name or ""), function()
        return sessionGone() or (file("limit") and (not name or tonumber(file(name) or ""))
            and (not file("nowatch") or file("watching")))
    end)
    return not sessionGone()
end
-- The script is in its n-th sleep, and bluetoothctl has read all it sent before.
local function sleeps(n) return select(2, (file("steps") or ""):gsub("\n", "")) >= n end
local function runs(name)
    local pid = tonumber(file(name) or "")
    return pid ~= nil and Children.alive(pid)
end
-- Waits until done(), and says whether it came in time: in these seconds, or, when the computer is busy, before other
-- processes did the work of 20 rounds of the owner's check for each second. That work takes about half the time on a
-- computer at rest, so there the seconds count.
local function within(seconds, done)
    local stop = wall() + seconds
    local rounds = Children.start(function()
        C.setpgid(0, 0)
        C.execl("/bin/sh", "sh", bin .. "/rounds", tostring(math.ceil(20 * seconds)), nil)
    end)
    local measured = false
    local came = Children.wait(20, function()
        if done() then return true end
        measured = measured or Children.collected(rounds)
        return measured and wall() > stop
    end) and done()
    if not measured then
        C.kill(-rounds, 9)
        C.waitpid(rounds, nil, 0)
    end
    return came
end
-- How often the session has looked for its owner.
local function watched() return select(2, (file("watch") or ""):gsub("\n", "")) end
-- Waits until the session and its tools are gone, and says whether they were killed in time: nothing in it came to its
-- own end. The session's own seconds are a tenth of a second here, so it also may not begin more rounds of its check
-- for the owner than fit into the limit after the one that runs, however long they take.
local function sessionKilled(seconds)
    local before = watched()
    if within(seconds, function() return sessionGone() and not runs("ctl.pid") and not runs("query.pid") end) then
        return not file("outlived") and watched() - before < 10 * seconds
    end
    endSession()
    return false
end
local function sent(pattern) return (file("ctl.log") or ""):find(pattern) ~= nil end

local App = dofile(root .. "main.lua")
T.upvalue(App.onSuspend, "Device", k.device)
T.upvalue(App._turnBluetoothOffLater, "UIManager", require("ui/uimanager")) -- init loads it
local settings = {}
local plugin = setmetatable({
    bt_manager = bt, path = root,
    getSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    setSetting = function(_, key, value) settings[key] = value end,
    stopReadAlong = function() end,
}, { __index = App })

-- ── The scan keeps BlueZ discovering for its whole length ──
do
    bluez{}
    local result, start = nil, now()
    BtUI.btScanAndShow(plugin, nil, {
        report = function(ok, err) result = { ok = ok, err = err } end,
        canceled = function() result = { canceled = true } end,
    })
    pump(0.6)
    check(file("dbus.log"):find("StartDiscovery", 1, true), "Fern asked BlueZ to discover")
    -- BlueZ once stayed idle the whole scan. The session takes a second before "scan on".
    pump(1, function() return bt:isDiscovering() end)
    check(bt:isDiscovering(), "BlueZ is discovering once the scan starts")
    for _, moment in ipairs({ 3, 4.5, 6, 7.5 }) do
        pump(start + moment - now())
        check(bt:isDiscovering(), string.format("BlueZ is still discovering %.1f s into the scan", moment))
    end
    check(not result, "the scan is still running")
    check(pump(2, function() return result ~= nil end), "the scan ends")
    check(result.ok, "the scan reports done")
    check(not bt:isDiscovering(), "discovery stops when the scan ends")
    eq(plugin._bt_scan, nil, "the scan is over for the plugin too")
    eq(table.concat(sessions[#sessions].script, ", "), "1 scan on, 13 scan off, 14 quit",
        "the discovery outlasts the scan's eight seconds and then ends by itself")
end

-- Cancel mid-scan ends the discovery too.
realSessions(function()
    bluez{ real = true }
    BtUI.btScanAndShow(plugin, nil, { report = function() end, canceled = function() end })
    pump(0.5)
    check(within(5, function() return sleeps(2) or sessionGone() end), "the scan is on") -- the sleep after "scan on"
    check(not sessionGone(), "the session put itself in a group of its own")
    check(atRest() and bt:isDiscovering(), "discovering")
    plugin._bt_scan()
    check(sessionKilled(0.2) and not bt:isDiscovering(), "Cancel ends the discovery")
end)

-- Stopped in the same turn as it started, before its process has run.
realSessions(function()
    bluez{ real = true }
    put("late") -- the session's process does not run before the stop
    BtUI.btScanAndShow(plugin, nil, { report = function() end, canceled = function() end })
    pump(0.5)
    check(file("dbus.log"):find("StartDiscovery", 1, true), "Fern asked BlueZ to discover")
    check(not sessionGone(), "the session's group is there before its process has run")
    plugin._bt_scan()
    os.remove(S .. "/late")
    check(sessionKilled(0.5) and not plugin._bt_scan and not bt:isDiscovering() and not sent("scan on"),
        "an immediate stop cannot let the scan start later")
end)

-- ── Pairing never holds the UI thread ──
local function neverHolds(what, scenario)
    local best = Children.quickest(1, function() scenario(); return longest end)
    check(best < 1, ("%s: %.2f s"):format(what, best))
end
local function pairAndConnect(stop_after)
    local reports = {}
    local intent = { address = DEVICE, name = "Speaker", paired = false, connected = false }
    longest = 0
    timed(function()
        BtUI.btQuickConnect(plugin, intent, { updateItems = function() end }, nil, nil, intent, nil,
            function(ok, text) reports[#reports + 1] = { ok = ok, text = text } end)
    end)
    local t0 = now()
    pump(stop_after, function() return #reports > 0 end)
    return reports, now() - t0
end
-- bluetoothctl of the last session: its process in a real one.
local function controllerAlive()
    if not file("real") then return not sessions[#sessions].ended end
    return runs("ctl.pid")
end
-- Real sessions: bluetoothctl runs within a second.
local function controllerStarted()
    return within(1, function() return runs("ctl.pid") end) and atRest("ctl.pid") and controllerAlive()
end

-- Enter the real lifecycle methods with a live pairing session. No UI task
-- runs after the withdrawal until the script has had time to act.
for _, reason in ipairs{ "Cancel", "Off", "Suspend", "CloseDocument", "CloseWidget" } do
    bluez{ pairable = true }
    local reports = pairAndConnect(0.3)
    check(plugin._bt_connect_attempt, "a pairing runs")
    if reason == "Cancel" then plugin:holdReadAlongBluetooth(nil)
    elseif reason == "Off" then plugin:holdReadAlongBluetooth(true)
    else plugin["on" .. reason](plugin) end
    pump(3, nil, true)
    local log = file("ctl.log") or ""
    check(not controllerAlive() and not log:find("power on") and not log:find("trust ")
        and not log:find("pair ") and not log:find("connect "), reason .. " stops pairing: " .. log)
    plugin._bt_suspended, plugin._bt_closed = nil, nil
    pump(1)
    check(not plugin._bt_connect_attempt and not on("paired") and not on("connected"),
        "nothing is paired or connected, and no attempt is left")
    check(#reports == 1 and reports[1].ok == nil, "only the cancellation is reported")
end

do -- Cancel once the script has already sent commands.
    bluez{ pairable = true }
    pairAndConnect(0.3)
    check(pump(6, function() return bt:isDiscovering() end), "the script's short scan runs")
    plugin:holdReadAlongBluetooth(nil)
    pump(9)
    check(not controllerAlive() and not file("ctl.log"):find("pair ") and not on("connected"),
        "the script is stopped before Pair")
end

do -- A refused first strategy must not start a second session after close.
    bluez{}
    pairAndConnect(0.3)
    check(pump(40, function() return (file("dbus.log") or ""):find("string:Paired", 1, true) end),
        "BlueZ is asked whether it is paired")
    plugin:onCloseDocument()
    pump(6)
    local _, starts = file("ctl.log"):gsub("start", "")
    eq(starts, 1, "closing during the property check suppresses the retry")
    plugin._bt_closed = nil
end

-- A pairing without a connection attempt of its own: nothing withdraws it, so each of its callbacks looks whether the
-- book is still open. Closed while the script runs, or while BlueZ is asked for the result.
for _, moment in ipairs({ "script", "question" }) do
    plugin._bt_connect_attempt = nil
    bluez{}
    local answers, before = 0, #sessions
    check(BtUI.pairInBackground(plugin, DEVICE, function() answers = answers + 1 end), moment .. ": the pairing starts")
    if moment == "script" then pump(5) else pump(40, function() return asked("Paired") == 1 end) end
    local questions, ran = asked("Paired") + asked("Connected"), #sessions
    check(moment == "question" or ran == before + 1, "the script runs")
    plugin:onCloseDocument()
    pump(60)
    eq(answers, 0, moment .. ": no result after the book closed")
    eq(asked("Paired") + asked("Connected"), questions, moment .. ": BlueZ is not asked again")
    eq(#sessions, ran, moment .. ": no second way to pair")
    BtUI.pairInBackground(plugin, DEVICE, function() answers = answers + 1 end)
    eq(#sessions, ran, moment .. ": with the book closed, no pairing starts")
    plugin._bt_closed = nil
end

for _, exit in ipairs{ false, true } do realSessions(function()
    bluez{ hang = true, real = true }
    pairAndConnect(0.3)
    check(controllerStarted(), "the hung controller started")
    -- No UI polling at all, as on quit.
    if exit then plugin:onCloseWidget() else put("deadline") end
    check(sessionKilled(exit and 0.3 or 1.2), exit and "exit kills the controller" or "deadline works without UI polls")
    check(exit or tonumber(file("limit")) == 30, "the session's limit is 30 s")
    plugin:holdReadAlongBluetooth(nil)
    plugin._bt_closed = nil
    pump(1)
end) end

-- Runs fn() in a process that then leaves as a killed Fern does: no cleanup of the plugin, and no UI callbacks. fn()
-- returns true when it got there.
local function inOwner(fn)
    local owner = C.fork()
    if owner == 0 then
        local ok, there = pcall(fn)
        if not ok then T.failed("before the owner left: " .. tostring(there)) end
        C._exit(ok and there and 0 or 1)
    end
    local status = require("ffi").new("int[1]")
    return owner > 0 and C.waitpid(owner, status, 0) == owner and status[0] == 0
end

realSessions(function() -- Exit without any plugin cleanup or UI callbacks.
    bluez{ hang = true, real = true }
    check(inOwner(function()
        pairAndConnect(0.3)
        return controllerStarted()
    end), "controller started")
    check(sessionKilled(0.5), "a hung pairing cannot outlive its owner")
end)

realSessions(function() -- Exit between Trust and Pair, before the next periodic owner check.
    bluez{ real = true }
    put("hold")
    put("nowatch") -- the periodic check never comes
    check(inOwner(function()
        pairAndConnect(0.3)
        local steps = 1
        return within(3, function()
            if sleeps(steps) then
                if sent("trust ") then return true end
                steps = steps + 1
                put("go")
            end
            return sessionGone()
        end) and sent("trust ") and atRest()
    end), "the script stands still after Trust")
    check(not sent("pair "), "owner exited before Pair")
    os.remove(S .. "/hold")
    put("go") -- the script wakes up
    check(sessionKilled(0.35) and not sent("pair "), "no Pair command after abrupt owner exit")
end)

realSessions(function() -- A delayed property query has no UI poller after abrupt exit.
    bluez{ real = true }
    put("delay")
    check(inOwner(function()
        BtUI.queryDeviceProperty(plugin, DEVICE, "Paired", function() end)
        return within(1, function() return runs("query.pid") end) and atRest("query.pid")
    end), "a query waits for BlueZ")
    check(sessionKilled(0.5), "a query cannot outlive its owner")
    eq(sh("ls -A " .. T.quote(dir .. "/tmp")), "", "and leaves no files")
end)

-- The screen once stood still for 30 s while bluetoothctl paired.
neverHolds("no UI task waits on pairing", function()
    bluez{ pairable = true }
    local reports, took = pairAndConnect(40)
    check(#reports == 1 and reports[1].ok == true, "paired and connected: " .. tostring(reports[1] and reports[1].text))
    check(on("paired"), "BlueZ has it paired")
    check(took < 20, "done in the script's time")
    local log = file("ctl.log") or ""
    eq(lastScript(), "1 power on, 2 scan on, 5 scan off, 6 trust " .. DEVICE .. ", 7 pair "
        .. DEVICE .. ", 15 connect " .. DEVICE .. ", 19 quit", "each step has its time: 8 s to pair, 4 s to connect")
    check(log:find("start --agent NoInputNoOutput", 1, true) and log:find("pair " .. DEVICE, 1, true),
        "bluetoothctl paired with an agent:\n" .. log)
    check((log:find("scan off", 1, true) or math.huge) < (log:find("pair ", 1, true) or 0), "pairing runs with discovery stopped")
end)

-- One more with real processes from start to end: the pipe to bluetoothctl, its output, the session's end and the
-- questions to BlueZ after it. Only the script's sleeps end at once.
realSessions(function()
    neverHolds("no UI task waits on real pairing processes", function()
        bluez{ pairable = true, real = true }
        local reports = pairAndConnect(40)
        check(#reports == 1 and reports[1].ok == true,
            "really paired and connected: " .. tostring(reports[1] and reports[1].text))
        check(on("paired") and on("connected"), "BlueZ has it paired and connected")
        local log = file("ctl.log") or ""
        eq(log:gsub("\n", ", "), "start --agent NoInputNoOutput, power on, scan on, scan off, trust " .. DEVICE
            .. ", pair " .. DEVICE .. ", connect " .. DEVICE .. ", quit, ", "one session, and each line once and in order")
        check(sessionKilled(0.5), "nothing of the session is left")
    end)
end, true)

-- A refused pairing: both ways to pair, then the failure.
neverHolds("no UI task waits on pairing", function()
    bluez{}
    local reports = pairAndConnect(80)
    check(#reports == 1 and reports[1].ok == false, "the failure is reported")
    local _, starts = file("ctl.log"):gsub("start", "")
    eq(starts, 2, "the --agent session, then the manual agent")
    eq(lastScript(), "1 power on, 2 agent NoInputNoOutput, 3 default-agent, 4 scan on, "
        .. "7 scan off, 8 trust " .. DEVICE .. ", 9 pair " .. DEVICE .. ", 17 connect " .. DEVICE .. ", 21 quit",
        "the manual agent's steps have the same times")
end)

-- A hung bluetoothctl is killed at its limit.
neverHolds("no UI task waits on a hung pairing", function()
    bluez{ hang = true }
    local earlier = #sessions
    local reports, took = pairAndConnect(120)
    check(#reports == 1 and reports[1].ok == false, "a hung pairing ends as a failure")
    local _, withdrawals = (file("dbus.log") or ""):gsub("Device1%.CancelPairing", "")
    eq(withdrawals, 1, "both timeouts leave one unanswered pairing to withdraw")
    pump(0) -- Run the withdrawal's immediate completion on the simulated clock.
    local count = 0
    for i = earlier + 1, #sessions do
        if sessions[i].ended == "deadline" then count = count + 1 end
        check(sessions[i].ended, "the hung bluetoothctl was killed")
    end
    eq(count, 2, "both pairing strategies reached the deadline")
    check(took > 60 and took < 61.5, ("30 s each: %.1f s"):format(took))
end)

-- ── Disconnect answered with NoReply ──
local function disconnect()
    local reports = {}
    local intent = { address = DEVICE, name = "Speaker", paired = true, connected = true }
    timed(function()
        BtUI.btQuickConnect(plugin, intent, { updateItems = function() end }, nil, nil, intent, nil,
            function(ok, text) reports[#reports + 1] = { ok = ok, text = text } end)
    end)
    pump(10, function() return #reports > 0 end)
    return reports
end
local function noReply(real)
    longest = 0
    bluez{ paired = true, connected = true, real = real }
    local start = now()
    local reports = disconnect()
    local took = now() - start
    check(took > 0.55 and took < 0.9, ("BlueZ is asked after 0.5 s, and its answer read within 0.2 s: %.1f s"):format(took))
    -- Fern once said "Could not disconnect from …" although it had.
    check(#reports == 1 and reports[1].ok == true and reports[1].text == "Disconnected from Speaker.",
        "a Disconnect that worked reports no error: " .. tostring(reports[1] and reports[1].text))

    bluez{ paired = true, connected = true, disconnect = "refuse", real = real }
    reports = disconnect()
    check(#reports == 1 and reports[1].ok == false
        and reports[1].text == "Could not disconnect from Speaker. Try again.", "a real failure is still reported")
end
do
    neverHolds("the re-check never waits on the UI thread", noReply)
    -- Again with real processes: their output, exit status and polling.
    realSessions(function()
        neverHolds("the re-check never waits on the UI thread", function() noReply(true) end)
    end, true)
end

do
    bluez{ paired = true, connected = true }
    local before = notices
    BtUI.btQuickConnect(plugin, { address = DEVICE, name = "Speaker", paired = true, connected = true })
    plugin:onSuspend()
    plugin:onResume()
    pump(6)
    check(notices == before and not file("dbus.log"):find("string:Connected", 1, true),
        "pre-suspend disconnect cannot recheck or post after wake")
end

do
    bluez{ paired = true, connected = true }
    local before = notices
    BtUI.btQuickConnect(plugin, { address = DEVICE, name = "Speaker", paired = true, connected = true })
    plugin:onCloseDocument()
    pump(6)
    eq(notices, before, "no disconnect notice after the document closed")
end

T.finish()
