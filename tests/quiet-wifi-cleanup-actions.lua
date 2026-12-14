-- run-host: {repo} {stock} {tmp}
-- Actions during the quiet power-off (bug hunt E18): network actions started while the
-- quiet Wi-Fi path powers the radio off after a failed background connection wait for
-- that power-off and then get one new attempt, instead of being dropped without a word.
--
-- Usage: luajit tests/quiet-wifi-cleanup-actions.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the shipped koboquietwifi.lua and manager.lua (stock v2026.07.1 plus every core
-- patch that touches them, in build-release.py order) into <tmp dir>. The NetworkMgr
-- helpers runWhenConnected, runWhenOnline, willRerunWhenOnline and beforeWifiAction are
-- taken verbatim from the built manager.lua; the backend (radio, wpa_supplicant, DHCP) is
-- a stub whose state is a file, so forked workers and the UI side agree. Settings:
-- wifi_enable_action = "turn_on". The first five cases start with a wake restore (QuietWifi:restore)
-- out of range: the worker fails and the completion starts the `cleanup` job (turnOffWifi
-- in a child, 1.5 s here). Then:
--   1. the user starts four network actions, one through each helper: after the power-off,
--      exactly one new attempt starts, it connects, and every action runs;
--      willRerunWhenOnline told its caller the truth (it reran);
--   2. nobody asks: no new attempt (a failed background restore never retries by itself);
--   3. the actions are asked, then the user's Off (cancel) during the power-off: dropped,
--      no new attempt;
--   4. the actions are asked while the automatic restart is pending: no new attempt, and
--      nothing is left queued for later;
--   5. the power-off records a radio fault, so the new attempt is refused: the runWhenOnline
--      and willRerunWhenOnline actions run at once and fail with their own error (as
--      whenOnline lets them when the radio needs a restart); the runWhenConnected and
--      beforeWifiAction ones are dropped, as request drops them; no new attempt.
local TEST_NET = "home" -- a made-up network name for the stand-ins
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")
local ffi = require("ffi")
ffi.cdef[[
int fork(void);
int waitpid(int pid, int *status, int options);
int kill(int pid, int sig);
int setpgid(int pid, int pgid);
void _exit(int status);
int usleep(unsigned int usec);
typedef struct { long tv_sec; int tv_usec; } fern_timeval;
int gettimeofday(fern_timeval *tv, void *tz);
static const int EINTR = 4;
static const int WNOHANG = 1;
]]
local C = ffi.C

-- Build the two files from stock plus the core patches (hunk-aware filter, as in tests/run-host.sh).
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
rm -rf "$2"; mkdir -p "$2/$4"
cp "$3/frontend/ui/network/manager.lua" "$2/$4/manager.lua"
for patch in wifi-launch-trace quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$4/manager.lua" "$4/koboquietwifi.lua" \
        | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s' '%s'", script, repo, build_dir, stock, network_dir)) == 0,
    "could not build the files")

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
loaded["ui/widget/infomessage"] = { new = function(_, data) return data end } -- the radio fault notice (case 5)
loaded["ui/event"] = { new = function(_, name) return { name = name } end }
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
    usleep = function(usec) C.usleep(usec) end,
}

