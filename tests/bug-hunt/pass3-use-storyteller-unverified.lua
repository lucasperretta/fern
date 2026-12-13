-- Bug hunt reproduction (pass 3, N3): "Use Storyteller" whose jump does not land on a page
-- matchesScreen() accepts (the server locator's href is not in this EPUB's spine map, so
-- syncToRemoteLocator falls back to GotoPercent) leaves the session without an accepted
-- server bookmark. Everything the user reads afterwards is never written on close or sleep,
-- and the next open offers the choice again.
--
-- Usage: luajit tests/bug-hunt/pass3-use-storyteller-unverified.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the four Storyteller Sync modules from the patches into <tmp dir> (as
-- tests/run-host.sh does). The engine stub does what the base plugin's
-- StorytellerSyncEngine:syncToRemoteLocator does when there is no xpath and no page:
-- ui:handleEvent(GotoPercent, totalProgression * 100), which lands on a nearby page.
-- Steps: open at page 10, server at 20% with href "Text/missing.xhtml" -> "Choose a reading
-- position"; tap "Use Storyteller"; read to page 30; close; reopen. Expected: the close
-- writes page 30 (the user explicitly accepted the server bookmark) and reopening shows no
-- prompt. Controls: a jump that doesn't move the reader records nothing, also when the page
-- moved (narration) while the dialog was open.
-- Regression test for the session fixes patch.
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


-- The Storyteller server: one bookmark, kept in a file.
local server_file = tmp .. "/server"
local function locator(page, href)
    return { href = href or "Text/ch1.xhtml", locations = { totalProgression = page / 100 }, page = page }
end
local server_href = "Text/missing.xhtml" -- not in this EPUB's spine map
local function readServer()
    local f = assert(io.open(server_file, "rb"))
    local page, timestamp = f:read("*n", "*n")
    local href = f:read("*l"); href = f:read("*l")
    f:close()
    return { locator = locator(page, href), timestamp = timestamp }
end
local function writeServer(page, timestamp, href)
    local f = assert(io.open(server_file, "wb"))
    f:write(string.format("%d %d\n%s\n", page, timestamp, href))
    f:close()
end
local writes = 0
loaded["StorytellerApi"] = {
    getPosition = function() return true, readServer(), 200 end,
    updatePosition = function(_, _, _, _, position, timestamp)
        writeServer(position.page, timestamp, position.href)
        writes = writes + 1
        return true
    end,
}
loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
local here = 10
local spine = { ["Text/ch1.xhtml"] = 1 }
loaded["LocatorHelper"] = {
    buildCurrentLocator = function() return locator(here) end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page and a.href == b.href or false end,
    createXPathFromLocator = function(loc) return nil end, -- no spine entry, no xpath
    getPageFromLocator = function(loc) return spine[loc.href] and loc.page or nil end,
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

local function plugin()
    return {
        settings = { server_url = "https://fixture.invalid", auth_token = "token" },
        isLoggedIn = function() return true end,
        ui = { document = { getCurrentPage = function() return here end, getPageCount = function() return 100 end },
            doc_settings = { readSetting = function() return "book" end } },
        engine = {
            -- StorytellerSyncEngine:syncToRemoteLocator with no xpath and no page:
            -- GotoPercent(totalProgression * 100), which lands on the page holding that percent.
            syncToRemoteLocator = function(_, loc) here = math.floor(loc.locations.totalProgression * 100) + 1 end,
        },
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

writeServer(20, 1000, server_href)
local sync = BookSync:new(plugin())
sync:compare(false)
local dialog = sync.dialog
assert(dialog and dialog.title:find("Choose a reading position"), "the choice is offered")
findButton(dialog, "Use Storyteller").callback()
print(string.format("after Use Storyteller: on page %d; session.remote %s", here,
    sync.session.remote and "set" or "nil"))

here = 30 -- the user reads on from where the jump landed, then closes the book
sync:close()
check(writes == 1 and readServer().locator.page == 30,
    string.format("close saves page 30 (writes: %d, server page: %d)", writes, readServer().locator.page))

local count = #shown
BookSync:new(plugin()):compare(false)
check(#shown == count, "reopening shows no prompt (shown: " .. (#shown > count and lastText():gsub("\n", " / ") or "nothing") .. ")")

-- Control: a jump that doesn't move the reader (a locator with no progression) leaves the
-- session without an accepted bookmark, so reading on from the Kobo page doesn't overwrite
-- the server bookmark the user chose.
here, writes = 10, 0
writeServer(20, 2000, server_href)
local still = plugin()
still.engine.syncToRemoteLocator = function() end
local stay = BookSync:new(still)
stay:compare(false)
assert(stay.dialog, "the choice is offered again")
findButton(stay.dialog, "Use Storyteller").callback()
check(stay.session.remote == nil, "a jump that didn't move the reader accepts nothing")
here = 30
stay:close()
check(writes == 0 and readServer().locator.page == 20,
    string.format("close then keeps the chosen server page 20 (writes: %d, server page: %d)",
        writes, readServer().locator.page))

-- Control: narration turns the page while the dialog is open, then the jump does nothing.
-- The reader didn't move from the page just before the jump, so nothing is accepted and close
-- keeps the chosen server page.
here, writes = 10, 0
writeServer(20, 3000, server_href)
local moved = plugin()
moved.engine.syncToRemoteLocator = function() end
local under = BookSync:new(moved)
under:compare(false)
assert(under.dialog, "the choice is offered again")
here = 12 -- narration turned the page under the open dialog
findButton(under.dialog, "Use Storyteller").callback()
check(under.session.remote == nil, "a no-op jump after a page turn under the dialog accepts nothing")
here = 30
under:close()
check(writes == 0 and readServer().locator.page == 20,
    string.format("close then keeps the chosen server page 20 (writes: %d, server page: %d)",
        writes, readServer().locator.page))

os.remove(server_file)
os.exit(failures == 0 and 0 or 1)
