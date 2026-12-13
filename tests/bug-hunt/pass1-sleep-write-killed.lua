-- Bug hunt reproduction (pass 1, lifecycle N1): a sleep-time Storyteller write that is
-- killed after the server accepted it leaves the session stale. The close-time write is
-- then skipped and the next open asks the user to choose against this Kobo's own position.
--
-- Usage: luajit tests/bug-hunt/pass1-sleep-write-killed.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds StorytellerBookSync.lua, StorytellerBookmarkJob.lua and StorytellerSuspendSync.lua
-- from the four Storyteller Sync patches into <tmp dir> (as tests/run-host.sh does). The
-- fake Storyteller server keeps its bookmark in a file, so the forked child's write is
-- visible to the parent. After the write, the child's read-back is slow, so the parent
-- kills the child after the server stored the position. Two paths kill it:
--   A. Wi-Fi about to power off: BookSync:writeBeforeWifiOff -> BookmarkJob.run deadline
--      (WIFI_OFF_TIMEOUT, lowered from 3 s to 1 s to keep the test short).
--   B. Wake during the "writing" phase: SuspendSync:onResume -> job.cancel_write().
-- Then the user reads on and closes the book (BookSync:close), and reopens it
-- (BookSync:compare). Expected: the close writes the newer position and no prompt appears.
-- C: a second sleep after a lost write still writes. D (control): a later change from
-- another device is still treated as foreign. Regression test for the session fixes patch.
-- run-host: {repo} {stock} {tmp}
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")
local ffi = require("ffi")
ffi.cdef[[
int fork(void);
int waitpid(int pid, int *status, int options);
int kill(int pid, int sig);
int getpid(void);
int getppid(void);
void _exit(int status);
int usleep(unsigned int usec);
typedef struct { long tv_sec; int tv_usec; } fern_timeval;
int gettimeofday(fern_timeval *tv, void *tz);
]]
local C = ffi.C
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end

-- Build the plugin modules from the patches (hunk-aware filter, as in tests/run-host.sh).
local build_dir = tmp .. "/sync"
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
rm -rf "$2"; mkdir -p "$2"
for patch in storyteller-book-sync storyteller-keep-kobo-responsive-v2 storyteller-suspend-sync \
        storyteller-session-fixes; do
    patch_files "$1/patches/$patch.patch" StorytellerBookSync.lua StorytellerBookmarkJob.lua \
        StorytellerSuspendSync.lua | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute("bash " .. script .. " '" .. repo .. "' '" .. build_dir .. "'") == 0, "could not build the plugin files")

local function now_us()
    local tv = ffi.new("fern_timeval")
    C.gettimeofday(tv, nil)
    return tonumber(tv.tv_sec) * 1000000 + tonumber(tv.tv_usec)
end
local loaded = package.loaded
loaded["json"] = dofile(stock .. "/common/dkjson.lua")
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["ui/time"] = {
    now = now_us, monotonic = now_us,
    s = function(seconds) return math.floor(seconds * 1000000) end,
    to_s = function(value) return value / 1000000 end,
}
local children = {}
loaded["ffi/util"] = {
    template = function(text, a, b)
        return (text:gsub("%%(%d)", function(n) return tostring(n == "1" and a or b) end))
    end,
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
        local ret = C.waitpid(pid, status, 1) -- WNOHANG
        return ret == pid or ret == -1
    end,
    usleep = function(usec) C.usleep(usec) end,
}

