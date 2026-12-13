-- run-host: {repo} {stock} {tmp}
-- The automatic restart's last look, in KOReader's own UI loop (11.5 Y14, Y16).
--
-- Usage: luajit tests/quiet-wifi-restart-input.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the shipped koboquietwifi.lua (every core patch that touches it, in build-release.py
-- order) into <tmp dir> and runs QuietWifi:startupRestart and restartNow on KOReader's own
-- scheduler and input loop (UIManager:schedule, scheduleIn, nextTick, unschedule, _checkTasks,
-- insertZMQ, removeZMQ, processZMQs and handleInput, taken verbatim from the stock tree). The
-- clock is fake: painting the restart notice takes 1.1 s, writing the settings 5 ms each, and
-- input reaches KOReader only when the loop polls it (Input:waitEvent), as on the Kobo.
--   1. After a wake, with the radio log saved already, a tap queued while the notice paints
--      is handled before the last look: no reboot, the restart message (Y14). The stock loop
--      runs a task that fell due during that paint before it polls input, so the last look
--      may only start counting its second once the notice is painted.
--      Also when another task runs late past the last look's second, with a tap queued
--      meanwhile (11.5 Y14, pass 3: tap at 14.075 s, the second ends at 14.11 s, the other
--      task until 14.35 s): the stock loop runs every due task before it polls input, so the
--      last look runs only after KOReader has polled and handled input since then. The
--      message queue it uses for that is gone again afterwards, on every path.
--   2. The same without input, and with the log still saving (with and without a tap): the
--      December 11 case still restarts when nothing touched the Kobo.
--   3. A startup restart whose notice shows at 29.5 s: the last look comes after the 30 s, so
--      no reboot, the restart message, the fault kept for the next opening from Kobo Home
--      (Y16). At 10 s it restarts. After a wake the window isn't checked again at the last
--      look (the input check stands for it): a notice 29.5 s after the wake still restarts.
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")

