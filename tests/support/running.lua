-- Whether a process still runs.
--   running(pid)      this process
--   running(-group)   any process of this group
-- On Linux one that has ended does not run, also while nobody has collected it. It stays in the system's list until
-- then, and kill -0 finds it there. The new parent of an orphan may take until the end of the test, or never do it. On
-- macOS an orphan is collected at once, so there the answer is kill's: a child of the test itself that has ended counts
-- as running until the test collects it. A stopped process runs.
-- Get it before a stand-in for io.open or io.popen is in place: it keeps the ones it finds.
return function()
    local ffi, open, popen = require("ffi"), io.open, io.popen
    pcall(ffi.cdef, "int kill(int, int);")
    local EPERM = 1 -- macOS: every process of the group is just starting a program or ending. Still there
    local linux = open("/proc/self/stat")
    if linux then linux:close() end
    -- "number (name) state parent group ...", and a name can hold spaces and brackets. Nothing: no such line.
    local function read(line)
        local state, group = line:match(".*%) (%a) %d+ (%d+)")
        return state and not state:find("[ZXx]"), tonumber(group)
    end
    return function(target)
        target = tonumber(target)
        if ffi.C.kill(target, 0) ~= 0 and ffi.errno() ~= EPERM then return false end
        if not linux then return true end
        if target > 0 then
            local file = open("/proc/" .. target .. "/stat")
            local line = file and file:read("*a")
            if file then file:close() end
            return line ~= nil and read(line) or false -- none: collected since
        end
        -- The shell lists the processes first and reads them after. One that starts a child in between and ends is seen
        -- ended, and its child not at all. So only a second list without a running one says that the group is gone.
        for _ = 1, 2 do
            local all, seen, found = popen("cat /proc/[0-9]*/stat 2>/dev/null"), false, false
            for line in all:lines() do
                local runs, group = read(line)
                seen = seen or group ~= nil
                found = found or runs and group == -target
            end
            all:close()
            assert(seen, "cannot read the system's list of processes")
            if found then return true end
        end
        return false
    end
end
