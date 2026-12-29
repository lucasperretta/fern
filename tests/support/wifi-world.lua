-- One session of Fern on a Kobo Libra Colour with its quiet Wi-Fi: the network manager, the quiet Wi-Fi module and
-- the network listener as the release builds them, above a radio that is a stand-in. Time is the scene's own clock,
-- and the quiet Wi-Fi workers (its child processes) run on it too: a worker goes on only when time passes, so
-- the order of events is the same in every run. W.fork() makes them real.
--   local session = T.use("wifi-world")
--   local W = session{ settings = {…}, getenv = {…}, before = function(W) end, … }   Fern starts. Again: another one
-- options: settings     the reader's settings
--          getenv       environment variables Fern sees (nil: none set)
--          before(W)    runs before the network manager loads: put files, change W.radio, W.backend, W.enable
--          ui           "stock": KOReader's own UI manager
--   W.network, W.quiet        the network manager and its quiet Wi-Fi; W.QuietWifi the class
--   W.backend                 functions that replace those of the radio's stand-in in the network manager
--   W.enable()                what powers the radio on in a worker and tells whether it worked (false)
--   W.radio                   the hardware's state, shared by the test and the workers: .on (the interface wlan0 is
--                             there), .connected, and any other name for a boolean, number or text
--   W.put(path, data), W.read(path), W.exists(path), W.remove(path), W.age(path, seconds)   files on the Kobo
--   W.unwritable[path]        a write there fails
--   W.command(line)           what a shell command does; its status (0). W.pipe(line): the text io.popen reads
--   W.wake_after(seconds)     the kernel slept that long; W.clock_fails[name]: the next read of this clock fails
--   W.used()                  one batch of input reaches Fern
--   W.rows                    what happened, in order: "log …", "show …", "close …", "event …", "worker", "write …",
--                             "remove …", "run …" and W.note(text). W.count(row) how many are this row
--   W.wait(done, seconds)     lets time pass until done(): an error after these seconds (10)
--   W.pass(seconds)           lets this time pass
--   W.sleep(seconds)          for a stand-in that takes time, in a worker or not
--   W.workers                 every worker so far; .stopped: when it was killed (µs), .signals what it was sent
--   W.unkillable              true: a worker that is killed does not end, as in a driver that hangs
--   W.fork()                  from here on workers are real child processes, and real time passes
-- What a worker changes in the network manager, the quiet Wi-Fi and the settings stays in the worker, as in a child
-- process. W.radio and the files are the Kobo's, so both sides see them.
local FILES = { "frontend/ui/network/koboquietwifi.lua", "frontend/ui/network/manager.lua",
    "frontend/ui/network/networklistener.lua", "frontend/ui/network/wpa_supplicant.lua" }
local FIRST = 2000000000 -- no process has such a number
local ECHILD = 10

