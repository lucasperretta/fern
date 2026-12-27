-- Notes every file a Lua test opens, for the runner's check of the covers: lines.
-- tests/run_host.py loads this first through LUA_INIT and names the output file in FERN_TRACE: one
-- path per line, whole, and the real one where a link leads to it. A line of "$", a folder, a tab
-- and a command is what the test had a shell do. FERN_LUA_INIT holds the LUA_INIT the runner was
-- started with; it runs last, unless it is this file itself, as when the runner's own test starts a
-- runner while it is traced. Reads through C functions or inside a shell script do not show.
local out = os.getenv("FERN_TRACE")
local trace = out and io.open(out, "a")
if trace then
    trace:setvbuf("no")     -- a test may fork or be stopped at any time
    local open, lines, popen, execute = io.open, io.lines, io.popen, os.execute
    local load_file, do_file, load_module, search = loadfile, dofile, require, package.searchpath

    -- Lua cannot say which folder it is in, nor where a link leads. The names keep clear of a
    -- test's own declarations.
    local ffi = require("ffi")
    ffi.cdef[[
        char *fern_trace_getcwd(char *buffer, size_t size) __asm__("getcwd");
        char *fern_trace_realpath(const char *path, char *buffer) __asm__("realpath");
    ]]
    local getcwd, realpath, text = ffi.C.fern_trace_getcwd, ffi.C.fern_trace_realpath, ffi.string
    local buffer = ffi.new("char[8192]")
    -- The test finds this module as it would without the trace: not loaded yet. Loading it a second
    -- time would start it afresh and break what is above, so require() gets the same one again.
    package.loaded.ffi = nil
    package.preload.ffi = function() return ffi end

    local function here() return getcwd(buffer, 4096) ~= nil and text(buffer) or "" end
    local function write(line) trace:write((line:gsub("\n", " ")), "\n") end
    local function note(path)
        if type(path) ~= "string" then return end
        local folder = path:sub(1, 1) ~= "/" and here() .. "/" or ""
        write(realpath(path, buffer) ~= nil and text(buffer) or folder .. path)
    end
    local function note_command(command) write("$" .. here() .. "\t" .. tostring(command)) end

    if type(arg) == "table" then note(arg[0]) end
    io.open = function(path, mode, ...)
        if type(mode) ~= "string" or mode:find("^r") or mode:find("+", 1, true) then note(path) end
        return open(path, mode, ...)
    end
    io.lines = function(path, ...) note(path); return lines(path, ...) end
    loadfile = function(path, ...) note(path); return load_file(path, ...) end
    dofile = function(path) note(path); return do_file(path) end
    io.popen = function(command, ...) note_command(command); return popen(command, ...) end
    os.execute = function(command)
        if command == nil then return execute() end
        note_command(command)
        return execute(command)
    end
    require = function(name)
        if type(name) == "string" and package.loaded[name] == nil and not package.preload[name] then
            note((search(name, package.path)))
        end
        return load_module(name)
    end
end

local init = os.getenv("FERN_LUA_INIT")
if init and init ~= "" and not init:find("/support/trace.lua", 1, true) then
    if init:sub(1, 1) == "@" then dofile(init:sub(2)) else assert(loadstring(init, "=LUA_INIT"))() end
end
