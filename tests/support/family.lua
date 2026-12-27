-- Every process that descends from the test, also a child's child whose own parent is gone, so that
-- none is left when the test ends. process.lua loads this.
--   F.open()       before a fork
--   F.join()       in the new child: it runs now
--   F.stop(µs)     in the test itself: stops all that still run. Nothing, or the number of one that
--                  runs on after that time ("unknown": forked by hand)
-- Every child holds the writing end of a pipe, so the pipe ends when the last one is gone. Every child also
-- locks one byte of a file. The system tells who holds a lock, and only while that process lives: no
-- process that got an old number later is ever signaled.
return function(now)
    local ffi = require("ffi")
    local C, mac = ffi.C, ffi.os == "OSX"
    ffi.cdef(mac and "struct fern_lock { long start, len; int pid; short type, whence; };"
        or "struct fern_lock { short type, whence; long start, len; int pid; };") -- struct flock
    local GETLK, SETLK, WRLCK, UNLCK = mac and 7 or 5, mac and 8 or 6, mac and 3 or 1, 2
    local locks, ends, F = assert(io.tmpfile()), nil, {}

    function F.open()
        if ends then return end
        ends = ffi.new("int[2]")
        assert(C.pipe(ends) == 0, "cannot make a pipe")
        for i = 0, 1 do C.fcntl(ends[i], C.F_SETFD, ffi.cast("int", C.FD_CLOEXEC)) end -- programs do not count
    end
    local function lock(command, start, length)
        local range = ffi.new("struct fern_lock[1]")
        range[0].type, range[0].start, range[0].len = WRLCK, start, length
        assert(C.fcntl(C.fileno(locks), command, range) ~= -1, "cannot use a file lock")
        return range[0]
    end
    function F.join() lock(SETLK, C.getpid(), 1) end
    function F.stop(limit)
        if not ends then return end
        C.close(ends[1])
        local pipe, stop, stays = ffi.new("struct pollfd[1]"), now() + limit, nil
        pipe[0].fd, pipe[0].events = ends[0], C.POLLIN -- macOS reports the end of a pipe only then
        while C.poll(pipe, 1, 1) < 1 do
            local holder = lock(GETLK, 0, 0) -- length 0: to the end of all numbers
            local pid = holder.type ~= UNLCK and holder.pid
            if pid then C.kill(pid, 9) end
            if now() > stop then stays = pid or "unknown"; break end
        end
        C.close(ends[0])
        ends = nil
        return stays
    end
    return F
end
