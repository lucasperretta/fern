-- run-host: {repo} {stock} {tmp}
-- Wake and join (bug hunt E15): the user wakes the Kobo while the sleep-time quiet Wi-Fi
-- connection is still running, then asks for the network. When the connection completes,
-- the sleep sync's callback runs first; it must not power Wi-Fi off under the user's action.
--
-- Usage: luajit tests/quiet-wifi-wake-join.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the real koboquietwifi.lua (every core patch that touches it, in build-release.py
-- order) and StorytellerSuspendSync.lua / StorytellerBookmarkJob.lua (the four Storyteller
-- Sync patches) into <tmp dir>. The quiet connection runs in a real forked worker that
-- connects after 1 s. Settings: wifi_enable_action = "turn_on", auto_restore_wifi off
-- (stock default). Each case: lock (SuspendSync starts the quiet bring-up), then:
--   1. wake, then a network action through the patched NetworkMgr:runWhenConnected
--      (verbatim quiet branch): the action runs, Wi-Fi stays on, wifi_was_on matches;
--   2. wake, no network action: the sleep sync still powers Wi-Fi off;
--   3. wake with auto_restore_wifi on and Wi-Fi saved as on: Wi-Fi stays on (as before);
--   4. no wake: the position is written, then Wi-Fi goes off.
local TEST_NET = "home" -- a made-up network name for the stand-ins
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

-- Settings: Wi-Fi action "turn_on", auto_restore_wifi off (stock default); case 3 changes it.
local settings
G_reader_settings = {
    readSetting = function(_, key) return settings[key] end,
    isTrue = function(_, key) return settings[key] == true end,
    makeTrue = function(_, key) settings[key] = true end,
}

-- NetworkMgr: Wi-Fi starts off. In the worker, the radio comes up and associates after 1 s;
-- in the parent, queryNetworkState reads the result (as sysfs and wpa_supplicant would).
local radio, associated = false, false
local NetworkMgr = { pending_connection = false, wifi_was_on = false, is_connected = false }
function NetworkMgr:isWifiOn() return radio end
function NetworkMgr:isConnected() return radio and associated end
function NetworkMgr:getConfiguredNetworks() return {} end
function NetworkMgr:getCurrentNetwork() return associated and { ssid = TEST_NET } or nil end
function NetworkMgr:getAllSavedNetworks() return { data = {} } end
function NetworkMgr:obtainIP() return 0 end
-- The worker runs in its own process: it leaves a marker that the parent reads, as the
-- parent would read sysfs and wpa_supplicant.
local link_file = tmp .. "/associated"
os.remove(link_file)
function NetworkMgr:queryNetworkState()
    local f = io.open(link_file, "rb")
    if f then f:close(); radio, associated = true, true end
    self.is_connected = radio and associated
end
function NetworkMgr:turnOffWifi(complete)
    os.remove(link_file)
    radio, associated = false, false
    self.is_connected = false
    if complete then complete() end
end
-- The patched manager.lua's disableWifi, reduced to what touches the quiet path.
function NetworkMgr:disableWifi()
    local quiet_wifi = self.quietWifi
    if quiet_wifi then
        quiet_wifi.disabling = true
        quiet_wifi:cancel()
    end
    self.lease_ssid = nil
    self:turnOffWifi()
    UIManager:broadcastEvent({ name = "NetworkDisconnecting" })
    self.pending_connection = false
    if quiet_wifi then quiet_wifi.disabling = nil end
end
-- The patched manager.lua's runWhenConnected, quiet branch verbatim.
function NetworkMgr:runWhenConnected(callback)
    if self.quietWifi and self.pending_connection
            and G_reader_settings:readSetting("wifi_enable_action") == "turn_on" then
        self.quietWifi:request(callback)
    elseif self:isConnected() and not (self.quietWifi and (self.quietWifi.cleanup or self.quietWifi.suspended
            or self.quietWifi.disabling)) then
        callback()
    else
        error("not reached in this test: beforeWifiAction")
    end
end
loaded["ui/network/manager"] = NetworkMgr

local quiet_env = setmetatable({
    -- Keep the module's /tmp cleanup on the host side effect free.
    os = setmetatable({ remove = function(path) if not path:find("^/tmp/") then return os.remove(path) end end },
        { __index = os }),
}, { __index = _G })
local QuietWifi = setfenv(assert(loadfile(build_dir .. "/core/" .. quiet_path)), quiet_env)()
local Device = { screen_saver_mode = false, suspend_wait_timeout = 15 }
function Device:getPowerDevice() return { getCapacity = function() return 80 end } end
function Device:rescheduleSuspend() end
loaded["device"] = Device

