-- An open book with Storyteller Sync, built from the source patches, against a server with one bookmark.
-- Time is the scene's own clock, and the plugin's workers (its child processes) run on it too: a worker goes on
-- only when time passes, so the order of events is the same in every run. W.fork() makes them real.
--   W.page, W.chapter          where the book is (set them to turn the page)
--   W.open(fields)             a new BookSync for the book, not compared yet. fields: more for its plugin
--   W.reopen(fields)           the same, with the settings the last visit left in the book, read back from text
--   W.tap(dialog, text)        taps the dialog's button with that text
--   W.said()                   text of the last window; W.messages() how many were shown
--   W.wait(done, seconds)      lets time pass until done(): an error after these seconds (10)
--   W.pass(seconds)            lets this time pass; W.idle() true when nothing is left to do
--   W.sleep(seconds)           for a server answer that takes time
--   W.workers                  every worker so far, in order; .stopped: when the plugin killed it (µs on the clock)
--   W.state(worker)            "running", "ended", or "collected": the plugin itself has asked for it since it
--                              ended. Looking changes nothing: a worker the plugin forgets stays "ended"
--   W.running(worker)          its state is "running"
--   W.collects(worker)         lets up to 2 s pass until it is collected: false when it is not
--   W.gone_after               seconds from the kill until a worker has ended (0.001)
--   W.fork()                   from here on workers are real child processes, and real time passes
--   W.server.put(page, time [, chapter])   the bookmark; no page: none
--   W.server.get(), .requests()            the bookmark; how many reads, the pages written and the times
--                              sent with them (ms), refused writes included
--   W.server.writes(), .forget()           how many writes; forgets the requests
--   W.server.read_delay, .write_delay      seconds until a read or a write is answered
--   W.server.hang(on)                      reads get no answer while it is on
--   W.server.refuse                        the status that writes are refused with
--   Every write must carry the time at which the last read began, so that the server can refuse it when a newer
--   bookmark came since: any other time fails the test.
--   W.server.answer            what a read gets instead: the data, or a function that returns ok, data, status
return function(T)
    local k = T.koreader()
    local manager, tmp, shown = k.ui.manager, T.folder(), {}
    local W = { page = 10, chapter = 1, k = k, workers = {}, gone_after = 0.001, server = { read_delay = 0, write_delay = 0 } }
    local server, util = W.server, require("ffi/util")
    local results = 0
    os.tmpname = function() -- luacheck: ignore -- makes the file too, as the C library does
        results = results + 1
        local name = tmp .. "/job-result-" .. results
        assert(io.open(name, "wb")):close()
        return name
    end
    local show = manager.show
    function manager.show(self, widget, ...) shown[#shown + 1] = widget; return show(self, widget, ...) end

    local clock_slack = 0 -- ms
    -- Workers: each is a coroutine that runs when the clock reaches the time it waits for. One that is
    -- stopped is gone a moment later, as a process is.
    local FIRST = 2000000000 -- no process has such a number
    local function step(worker)
        if worker.ended or not worker.due or worker.due > k.clock then return end
        worker.due = nil
        local ok, wait = coroutine.resume(worker.thread)
        if coroutine.status(worker.thread) ~= "dead" then
            worker.due = k.clock + wait
            manager:schedule(worker.due, step, worker)
        else
            worker.ended = k.clock
            if not ok then T.failed("an error ended the worker: " .. tostring(wait)) end
        end
    end
    local function worker_of(pid) return assert(W.workers[pid - FIRST], "no such worker") end
    function util.runInSubProcess(work)
        local worker = { pid = FIRST + #W.workers + 1, thread = coroutine.create(work), due = k.clock }
        W.workers[#W.workers + 1] = worker
        manager:schedule(worker.due, step, worker)
        return worker.pid
    end
    local function ended(worker) return worker.ended ~= nil and worker.ended <= k.clock end
    function util.isSubProcessDone(pid) -- for the plugin alone: as in KOReader, the answer yes collects the process
        local worker = worker_of(pid)
        worker.collected = worker.collected or ended(worker)
        return worker.collected
    end
    function util.terminateSubProcess(pid)
        local worker = worker_of(pid)
        if worker.collected then T.failed("a signal to a worker that is collected can reach another process") end
        if not worker.ended then worker.ended, worker.stopped = k.clock + W.gone_after * 1000000, k.clock end
    end
    -- The reader waits: workers go on, scheduled tasks don't.
    function util.usleep(us)
        local stop = k.clock + us
        while true do
            local first
            for _, worker in ipairs(W.workers) do
                if not worker.ended and worker.due and worker.due <= stop and not (first and first.due <= worker.due) then first = worker end
            end
            if not first then break end
            k.clock = math.max(k.clock, first.due)
            step(first)
        end
        k.clock = math.max(k.clock, stop)
    end
    -- What a worker asks the system for itself. On Linux it wants to die with its parent, and leaves at once when
    -- another process has become its parent. Here it runs inside the test, which is its own parent then.
    local calls = { prctl = function() return 0 end, getppid = function() return require("ffi").C.getpid() end }
    function W.state(worker) return worker.collected and "collected" or ended(worker) and "ended" or "running" end
    function W.running(worker) return W.state(worker) == "running" end
    function W.collects(worker) return (pcall(W.wait, function() return worker.collected end, 2)) end
    function W.sleep(seconds)
        if coroutine.running() then coroutine.yield(seconds * 1000000) else util.usleep(seconds * 1000000) end
    end
    function W.wait(done, seconds)
        local stop = k.clock + (seconds or 10) * 1000000
        while true do
            local next_task = manager:_checkTasks()
            if done() then return end
            if not next_task or next_task > stop then error("timed out waiting", 2) end
            k.clock = math.max(k.clock, next_task)
        end
    end
    W.pass = k.ui.advance
    function W.idle() return #manager._task_queue == 0 end

    function W.fork()
        calls.prctl, calls.getppid = nil, nil
        local process = T.use("process")
        local start = process.runInSubProcess
        function util.runInSubProcess(work)
            local pid = start(work)
            W.workers[#W.workers + 1] = { pid = pid }
            return pid
        end
        util.terminateSubProcess = process.terminateSubProcess
        function util.isSubProcessDone(pid, wait)
            local done = process.isSubProcessDone(pid, wait)
            for _, worker in ipairs(W.workers) do if done and worker.pid == pid then worker.collected = true end end
            return done
        end
        -- Asked with WNOWAIT, the system tells whether a process has ended and leaves it to be collected.
        local ffi, bit = require("ffi"), require("bit")
        ffi.cdef("int waitid(int idtype, unsigned int id, void *info, int options);")
        local P_PID, WNOHANG, WEXITED, WNOWAIT = 1, 1, 4, ffi.os == "OSX" and 0x20 or 0x01000000
        function W.state(worker)
            if worker.collected then return "collected" end
            local info = ffi.new("int[64]") -- a siginfo_t: its first number stays 0 while the process runs
            local failed = ffi.C.waitid(P_PID, worker.pid, info, bit.bor(WNOHANG, WEXITED, WNOWAIT)) ~= 0
            return (failed or info[0] ~= 0) and "ended" or "running"
        end
        clock_slack = 1000 -- the real clock goes on between the plugin's look at it and the request
        function util.usleep(us) process.usleep(us); k.clock = k.clock + us end
        W.wait = k.ui.wait
        function W.pass(seconds) local stop = k.clock + seconds * 1000000; W.wait(function() return k.clock >= stop end, seconds + 5) end
        function W.sleep(seconds) util.usleep(seconds * 1000000) end
    end

    -- The server. Its state is in files, so a real child process shares it.
    local bookmark, log, hanging = tmp .. "/server", tmp .. "/requests", tmp .. "/hanging"
    local function read(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local data = file:read("*a"); file:close()
        return data
    end
    require("libs/libkoreader-lfs").attributes = function(path, field)
        assert(field == "mode", "only a file's presence is needed")
        return read(path) and "file" or nil
    end
    local function write(path, mode, data) local file = assert(io.open(path, mode)); file:write(data); file:close() end
    local function locator(page, chapter) return { href = "ch" .. (chapter or 1), locations = { totalProgression = page / 100 }, page = page } end
    function server.put(page, time, chapter)
        if not page then os.remove(bookmark); return end
        write(bookmark .. ".new", "wb", ("%d %d %s"):format(page, time, chapter or 1))
        assert(os.rename(bookmark .. ".new", bookmark)) -- whole or not at all: a real worker may be stopped meanwhile
    end
    function server.get()
        local page, time, chapter = (read(bookmark) or ""):match("^(%d+) (%d+) (%w+)$")
        return page and { locator = locator(tonumber(page), chapter), timestamp = tonumber(time) }
    end
    function server.requests()
        local reads, pages, times, last_read = 0, {}, {}, nil
        for line in (read(log) or ""):gmatch("[^\n]+") do
            local began, page, time = line:match("^read (%d+)$"), line:match("^write (%d+) (%d+)$")
            if began then reads, last_read = reads + 1, tonumber(began)
            else pages[#pages + 1], times[#times + 1] = tonumber(page), tonumber(time) end
        end
        return reads, pages, times, last_read
    end
    function server.writes() return #select(2, server.requests()) end
    local function milliseconds() return math.floor(k.now() / 1000000 * 1000) end -- the plugin's own sum: it rounds alike
    function server.forget() os.remove(log) end
    function server.hang(on) if on then write(hanging, "wb", "") else os.remove(hanging) end end
    T.module("StorytellerApi", {
        getPosition = function()
            write(log, "ab", ("read %d\n"):format(milliseconds()))
            while read(hanging) do W.sleep(0.05) end
            if server.read_delay > 0 then W.sleep(server.read_delay) end
            if type(server.answer) == "function" then return server.answer() end
            local data = server.answer or server.get()
            if not data then return false, nil, 404 end
            return true, data, 200
        end,
        updatePosition = function(_, _, _, _, position, time)
            local began = select(4, server.requests())
            if not began or math.abs(time - began) > clock_slack then
                T.failed(("the write of page %d carries the time %s, and the last read began at %s"):format(position.page, tostring(time), tostring(began)))
            end
            write(log, "ab", ("write %d %d\n"):format(position.page, time))
            if server.refuse then return false, nil, server.refuse end
            server.put(position.page, time, position.href:match("^ch(.*)"))
            if server.write_delay > 0 then W.sleep(server.write_delay) end
            return true
        end,
    })

    T.module("StorytellerBookLink", { resolveBookUuid = function(plugin, cb)
        cb(plugin.ui.doc_settings:readSetting("storyteller_book_uuid"))
    end })
    T.module("LocatorHelper", {
        buildCurrentLocator = function() return locator(W.page, W.chapter) end,
        locatorsEqual = function(a, b) -- the plugin's rule: file and progress. .page is for these tests only
            return a and b and a.href == b.href
                and (a.locations or {}).totalProgression == (b.locations or {}).totalProgression or false
        end,
        createXPathFromLocator = function() end, getPageFromLocator = function(at) return at.page end,
    })
    T.module("ui/network/manager", { isConnected = function() return true end, isWifiOn = function() return true end,
        isOnline = function() error("a check of Storyteller must not use public DNS") end, quietWifi = {}, pending_connection = false })
    T.use("widgets").plain("ui/widget/buttondialog", "ui/widget/infomessage")
    T.module("socket", { gettime = function() return k.now() / 1000000 end })
    k.device.screen_saver_mode, k.device.rescheduleSuspend = false, function() end

    local built = T.use("build")("storyteller-sync", { "StorytellerBookSync.lua", "StorytellerBookmarkJob.lua",
        "StorytellerSuspendSync.lua" })
    package.path = built .. "/?.lua;" .. package.path
    W.BookSync = require("StorytellerBookSync")
    -- The plugin stops a worker with kill() itself: here that goes through the stand-in above, or the process helper.
    local ffi = require("ffi")
    function calls.kill(pid, signal)
        if signal ~= 9 then T.failed("a worker busy in a request ends only with SIGKILL, not signal " .. tostring(signal)) end
        util.terminateSubProcess(pid)
        return 0
    end
    T.upvalue(require("StorytellerBookmarkJob").run, "ffi", { os = ffi.os, cast = ffi.cast,
        C = setmetatable(calls, { __index = ffi.C }) })
    local saved -- the settings of the open book
    function W.open(fields, settings)
        saved = settings or { storyteller_book_uuid = "book" }
        local book_settings = saved
        local plugin = {
            settings = { server_url = "https://fixture.invalid", auth_token = "token" }, isLoggedIn = function() return true end,
            ui = { document = { getCurrentPage = function() return W.page end, getPageCount = function() return 100 end },
                doc_settings = { readSetting = function(_, key) return book_settings[key] end,
                    saveSetting = function(_, key, value) book_settings[key] = value end, flush = function() end } },
            engine = { syncToRemoteLocator = function(_, at) W.page = at.page end },
        }
        for name, value in pairs(fields or {}) do plugin[name] = value end
        return W.BookSync:new(plugin)
    end
    function W.reopen(fields) return W.open(fields, assert(loadstring("return " .. require("dump")(saved)))()) end
    function W.tap(dialog, text)
        for _, row in ipairs(dialog.buttons) do
            for _, button in ipairs(row) do if button.text == text then return button.callback() end end
        end
        error("the dialog has no button " .. text, 2)
    end
    function W.messages() return #shown end
    function W.said() local last = shown[#shown]; return last and (last.title or last.text) or "nothing" end
    return W
end
