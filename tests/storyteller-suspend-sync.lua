-- Storyteller sync on sleep: the silent write before Wi-Fi powers off, and the
-- deferred quiet Wi-Fi bring-up for a significant change. Real child processes
-- run the bookmark work against a file-backed fake server.
-- Usage: luajit storyteller-suspend-sync.lua <plugin dir> <stock KOReader> <tmp dir>
-- The plugin dir holds StorytellerBookSync.lua, StorytellerBookmarkJob.lua and
-- StorytellerSuspendSync.lua built from the four Storyteller Sync patches.
local plugin_dir, stock, tmp = assert(arg[1]), assert(arg[2]), assert(arg[3])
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
local json = dofile(stock .. "/common/dkjson.lua")
package.loaded["json"] = json

local function now_us()
    local tv = ffi.new("fern_timeval")
    C.gettimeofday(tv, nil)
    return tonumber(tv.tv_sec) * 1000000 + tonumber(tv.tv_usec)
end
package.loaded["ui/time"] = {
    now = now_us,
    s = function(seconds) return math.floor(seconds * 1000000) end,
    to_s = function(value) return value / 1000000 end,
}

-- Fake server: the bookmark and a request log live in files, so child processes share them.
local SERVER, LOG, HANG = tmp .. "/server.json", tmp .. "/requests.log", tmp .. "/hang"
local function readFile(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end
local function writeFile(path, data)
    local file = assert(io.open(path, "wb"))
    file:write(data)
    file:close()
end
local function exists(path) return readFile(path) ~= nil end
local function logRequest(line)
    local file = assert(io.open(LOG, "ab"))
    file:write(line, "\n")
    file:close()
end
local function requests()
    local gets, posts = 0, {}
    for line in (readFile(LOG) or ""):gmatch("[^\n]+") do
        if line == "GET" then gets = gets + 1 else posts[#posts + 1] = tonumber(line:match("POST (%d+)")) end
    end
    return gets, posts
end

local function locator(page, chapter)
    return { href = "ch" .. (chapter or 1), locations = { totalProgression = page / 100 }, page = page }
end
local function setRemote(page, timestamp, chapter)
    writeFile(SERVER, json.encode({ remote = page and { locator = locator(page, chapter), timestamp = timestamp } }))
end
local function getRemote() return json.decode(readFile(SERVER)).remote end

package.loaded["StorytellerApi"] = {
    getPosition = function()
        logRequest("GET")
        while exists(HANG) do C.usleep(10000) end
        local remote = getRemote()
        if not remote then return false, nil, 404 end
        return true, remote, 200
    end,
    updatePosition = function(_, _, _, _, position, timestamp)
        logRequest("POST " .. position.page)
        assert(timestamp == 27000)
        writeFile(SERVER, json.encode({ remote = { locator = position, timestamp = timestamp } }))
        return true
    end,
}
package.loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
local position, chapter = 10, 1
package.loaded["LocatorHelper"] = {
    buildCurrentLocator = function() return locator(position, chapter) end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page and a.href == b.href or false end,
    createXPathFromLocator = function() end,
    getPageFromLocator = function(value) return value.page end,
}

-- A scheduler on real time; tests run it until a condition holds.
local tasks = {}
local shown = {}
local UIManager = {
    scheduleIn = function(_, seconds, fn, ...)
        tasks[#tasks + 1] = { due = now_us() + seconds * 1000000, fn = fn, args = { ... }, n = select("#", ...) }
    end,
    unschedule = function(_, fn)
        for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
    end,
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function(_, widget)
        for i = #shown, 1, -1 do if shown[i] == widget then table.remove(shown, i) end end
    end,
}
function UIManager.nextTick(self, fn, ...) self:scheduleIn(0, fn, ...) end
package.loaded["ui/uimanager"] = UIManager
local function runUntil(condition, limit)
    local stop = now_us() + limit * 1000000
    while true do
        local current = now_us()
        table.sort(tasks, function(a, b) return a.due < b.due end)
        local task = tasks[1]
        if task and task.due <= current then
            table.remove(tasks, 1)
            task.fn(unpack(task.args, 1, task.n))
        else
            if condition() then return end
            assert(current < stop, "timed out waiting")
            C.usleep(2000)
        end
    end
end

local children = {}
package.loaded["ffi/util"] = {
    template = function(text, ...)
        local values = {...}
        return (text:gsub("%%(%d)", function(n) return values[tonumber(n)] end))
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
local function alive(pid) return C.kill(pid, 0) == 0 end

-- Wi-Fi: a fake NetworkMgr with the quiet-wake connection object.
local wifi_on, connected = false, false
local calls
local radio = {}
local quiet = { generation = 0 }
local NetworkMgr = { quietWifi = quiet }
function NetworkMgr:isWifiOn() return wifi_on end
function NetworkMgr:isConnected() return connected end
function NetworkMgr:isOnline() error("book sync must not use public DNS") end
function NetworkMgr:disableWifi()
    calls.off = calls.off + 1
    calls.off_while_connecting = calls.off_while_connecting or quiet.connection ~= nil
    assert(not quiet.cleanup, "never cut short the quiet power-off")
    quiet:cancel()
    wifi_on, connected = false, false
end
function quiet:cancel()
    self.generation = self.generation + 1
    self.connection, self.cleanup = nil, nil
    NetworkMgr.pending_connection = false
end
function quiet:radioFault() return self.fault == true end
-- The radio-fault patch's contract: quiet, bounded, saved choice untouched, on_done once.
function quiet:connectFor(seconds, on_done)
    calls.request = calls.request + 1
    if radio.connect_error then error("connectFor failed") end
    if connected and not self.connection then return on_done(true) end
    if self:radioFault() then return on_done(false, "radio_fault") end
    if self.suspended or self.disabling or self.cleanup then return on_done(false, "unavailable") end
    local generation, finished = self.generation, false
    local function finish(ok, reason)
        if finished then return end
        finished = true
        on_done(ok, reason)
    end
    local function fail()
        self.connection = nil
        NetworkMgr.pending_connection = false
        wifi_on = true
        self.cleanup = {}
        finish(false, "failed")
        UIManager:scheduleIn(radio.cleanup_after or 0.1, function()
            self.cleanup = nil
            wifi_on = false
        end)
    end
    self.connection = {}
    NetworkMgr.pending_connection = true
    UIManager:scheduleIn(seconds, function() finish(false, "timeout") end)
    -- The worker's own deadline: killed a moment later, then the quiet path powers off.
    UIManager:scheduleIn(seconds + 0.05, function()
        if self.generation == generation and self.connection then fail() end
    end)
    if radio.connect_after then
        UIManager:scheduleIn(radio.connect_after, function()
            if self.generation ~= generation or not self.connection then return end
            if not radio.connect_ok then return fail() end
            self.connection = nil
            NetworkMgr.pending_connection = false
            wifi_on, connected = true, true
            finish(true)
        end)
    end
end
package.loaded["ui/network/manager"] = NetworkMgr

local settings_store = {}
G_reader_settings = {
    readSetting = function(_, key) return settings_store[key] end,
    saveSetting = function(_, key, value) settings_store[key] = value end,
    delSetting = function(_, key) settings_store[key] = nil end,
    isTrue = function(_, key) return settings_store[key] == true end,
}

local battery = 80
local Device = {
    screen_saver_mode = false,
    suspend_wait_timeout = 15,
    getPowerDevice = function() return { getCapacity = function() return battery end } end,
}
function Device:rescheduleSuspend(seconds)
    calls.reschedule[#calls.reschedule + 1] = seconds
end
package.loaded["device"] = Device
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, what) assert(what == "mode"); return exists(path) and "file" or nil end,
}

local widget = { new = function(_, settings) return settings end }
package.loaded["ui/widget/buttondialog"] = widget
package.loaded["ui/widget/infomessage"] = widget
package.loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
package.loaded["socket"] = { gettime = function() return 27 end }
package.loaded["gettext"] = function(text) return text end

package.path = plugin_dir .. "/?.lua;" .. package.path
local BookSync = require("StorytellerBookSync")
local SuspendSync = require("StorytellerSuspendSync")
local BookmarkJob = require("StorytellerBookmarkJob")
BookSync.WIFI_OFF_TIMEOUT = 0.6
SuspendSync.BOUND, SuspendSync.HOLD_CAP, SuspendSync.POLL = 1.5, 4, 0.02

local function reset(remote_page, remote_timestamp)
    SuspendSync.backoff_until = nil
    os.remove(LOG); os.remove(HANG)
    setRemote(remote_page, remote_timestamp)
    tasks, shown, children = {}, {}, {}
    calls = { request = 0, off = 0, reschedule = {} }
    radio = { connect_after = 0.2, connect_ok = true }
    wifi_on, connected, battery = false, false, 80
    quiet.connection, quiet.cleanup, quiet.suspended, quiet.fault = nil, nil, nil, nil
    NetworkMgr.pending_connection, NetworkMgr.wifi_was_on = false, false
    settings_store = { wifi_was_on = false }
    Device.screen_saver_mode = false
end

-- Open a linked book online; the stored bookmark matches the page, so the session is accepted.
local function openBook(page, page_chapter)
    position, chapter = page, page_chapter or 1
    local book = BookSync:new{
        settings = { sync_on_book_boundaries = true },
        ui = {
            document = {
                getCurrentPage = function() return position end,
                getPageCount = function() return 100 end,
            },
            doc_settings = { readSetting = function() return "book" end },
        },
        engine = { syncToRemoteLocator = function(_, value) position = value.page end },
        isLoggedIn = function() return true end,
    }
    local was_connected = connected
    connected = true
    book:open()
    runUntil(function() return #tasks == 0 end, 2)
    connected = was_connected
    os.remove(LOG)
    return book
end

-- An offline manual check is retried once, with the panel already closed.
reset(10, 1)
local manual = openBook(10)
local accepted = manual.session
local panel_open = true
manual:compareAsync(function() return panel_open end)
assert(not manual.compare_job and #shown == 1 and position == 10,
    "offline comparison reports the existing error without moving")
UIManager:close(shown[1])
panel_open = false
connected = true
setRemote(40, 2)
-- Mirror the active book branch of StorytellerSync:_onNetworkConnected.
local function reconnect(book)
    if book.waiting_for_wifi and not Device.screen_saver_mode then book:open() end
end
reconnect(manual)
runUntil(function() return #tasks == 0 and not manual.compare_job end, 2)
assert(requests() == 1, "reconnecting after an offline manual check compares once")
assert(#shown == 0 and not manual.dialog and position == 10 and manual.session == accepted,
    "the closed panel's retry keeps both positions without a chooser or notice")
reconnect(manual)
runUntil(function() return #tasks == 0 end, 2)
assert(requests() == 1, "duplicate network events do not repeat the comparison")

-- When the positions match, the silent retry accepts the refreshed bookmark.
connected = false
manual:compareAsync(function() return false end)
UIManager:close(shown[1])
connected = true
setRemote(10, 3)
reconnect(manual)
runUntil(function() return #tasks == 0 and not manual.compare_job end, 2)
assert(requests() == 2 and #shown == 0 and manual.session.remote.timestamp == 3,
    "a matching bookmark is accepted without a success notice")

-- The reader can ask for a visible comparison while a silent retry is slow.
connected = false
manual:compareAsync()
UIManager:close(shown[1])
connected = true
setRemote(40, 4)
writeFile(HANG, "wait")
reconnect(manual)
runUntil(function() return requests() == 3 end, 2)
local retry_job, retry_pid = manual.compare_job, children[#children]
manual:compareAsync()
local replaced = manual.compare_job and manual.compare_job ~= retry_job
if not replaced then manual:cancelComparison() end
runUntil(function() return not alive(retry_pid) end, 2)
os.remove(HANG)
assert(replaced, "a new manual check replaces a slow silent retry")
runUntil(function() return not manual.compare_job end, 2)
assert(requests() == 4 and #shown == 1 and manual.dialog == shown[1],
    "the new manual check offers the choice")
manual:dismiss()

-- A failed manual check must also preserve a reconnect owed to an offline book open.
connected = false
manual:open()
runUntil(function() return #tasks == 0 end, 2)
assert(manual.waiting_for_wifi, "an offline book open still waits for Wi-Fi")
manual:compareAsync()
assert(manual.waiting_for_wifi, "a failed manual check preserves the book open's reconnect")
UIManager:close(shown[1])
connected = true
setRemote(10, 1)
reconnect(manual)
runUntil(function() return #tasks == 0 end, 2)
assert(not manual.waiting_for_wifi and #shown == 0, "the book open comparison still runs on connect")
-- A slow manual comparison runs off the reader process. Cancel kills the
-- exact child. A later comparison shows the choice without turning a page.
os.remove(LOG)
children = {}
setRemote(40, 2)
writeFile(HANG, "wait")
assert(manual.compareAsync, "the panel needs a worker-backed comparison")
manual:compareAsync()
assert(manual.compare_job and #shown == 0 and position == 10, "the reader returns while the server is slow")
runUntil(function() return requests() == 1 end, 2)
manual:cancelComparison()
runUntil(function() return not alive(children[1]) end, 2)
assert(#shown == 0 and position == 10 and not manual.compare_job, "cancel leaves the page and shows no choice")
os.remove(HANG)
manual:compareAsync()
runUntil(function() return not manual.compare_job end, 2)
assert(#shown == 1 and shown[1].buttons and position == 10, "the comparison asks before moving")
local chooser = shown[1]
assert(chooser.dismissable and chooser.tap_close_callback, "outside taps and native close keys can exit the chooser")
assert(chooser.buttons[2][1].id == "close", "Decide later is the chooser's visible close action")
chooser.tap_close_callback()
assert(manual.dialog == nil and position == 10, "native dismissal follows Decide later without moving")
assert(#shown == 1, "the native close hook owns removal of the widget")
UIManager:close(chooser)
manual:compareAsync()
runUntil(function() return not manual.compare_job end, 2)
shown[1].buttons[2][1].callback()
assert(manual.dialog == nil and #shown == 0 and position == 10, "visible Decide later closes the chooser without moving")

-- KOReader reloads the open book by itself (ReaderUI:reloadDocument after a background
-- re-layout, ui.reloading set during ReaderReady). That reload must not ask again.
local function openWith(reloading)
    local book = BookSync:new{
        settings = { sync_on_book_boundaries = true },
        ui = {
            reloading = reloading,
            document = {
                getCurrentPage = function() return position end,
                getPageCount = function() return 100 end,
            },
            doc_settings = { readSetting = function() return "book" end },
        },
        engine = { syncToRemoteLocator = function(_, value) position = value.page end },
        isLoggedIn = function() return true end,
    }
    book:open()
    runUntil(function() return #tasks == 0 and not book.compare_job end, 2)
    return book
end
reset(40, 2)
position, chapter, wifi_on, connected = 10, 1, true, true
local reloaded = openWith(true)
assert(requests() == 1 and #shown == 0 and position == 10 and not reloaded.dialog,
    "a reload checks Storyteller but does not ask again")
reloaded:close()
local fresh = openWith(nil)
assert(#shown == 1 and fresh.dialog == shown[1] and position == 10, "a new open still asks")
fresh:dismiss()
assert(#shown == 0)

-- The stock order: the sleep screen is up, then Wi-Fi powers off (NetworkDisconnecting),
-- then the Suspend event.
local function sleep(book, sync)
    Device.screen_saver_mode = true
    if wifi_on or connected then
        book:writeBeforeWifiOff()
        quiet.suspended = true
        NetworkMgr:disableWifi()
    end
    quiet.suspended = true
    sync:onSuspend()
    -- Later Suspend handlers (quiet-wake NetworkListener) stop whatever they find.
    if wifi_on or quiet.connection or quiet.cleanup then NetworkMgr:disableWifi() else quiet:cancel() end
end

local function wake(sync)
    Device.screen_saver_mode = false
    quiet.suspended = false
    sync:onResume()
end

local function finished(sync) return function() return not sync:active() end end

-- 1. Wi-Fi connected at sleep: one silent write before power-off; close and reopen stay quiet.
reset(10, 1)
local book = openBook(10)
local sync = SuspendSync:new(book)
position, wifi_on, connected = 11, true, true
sleep(book, sync)
local gets, posts = requests()
assert(#posts == 1 and posts[1] == 11 and gets == 2, "one write and its read-back before Wi-Fi off")
assert(#shown == 0 and calls.request == 0 and #calls.reschedule == 0, "silent, no Wi-Fi bring-up, no hold")
assert(book.session.position.page == 11 and book.session.remote.timestamp == 27000)
connected = true
book:close()
gets, posts = requests()
assert(#posts == 1, "close after a sleep write must not write again")
book = openBook(11)
assert(#shown == 0, "the next open sees no conflict")

-- 2. Server changed since the accepted bookmark: no write now, the next open offers both.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
setRemote(30, 5)
position, wifi_on, connected = 14, true, true
sleep(book, sync)
gets, posts = requests()
assert(gets == 1 and #posts == 0 and #shown == 0)
connected = true
book:close()
gets, posts = requests()
assert(#posts == 0)
book = openBook(14)
assert(#shown == 1 and shown[1].buttons, "the conflict is offered at the next open")

-- 3. Offline with a small change: no request and no Wi-Fi attempt.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
position = 11
sleep(book, sync)
runUntil(function() return #tasks == 0 end, 1)
gets, posts = requests()
assert(gets == 0 and #posts == 0 and calls.request == 0 and calls.off == 0 and #calls.reschedule == 0)

-- 4. Position unchanged: no request, even online.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
wifi_on, connected = true, true
sleep(book, sync)
gets = requests()
assert(gets == 0 and calls.request == 0)

-- 5. Hung server with Wi-Fi up: the write is bounded, the child is killed, sleep goes on.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
writeFile(HANG, "")
position, wifi_on, connected = 13, true, true
local started = now_us()
Device.screen_saver_mode = true
book:writeBeforeWifiOff()
local elapsed = (now_us() - started) / 1000000
assert(elapsed >= 0.55 and elapsed < 1.5, "bounded by the timeout plus the kill grace: " .. elapsed)
assert(#children == 1 and not alive(children[1]), "the worker is killed before Wi-Fi powers off")
os.remove(HANG)
gets, posts = requests()
assert(#posts == 0 and book.session.position.page == 10)
NetworkMgr:disableWifi()
sync:onSuspend()
assert(calls.request == 0, "a failed attempt for this position is not retried with a bring-up")

-- 6. Wi-Fi off and a significant change (3 pages): quiet bring-up, write, power-off, release.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
position = 13
sleep(book, sync)
runUntil(finished(sync), 3)
gets, posts = requests()
assert(calls.request == 1 and #posts == 1 and posts[1] == 13 and #shown == 0)
assert(calls.off == 1 and not calls.off_while_connecting and not wifi_on, "Wi-Fi off again after the write")
assert(quiet.suspended, "the sleep flag is back on after the bring-up starts")
assert(NetworkMgr.wifi_was_on == false and settings_store.wifi_was_on == false, "the saved Wi-Fi choice is unchanged")
assert(#calls.reschedule == 2 and calls.reschedule[1] > 3 and calls.reschedule[2] > 10,
    "hold the suspend, then return to the stock 15 s schedule")
connected = true
book:close()
gets, posts = requests()
assert(#posts == 1, "close after a deferred write must not write again")
book = openBook(13)
assert(#shown == 0)

-- 6b. Saved Wi-Fi choice on (auto-restore): still off for sleep, and the choice stays on.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
NetworkMgr.wifi_was_on, settings_store.wifi_was_on, settings_store.auto_restore_wifi = true, true, true
position = 13
sleep(book, sync)
runUntil(finished(sync), 3)
gets, posts = requests()
assert(#posts == 1 and calls.off == 1 and not wifi_on)
assert(NetworkMgr.wifi_was_on == true and settings_store.wifi_was_on == true)

-- 7. A chapter change counts even within 3 pages; a small change in the same chapter doesn't.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
position = 12
sleep(book, sync)
runUntil(function() return #tasks == 0 end, 1)
assert(calls.request == 0 and #calls.reschedule == 0, "2 pages: no bring-up")
wake(sync)
position, chapter = 11, 2
sleep(book, sync)
runUntil(finished(sync), 3)
gets, posts = requests()
assert(calls.request == 1 and #posts == 1)

-- 8. Wi-Fi never connects: cancelled at the bound through the stock Off, no write, sleep goes on.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_after = nil
position = 20
started = now_us()
sleep(book, sync)
runUntil(finished(sync), 4)
elapsed = (now_us() - started) / 1000000
gets, posts = requests()
assert(elapsed >= 1.4 and elapsed < 2.5, "bounded: " .. elapsed)
assert(gets == 0 and calls.off == 1 and calls.off_while_connecting, "the stock Off stops the attempt")
assert(#calls.reschedule == 2 and settings_store.wifi_was_on == false)

-- 9. Hung server after a bring-up: the worker is killed at the bound and Wi-Fi goes off.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
writeFile(HANG, "")
position = 20
started = now_us()
sleep(book, sync)
runUntil(finished(sync), 4)
elapsed = (now_us() - started) / 1000000
assert(elapsed < 2.5, "bounded: " .. elapsed)
runUntil(function() return #children == 1 and not alive(children[1]) end, 1)
os.remove(HANG)
assert(calls.off == 1 and not wifi_on and #calls.reschedule == 2)

-- 10. Failed connection: the quiet path's own power-off is never cut short.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_ok, radio.cleanup_after = false, 0.3
position = 20
sleep(book, sync)
runUntil(finished(sync), 3)
assert(calls.off == 0 and not wifi_on and not quiet.cleanup and #calls.reschedule == 2)

-- 11. Radio fault marker: no attempt at all.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
quiet.fault = true
position = 20
sleep(book, sync)
runUntil(function() return #tasks == 0 end, 1)
assert(calls.request == 0 and #calls.reschedule == 0)

-- 12. Low battery: no attempt.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
battery = 5
position = 20
sleep(book, sync)
runUntil(function() return #tasks == 0 end, 1)
assert(calls.request == 0 and #calls.reschedule == 0)

-- 13. Wake while connecting, Wi-Fi was off: no write, no suspend afterwards, Wi-Fi back off.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_after = 0.4
position = 20
sleep(book, sync)
runUntil(function() return quiet.connection ~= nil end, 1)
wake(sync)
runUntil(finished(sync), 3)
gets, posts = requests()
assert(gets == 0 and #posts == 0, "no write once the user is back")
assert(calls.off == 1 and not calls.off_while_connecting and not wifi_on, "off as the user left it")
assert(#calls.reschedule == 1, "no suspend after a wake")
assert(settings_store.wifi_was_on == false)

-- 14. Wake while connecting, Wi-Fi was on with auto-restore: it stays on.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
NetworkMgr.wifi_was_on, settings_store.wifi_was_on, settings_store.auto_restore_wifi = true, true, true
radio.connect_after = 0.4
position = 20
sleep(book, sync)
runUntil(function() return quiet.connection ~= nil end, 1)
wake(sync)
runUntil(finished(sync), 3)
assert(calls.off == 0 and wifi_on and connected and settings_store.wifi_was_on == true)

-- 15. Wake during the write: the worker is killed and Wi-Fi goes back off.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
writeFile(HANG, "")
position = 20
sleep(book, sync)
runUntil(function() return #children == 1 end, 2)
wake(sync)
runUntil(finished(sync), 2)
runUntil(function() return not alive(children[1]) end, 1)
os.remove(HANG)
gets, posts = requests()
assert(#posts == 0 and calls.off == 1 and #calls.reschedule == 1)

-- 16. Another caller cancels the connection: stop without touching Wi-Fi.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_after = nil
position = 20
sleep(book, sync)
runUntil(function() return quiet.connection ~= nil end, 1)
quiet:cancel()
runUntil(finished(sync), 3)
assert(calls.off == 0 and #calls.reschedule == 2)

-- 17. Server changed after a bring-up: read only, then Wi-Fi off.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
setRemote(40, 9)
position = 20
sleep(book, sync)
runUntil(finished(sync), 3)
gets, posts = requests()
assert(gets == 1 and #posts == 0 and calls.off == 1 and #shown == 0)

-- 18. Closing the book abandons the job without touching Wi-Fi.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_after = nil
position = 20
sleep(book, sync)
runUntil(function() return quiet.connection ~= nil end, 1)
sync:abandon()
assert(not sync:active() and calls.off == 0 and #calls.reschedule == 1)

-- 19. connectFor raises: the sleep flag is restored and the suspend released.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_error = true
position = 20
sleep(book, sync)
runUntil(finished(sync), 1)
assert(quiet.suspended == true and calls.off == 0 and #calls.reschedule == 2)

-- 21. After a bring-up that never connects, the next locks make no attempt until the backoff ends.
reset(10, 1)
book = openBook(10)
sync = SuspendSync:new(book)
radio.connect_after = nil
position = 20
sleep(book, sync)
runUntil(finished(sync), 4)
assert(calls.off == 1 and SuspendSync.backoff_until, "a failed bring-up starts the backoff")
local backoff = SuspendSync.backoff_until
reset(10, 1)
SuspendSync.backoff_until = backoff
book = openBook(10)
sync = SuspendSync:new(book)
position = 30
sleep(book, sync)
runUntil(function() return #tasks == 0 end, 1)
assert(calls.request == 0 and #calls.reschedule == 0, "no bring-up during the backoff")

-- The synchronous runner returns the child's result.
local result = BookmarkJob.run(function() return { value = 7 } end, 2)
assert(result and result.value == 7)

print("Storyteller sync on sleep: write before Wi-Fi off, conflict, offline, unchanged, timeouts, "
    .. "quiet bring-up, chapter rule, failed connection, fault, battery, wake, takeover and close passed.")