return function(T)
    T.use("process") -- before a scene has a stand-in for anything it needs
    local ffi, built = require("ffi"), T.use("build")("koreader", FILES)
    local real = { open = io.open, remove = os.remove, getenv = os.getenv }

    return function(o)
        local folder = T.folder()
        local k = T.koreader{ settings = o.settings, ui = o.ui }
        local manager = k.ui.manager
        local W = { k = k, manager = manager, rows = {}, workers = {}, backend = {}, unwritable = {}, clock_fails = {} }
        function W.note(text) W.rows[#W.rows + 1] = text end
        function W.count(row)
            local n = 0
            for _, found in ipairs(W.rows) do if found == row then n = n + 1 end end
            return n
        end

        -- ── The Kobo's files, one real file each, so that a real child process sees them too ─────────────────
        local written = {}
        -- Fern's marks lie in /tmp itself. What is deeper is this computer's: TMPDIR may be /tmp/fern-something.
        local tops = { "^/tmp/fern[^/]*$", "^/tmp/lj%-[^/]*$", "^/mnt/", "^/sys/", "^/proc/", "^/dev/", "^/radio/" }
        local function on_kobo(path)
            for _, top in ipairs(tops) do
                if type(path) == "string" and path:find(top) then return folder .. "/" .. path:gsub("/", "!") end
            end
        end
        function W.read(path)
            local file = real.open(on_kobo(path), "rb")
            if not file then return nil end
            local data = file:read("*a"); file:close()
            return data
        end
        function W.exists(path) return W.read(path) ~= nil end
        function W.put(path, data)
            local file = assert(real.open(on_kobo(path), "wb")); file:write(data or ""); file:close()
            written[path] = k.clock
        end
        function W.remove(path) return real.remove(on_kobo(path)) end
        function W.age(path, seconds) written[path] = k.clock - seconds * 1000000 end
        function io.open(path, mode, ...) -- luacheck: ignore
            local file = on_kobo(path)
            if not file then return real.open(path, mode, ...) end
            if mode and mode:match("^[wa]") then
                W.note("write " .. path)
                if W.unwritable[path] then return nil, path .. ": No such file or directory", 2 end
                written[path] = k.clock
            end
            return real.open(file, mode and mode:gsub("e", ""), ...)
        end
        function os.remove(path) -- luacheck: ignore
            local file = on_kobo(path)
            if not file then return real.remove(path) end
            if W.exists(path) and not path:find("^/tmp/lj%-") then W.note("remove " .. path) end
            return real.remove(file)
        end
        require("libs/libkoreader-lfs").attributes = function(path, what)
            if not on_kobo(path) or not W.exists(path) then return nil end
            if what == "modification" then return os.time() - math.floor((k.clock - (written[path] or 0)) / 1000000) end
            return "file"
        end
        W.radio = setmetatable({}, {
            __index = function(_, name)
                if name == "on" then return W.exists("/sys/class/net/wlan0") end
                local kind, text = (W.read("/radio/" .. name) or ""):match("^(%a+) (.*)$")
                if kind == "number" then return tonumber(text) elseif kind == "boolean" then return text == "true" end
                return text
            end,
            __newindex = function(_, name, value)
                local path = name == "on" and "/sys/class/net/wlan0" or "/radio/" .. name
                if value == nil or name == "on" and not value then W.remove(path)
                else W.put(path, type(value) .. " " .. tostring(value)) end
            end,
        })
        function os.getenv(name) -- luacheck: ignore
            return (o.getenv or {})[name]
        end
        -- No command ever reaches the computer.
        function W.command() return 0 end
        function W.pipe() return nil end
        function os.execute(line) -- luacheck: ignore
            W.note("run " .. line)
            return W.command(line)
        end
        function io.popen(line) -- luacheck: ignore
            local text, closes = W.pipe(line)
            return text and { read = function() return text end, close = function() return closes ~= false end }
        end

        -- ── What Fern says and shows ─────────────────────────────────────────────────────────────────────────
        local function log(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
            W.note("log " .. table.concat(parts, " "))
        end
        local logger = require("logger")
        logger.info, logger.warn, logger.err = log, log, log
        T.use("widgets").plain("ui/widget/infomessage", "ui/widget/confirmbox", "ui/widget/multiconfirmbox")
        local show, close, broadcast = manager.show, manager.close, manager.broadcastEvent
        local function message(widget)
            local body = widget.spec and widget.spec.body
            return tostring(widget.text or type(body) == "string" and body or nil)
        end
        function manager.show(self, widget, ...)
            W.note("show " .. message(widget))
            return show(self, widget, ...)
        end
        function manager.close(self, widget, ...)
            W.note("close " .. message(widget))
            return close(self, widget, ...)
        end
        function manager.broadcastEvent(self, event)
            W.note("event " .. event.handler:sub(3))
            return broadcast(self, event)
        end
        function manager.flushSettings() W.note("flush settings") end
        function G_reader_settings.flush() W.note("flush reader settings") end
        function manager.reboot_action() W.note("reboot") end
        if o.ui ~= "stock" then -- message queues and the input hook, as KOReader's loop runs them between its tasks
            local queues, hooks, tasks = {}, {}, manager._checkTasks
            manager._zeromqs = queues
            function manager.insertZMQ(_, queue) queues[#queues + 1] = queue; return queue end
            function manager.removeZMQ(_, queue)
                for i = #queues, 1, -1 do if queues[i] == queue then table.remove(queues, i) end end
            end
            function manager._checkTasks(self)
                local due, now = tasks(self)
                if not queues[1] then return due, now end
                for _, queue in ipairs({ unpack(queues) }) do for _ in queue.waitEvent, queue do end end
                local last = self._task_queue[#self._task_queue]
                return last and last.time, now
            end
            manager.event_hook = {
                register = function(_, name, hook) if name == "InputEvent" then hooks[#hooks + 1] = hook end end,
                unregister = function() end,
            }
            function W.used()
                W.note("input")
                for _, hook in ipairs(hooks) do hook() end
            end
        end

        -- ── Time and workers ─────────────────────────────────────────────────────────────────────────────────
        local util, slept, errno = require("ffi/util"), 0, 0
        function W.wake_after(seconds) slept = slept + seconds * 1000000 end
        local current -- the worker that runs right now
        local memory -- the tables of which a child process has its own copy
        local function copy(fields) local new = {}; for name, value in pairs(fields) do new[name] = value end; return new end
        local function put_back(object, fields)
            for name in pairs(copy(object)) do if fields[name] == nil then object[name] = nil end end
            for name, value in pairs(fields) do object[name] = value end
        end
        local function step(worker)
            if worker.ended or not worker.due or worker.due > k.clock then return end
            worker.due, current = nil, worker
            local outside = {}
            for i, object in ipairs(memory) do outside[i] = copy(object); put_back(object, worker.memory[i]) end
            local ok, answer = coroutine.resume(worker.thread)
            for i, object in ipairs(memory) do worker.memory[i] = copy(object); put_back(object, outside[i]) end
            current = nil
            if coroutine.status(worker.thread) ~= "dead" then
                worker.due = k.clock + answer
                manager:schedule(worker.due, step, worker)
            else
                worker.ended = k.clock
                worker.status = not ok and type(answer) == "table" and answer.exit or 0
                if not ok and type(answer) ~= "table" then T.failed("an error ended the worker: " .. tostring(answer)) end
            end
        end
        function util.runInSubProcess(work)
            if W.no_fork then return false, "no more processes" end
            W.note("worker")
            local worker = { pid = FIRST + #W.workers + 1, thread = coroutine.create(work), due = k.clock, memory = {}, signals = {} }
            memory = memory or { W.network, W.quiet, k.settings }
            for i, object in ipairs(memory) do worker.memory[i] = copy(object) end
            W.workers[#W.workers + 1] = worker
            manager:schedule(worker.due, step, worker)
            return worker.pid
        end
        -- The reader waits: workers go on, scheduled tasks don't.
        local function block(done, stop)
            while not done() do
                local first
                for _, worker in ipairs(W.workers) do
                    if not worker.ended and worker.due and worker.due <= stop and not (first and first.due <= worker.due) then first = worker end
                end
                if not first then break end
                k.clock = math.max(k.clock, first.due)
                step(first)
            end
        end
        function util.usleep(us)
            if coroutine.running() then return coroutine.yield(us) end
            local stop = k.clock + us
            block(function() return false end, stop)
            k.clock = math.max(k.clock, stop)
        end
        function W.sleep(seconds) util.usleep(seconds * 1000000) end
        function W.pass(seconds) k.ui.advance(seconds) end
        function W.wait(done, seconds)
            local stop = k.clock + (seconds or 10) * 1000000
            while true do
                local due = manager:_checkTasks()
                if done() then return end
                if not due or due > stop then error("timed out waiting", 2) end
                k.clock = math.max(k.clock, due)
            end
        end

        -- The system calls the quiet Wi-Fi module makes itself.
        local calls, C = {}, ffi.C
        local function worker_of(pid) return assert(W.workers[pid - FIRST], "no such worker") end
        function calls.waitpid(pid, status, flags)
            local worker = worker_of(pid)
            if worker.collected then errno = ECHILD; return -1 end
            if flags == 0 then
                block(function() return worker.ended end, math.huge)
                assert(worker.ended, "the reader waits for a worker that never ends")
                k.clock = math.max(k.clock, worker.ended)
            end
            if not worker.ended or worker.ended > k.clock then return 0 end
            worker.collected, status[0] = true, worker.stopped and 9 or worker.status * 256
            return pid
        end
        function calls.kill(pid, signal)
            local worker = worker_of(math.abs(pid))
            if worker.collected then T.failed("a signal to a worker that is collected can reach another process") end
            worker.signals[#worker.signals + 1] = (pid < 0 and "group " or "worker ") .. signal
            if signal == 9 and not worker.ended and not W.unkillable then worker.ended, worker.stopped = k.clock + 1000, k.clock end
            return 0
        end
        function calls.setpgid(pid, group) worker_of(pid).group = group; return 0 end
        function calls._exit(status) error({ exit = status }, 0) end
        function calls.clock_gettime(clock, buffer)
            local name = clock == C.CLOCK_BOOTTIME and "CLOCK_BOOTTIME" or "CLOCK_MONOTONIC"
            if W.clock_fails[name] then W.clock_fails[name] = nil; return -1 end
            local now = k.clock + (name == "CLOCK_BOOTTIME" and slept or 0)
            buffer.tv_sec, buffer.tv_nsec = math.floor(now / 1000000), now % 1000000 * 1000
            return 0
        end
        local shared = {}
        function calls.mmap(_, size)
            if W.no_shared_memory then return ffi.cast("void *", -1) end
            shared[#shared + 1] = ffi.new("unsigned char[?]", size)
            return ffi.cast("void *", shared[#shared])
        end
        function calls.munmap() return 0 end
        local system = { C = setmetatable(calls, { __index = C }), errno = function() return errno end }
        local module_env = setmetatable({}, { __index = _G })
        function module_env.require(name) return name == "ffi" and setmetatable(system, { __index = ffi }) or require(name) end
        package.preload["ui/network/koboquietwifi"] = function()
            W.QuietWifi = setfenv(assert(loadfile(built .. "/" .. FILES[1])), module_env)()
            return W.QuietWifi
        end

        function W.fork()
            local process = T.use("process")
            for name in pairs(copy(calls)) do if name ~= "clock_gettime" then calls[name] = nil end end
            system.errno = nil
            function util.runInSubProcess(work)
                W.note("worker")
                io.stdout:flush()
                local pid = C.fork()
                assert(pid >= 0, "fork failed")
                if pid == 0 then pcall(work); C._exit(99) end
                W.workers[#W.workers + 1] = { pid = pid }
                return pid
            end
            T.atexit(function() -- only a child not collected yet: the number of another can belong to anybody
                for _, worker in ipairs(W.workers) do
                    if C.waitpid(worker.pid, nil, C.WNOHANG) == 0 then
                        C.kill(-worker.pid, 9); C.kill(worker.pid, 9); C.waitpid(worker.pid, nil, 0)
                    end
                end
            end)
            util.usleep, W.wait = process.usleep, k.ui.wait
            function W.pass(seconds) local stop = k.clock + seconds * 1000000; W.wait(function() return k.clock >= stop end, seconds + 60) end
            function W.sleep(seconds) process.usleep(seconds * 1000000) end
        end

        -- ── The radio behind the network manager ─────────────────────────────────────────────────────────────
        function W.enable() return false end
        local stand_in = {
            isWifiOn = function() return W.radio.on end,
            isConnected = function() return W.radio.on and W.radio.connected == true end,
            getNetworkInterfaceName = function() return "wlan0" end,
            getConfiguredNetworks = function() return {} end,
            getAllSavedNetworks = function() return { data = {} } end,
            getCurrentNetwork = function() return W.radio.on and W.radio.connected and { ssid = W.radio.name or "test" } or nil end,
            isOnline = function(self) return self:isConnected() end,
            obtainIP = function() return 0 end,
            releaseIP = function() end,
            turnOnWifi = function() return false end,
            turnOffWifi = function(_, done)
                W.note("turn off")
                W.radio.on, W.radio.connected = false, false
                if done then done(0) end
                return 0
            end,
        }
        function k.device:initNetworkManager(network)
            for name, fn in pairs(stand_in) do network[name] = W.backend[name] or fn end
            for name, fn in pairs(W.backend) do network[name] = fn end
            W.network = network
            network.quietWifi = require("ui/network/koboquietwifi").new(network, function() return W.enable() end)
            W.quiet = network.quietWifi
        end
        if o.before then o.before(W) end
        package.path = built .. "/frontend/?.lua;" .. package.path
        require("ui/network/manager")
        return W
    end
end
