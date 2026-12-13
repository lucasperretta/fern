-- Bug hunt reproduction (pass 4, P4R1-5): "Sync now" tapped while a "Keep Kobo" check or
-- write is running returns before any feedback, although the menu asks compare() to show
-- errors and outcomes (show_errors = true). The tap does nothing visible.
--
-- Usage: luajit tests/bug-hunt/pass4-sync-now-during-keep-kobo.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the four Storyteller Sync modules from the patches into <tmp dir> (as
-- tests/run-host.sh does). Steps: the book opens at page 10 while the server holds page 20
-- -> "Choose a reading position"; the user taps "Keep Kobo" (the forked check takes 1.5 s);
-- during it the user taps "Sync now" (StorytellerSync:sync() -> book_sync:compare(true)).
-- Expected: the tap shows a notice (for example that the Kobo position is being saved).
-- Before the session fixes patch, nothing was shown until the Keep Kobo job reported.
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
-- slow_read (microseconds) delays every GET; it runs inside the forked worker.
-- remote_override replaces the stored bookmark in GET responses (HTTP 200).
local slow_read, remote_override = 0, nil
loaded["StorytellerApi"] = {
    getPosition = function()
        if slow_read > 0 then C.usleep(slow_read) end
        if remote_override then return true, remote_override, 200 end
        return true, readServer(), 200
    end,
    updatePosition = function(_, _, _, _, position, timestamp)
        writeServer(position.page, timestamp)
        local f = assert(io.open(tmp .. "/writes", "ab")); f:write("w\n"); f:close()
        return true
    end,
}
local function writeCount()
    local f = io.open(tmp .. "/writes", "rb")
    if not f then return 0 end
    local n = select(2, f:read("*a"):gsub("\n", ""))
    f:close()
    return n
end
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
local Device = { screen_saver_mode = false }
function Device:rescheduleSuspend() end
loaded["device"] = Device
G_reader_settings = { isTrue = function() return false end }
package.path = build_dir .. "/?.lua;" .. package.path
local BookSync = require("StorytellerBookSync")
local ReadingSync = dofile(repo .. "/patches/2-fern-reading-sync.lua")
local function panelRow(sync)
    local row = { text = "Sync now", callback = function() sync:compare(true) end }
    local menu = { updateItems = function() end }
    sync.plugin.name = "storytellersync"
    sync.plugin.book_sync = sync
    ReadingSync.answering(row, sync.plugin)
    return row, menu
end

local function plugin()
    return {
        settings = { server_url = "https://fixture.invalid", auth_token = "token" },
        isLoggedIn = function() return true end,
        ui = { document = { getCurrentPage = function() return here end, getPageCount = function() return 100 end },
            doc_settings = { readSetting = function() return "book" end } },
    }
end
local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function lastText() return shown[#shown] and (shown[#shown].title or shown[#shown].text) or "nothing" end
local function findButton(dialog, text)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do if button.text == text then return button end end
    end
end


os.remove(tmp .. "/writes")
writeServer(20, 1000)
local sync = BookSync:new(plugin())
sync:compare(false)
local dialog = sync.dialog
assert(dialog and dialog.title:find("Choose a reading position"), "the choice is offered")
slow_read = 1500000 -- the forked check takes 1.5 s
findButton(dialog, "Keep Kobo").callback()
assert(sync.keep_kobo_job, "the check runs in a worker")
local count = #shown
sync:compare(true) -- "Sync now"
check(#shown > count, "Sync now during Keep Kobo shows a notice (shown: "
    .. (#shown > count and lastText() or "nothing") .. ")")
local row, menu = panelRow(sync)
local keep_job = sync.keep_kobo_job
count = #shown
row.callback(menu)
check(row.mandatory_func() == "Saving…", "the panel shows Saving… during the existing Keep Kobo worker")
row.callback(menu)
check(sync.keep_kobo_job == keep_job and #shown == count, "a repeat tap keeps the existing job and opens no popup")
slow_read = 0
runUntil(function() return sync.keep_kobo_job == nil end, 20)
runUntil(function() return row.mandatory_func() == nil end, 2)
menu:onCloseWidget()
print("Keep Kobo then reported: " .. lastText():gsub("\n", " / "))

for _, server_changes in ipairs({ false, true }) do
    os.remove(tmp .. "/writes")
    here = 10
    writeServer(10, 1000)
    sync = BookSync:new(plugin())
    sync:compare(false)
    assert(sync.session and sync.session.remote, "the initial session is accepted")
    local accepted = sync.session
    here = 20
    row, menu = panelRow(sync)
    if server_changes then writeServer(40, 2000) end
    row.callback(menu)
    assert(sync.compare_job, "panel uses the async comparison")
    menu:onCloseWidget()
    count = #shown
    runUntil(function() return sync.compare_job == nil end, 5)
    check(sync.session == accepted and not sync.dialog and #shown == count,
        "dismissing the panel before a late choice preserves the accepted session")
    here = 30
    check(sync:suspendCandidate() == accepted, "a dismissed comparison preserves the sleep candidate")
    sync:close()
    check(writeCount() == (server_changes and 0 or 1),
        server_changes and "close still protects a changed server bookmark"
            or "close saves the later page when the server bookmark is unchanged")
end

for _, pid in ipairs(children) do C.kill(pid, 9); C.waitpid(pid, ffi.new("int[1]"), 0) end
for i = 1, outputs do os.remove(tmp .. "/job-result-" .. i) end
os.remove(server_file); os.remove(tmp .. "/writes"); os.remove(script); os.execute("rm -rf '" .. build_dir .. "'")
os.exit(failures == 0 and 0 or 1)
