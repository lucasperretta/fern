-- Bug hunt reproduction (fern-ui b-2): with KOReader debug logging on, the write before
-- Wi-Fi powers off for sleep throws after the server write, so the session is not updated.
--
-- Usage: luajit tests/bug-hunt/fern-ui-sleep-write-debug-guard.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds StorytellerBookSync.lua and StorytellerBookmarkJob.lua from the four Storyteller
-- Sync patches into <tmp dir> (as tests/run-host.sh does). Runs BookSync:writeBeforeWifiOff
-- (BookmarkJob.run with a real forked child) twice: first as on a normal start, then after
-- stock dbg:turnOn() (what reader.lua:73 does when "Enable debug logging" is set) with the
-- stock guard on UIManager.unschedule, cut verbatim from frontend/ui/uimanager.lua.
-- Expected: both runs save the position and leave no result file. Before the session fixes
-- patch, the debug run failed: collect -> stop -> UIManager:unschedule(nil) tripped the guard.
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

local loaded = package.loaded
loaded["json"] = dofile(stock .. "/common/dkjson.lua")
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end,
    LvDEBUG = function() end, setLevel = function() end, levels = { dbg = 1, info = 2 } }
loaded["ui/time"] = {
    now = function() return os.time() * 1000000 end,
    s = function(seconds) return math.floor(seconds * 1000000) end,
}
loaded["ffi/util"] = {
    template = function(text) return text end,
    runInSubProcess = function(func)
        io.stdout:flush()
        local pid = C.fork()
        if pid == 0 then
            pcall(func)
            C._exit(0)
        end
        return pid
    end,
    isSubProcessDone = function(pid)
        local status = ffi.new("int[1]")
        local ret = C.waitpid(pid, status, 1) -- WNOHANG
        return ret == pid or ret == -1
    end,
    usleep = function(usec) C.usleep(usec) end,
}
local UIManager = {
    scheduleIn = function() end,
    unschedule = function() return false end,
    show = function() end,
    close = function() end,
}
loaded["ui/uimanager"] = UIManager
local output = tmp .. "/job-result"
os.tmpname = function() return output end -- keep the job's result file in <tmp dir>

-- Server: the child writes, then reads back what it wrote (the child's own copy).
local function locator(page) return { href = "ch1", locations = { totalProgression = page / 100 }, page = page } end
local server
loaded["StorytellerApi"] = {
    getPosition = function() return true, server, 200 end,
    updatePosition = function(_, _, _, _, position, timestamp)
        server = { locator = position, timestamp = timestamp }
        return true
    end,
}
loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
local here = 10
loaded["LocatorHelper"] = {
    buildCurrentLocator = function() return locator(here) end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page and a.href == b.href or false end,
}
loaded["ui/network/manager"] = { isConnected = function() return true end }
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["socket"] = { gettime = function() return 27 end }
loaded["gettext"] = function(text) return text end
package.path = build_dir .. "/?.lua;" .. package.path
local BookSync = require("StorytellerBookSync")

local function exists(path) local f = io.open(path, "rb"); if f then f:close() return true end return false end
local function attempt()
    os.remove(output)
    here = 10
    server = { locator = locator(10), timestamp = 1000 }
    local plugin = {
        settings = { server_url = "https://fixture.invalid", auth_token = "token" },
        isLoggedIn = function() return true end,
        ui = { document = {}, doc_settings = { readSetting = function() return "book" end } },
    }
    local sync = BookSync:new(plugin)
    sync.session = { uuid = "book", position = locator(10), remote = server,
        server_url = plugin.settings.server_url, token = plugin.settings.auth_token }
    here = 20 -- read on, then lock: Wi-Fi is about to power off
    local ok, err = pcall(sync.writeBeforeWifiOff, sync)
    return ok, err, sync.session.position.page, exists(output)
end

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end

local ok, err, page, leaked = attempt()
check(ok and page == 20 and not leaked,
    string.format("debug off: saved (ok=%s, session page %s, result file left=%s)", tostring(ok), page, tostring(leaked)))

-- "Enable debug logging": reader.lua turns dbg on before ui/uimanager loads its guards.
local dbg = dofile(stock .. "/frontend/dbg.lua")
dbg:turnOn()
local source = assert(io.open(stock .. "/frontend/ui/uimanager.lua", "rb")):read("*a")
local first = assert(source:find("dbg:guard(UIManager, 'unschedule',", 1, true))
local _, last = assert(source:find("end)", first, true))
assert(loadstring("local dbg, UIManager = ...\n" .. source:sub(first, last)))(dbg, UIManager)

ok, err, page, leaked = attempt()
check(ok and page == 20 and not leaked,
    string.format("debug on: saved (ok=%s, error=%s, session page %s, result file left=%s)",
        tostring(ok), tostring(err), page, tostring(leaked)))
os.remove(output)
os.exit(failures == 0 and 0 or 1)
