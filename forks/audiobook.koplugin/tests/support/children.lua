-- Real processes and files, for the tests that let the plugin start its own.
--   local Children = T.use("children")
--   write(path, text [, "+x"])   read(path): all of it, or nil      exists(path)      quote(text) for a shell
--   sh(command)                  what it prints
--   wall()                       the computer's clock, in seconds
--   wait(seconds, done)          looks until done() is true; false when it never was
--   quickest(limit, fn)          a busy computer can be late once, slow code is late every time: runs fn, which
--                                returns its seconds, up to three times until one stays under the limit. The best.
--   start(fn [, late])           KOReader's runInSubProcess, without its own setpgid: the plugin says that it puts a
--                                child in a group of its own, and here it has to. It returns when the child runs
--                                another program (execl) or has ended, so parent and child never set the group at
--                                the same moment, which macOS may refuse. With late(), it returns while the child
--                                waits for late() to be false, before fn; macOS can miss a child that is still
--                                being made when it signals a group, so that has ended by then.
--   collected(pid)               it has ended, and is taken off the system's list; also true for one that was
--   ended(pid)                   it has ended, and stays on the list for the code that has to collect it
--   groupGone(pid)               nothing runs in its process group. Collect the leader first.
--   alive(pid)                   it runs. For both, on Linux one that has ended does not, also while nobody has
--                                collected it. On macOS a child of the test itself does until the test collects it.
--   path(folder)                 puts a folder of stand-in tools first in PATH, for every command from here on
-- Every group that start() made is killed at the end of the test, also after an error, and its leader collected: one that
-- ends together with the test makes the test's result doubtful for the runner on Linux.
return function(T)
    T.stock()
    require("ffi/posix_h")
    local ffi = require("ffi")
    pcall(ffi.cdef, "int waitid(int, unsigned int, void *, int);")
    local C, M = ffi.C, {}
    local WNOHANG = 1
    local running = T.use("running")

    function M.write(path, text, mode)
        local file = assert(io.open(path, "w"))
        file:write(text)
        file:close()
        if mode then assert(os.execute("chmod " .. mode .. " " .. M.quote(path)) == 0) end
    end
    function M.read(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local text = file:read("*a")
        file:close()
        return text
    end
    function M.exists(path)
        local file = io.open(path, "r")
        if file then file:close() end
        return file ~= nil
    end
    function M.quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
    local popen = io.popen
    function M.sh(command)
        local pipe = assert(popen(command))
        local text = pipe:read("*a")
        pipe:close()
        return text
    end
    function M.path(folder) C.setenv("PATH", folder .. ":" .. os.getenv("PATH"), 1) end

    function M.wall()
        local time = ffi.new("struct timespec")
        C.clock_gettime(C.CLOCK_REALTIME, time)
        return tonumber(time.tv_sec) + tonumber(time.tv_nsec) / 1e9
    end
    function M.wait(seconds, done)
        local stop = M.wall() + seconds
        while not done() do
            if M.wall() > stop then return false end
            C.usleep(2000)
        end
        return true
    end
    function M.quickest(limit, fn)
        local best = math.huge
        for _ = 1, 3 do
            best = math.min(best, fn())
            if best < limit then break end
        end
        return best
    end

    local groups, main = {}, C.getpid() -- started here and not known to be gone
    T.atexit(function()
        for pid in pairs(groups) do
            C.kill(-pid, 9)
            C.kill(pid, 9)
            C.waitpid(pid, nil, 0)
        end
    end)
    function M.start(fn, late)
        local ends = ffi.new("int[2]")
        assert(C.pipe(ends) == 0)
        C.fcntl(ends[1], 2, ffi.cast("int", 1)) -- F_SETFD, FD_CLOEXEC: another program closes the writing end
        local pid = tonumber(C.fork())
        assert(pid >= 0, "fork failed")
        if pid == 0 then
            if late and late() then C.write(ends[1], "w", 1) end
            for _ = 1, 10000 do
                if not (late and late()) then break end
                C.usleep(2000)
            end
            fn()
            C._exit(0)
        end
        C.close(ends[1])
        while C.read(ends[0], ffi.new("char[1]"), 1) < 0 and ffi.errno() == C.EINTR do end
        C.close(ends[0])
        if C.getpid() == main then groups[pid] = true end
        return pid
    end
    function M.collected(pid) return C.waitpid(pid, nil, WNOHANG) ~= 0 end
    local info = ffi.new("long[32]")
    local WAIT = 5 + (ffi.os == "OSX" and 0x20 or 0x01000000) -- WNOHANG, WEXITED, WNOWAIT: it is not collected
    function M.ended(pid)
        info[0] = 0
        return C.waitid(1, pid, info, WAIT) ~= 0 or info[0] ~= 0 -- P_PID
    end
    function M.groupGone(pid)
        if running(-pid) then return false end
        groups[pid] = nil
        return true
    end
    M.alive = running
    return M
end
