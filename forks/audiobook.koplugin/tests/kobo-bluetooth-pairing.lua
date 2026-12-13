-- Pairing a new device from Fern on the Kobo (R83), with the btmanager.lua under
-- test (run-host.sh runs it with the fork's and with the one the Kobo has
-- installed) and the real btui.lua. BlueZ is a fake dbus-send and a fake
-- bluetoothctl on PATH that keep BlueZ's rules:
--   * a discovery session belongs to the D-Bus client that started it and
--     ends when that client leaves (dbus-send leaves at once);
--   * a Disconnect can do its work and still answer NoReply.
-- `sleep` on PATH runs ten times faster, and so does the test's clock, so the
-- real shell scripts keep their timing against UIManager's.
-- Checks:
--   * a scan keeps BlueZ discovering from start to end, and stops it after;
--   * pairing never holds the UI thread, ends as paired, and a hung
--     bluetoothctl is killed at its deadline with a failure reported;
--   * a Disconnect answered with NoReply that worked reports no error; one
--     that did not still reports the failure.
-- Run: luajit tests/kobo-bluetooth-pairing.lua <plugin dir>
local root = assert(arg[1], "pass the plugin directory"):gsub("/$", "") .. "/"
local ffi = require("ffi")
ffi.cdef([[
int setenv(const char *name, const char *value, int overwrite);
int usleep(unsigned int usec);
int fork(void);
int getpid(void);
int dup2(int, int);
int fileno(void *);
int setpgid(int pid, int pgid);
int execl(const char *path, const char *arg, ...);
void _exit(int status);
int waitpid(int pid, int *status, int options);
int kill(int pid, int sig);
typedef struct { long tv_sec; int tv_usec; } fern_timeval;
int gettimeofday(fern_timeval *tv, void *tz);
]])
local function wall()
    local tv = ffi.new("fern_timeval")
    ffi.C.gettimeofday(tv, nil)
    return tonumber(tv.tv_sec) + tonumber(tv.tv_usec) / 1e6
end
local function sh(cmd)
    local h = assert(io.popen(cmd))
    local out = h:read("*a")
    h:close()
    return out
end
local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end
local function read(path)
    local f = io.open(path)
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- ── Fake BlueZ on PATH ───────────────────────────────────────────────────
local dir = sh("mktemp -d \"${TMPDIR:-/tmp}/kobo-bt-pairing.XXXXXX\""):gsub("%s+$", "")
assert(dir ~= "", "a temporary folder")
local bin, S = dir .. "/bin", dir .. "/bluez"
local function on(name) return (read(S .. "/" .. name) or ""):match("^1") ~= nil end
assert(os.execute("mkdir -p '" .. bin .. "' '" .. S .. "' '" .. dir .. "/tmp'"))
local REAL_SLEEP = sh("command -v sleep"):gsub("%s+$", "")
write(bin .. "/sleep", "#!/bin/sh\ncase $1 in\n"
    .. "  1) exec " .. REAL_SLEEP .. " 0.1 ;;\n  3) exec " .. REAL_SLEEP .. " 0.3 ;;\n"
    .. "  4) exec " .. REAL_SLEEP .. " 0.4 ;;\n  8) exec " .. REAL_SLEEP .. " 0.8 ;;\n"
    -- The scan's session: long enough on the wall to outlast a busy host.
    .. "  12) exec " .. REAL_SLEEP .. " 4 ;;\n"
    .. "  *) exec " .. REAL_SLEEP .. " \"$(awk \"BEGIN { print $1 / 10 }\")\" ;;\nesac\n")