package.path = build_dir .. "/sync/?.lua;" .. package.path
local SuspendSync = require("StorytellerSuspendSync")
SuspendSync.BOUND, SuspendSync.HOLD_CAP, SuspendSync.POLL = 10, 15, 0.02
local session, position = {}, {}
local written
local book_sync = {
    suspendCandidate = function() return session, position end,
    significantChange = function() return true end,
    suspendWork = function() return function() return { ok = true } end end,
    applySuspendResult = function() written = true; return true end,
}

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end

-- One lock with the quiet bring-up; `after_wake` runs once the user woke the Kobo, or
-- with nil the Kobo stays asleep.
local function case(name, saved, after_wake, fail_sleep)
    settings = { wifi_enable_action = "turn_on" }
    for key, value in pairs(saved or {}) do settings[key] = value end
    radio, associated, written = false, false, false
    os.remove(link_file)
    broadcasts = {}
    NetworkMgr.pending_connection, NetworkMgr.is_connected = false, false
    NetworkMgr.wifi_was_on = settings.wifi_was_on or false
    local quiet = QuietWifi.new(NetworkMgr, function()
        -- The worker: power the radio, then associate after 1 s.
        if fail_sleep and Device.screen_saver_mode then return false end
        radio = true
        C.usleep(1000000)
        associated = true
        assert(io.open(link_file, "wb")):close()
        return true
    end)
    NetworkMgr.quietWifi = quiet
    local sync = SuspendSync:new(book_sync)
    -- Lock: the suspend marks the quiet path suspended and shows the sleep screen.
    Device.screen_saver_mode, quiet.suspended = true, true
    sync:onSuspend()
    runUntil(function() return sync.job and sync.job.phase == "connecting" end, 2)
    assert(quiet.connection and NetworkMgr.pending_connection, "the quiet worker is running")
    if after_wake then
        -- Wake (Kobo resume and NetworkListener:onResume lift the suspended flag).
        Device.screen_saver_mode, quiet.suspended = false, false
        sync:onResume()
        after_wake(quiet)
    end
    runUntil(function() return sync.job == nil and not quiet.connection and not quiet.cleanup end, 8)
    print(name .. ": events " .. table.concat(broadcasts, ", "))
end

-- 1. Wake, then a network action: for example a Storyteller Home refresh or a Wikipedia lookup.
local ran = false
case("wake and act", nil, function()
    NetworkMgr:runWhenConnected(function() ran = true end)
end)
check(ran, "the user's network action ran after the connection completed")
check(radio, "Wi-Fi is still on for the user (radio on: " .. tostring(radio) .. ")")
check(not (settings.wifi_was_on and not radio),
    string.format("saved Wi-Fi state matches the radio (wifi_was_on=%s, radio on=%s)",
        tostring(settings.wifi_was_on), tostring(radio)))

-- 2. Wake, nothing asks for the network: Wi-Fi goes off once the connection completes.
case("wake only", nil, function() end)
check(not radio, "a wake without a network action still powers Wi-Fi off (radio on: " .. tostring(radio) .. ")")
check(not settings.wifi_was_on, "a wake without a network action saves nothing")

-- 3. Wake with Wi-Fi saved as on and auto_restore_wifi: the wake restore keeps it on.
case("wake with auto-restore", { auto_restore_wifi = true, wifi_was_on = true }, function(quiet)
    quiet:restore()
end)
check(radio, "auto_restore_wifi keeps Wi-Fi on after the wake (radio on: " .. tostring(radio) .. ")")

-- 4. No wake: the write, then Wi-Fi off.
case("asleep", nil, nil)
check(written, "asleep: the position was written")
check(not radio, "asleep: Wi-Fi is off after the write (radio on: " .. tostring(radio) .. ")")

-- 5. The short sleep worker fails after wake. The restore owns one full attempt.
local calls = 0
case("wake during a failing sleep sync", { auto_restore_wifi = true, wifi_was_on = true }, function(quiet)
    quiet:restore({ wake = false }) -- the kernel never slept
    NetworkMgr:runWhenConnected(function() calls = calls + 1 end)
end, true)
check(radio and calls == 1 and not written, "the restore recovers the action once without resuming the sleep write")
check(table.concat(broadcasts, ",") == "NetworkConnecting,NetworkDisconnected,NetworkConnecting,NetworkConnected",
    "the failed sleep worker powers off before one full restore")

for _, pid in ipairs(children) do C.kill(pid, 9); C.waitpid(pid, ffi.new("int[1]"), 0) end
os.remove(link_file)
os.exit(failures == 0 and 0 or 1)
