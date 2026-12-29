-- Real child processes and real time, for code that forks.
--   P.now(), P.usleep(µs)          the computer's clock
--   P.runInSubProcess(func)        as KOReader's ffi/util has it, without pipes
--   P.isSubProcessDone(pid [, wait]), P.terminateSubProcess(pid)
--   P.stopsSoon(pid)               true once it is gone; a busy computer gets 2 s to collect it
--   P.expected_error = "text"      set before a child starts: an error with this text may end it
-- What goes wrong in a child fails the test: a failed check, an error that is not expected (stock only
-- logs it), an exit status other than 0, a signal nobody asked for here. A process that ends, the test or
-- a child, first collects the children it started: it gives them a moment, then it stops them.
return function(T)
    T.stock()
    require("ffi/posix_h")
    local ffi, bit = require("ffi"), require("bit")
    local C, P = ffi.C, {}
    local ECHILD = 10 -- on Linux and macOS
    local PATIENCE = 2000000 -- µs until a stopped process has to be gone
    local main = C.getpid()
    local running, started, owner = {}, 0, main -- the children of the process owner, by number

    local function now()
        local time = ffi.new("struct timespec")
        C.clock_gettime(C.CLOCK_REALTIME, time)
        return tonumber(time.tv_sec) * 1000000 + math.floor(tonumber(time.tv_nsec) / 1000)
    end
    local family = dofile(T.repo .. "/tests/support/family.lua")(now)
    function P.now() return now() end
    function P.usleep(us) C.usleep(us) end

    -- The two system calls, to replace in a test. waitpid answers as in C, with ffi.errno() after -1.
    -- signal returns false when the signal could not be sent.
    function P.waitpid(pid, status, flags) return C.waitpid(pid, status, flags) end
    function P.signal(pid) return C.kill(pid, 9) == 0 end

    -- What Lua put before the message of an error that is raised right now: the line of one of the functions
    -- that run. Other text at the start is the message's own, also when it looks like a line.
    local getinfo = debug.getinfo
    local function position(message)
        for level = 2, math.huge do
            local at = getinfo(level, "Sl")
            if not at then return "" end
            local prefix = at.short_src .. ":" .. at.currentline .. ": "
            if message:sub(1, #prefix) == prefix then return prefix end
        end
    end

    local function children() -- a process that was just forked has none, and not those of its parent
        if C.getpid() ~= owner then running, started, owner = {}, 0, C.getpid() end
        return running
    end
    local function ended(child, status)
        local signal = bit.band(status, 127)
        if signal ~= 0 and not child.stopped then
            T.failed(("%s: signal %d ended the child process"):format(child.where, signal))
        elseif signal == 0 and status ~= 0 then
            T.failed(("%s: the child process ended with exit status %d"):format(child.where, bit.band(bit.rshift(status, 8), 255)))
        end
    end
    -- "running", "gone" (collected, now or before), or "unknown": waitpid failed, so it stays listed.
    local function ask(pid, flags)
        local child = children()[pid]
        if not child then return "gone" end -- the number may belong to another process now
        local status, ret, err = ffi.new("int[1]"), nil, nil
        for _ = 1, 1000 do
            ret = P.waitpid(pid, status, flags)
            err = ret < 0 and ffi.errno()
            if err ~= C.EINTR then break end
        end
        if ret == 0 then return "running" end
        if err and err ~= ECHILD then return "unknown" end
        running[pid] = nil
        if not err then ended(child, status[0]) end
        return "gone"
    end
    function P.isSubProcessDone(pid, wait) return ask(pid, wait and 0 or C.WNOHANG) == "gone" end
    function P.stopsSoon(pid)
        local stop = now() + PATIENCE
        while ask(pid, C.WNOHANG) ~= "gone" do
            if now() >= stop then return false end
            C.usleep(1000)
        end
        return true
    end
    -- Signals only a child that waitpid says is still running. True when it was running and got the signal.
    function P.terminateSubProcess(pid)
        if ask(pid, C.WNOHANG) ~= "running" then return false end
        if P.signal(pid) == false then return false end
        running[pid].stopped = true
        return true
    end

    -- The end of a process: its children end first. Those about to end by themselves get a moment, so that
    -- a check that fails right after the start counts; a child has less of it than the test, which waits for
    -- the child. Then the rest is stopped, within PATIENCE for all of them together.
    local function settle()
        local list = {}
        for pid, child in pairs(children()) do list[#list + 1] = { pid = pid, child = child } end
        table.sort(list, function(a, b) return a.child.number < b.child.number end)
        local function wait(one, stop)
            local state = ask(one.pid, C.WNOHANG)
            while state == "running" and now() < stop do
                C.usleep(1000)
                state = ask(one.pid, C.WNOHANG)
            end
            return state
        end
        local moment = now() + (owner == main and 200000 or 50000)
        for _, one in ipairs(list) do wait(one, moment) end
        for _, one in ipairs(list) do P.terminateSubProcess(one.pid) end
        local stop = now() + PATIENCE
        for _, one in ipairs(list) do
            if wait(one, one.child.stopped and stop or 0) ~= "gone" then
                T.failed(("%s: child process %d could not be stopped"):format(one.child.where, one.pid))
            end
        end
    end
    T.beforeChildEnds(settle)
    local waiting = false -- for the end of the test
    local function atTheEnd()
        if waiting then return end
        waiting = true
        T.atexit(function()
            waiting = false
            settle()
            local pid = family.stop(PATIENCE) -- children of a child that could not settle them itself
            if pid then T.failed(("child process %s could not be stopped"):format(pid)) end
        end)
    end
    atTheEnd()

    function P.runInSubProcess(func, with_pipe, double_fork)
        if with_pipe or double_fork then T.gap("the runInSubProcess stand-in has no pipes and no double fork, stock has both") end
        local where, expected = T.caller(), P.expected_error
        atTheEnd() -- again, when a cleanup starts one
        io.stdout:flush()
        family.open()
        local pid = C.fork()
        assert(pid >= 0, "fork failed")
        if pid == 0 then
            family.join()
            local raised, own -- the error, and its message without the line that raised it
            local ok, err = xpcall(function() func(C.getpid()) end, function(message)
                raised = tostring(message)
                own = type(message) == "string" and raised:sub(#position(raised) + 1) or raised
                return debug.traceback(message)
            end)
            if not ok then
                print("error in subprocess:", err) -- stock prints it and goes on, too
                raised, own = raised or tostring(err), own or tostring(err)
                if not (expected and own:find(expected, 1, true)) then
                    T.failed(where .. ": an error ended the child process: " .. raised:match("[^\n]*"))
                end
            end
            T.endChild(0)
        end
        children()[pid] = { where = where, number = started }
        started = started + 1
        return pid
    end
    return P
end