write(bin .. "/bluetoothctl", ([[#!/bin/sh
S='@S@'
echo $$ > "$S/ctl.pid"
echo "start $*" >> "$S/ctl.log"
if [ -f "$S/hang" ]; then echo $$ >> "$S/hung.pids"; exec @SLEEP@ 29; fi
while IFS= read -r line; do
    echo "$line" >> "$S/ctl.log"
    case "$line" in
        "scan on") echo $$ > "$S/scanning" ;;
        "scan off") rm -f "$S/scanning" ;;
        "pair "*) @SLEEP@ 2  # a real pairing takes seconds
                  if [ -f "$S/pairable" ]; then echo 1 > "$S/paired"; echo "Pairing successful";
                  else echo "Failed to pair: org.bluez.Error.AuthenticationFailed"; fi ;;
        "connect "*) [ "$(cat "$S/paired")" = 1 ] && echo 1 > "$S/connected" ;;
        quit) break ;;
    esac
done
[ "$(cat "$S/scanning" 2>/dev/null)" = $$ ] && rm -f "$S/scanning"
exit 0
]]):gsub("@S@", S):gsub("@SLEEP@", REAL_SLEEP))
write(bin .. "/dbus-send", ([[#!/bin/sh
S='@S@'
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
        if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then yes; else no; fi ;;
    *Connected*) if [ "$(cat "$S/connected")" = 1 ]; then yes; else no; fi ;;
    *Paired*) if [ -f "$S/delay" ]; then echo $$ > "$S/query.pid"; @SLEEP@ 2; fi
              if [ "$(cat "$S/paired")" = 1 ]; then yes; else no; fi ;;
    *) echo 'method return' ;;
esac
]]):gsub("@S@", S):gsub("@SLEEP@", REAL_SLEEP))
assert(os.execute("chmod +x '" .. bin .. "'/*"))
ffi.C.setenv("PATH", bin .. ":" .. os.getenv("PATH"), 1)

local DEVICE = "AA:00:00:00:00:01"
local function bluez(state)
    os.execute("rm -f '" .. S .. "'/*")
    write(S .. "/connected", state.connected and "1" or "0")
    write(S .. "/paired", state.paired and "1" or "0")
    write(S .. "/disconnect", state.disconnect or "ok")
    if state.pairable then write(S .. "/pairable", "") end
    if state.hang then write(S .. "/hang", "") end
end

-- ── KOReader stand-ins with a clock ten times faster than the wall ───────
local clock, queue, longest = 0, {}, 0
local UI = {}
function UI:scheduleIn(delay, fn)
    queue[#queue + 1] = { at = clock + delay, fn = fn }
end
function UI:nextTick(fn) self:scheduleIn(0, fn) end
function UI:unschedule(fn)
    for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end
end
function UI:show() end
function UI:close() end
function UI:forceRePaint() end
function UI:setDirty() end
local function runDue()
    local ran = true
    while ran do
        ran = false
        for i, task in ipairs(queue) do
            if task.at <= clock then
                table.remove(queue, i)
                local t0 = wall()
                task.fn()
                longest = math.max(longest, wall() - t0)
                ran = true
                break
            end
        end
    end
end
-- Advance the clock by `seconds` (a tenth of that on the wall, followed by
-- the wall), or until `stop()`.
local function pump(seconds, stop)
    local target, start, from = clock + seconds, wall(), clock
    while clock < target - 1e-9 do
        runDue()
        if stop and stop() then return true end
        ffi.C.usleep(10000)
        clock = math.min(target, from + (wall() - start) * 10)
    end
    runDue()
    return stop and stop() or false
end

package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/infomessage"] = { new = function(_, w) return w end }
package.loaded.device = {
    model = "Kobo_monza",
    isKobo = function() return true end,
    isKindle = function() return false end,
    isAndroid = function() return false end,
}
package.loaded.logger = { warn = function() end, info = function() end, dbg = function() end, err = function() end }
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local values = { ... }
    return (s:gsub("%%(%d+)", function(i) return tostring(values[tonumber(i)]) end))
end }

-- Stock ffi/util forks, gives the child a separate group and reaps
-- with waitpid(WNOHANG). Use the same system calls on the Mac.
local util = package.loaded["ffi/util"]
function util.runInSubProcess(fn)
    local pid = ffi.C.fork()
    if pid == 0 then
        ffi.C.setpgid(0, 0)
        fn()
        ffi.C._exit(0)
    end
    assert(pid > 0)
    return pid
