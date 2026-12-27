-- How a test ends: its folders, its cleanups, the result line and the exit status. fern.lua loads this.
--   T.folder(), T.atexit(fn), T.finish()   see README.md
--   T.failed(text)     prints a FAIL line and counts it, in a child process too
--   T.run(command)     a shell command: true when it worked, and its exit status
--   T.quote(text)      one word for the shell
--   T.beforeChildEnds(fn), T.endChild(status)   for process.lua: a child settles its own children first
-- A child process never ends the test: cleanups, folders and the result line belong to the process
-- that loaded the library.
return function(T)
    local ffi = require("ffi")
    ffi.cdef[[ char *mkdtemp(char *template); int getpid(void); void _exit(int status);
        int setenv(const char *name, const char *value, int overwrite); int access(const char *path, int mode); ]]
    -- Kept here, so the end works even when the test replaces them.
    local C, stdout, execute, exit, remove = ffi.C, io.stdout, os.execute, os.exit, table.remove
    local main = C.getpid()
    local function say(line) stdout:write(line, "\n"); stdout:flush() end
    local function result(checks, failures)
        say(("%d checks, %d failures"):format(checks, failures))
        exit(failures == 0 and 0 or 1)
    end

    local tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("(.)/+$", "%1")
    tmp = tmp == "" and tmp or T.absolute(tmp)
    if tmp == "" or C.access(tmp .. "/.", 3) ~= 0 then -- 3: to write in and to search
        say(('FAIL TMPDIR is not a folder this test can write in: "%s"'):format(tmp))
        result(0, 1)
    end
    C.setenv("TMPDIR", tmp, 1) -- the test, and the programs it starts, may change folder
    -- One character per failure in a child process. The file has no name, so nobody can remove it.
    local marks = assert(io.tmpfile())
    marks:setvbuf("no")
    local state, cleanups, root = "running", {}, nil -- then "ending" (the cleanups run) and "over"

    local function inChild() return C.getpid() ~= main end
    function T.failed(text)
        say("FAIL " .. text)
        if inChild() then marks:write("x") else T.failures = T.failures + 1 end
    end
    function T.quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
    function T.run(command)
        local status = execute(command)
        return status == 0, math.floor(status / 256)
    end

    local function make(template)
        local path = ffi.C.mkdtemp(ffi.new("char[?]", #template + 1, template))
        assert(path ~= nil, "cannot make the folder " .. template)
        return ffi.string(path)
    end
    function T.folder()
        if not root then
            assert(not inChild(), "call T.folder() once before the child process starts: only the test removes folders")
            root = make(tmp .. "/fern-lua-test.XXXXXX")
        end
        return make(root .. "/XXXXXX")
    end
    function T.atexit(fn) cleanups[#cleanups + 1] = fn end

    -- What every child does before it ends, whichever way it ends.
    local settle = function() end
    function T.beforeChildEnds(fn) settle = fn end
    local function endOfChild()
        local fn = settle
        settle = function() end
        local ok, err = pcall(fn)
        if not ok then T.failed("the end of a child process: " .. tostring(err)) end
        stdout:flush()
    end
    function T.endChild(status) endOfChild(); C._exit(status) end

    -- Newest first, also those a cleanup adds; then the folders: nothing writes in them any more.
    local LEFT = {}
    local function clean()
        state = "ending"
        while #cleanups > 0 do
            local ok, err = pcall(remove(cleanups))
            if not ok and err ~= LEFT then T.failed("cleaning up: " .. tostring(err)) end
        end
        if root and not T.run("rm -rf " .. T.quote(root)) then T.failed("cannot remove " .. root) end
        state = "over"
    end
    local function leave(what) -- out of the cleanup that asked, not out of the test
        T.failed("a cleanup called " .. what)
        error(LEFT, 0)
    end
    local function over(early) -- the end of the test itself: its last line is the result
        clean()
        if early then T.failed(early) elseif T.checks == 0 then T.failed("no check ran") end
        result(T.checks, T.failures + marks:seek("end"))
    end
    function T.finish()
        if inChild() then
            T.failed(T.caller() .. ": T.finish() in a child process")
            T.endChild(0) -- counted already
        end
        if state ~= "running" then leave("T.finish()") end
        over()
    end
    -- A test that ends early, by an error, os.exit or a forgotten T.finish(), does not pass.
    local function early()
        if state == "over" then return end
        if inChild() then -- forked without process.lua, and it came back from its function
            T.failed("a child process ran on to the end of the test")
            T.endChild(1)
        end
        over("the test ended before T.finish()")
    end
    function os.exit(...) -- luacheck: ignore
        if inChild() then endOfChild(); state = "over"; exit(...) end
        if state == "ending" then leave("os.exit()") end
        early()
    end
    local guard = newproxy(true) -- collected when Lua closes
    getmetatable(guard).__gc = early
    debug.getregistry()[guard] = guard
end