-- A scheduler on real time.
local tasks, shown = {}, {}
local UIManager = {
    scheduleIn = function(_, seconds, fn, ...)
        tasks[#tasks + 1] = { due = now_us() + seconds * 1000000, fn = fn, args = { ... }, n = select("#", ...) }
    end,
    unschedule = function(_, fn)
        for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
    end,
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function() end,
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
local outputs = 0
os.tmpname = function() outputs = outputs + 1; return tmp .. "/job-result-" .. outputs end

-- The Storyteller server: one bookmark, kept in a file shared with the forked children.
local server_file = tmp .. "/server"
local function locator(page) return { href = "ch1", locations = { totalProgression = page / 100 }, page = page } end
local function readServer()
    local f = assert(io.open(server_file, "rb"))
    local page, timestamp = f:read("*n", "*n")
    f:close()
    return { locator = locator(page), timestamp = timestamp }
end
local function writeServer(page, timestamp)
    local f = assert(io.open(server_file, "wb"))
    f:write(string.format("%d %d\n", page, timestamp))
    f:close()
end
local slow_read_back, wrote = false, false
local writes = {}
loaded["StorytellerApi"] = {
    getPosition = function()
        if slow_read_back and wrote then C.usleep(3000000) end -- the read-back answer is slow
        return true, readServer(), 200
    end,
    updatePosition = function(_, _, _, _, position, timestamp)
        writeServer(position.page, timestamp) -- the server stores the write
        wrote = true
        writes[#writes + 1] = position.page
        return true
    end,
}
loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
local here = 10
loaded["LocatorHelper"] = {
    buildCurrentLocator = function() return locator(here) end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page and a.href == b.href or false end,
    createXPathFromLocator = function() return nil end,
    getPageFromLocator = function(loc) return loc.page end,
}
loaded["ui/network/manager"] = { isConnected = function() return true end, isWifiOn = function() return true end,
    quietWifi = {}, pending_connection = false }
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["socket"] = { gettime = function() return now_us() / 1000000 end }
loaded["gettext"] = function(text) return text end
local Device = { screen_saver_mode = true }
function Device:rescheduleSuspend() end
loaded["device"] = Device
G_reader_settings = { isTrue = function() return false end }
package.path = build_dir .. "/?.lua;" .. package.path
local BookSync = require("StorytellerBookSync")
local SuspendSync = require("StorytellerSuspendSync")
BookSync.WIFI_OFF_TIMEOUT = 1

local function plugin()
    return {
        settings = { server_url = "https://fixture.invalid", auth_token = "token" },
        isLoggedIn = function() return true end,
        ui = { document = { getCurrentPage = function() return here end },
            doc_settings = { readSetting = function() return "book" end } },
    }
end
-- The book was opened at page 10, in sync with the server.
local function opened()
    here, wrote, slow_read_back, writes, shown = 10, false, false, {}, {}
    writeServer(10, 1000)
    local p = plugin()
    local sync = BookSync:new(p)
    sync.session = { uuid = "book", position = locator(10), remote = readServer(),
        server_url = p.settings.server_url, token = p.settings.auth_token }
    return sync
end

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function afterwards(label, sync)
    local stored = readServer().locator.page
    here = 30 -- the user reads on, then closes the book
    local writes_before = #writes
    sync:close()
    local closed = readServer().locator.page
    check(#writes > writes_before and closed == 30,
        string.format("%s: close saves page 30 (server had page %d after the killed write; after close: page %d)",
            label, stored, closed))
    local reopened = BookSync:new(plugin())
    reopened:compare(false)
    local prompt = shown[#shown] and shown[#shown].title
    check(prompt == nil, string.format("%s: reopening shows no prompt (shown: %s)", label,
        prompt and prompt:gsub("\n", " / ") or "nothing"))
end

-- A. Wi-Fi about to power off for sleep: the 1 s bound kills the child mid read-back.
do
    local sync = opened()
    here = 20 -- read on, then lock
    slow_read_back = true
    sync:writeBeforeWifiOff()
    slow_read_back, wrote = false, false
    afterwards("A (Wi-Fi off bound)", sync)
end

-- B. Woken during the sleep write: onResume cancels (kills) the child mid read-back.
do
    local sync = opened()
    here = 20
    slow_read_back = true
    local suspend = SuspendSync:new(sync)
    local session, position = sync:suspendCandidate()
    local start = now_us()
    local job = { session = session, position = position, due = start + 15e6, deadline = start + 10e6,
        cap = start + 30e6, held = true, generation = 0, brought_up = false }
    suspend.job = job
    sync.suspend_attempt = position
    suspend:write(job)
    runUntil(function() return readServer().locator.page == 20 end, 5) -- the server stored the write
    suspend:onResume() -- the user wakes the Kobo
    runUntil(function() return suspend.job == nil end, 5)
    slow_read_back, wrote = false, false
    afterwards("B (wake during write)", sync)
end

-- C. Regression: the first sleep write's result is lost, then a second sleep in the same
-- session must still write (the server holds this Kobo's own lost write, not a change).
do
    local sync = opened()
    here = 20
    slow_read_back = true
    sync:writeBeforeWifiOff()
    slow_read_back, wrote = false, false
    here = 25 -- wake, read on, lock again (the write runs in a child process)
    sync:writeBeforeWifiOff()
    check(readServer().locator.page == 25 and sync.session.position.page == 25,
        string.format("C (second sleep): the second sleep writes page 25 (server page %d)", readServer().locator.page))
    afterwards("C (second sleep)", sync)
end

-- D. Control: after a lost write, another device stores a position. The close must not
-- overwrite it, and the next open asks.
do
    local sync = opened()
    here = 20
    slow_read_back = true
    sync:writeBeforeWifiOff()
    slow_read_back, wrote = false, false
    writeServer(50, readServer().timestamp + 1) -- another device, a later timestamp
    here = 30
    local writes_before = #writes
    sync:close()
    check(#writes == writes_before and readServer().locator.page == 50,
        string.format("D (foreign change): close keeps the other device's page 50 (server page %d)",
            readServer().locator.page))
    local reopened = BookSync:new(plugin())
    reopened:compare(false)
    local prompt = shown[#shown] and shown[#shown].title
    check(prompt ~= nil, "D (foreign change): reopening asks")
end

for _, pid in ipairs(children) do C.kill(pid, 9); C.waitpid(pid, ffi.new("int[1]"), 0) end
for i = 1, outputs do os.remove(tmp .. "/job-result-" .. i) end
os.remove(server_file)
os.exit(failures == 0 and 0 or 1)