end
function util.isSubProcessDone(pid) return ffi.C.waitpid(pid, nil, 1) ~= 0 end

-- The btmanager.lua under test, on BlueZ with bluetoothctl, as on the Kobo.
local bt = dofile(root .. "btmanager.lua")
local function setUpvalue(fn, name, value)
    for i = 1, 64 do
        local key = debug.getupvalue(fn, i)
        if not key then break end
        if key == name then debug.setupvalue(fn, i, value); return true end
    end
end
assert(setUpvalue(bt.powerOn, "bt_stack", "bluez"), "btmanager keeps its stack in bt_stack")
assert(setUpvalue(bt.pair, "has_bluetoothctl", true), "btmanager's pair checks has_bluetoothctl")
assert(bt:getStackType() == "bluez")
-- Firmware paths a Mac lacks: the radio is on, the read-along path is native.
bt.supportsAutoReadAlongBluetooth = function() return true end
bt.isPowered = function() return true end
bt.hasNativePulse = function() return true end
bt.readAlongPulseSink = function() return on("connected") and "sink" or nil end
bt.restoreReadAlongBluetooth = function(_, _, done)
    if on("connected") then done(true) else done(false, "Headphones unavailable") end
end

local BtUI = dofile(root .. "btui.lua")
BtUI.TMP_DIR = dir .. "/tmp"
assert(BtUI.hasBluetoothctl(), "the fake bluetoothctl is found")

package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, app) return app end }
local App = dofile(root .. "main.lua")
local settings = {}
local plugin = {
    bt_manager = bt, path = root,
    getSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    setSetting = function(_, key, value) settings[key] = value end,
    stopReadAlong = function() end,
}
setmetatable(plugin, { __index = App })

-- ── 1 · The scan keeps BlueZ discovering for its whole length ────────────
do
    bluez{}
    local result
    BtUI.btScanAndShow(plugin, nil, {
        report = function(ok, err) result = { ok = ok, err = err } end,
        canceled = function() result = { canceled = true } end,
    })
    pump(0.6)
    assert(sh("cat '" .. S .. "/dbus.log'"):find("StartDiscovery", 1, true), "Fern asked BlueZ to discover")
    -- R83 (Kobo): Discovering stayed false the whole scan. The session's
    -- own second before "scan on" may take longer on a busy host.
    local t0 = wall()
    while not bt:isDiscovering() and wall() - t0 < 5 do ffi.C.usleep(20000) end
    assert(bt:isDiscovering(), "BlueZ is discovering once the scan starts")
    for _, at in ipairs({ 3, 4.5, 6, 7.5 }) do
        pump(at - clock)
        assert(bt:isDiscovering(), string.format("BlueZ is still discovering %.1f s into the scan", at))
    end
    assert(not result, "the scan is still running")
    assert(pump(2, function() return result ~= nil end), "the scan ends")
    assert(result.ok, "the scan reports done")
    ffi.C.usleep(200000)
    assert(not bt:isDiscovering(), "discovery stops when the scan ends")
    assert(plugin._bt_scan == nil)
    print("PASS a scan keeps BlueZ discovering from start to end, then stops it")
end

-- Cancel mid-scan ends the discovery too.
do
    bluez{}
    BtUI.btScanAndShow(plugin, nil, { report = function() end, canceled = function() end })
    pump(0.6)
    local t0 = wall()
    while not bt:isDiscovering() and wall() - t0 < 5 do ffi.C.usleep(20000) end
    assert(bt:isDiscovering(), "discovering")
    plugin._bt_scan()
    ffi.C.usleep(200000)
    assert(not bt:isDiscovering(), "Cancel ends the discovery")
    print("PASS cancelling a scan ends BlueZ's discovery")
end