-- Build koboquietwifi.lua from the patches (hunk-aware filter, as in tests/run-host.sh).
local build_dir = tmp .. "/build"
local network_dir = ".adds/koreader/frontend/ui/network"
local script = tmp .. "/build.sh"
local file = assert(io.open(script, "wb"))
file:write([==[
set -e
patch_files() { # patch file...
    awk -v want=" ${*:2} " '
        left > 0 || right > 0 {
            c = substr($0, 1, 1)
            if (c != "+" && c != "\\") left--
            if (c != "-" && c != "\\") right--
            if (keep) print
            next
        }
        /^--- / { from = $0; next }
        /^\+\+\+ / {
            name = $2; sub(/^b\//, "", name)
            keep = index(want, " " name " ") > 0
            if (keep) { print from; print }
            next
        }
        /^@@ / {
            split($2, a, ","); split($3, b, ",")
            left = (2 in a) ? a[2] : 1; right = (2 in b) ? b[2] : 1
            if (keep) print
        }' "$1"
}
rm -rf "$2"; mkdir -p "$2/$3"
for patch in wifi-launch-trace quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$3/koboquietwifi.lua" | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s'", script, repo, build_dir, network_dir)) == 0,
    "could not build koboquietwifi.lua")

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end

-- The fake clock, in seconds.
local now = 0
local kernel_slept = 0 -- the boot-time clock is now + this
local time = {
    now = function() return now end, monotonic = function() return now end,
    s = function(seconds) return seconds end, us = function(us) return us / 1e6 end,
    boottime_or_realtime = function() return now + kernel_slept end,
}
local PAINT = 1.1 -- the restart notice's paint

-- One case's record: what was shown, logged and done, in order.
local rows, inputs, idle, rebooted, paint_pending, tap_during_paint
local function note(row) rows[#rows + 1] = row end
local function log(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    note("log " .. table.concat(parts, " "))
end
local logger = { info = log, warn = log, err = log, dbg = function() end }

-- Input as the kernel queues it: Input:waitEvent hands it to KOReader only when polled.
local Input = {}
function Input:waitEvent(_, deadline)
    local at = inputs[1]
    if at and (not deadline or at <= math.max(now, deadline)) then
        table.remove(inputs, 1)
        now = math.max(now, at)
        return { { tap = true } }
    end
    if not deadline then
        idle = true -- nothing left to do: the loop would block here
        return nil
    end
    now = math.max(now, deadline)
    return nil
end

-- UIManager: KOReader's scheduler and loop verbatim, the screen faked.
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local UIManager = {}
local function resetUI()
    UIManager._task_queue, UIManager._task_queue_dirty = {}, false
    UIManager._window_stack, UIManager._zeromqs = { {} }, {}
    UIManager.INPUT_TIMEOUT, UIManager.looper, UIManager._pm_consume_input_early = nil, nil, nil
end
local hooks = {}
UIManager.event_hook = {
    register = function(_, name, f) if name == "InputEvent" then hooks[#hooks + 1] = f end end,
    unregister = function() end,
    execute = function(_, name) if name == "InputEvent" then for _, f in ipairs(hooks) do f() end end end,
}
local uimanager = assert(io.open(stock .. "/frontend/ui/uimanager.lua", "rb")):read("*a")
-- While a message queue is registered, the loop polls input at least this often (stock 50 ms).
UIManager.ZMQ_TIMEOUT = assert(tonumber(uimanager:match("\n    ZMQ_TIMEOUT = (%d+) %* 1000,"))) * 1000
local env = setmetatable({ UIManager = UIManager, time = time, Input = Input, logger = logger },
    { __index = _G })
for _, name in ipairs{ "schedule", "scheduleIn", "nextTick", "unschedule", "_checkTasks", "insertZMQ", "removeZMQ",
        "processZMQs", "handleInput" } do
    local start = assert(uimanager:find("\nfunction UIManager:" .. name .. "(", 1, true), name .. " not found")
    local stop = assert(uimanager:find("\nend\n", start + 1, true), name .. " has no end")
    setfenv(assert(loadstring(uimanager:sub(start + 1, stop + 4), "=uimanager.lua " .. name)), env)()
end
function UIManager:show(widget)
    note("show " .. tostring(widget.text))
    paint_pending = true
end
function UIManager:close(widget) note("close " .. tostring(widget.text)) end
function UIManager:setDirty() end
function UIManager:_repaint()
    if paint_pending then
        paint_pending = false
        local start = now
        now = now + PAINT
        if tap_during_paint then
            tap_during_paint = false
            inputs[#inputs + 1] = start + PAINT / 2 -- a tap halfway through the notice's paint
        end
    end
end
function UIManager:_standbyTransition() end
function UIManager:handleInputEvent() note("tap") end
function UIManager:flushSettings() now = now + 0.005 end
function UIManager:broadcastEvent() end
UIManager.reboot_action = function() note("reboot"); rebooted = true end

G_reader_settings = { flush = function() now = now + 0.005 end }
local home_launch
local real_getenv = os.getenv
os.getenv = function(name)
    if name == "FERN_HOME_LAUNCH" then return home_launch and "1" or nil end
    return real_getenv(name)
end
local real_execute = os.execute
os.execute = function(command)
    if command == "sync" then return 0 end
    return real_execute(command)
end
local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/time"] = time
package.loaded["logger"] = logger
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/posix_h"] = true
package.loaded["ui/event"] = { new = function(_, name) return { name = name } end }
package.loaded["ui/widget/infomessage"] = { new = function(_, o) return o end }
package.loaded["ffi/util"] = { runInSubProcess = function() return nil, "no worker in this test" end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function(path, what)
    -- The radio doesn't hear (wmt-wifi-power.sh deaf recorded it).
    if path == "/tmp/fern-wifi-radio-deaf" then return "file" end
    if path:sub(1, #tmp) == tmp and file_exists(path) then
        return what == "modification" and os.time() or "file"
    end
end }
local QuietWifi = dofile(build_dir .. "/" .. network_dir .. "/koboquietwifi.lua")
-- The clocks as the kernel keeps them (11.5 Y15 reads them with its own buffer).
QuietWifi.readClock = function(clock)
    return clock == "CLOCK_BOOTTIME" and now + kernel_slept or now
end

local RESTARTING = "Wi-Fi isn’t responding. Restarting the Kobo…"
local MESSAGE = "Wi-Fi isn’t responding. Restart the Kobo to fix it."
local function write(path, data)
    local f = assert(io.open(path, "wb")); f:write(data); f:close()
end

-- opts: wake (the restore after a real sleep) or a startup restore of a session opened from
-- Kobo Home; at = seconds after the wake or the opening when the restart starts; log =
-- "saved" or "saving" (it ends 2 s after the restart starts); tap = a tap while the notice paints.
local case_number = 0
-- slow = { at, takes }: an unrelated task due `at` s after the restart starts that runs for
-- `takes` s and schedules a follow-up; tap_at: a tap queued that long after the restart starts.
local function run(label, opts)
    case_number = case_number + 1
    local dir = tmp .. "/case" .. case_number
    assert(os.execute("mkdir -p '" .. dir .. "'") == 0)
    resetUI()
    rows, inputs, idle, rebooted, paint_pending, tap_during_paint = {}, {}, false, false, false, opts.tap
    hooks = {}
    now, kernel_slept, home_launch = 0, 0, not opts.wake
    QuietWifi.restart_guard_path = dir .. "/guard"
    QuietWifi.open_once_path = dir .. "/open-fern-once"
    QuietWifi.restart_spent_path = dir .. "/spent"
    QuietWifi.radio_log_state_path = dir .. "/radio-log"
    QuietWifi.radio_log_tool = dir .. "/no-tools.sh"
    local manager = { isWifiOn = function() return true end }
    local quiet = QuietWifi.new(manager, function() return false end)
    quiet:opened(false)
    if opts.wake then
        now = 600 -- long after the opening
        quiet:sleeping()
        kernel_slept = kernel_slept + 120
        check(quiet:woke() == true, label .. ": the wake counts as a real sleep")
    end
    now = now + opts.at
    write(QuietWifi.radio_log_state_path, (opts.log == "saved" and "saved" or "running") .. "\n")
    if opts.log == "saving" then
        UIManager:scheduleIn(2, function() write(QuietWifi.radio_log_state_path, "saved\n") end)
    end
    local started = quiet:startupRestart(0, opts.wake)
    if opts.slow then
        UIManager:scheduleIn(opts.slow.at, function()
            now = now + opts.slow.takes
            UIManager:nextTick(function() end)
        end)
    end
    if opts.tap_at then
        inputs[#inputs + 1] = now + opts.tap_at
    end
    for _ = 1, 500 do
        if rebooted or idle then break end
        UIManager:handleInput()
    end
    print(label .. ": " .. table.concat(rows, " | "))
    check(not UIManager._zeromqs[1], label .. ": no message queue left behind")
    return started, dir
end
local function shown(text)
    for _, row in ipairs(rows) do
        if row == "show " .. text then return true end
    end
    return false
end
local function index(row)
    for i, r in ipairs(rows) do
        if r == row then return i end
    end
end

-- 1. Y14: a tap while the notice paints, the radio log saved already.
local started, dir = run("wake, log saved, tap", { wake = true, at = 12, log = "saved", tap = true })
check(started and shown(RESTARTING), "wake, log saved, tap: the restart starts and its notice shows")
check(not rebooted and not file_exists(dir .. "/guard"),
    "wake, log saved, a tap while the notice paints: no reboot, no guard (11.5 Y14)")
check(shown(MESSAGE) and index("tap") and index("tap") < index("show " .. MESSAGE),
    "wake, log saved, a tap while the notice paints: the tap first, then the restart message")

-- Y14, pass 3: another task runs past the last look's second while a tap is queued.
started, dir = run("wake, log saved, slow task, tap", { wake = true, at = 12, log = "saved",
    slow = { at = 1.9, takes = 0.45 }, tap_at = 2.075 })
check(not rebooted and not file_exists(dir .. "/guard"),
    "wake, a tap queued while another task runs past the last look's second: no reboot, no guard (11.5 Y14)")
check(index("tap") and shown(MESSAGE) and index("tap") < index("show " .. MESSAGE),
    "wake, slow task and tap: the tap is handled first, then the restart message")
started, dir = run("wake, log saved, slow task, no input", { wake = true, at = 12, log = "saved",
    slow = { at = 1.9, takes = 0.45 } })
check(rebooted and file_exists(dir .. "/guard"), "wake, slow task, no input: the reboot")

-- 2. The December 11 case: nothing touched the Kobo.
started, dir = run("wake, log saved, no input", { wake = true, at = 25, log = "saved" })
check(rebooted and file_exists(dir .. "/guard") and not shown(MESSAGE),
    "wake, log saved, no input: the notice, the guard and the reboot")
check(index("reboot") > index("show " .. RESTARTING), "wake, no input: the reboot comes after the notice")
started, dir = run("wake, log saving, tap", { wake = true, at = 12, log = "saving", tap = true })
check(not rebooted and not file_exists(dir .. "/guard") and shown(MESSAGE),
    "wake, log still saving, a tap while the notice paints: no reboot, the restart message")
started, dir = run("wake, log saving, no input", { wake = true, at = 25, log = "saving" })
check(rebooted and file_exists(dir .. "/guard"), "wake, log still saving, no input: the reboot")

-- 3. Y16: the 30 s at the last look, for the startup restart only.
started, dir = run("startup at 29.5 s", { at = 29.5, log = "saved" })
check(started and shown(RESTARTING), "startup at 29.5 s: inside the 30 s, the restart starts")
check(not rebooted and not file_exists(dir .. "/guard") and shown(MESSAGE),
    "startup at 29.5 s, the last look after 30 s: no reboot, the restart message (11.5 Y16)")
check(index("log Kobo Wi-Fi: no automatic restart: more than 30 s since Fern opened") ~= nil,
    "startup at 29.5 s: the log says why")
started, dir = run("startup at 10 s", { at = 10, log = "saved" })
check(rebooted and file_exists(dir .. "/guard"), "startup at 10 s: the reboot")
started, dir = run("wake at 29.5 s", { wake = true, at = 29.5, log = "saved" })
check(rebooted and file_exists(dir .. "/guard"),
    "29.5 s after the wake, no input: the reboot (the input check stands for the window)")

os.exit(failures == 0 and 0 or 1)
