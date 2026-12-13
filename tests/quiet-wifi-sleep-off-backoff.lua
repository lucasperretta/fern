-- run-host: {repo} {stock} {tmp}
-- Sleep sync backoff (bug hunt E14): turning Wi-Fi off after waking, while the sleep-time
-- quiet connection is still running, must not start the 30-minute out-of-range backoff.
--
-- Usage: luajit tests/quiet-wifi-sleep-off-backoff.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the real koboquietwifi.lua (every core patch that touches it, in build-release.py
-- order) and StorytellerSuspendSync.lua / StorytellerBookmarkJob.lua (the four Storyteller
-- Sync patches) into <tmp dir>. The quiet connection runs in a real forked worker.
--   1. Lock, wake, then the user's Off (NetworkMgr:disableWifi, which cancels the quiet
--      worker first, as in the patched manager.lua) while the worker is still associating:
--      only connectFor's timer answers, with "timeout", for a cancelled attempt. No backoff.
--   2. Control: asleep, the attempt fails by itself (out of range): the backoff starts.
--   3. Control: awake, the attempt still runs its course and fails: the backoff starts too.
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")
local ffi = require("ffi")
ffi.cdef[[
int fork(void);
int waitpid(int pid, int *status, int options);
int kill(int pid, int sig);
int setpgid(int pid, int pgid);
int getpid(void);
int getppid(void);
void _exit(int status);
int usleep(unsigned int usec);
typedef struct { long tv_sec; int tv_usec; } fern_timeval;
int gettimeofday(fern_timeval *tv, void *tz);
static const int EINTR = 4;
static const int WNOHANG = 1;
]]
local C = ffi.C

-- Build the modules from the patches (hunk-aware filter, as in tests/run-host.sh).
local build_dir = tmp .. "/build"
local quiet_path = ".adds/koreader/frontend/ui/network/koboquietwifi.lua"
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
rm -rf "$2"; mkdir -p "$2/sync" "$2/core"
for patch in storyteller-book-sync storyteller-keep-kobo-responsive-v2 storyteller-suspend-sync storyteller-session-fixes; do
    patch_files "$1/patches/$patch.patch" StorytellerBookSync.lua StorytellerBookmarkJob.lua \
        StorytellerSuspendSync.lua | (cd "$2/sync" && patch -s -F0 -p1)
done
for patch in quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$3" | (cd "$2/core" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s'", script, repo, build_dir, quiet_path)) == 0,
    "could not build the modules")

local function now_us()
    local tv = ffi.new("fern_timeval")
    C.gettimeofday(tv, nil)
    return tonumber(tv.tv_sec) * 1000000 + tonumber(tv.tv_usec)