-- Stop in the same turn as the deferred start. Model a child that has
-- not published its PID yet, even on a host where it usually wins the race.
do
    bluez{}
    BtUI.btScanAndShow(plugin, nil, { report = function() end, canceled = function() end })
    pump(0.5)
    assert(read(S .. "/dbus.log"):find("StartDiscovery", 1, true))
    local open = io.open
    io.open = function(path, ...)
        if path:match("btscan.*%.pid$") then return nil end
        return open(path, ...)
    end
    plugin._bt_scan()
    io.open = open
    ffi.C.usleep(500000)
    assert(not plugin._bt_scan and not bt:isDiscovering() and not (read(S .. "/ctl.log") or ""):find("scan on"),
        "an immediate stop cannot let the scan start later")
    print("PASS immediate scan cancellation before PID publication")
end

-- ── 2 · Pairing never holds the UI thread ────────────────────────────────
local function pairAndConnect(stop_after)
    local reports = {}
    local intent = { address = DEVICE, name = "Speaker", paired = false, connected = false }
    BtUI.btQuickConnect(plugin, intent, { updateItems = function() end }, nil, nil, intent, nil,
        function(ok, text) reports[#reports + 1] = { ok = ok, text = text } end)
    longest = 0
    local t0 = wall()
    pump(stop_after, function() return #reports > 0 end)
    return reports, wall() - t0
end
local function controllerAlive()
    local pid = tonumber(read(S .. "/ctl.pid"))
    return pid and ffi.C.kill(pid, 0) == 0
end

-- Enter the real lifecycle methods with a live pairing shell. No UI task
-- runs after the withdrawal until the controller has had time to act.
for _, reason in ipairs{ "Cancel", "Off", "Suspend", "CloseDocument", "CloseWidget" } do
    bluez{ pairable = true }
    local reports = pairAndConnect(0.3)
    assert(plugin._bt_connect_attempt)
    if reason == "Cancel" then plugin:holdReadAlongBluetooth(nil)
    elseif reason == "Off" then plugin:holdReadAlongBluetooth(true)
    else plugin["on" .. reason](plugin) end
    ffi.C.usleep(300000)
    local log = read(S .. "/ctl.log") or ""
    assert(not controllerAlive() and not log:find("power on") and not log:find("trust ")
        and not log:find("pair ") and not log:find("connect "), reason .. " stops pairing: " .. log)
    plugin._bt_suspended, plugin._bt_closed = nil, nil
    pump(1)
    assert(not plugin._bt_connect_attempt and not on("paired") and not on("connected"))
    assert(#reports == 1 and reports[1].ok == nil, "only the cancellation is reported")
    print("PASS " .. reason .. " stops pairing before power on")
end

do -- Cancel once the writer has already issued commands.
    bluez{ pairable = true }
    pairAndConnect(0.3)
    assert(pump(6, function() return bt:isDiscovering() end))
    plugin:holdReadAlongBluetooth(nil)
    pump(9)
    assert(not controllerAlive() and not read(S .. "/ctl.log"):find("pair ") and not on("connected"))
    print("PASS Cancel during pairing stops the active script")
end

do -- A refused first strategy must not start a second session after close.
    bluez{}
    pairAndConnect(0.3)
    assert(pump(40, function() return (read(S .. "/dbus.log") or ""):find("string:Paired", 1, true) end))
    plugin:onCloseDocument()
    pump(6)
    local _, starts = read(S .. "/ctl.log"):gsub("start", "")
    assert(starts == 1, "closing during the property check suppresses the retry")
    plugin._bt_closed = nil
    print("PASS close suppresses the manual-agent retry")
end

for _, exit in ipairs{ false, true } do
    bluez{ hang = true }
    local limit = BtUI.PAIR_DEADLINE_S
    BtUI.PAIR_DEADLINE_S = exit and limit or 1
    pairAndConnect(0.3)
    local start = wall()
    while not controllerAlive() and wall() - start < 1 do ffi.C.usleep(5000) end
    assert(controllerAlive(), "the hung controller started")
    if exit then plugin:onCloseWidget() end
    -- No UI polling at all, as on quit.
    ffi.C.usleep(exit and 300000 or 1300000)
    assert(not controllerAlive(), exit and "exit kills the controller" or "deadline works without UI polls")
    BtUI.PAIR_DEADLINE_S = limit
    plugin:holdReadAlongBluetooth(nil)
    plugin._bt_closed = nil
    pump(1)
    print("PASS hung controller killed without callbacks on " .. (exit and "exit" or "deadline"))
end

do -- Exit without any plugin cleanup or UI callbacks.
    bluez{ hang = true }
    local owner = ffi.C.fork()
    if owner == 0 then
        pairAndConnect(0.3)
        local start = wall()
        while not controllerAlive() and wall() - start < 1 do ffi.C.usleep(5000) end
        ffi.C._exit(controllerAlive() and 0 or 1)
    end
    local status = ffi.new("int[1]")
    assert(owner > 0 and ffi.C.waitpid(owner, status, 0) == owner and status[0] == 0, "controller started")
    ffi.C.usleep(500000)
    assert(not controllerAlive(), "a hung pairing cannot outlive its owner")
    print("PASS controller stops when Fern exits without cleanup")
end

do -- Exit between Trust and Pair, before the next periodic owner check.
    bluez{ pairable = true }
    local owner = ffi.C.fork()
    if owner == 0 then
        pairAndConnect(0.3)
        local start = wall()
        while not (read(S .. "/ctl.log") or ""):find("trust ") do
            if wall() - start > 3 then ffi.C._exit(1) end
            ffi.C.usleep(2000)
        end
        ffi.C.usleep(45000)
        ffi.C._exit(0)
    end
    local status = ffi.new("int[1]")
    assert(owner > 0 and ffi.C.waitpid(owner, status, 0) == owner and status[0] == 0)
    assert(not read(S .. "/ctl.log"):find("pair "), "owner exited before Pair")
    ffi.C.usleep(350000)
    assert(not read(S .. "/ctl.log"):find("pair ") and not controllerAlive(),
        "no Pair command after abrupt owner exit")
    print("PASS no Pair between owner exit and watchdog tick")
end

do -- A delayed property query has no UI poller after abrupt exit.
    bluez{}
    write(S .. "/delay", "")
    local owner = ffi.C.fork()
    if owner == 0 then
        BtUI.queryDeviceProperty(plugin, DEVICE, "Paired", function() end)
        local start = wall()
        while not read(S .. "/query.pid") and wall() - start < 1 do ffi.C.usleep(2000) end
        ffi.C._exit(read(S .. "/query.pid") and 0 or 1)
    end
    local status = ffi.new("int[1]")
    assert(owner > 0 and ffi.C.waitpid(owner, status, 0) == owner and status[0] == 0)
    local pid = assert(tonumber(read(S .. "/query.pid")))
    ffi.C.usleep(500000)
    local alive = ffi.C.kill(pid, 0) == 0
    if alive then ffi.C.usleep(2000000) end
    local files = sh("ls -A '" .. dir .. "/tmp'")
    assert(files == "" and not alive, "query after exit: " .. tostring(alive) .. " files: " .. files)
    print("PASS owner exit stops the property query and leaves no files")
end

do
    bluez{ pairable = true }
    local reports, took = pairAndConnect(40)
    -- R83 (Kobo): the screen froze ~30 s while bluetoothctl paired.
    -- (Pairing itself takes 2 s on the wall here.)
    assert(longest < 1, string.format("no UI task waits on pairing (longest %.2f s on the wall)", longest))
    assert(#reports == 1 and reports[1].ok == true, "paired and connected: " .. tostring(reports[1] and reports[1].text))
    assert(on("paired"), "BlueZ has it paired")
    assert(took < 20, "done in the script's time")
    local log = read(S .. "/ctl.log")
    assert(log:find("start --agent NoInputNoOutput", 1, true) and log:find("pair " .. DEVICE, 1, true),
        "bluetoothctl paired with an agent:\n" .. log)
    assert(log:find("scan off", 1, true) < log:find("pair ", 1, true), "pairing runs with discovery stopped")
    print("PASS pairing runs in the background and ends paired and connected")
end

do -- a refused pairing: both strategies, then the reported failure
    bluez{}
    local reports = pairAndConnect(80)
    assert(longest < 1, "no UI task waits on pairing")
    assert(#reports == 1 and reports[1].ok == false, "the failure is reported")
    local _, starts = read(S .. "/ctl.log"):gsub("start", "")
    assert(starts == 2, "the --agent session, then the manual agent")
    print("PASS a refused pairing tries both strategies and reports the failure")
end

do -- a hung bluetoothctl is killed at its deadline
    bluez{ hang = true }
    local reports = pairAndConnect(4 * BtUI.PAIR_DEADLINE_S)
    assert(longest < 1, "no UI task waits on a hung pairing")
    assert(#reports == 1 and reports[1].ok == false, "a hung pairing ends as a failure")
    ffi.C.usleep(200000)
    local count = 0
    for pid in assert(read(S .. "/hung.pids")):gmatch("%d+") do
        count = count + 1
        assert(ffi.C.kill(tonumber(pid), 0) ~= 0, "the hung bluetoothctl was killed")
    end
    assert(count == 2, "both pairing strategies reached the deadline")
    print("PASS a hung pairing is bounded by its deadline")
end

-- ── 3 · Disconnect answered with NoReply ─────────────────────────────────
local function disconnect()
    local reports = {}
    local intent = { address = DEVICE, name = "Speaker", paired = true, connected = true }
    BtUI.btQuickConnect(plugin, intent, { updateItems = function() end }, nil, nil, intent, nil,
        function(ok, text) reports[#reports + 1] = { ok = ok, text = text } end)
    longest = 0
    pump(10, function() return #reports > 0 end)
    return reports
end
do
    bluez{ paired = true, connected = true }
    local reports = disconnect()
    -- R82/R83 (Kobo): "Could not disconnect from …" although it had.
    assert(#reports == 1 and reports[1].ok == true and reports[1].text == "Disconnected from Speaker.",
        "a Disconnect that worked reports no error: " .. tostring(reports[1] and reports[1].text))
    assert(longest < 1, "the re-check never waits on the UI thread")

    bluez{ paired = true, connected = true, disconnect = "refuse" }
    reports = disconnect()
    assert(#reports == 1 and reports[1].ok == false
        and reports[1].text == "Could not disconnect from Speaker. Try again.", "a real failure is still reported")
    print("PASS a NoReply Disconnect is checked with BlueZ before any error")
end

do
    bluez{ paired = true, connected = true }
    local notices, show = 0, UI.show
    function UI:show() notices = notices + 1 end
    BtUI.btQuickConnect(plugin, { address = DEVICE, name = "Speaker", paired = true, connected = true })
    plugin:onSuspend()
    plugin:onResume()
    pump(6)
    UI.show = show
    assert(notices == 0 and not read(S .. "/dbus.log"):find("string:Connected", 1, true),
        "pre-suspend disconnect cannot recheck or post after wake")
    print("PASS suspend invalidates the pending disconnect across wake")
end

do
    bluez{ paired = true, connected = true }
    local notices, show = 0, UI.show
    function UI:show() notices = notices + 1 end
    BtUI.btQuickConnect(plugin, { address = DEVICE, name = "Speaker", paired = true, connected = true })
    plugin:onCloseDocument()
    pump(6)
    UI.show = show
    assert(notices == 0, "no disconnect notice after the document closed")
    print("PASS closed settings do not report the delayed disconnect")
end

os.execute("rm -rf '" .. dir .. "'")
print("kobo-bluetooth-pairing: ok")