-- A scheduler on real time.
local tasks, broadcasts, notices = {}, {}, {}
local UIManager = {
    scheduleIn = function(_, seconds, fn, ...)
        tasks[#tasks + 1] = { due = now_us() + seconds * 1000000, fn = fn, args = { ... }, n = select("#", ...) }
    end,
    unschedule = function(_, fn)
        for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
    end,
    broadcastEvent = function(_, event) broadcasts[#broadcasts + 1] = event.name end,
    topdown_widgets_iter = function() return function() end end,
    show = function(_, widget) notices[#notices + 1] = widget end,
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

local settings = { wifi_enable_action = "turn_on" }
G_reader_settings = {
    readSetting = function(_, key) return settings[key] end,
    isTrue = function(_, key) return settings[key] == true end,
    makeTrue = function(_, key) settings[key] = true end,
}

-- The backend. A file stands for "associated with an address", so the forked workers and
-- this side agree; another counts the connection attempts. The first attempt is out of
-- range, later ones connect.
local link_file, attempts_file = tmp .. "/associated", tmp .. "/attempts"
local function linked()
    local f = io.open(link_file, "rb")
    if f then f:close() end
    return f ~= nil
end
local NetworkMgr = { pending_connection = false, wifi_was_on = true, is_connected = false }
function NetworkMgr:isWifiOn() return linked() end
function NetworkMgr:isConnected() return linked() end
function NetworkMgr:isOnline() return linked() end
function NetworkMgr:hasLeaseForCurrentNetwork() return false end
function NetworkMgr:getConfiguredNetworks() return {} end
function NetworkMgr:getCurrentNetwork() return linked() and { ssid = TEST_NET } or nil end
function NetworkMgr:getAllSavedNetworks() return { data = {} } end
function NetworkMgr:obtainIP() return 0 end
function NetworkMgr:queryNetworkState() self.is_connected = linked() end
function NetworkMgr:setBeforeActionFlag() self._before_action_tripped = true end
function NetworkMgr:turnOffWifi() C.usleep(1500000); os.remove(link_file) end -- runs in the cleanup child
function NetworkMgr:turnOnWifiAndWaitForConnection() error("not reached: the quiet branch handles turn_on") end

-- The four helpers, verbatim from the built manager.lua.
local built = assert(io.open(build_dir .. "/" .. network_dir .. "/manager.lua", "rb")):read("*a")
local function extract(name)
    local start = assert(built:find("\nfunction NetworkMgr:" .. name .. "%("), name .. " not found")
    local stop = assert(built:find("\nend\n", start + 1, true), name .. " has no end")
    return built:sub(start + 1, stop + 4)
end
local source = extract("beforeWifiAction") .. extract("runWhenOnline") .. extract("runWhenConnected")
    .. extract("willRerunWhenOnline")
setfenv(assert(loadstring(source, "=manager.lua helpers")), setmetatable({ NetworkMgr = NetworkMgr }, { __index = _G }))()
loaded["ui/network/manager"] = NetworkMgr

local quiet_env = setmetatable({
    -- Keep the module's /tmp cleanup on the host side effect free.
    os = setmetatable({ remove = function(path) if not path:find("^/tmp/") then return os.remove(path) end end },
        { __index = os }),
}, { __index = _G })
local QuietWifi = setfenv(assert(loadfile(build_dir .. "/" .. network_dir .. "/koboquietwifi.lua")), quiet_env)()

local function attempts()
    local f = io.open(attempts_file, "rb")
    if not f then return 0 end
    local n = tonumber(f:read("*a")) or 0
    f:close()
    return n
end
local function count(name)
    local n = 0
    for _, event in ipairs(broadcasts) do if event == name then n = n + 1 end end
    return n
end
local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function settle(quiet)
    runUntil(function()
        return quiet.cleanup == nil and quiet.connection == nil and quiet.dns == nil
            and not NetworkMgr.pending_connection
    end, 10)
    local deadline = now_us() + 500000
    runUntil(function() return now_us() >= deadline end, 1)
end

-- A restore or sleep sync fails out of range. Run `during` in the power-off.
local function case(name, during, sleep)
    os.remove(link_file); os.remove(attempts_file)
    tasks, broadcasts, notices = {}, {}, {}
    NetworkMgr.pending_connection, NetworkMgr.is_connected = false, false
    NetworkMgr.wifi_was_on = true
    settings.auto_restore_wifi, settings.fern_wifi_user_off = true, false
    local quiet = QuietWifi.new(NetworkMgr, function()
        local n = attempts() + 1
        local file = assert(io.open(attempts_file, "wb"))
        file:write(n)
        file:close()
        if not sleep then C.usleep(300000) end
        if n == 1 or sleep and sleep.fail_again then return false end
        assert(io.open(link_file, "wb")):close()
        return true
    end)
    NetworkMgr.quietWifi = quiet
    if sleep then
        quiet:connectFor(10, function(ok)
            sleep.replies = (sleep.replies or 0) + 1
            sleep.connected = ok
        end)
        if sleep.before then sleep.before(quiet) end
    else
        quiet:restore()
    end
    assert(quiet.connection and NetworkMgr.pending_connection, "the background connection started")
    runUntil(function() return quiet.cleanup ~= nil end, 5)
    local result = during(quiet)
    settle(quiet)
    if sleep then
        check(sleep.replies == 1 and sleep.connected == false, name .. " reports the sleep failure just once")
    end
    print(name .. ": events " .. table.concat(broadcasts, ", "))
    return quiet, result
end

-- 1. Four actions during the power-off.
local ran = {}
local quiet, rerun = case("actions", function()
    NetworkMgr:runWhenConnected(function() ran.connected = true end)
    NetworkMgr:runWhenOnline(function() ran.online = true end)
    local rerun = NetworkMgr:willRerunWhenOnline(function() ran.rerun = true end)
    NetworkMgr:beforeWifiAction(function() ran.before = true end)
    return rerun
end)
check(rerun == true, "willRerunWhenOnline asks its caller to wait for the rerun")
check(count("NetworkConnecting") == 2 and attempts() == 2,
    string.format("exactly one new attempt after the power-off (attempts: %d)", attempts()))
for _, item in ipairs{ { "connected", "runWhenConnected" }, { "online", "runWhenOnline" },
        { "rerun", "willRerunWhenOnline" }, { "before", "beforeWifiAction" } } do
    check(ran[item[1]], item[2] .. " action ran once the new attempt connected")
end
check(#notices == 0, "nothing shown")

-- 2. Nobody asks: a failed background restore doesn't retry by itself.
case("no action", function() end)
check(count("NetworkConnecting") == 1 and attempts() == 1, "no new attempt without an action")

-- 3. The user's Off during the power-off drops the queued actions.
ran = {}
quiet = case("Off", function(q)
    NetworkMgr:runWhenConnected(function() ran.connected = true end)
    NetworkMgr:willRerunWhenOnline(function() ran.rerun = true end)
    q:cancel()
    NetworkMgr.pending_connection = false
end)
check(count("NetworkConnecting") == 1 and attempts() == 1, "Off: no new attempt")
check(not ran.connected and not ran.rerun and quiet.after_cleanup == nil, "Off: the queued actions are dropped")

-- 4. The automatic restart is pending (restartNow waits for the power-off, then cancels).
ran = {}
quiet = case("restart pending", function(q)
    q.restarting = true
    NetworkMgr:runWhenConnected(function() ran.connected = true end)
    NetworkMgr:runWhenOnline(function() ran.online = true end)
end)
check(count("NetworkConnecting") == 1 and attempts() == 1, "restart pending: no new attempt")
check(not ran.connected and not ran.online and quiet.after_cleanup == nil,
    "restart pending: nothing ran and nothing is left queued")

-- 5. The power-off records a radio fault: the retry is refused.
ran = {}
quiet = case("radio fault", function(q)
    q.radioFault = function() return true end
    NetworkMgr:runWhenConnected(function() ran.connected = true end)
    NetworkMgr:runWhenOnline(function() ran.online = NetworkMgr:isConnected() and "online" or "offline" end)
    NetworkMgr:willRerunWhenOnline(function() ran.rerun = NetworkMgr:isConnected() and "online" or "offline" end)
    NetworkMgr:beforeWifiAction(function() ran.before = true end)
end)
check(count("NetworkConnecting") == 1 and attempts() == 1, "radio fault: no new attempt")
check(ran.online == "offline" and ran.rerun == "offline",
    "radio fault: the runWhenOnline and willRerunWhenOnline actions ran (offline, to fail with their own error)")
check(not ran.connected and not ran.before, "radio fault: the runWhenConnected and beforeWifiAction actions are dropped")
check(quiet.fault_noticed and quiet.after_cleanup == nil, "radio fault: the fault is noticed and nothing is left queued")

-- Wake during sleep sync or its power-off. Control these workers by polling,
-- so no artificial delay in the power-off is needed.
function NetworkMgr:turnOffWifi() os.remove(link_file) end
local function restore(q) q:restore({ wake = false }) end
case("wake during power-off", restore, {})
check(attempts() == 2 and linked(), "a wake during the sleep power-off restores Wi-Fi without an action")

local connected, online = 0, 0
local function connectedAction() connected = connected + 1 end
local function onlineAction() online = online + 1 end
local function actions(q)
    restore(q)
    NetworkMgr:runWhenConnected(connectedAction)
    NetworkMgr:willRerunWhenOnline(onlineAction)
end
case("wake before power-off", function() end, { before = actions })
check(attempts() == 2 and connected == 1 and online == 1,
    "the wake restore carries both kinds of action across a failed sleep sync")
connected, online = 0, 0
case("wake and actions", actions, { before = actions })
check(attempts() == 2 and connected == 1 and online == 1,
    "actions requested both before and during power-off run once after one restore")

quiet = case("failed restore", restore, { before = restore, fail_again = true })
check(attempts() == 2 and not linked() and not quiet.after_cleanup, "a failed restore never queues itself")
for _, reason in ipairs{ "Off", "saved off", "restore disabled", "sleep", "exit", "manual takeover", "radio fault" } do
    local restart = false
    local broadcast = UIManager.broadcastEvent
    quiet = case(reason, function(q)
        q:restore({ wake = true })
        if reason == "Off" then
            settings.fern_wifi_user_off = true
        elseif reason == "saved off" then
            NetworkMgr.wifi_was_on = false
        elseif reason == "restore disabled" then
            settings.auto_restore_wifi = false
        elseif reason == "sleep" then
            q.suspended = true
        elseif reason == "manual takeover" then
            function UIManager:broadcastEvent(event)
                broadcast(self, event)
                if event.name == "NetworkDisconnected" then
                    NetworkMgr.pending_connection = true
                    self:nextTick(function() NetworkMgr.pending_connection = false end)
                end
            end
        elseif reason == "radio fault" then
            q.radioFault = function() return true end
            q.startupRestart = function() restart = true end
        else
            q:cancel()
            NetworkMgr.pending_connection = false
        end
    end, { before = actions })
    UIManager.broadcastEvent = broadcast
    check(attempts() == 1 and not quiet.after_cleanup and not quiet.manual_callbacks and not restart and connected == 1,
        reason .. " stops the delayed restore without restarting")
end

for _, pid in ipairs(children) do C.kill(pid, 9); C.waitpid(pid, ffi.new("int[1]"), 0) end
os.remove(link_file); os.remove(attempts_file)
os.exit(failures == 0 and 0 or 1)