end
local loaded = package.loaded
loaded["ui/time"] = {
    now = now_us, monotonic = now_us,
    s = function(seconds) return math.floor(seconds * 1000000) end,
    to_s = function(value) return value / 1000000 end,
}
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["gettext"] = function(text) return text end
loaded["ffi/posix_h"] = true
loaded["libs/libkoreader-lfs"] = { attributes = function() return nil end } -- no radio fault marker
loaded["ui/event"] = { new = function(_, name) return { name = name } end }
loaded["json"] = dofile(stock .. "/common/dkjson.lua")
local children = {}
loaded["ffi/util"] = {
    runInSubProcess = function(func)
        io.stdout:flush()
        local pid = C.fork()
        if pid == 0 then
            pcall(func)
            C._exit(0)
        end
        children[#children + 1] = pid
        return pid
    end,
    isSubProcessDone = function(pid)
        local status = ffi.new("int[1]")
        local ret = C.waitpid(pid, status, 1)
        return ret == pid or ret == -1
    end,
    usleep = function(usec) C.usleep(usec) end,
}

-- A scheduler on real time.
local tasks, broadcasts = {}, {}
local UIManager = {
    scheduleIn = function(_, seconds, fn, ...)
        tasks[#tasks + 1] = { due = now_us() + seconds * 1000000, fn = fn, args = { ... }, n = select("#", ...) }
    end,
    unschedule = function(_, fn)
        for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
    end,
    broadcastEvent = function(_, event) broadcasts[#broadcasts + 1] = event.name end,
    topdown_widgets_iter = function() return function() end end,
    show = function() end,
}
function UIManager.nextTick(self, fn, ...) self:scheduleIn(0, fn, ...) end
loaded["ui/uimanager"] = UIManager
local function runUntil(condition, limit)
    local stop = now_us() + limit * 1000000
    while not condition() do
        table.sort(tasks, function(a, b) return a.due < b.due end)
        local task = tasks[1]
        if task and task.due <= now_us() then
            table.remove(tasks, 1)
            task.fn(unpack(task.args, 1, task.n))
        else
            assert(now_us() < stop, "timed out waiting")
            C.usleep(2000)
        end
    end
end

-- NetworkMgr: Wi-Fi off and in range; the worker is still associating when the user acts.
local NetworkMgr = { pending_connection = false }
function NetworkMgr:isWifiOn() return false end
function NetworkMgr:isConnected() return false end
function NetworkMgr:queryNetworkState() end
function NetworkMgr:getCurrentNetwork() return nil end
function NetworkMgr:turnOffWifi() end -- runs in the quiet path's cleanup child
-- The patched manager.lua's disableWifi, reduced to what touches the quiet path.
function NetworkMgr:disableWifi()
    local quiet_wifi = self.quietWifi
    if quiet_wifi then
        quiet_wifi.disabling = true
        quiet_wifi:cancel()
    end
    UIManager:broadcastEvent({ name = "NetworkDisconnecting" })
    self.pending_connection = false
    if quiet_wifi then quiet_wifi.disabling = nil end
end
loaded["ui/network/manager"] = NetworkMgr

local quiet_env = setmetatable({
    -- Keep the module's /tmp cleanup on the host side effect free.
    os = setmetatable({ remove = function(path) if not path:find("^/tmp/") then return os.remove(path) end end },
        { __index = os }),
}, { __index = _G })
local QuietWifi = setfenv(assert(loadfile(build_dir .. "/core/" .. quiet_path)), quiet_env)()
-- The worker (forked, so it sees the mode set before the attempt): still associating
-- for 30 s, or out of range after 0.2 s.
local worker = "associating"
local quiet = QuietWifi.new(NetworkMgr, function()
    if worker == "out of range" then
        C.usleep(200000)
        return false
    end
    for _ = 1, 300 do C.usleep(100000) end
    return false
end)
NetworkMgr.quietWifi = quiet

local Device = { screen_saver_mode = false, suspend_wait_timeout = 15 }
function Device:getPowerDevice() return { getCapacity = function() return 80 end } end
function Device:rescheduleSuspend() end
loaded["device"] = Device
G_reader_settings = { isTrue = function() return false end }

package.path = build_dir .. "/sync/?.lua;" .. package.path
local SuspendSync = require("StorytellerSuspendSync")
SuspendSync.BOUND, SuspendSync.HOLD_CAP, SuspendSync.POLL = 1.5, 4, 0.02
local session, position = {}, {}
local book_sync = {
    suspendCandidate = function() return session, position end,
    significantChange = function() return true end,
}
local sync = SuspendSync:new(book_sync)

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function lock()
    Device.screen_saver_mode, quiet.suspended = true, true
    sync:onSuspend()
    runUntil(function() return sync.job and sync.job.phase == "connecting" end, 2)
    assert(quiet.connection, "the quiet worker is running")
end
local function wake()
    Device.screen_saver_mode, quiet.suspended = false, false
    sync:onResume()
end
local function backoffLeft()
    return SuspendSync.backoff_until and SuspendSync.backoff_until - os.time()
end

-- 1. Lock, wake, then the user's Off while the quiet connection is still running.
lock()
wake()
NetworkMgr:disableWifi()
runUntil(function() return sync.job == nil end, 5)
check(SuspendSync.backoff_until == nil, "the user's Off after waking does not start the backoff (left: "
    .. tostring(backoffLeft()) .. ")")

-- 2. Asleep, out of range: the attempt fails by itself.
worker = "out of range"
SuspendSync.backoff_until = nil
lock()
runUntil(function() return sync.job == nil and quiet.cleanup == nil end, 5)
check((backoffLeft() or 0) > 1700, "an out-of-range attempt while asleep starts the backoff (left: "
    .. tostring(backoffLeft()) .. ")")

-- 3. Woken during it, out of range: the attempt still ran its course.
SuspendSync.backoff_until = nil
Device.screen_saver_mode = false
lock()
wake()
runUntil(function() return sync.job == nil and quiet.cleanup == nil end, 5)
check((backoffLeft() or 0) > 1700, "an out-of-range attempt that ran its course after a wake starts it too (left: "
    .. tostring(backoffLeft()) .. ")")

for _, pid in ipairs(children) do C.kill(pid, 9); C.waitpid(pid, ffi.new("int[1]"), 0) end
os.exit(failures == 0 and 0 or 1)
