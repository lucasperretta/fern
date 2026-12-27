-- Shared support for Fern's Lua host tests. Not a test: nothing here checks Fern. See README.md.
-- T.check, T.eq, T.finish      count, report and exit the same way in every test
-- T.patch(name)                run a user patch from patches/ and return what it returns
-- T.module(name, stand_in)     put one stand-in in place (also replaces a default one)
-- T.upvalue(fn, name [, new])  read or set a local a patch keeps to itself
-- T.folder()                   an empty folder, removed at the end; T.atexit(fn) for anything else
-- T.koreader(options)          the leaf stand-ins, with stock KOReader's own code above them
-- T.use(name)                  another support file (build, process, sync-world, …), loaded once
-- T.repo, T.stock(), T.plugin()  the trees: Fern, stock KOReader, Audiobook Read-Along
local ffi = require("ffi")
ffi.cdef[[ char *realpath(const char *path, char *resolved); ]]
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end

-- The path without links and "..", so a file has one name however the test was started.
local function real(path)
    local found = ffi.C.realpath(path, nil)
    return found ~= nil and ffi.string(found) or path
end
local here = real(debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "/"
local T = { repo = real(here .. "../.."), checks = 0, failures = 0 }
function T.absolute(path) return path:sub(1, 1) == "/" and path or real(path) end

-- file:line of the statement that asked, not of a helper in this folder.
function T.caller()
    for level = 2, 40 do
        local info = debug.getinfo(level, "Sl")
        if not info then break end
        local path = info.currentline > 0 and real(info.source:gsub("^@", ""))
        if path and path:sub(1, #here) ~= here then
            if path:sub(1, #T.repo + 1) == T.repo .. "/" then path = path:sub(#T.repo + 2) end
            return ("%s:%d"):format(path:match("^/.*/(tests/.*)") or path, info.currentline)
        end
    end
    return "?:0"
end
dofile(T.repo .. "/tests/support/lifecycle.lua")(T)
local scenes = dofile(T.repo .. "/tests/support/restart.lua")()
T.stays = scenes.stays

-- The pinned stock tree: KOREADER_STOCK, else the one tests/setup-host.sh made. From the first
-- call on, require() finds modules there and nowhere else.
local open, stock_tree = io.open, nil
local function searchStock()
    package.path = ("%s/frontend/?.lua;%s/?.lua;%s/common/?.lua"):format(stock_tree, stock_tree, stock_tree)
    package.cpath = ""
end
function T.stock()
    if stock_tree then return stock_tree end
    local tree = os.getenv("KOREADER_STOCK")
    if not tree or tree == "" then
        local cache = os.getenv("FERN_TEST_CACHE") or (os.getenv("HOME") .. "/.cache/fern-test")
        local file = open(cache .. "/host-env")
        tree = file and file:read("*a"):match("KOREADER_STOCK=([^\n]+)")
        if file then file:close() end
    end
    stock_tree = T.absolute(assert(tree, "no stock KOReader tree: run tests/setup-host.sh once, or set KOREADER_STOCK"))
    searchStock()
    return stock_tree
end
-- The Audiobook Read-Along tree under test: AUDIOBOOK_FORK, else the checkout in this repo.
function T.plugin()
    local tree = os.getenv("AUDIOBOOK_FORK")
    if not tree or tree == "" then tree = "forks/audiobook.koplugin" end
    if tree:sub(1, 1) ~= "/" then tree = T.repo .. "/" .. tree end
    -- Asked, not opened: the runner counts what a test opens as read, and this look is the library's own.
    assert(ffi.C.access(tree .. "/mediaengine.lua", 4) == 0, "no Audiobook Read-Along checkout in " .. tree) -- 4: to read
    return tree
end

local function show(value)
    return type(value) == "string" and '"' .. value:gsub("\n", "\\n") .. '"' or tostring(value)
end
function T.check(ok, message)
    T.checks = T.checks + 1
    if not ok then T.failed(T.caller() .. ": " .. tostring(message)) end
    return ok
end
function T.eq(got, want, message)
    T.checks = T.checks + 1
    if got ~= want then
        T.failed(("%s: %s: expected %s, got %s"):format(T.caller(), tostring(message), show(want), show(got)))
    end
    return got == want
end
-- Something the stand-ins could not answer. Counts even when the patch wraps the call in pcall.
function T.gap(message) T.failed(T.caller() .. ": " .. message); error(message, 3) end

function T.module(name, stand_in) package.loaded[name] = stand_in; return stand_in end
function T.patch(name) return dofile(T.repo .. "/patches/" .. name .. ".lua") end
function T.upvalue(fn, name, ...)
    for i = 1, 255 do
        local found, value = debug.getupvalue(fn, i)
        if not found then break end
        if found == name then
            if select("#", ...) > 0 then
                debug.setupvalue(fn, i, (...))
                jit.flush() -- LuaJIT's compiled code can keep the value from before, now or when it is put back
            end
            return value
        end
    end
    error("the function keeps no local named " .. name, 2)
end
-- support/<name>.lua beside the test that runs, else the one in this folder.
local used, own = {}, T.absolute(arg[0]:match(".*/") or "./") .. "/support/"
local lasting = { koreader = true, ui = true, recorder = true, strict = true, build = true, process = true }
function T.use(name)
    if used[name] == nil then
        local file = open(own .. name .. ".lua")
        if file then file:close() end
        used[name] = dofile((file and own or here) .. name .. ".lua")(T) or true
        if lasting[name] and type(used[name]) == "table" then scenes.keeps(used[name]) end
    end
    return used[name]
end
local functions = {}
function T.koreader(options)
    if T.k then -- start over: nothing of the scene before stays, a world included
        scenes.restart()
        for name, fn in pairs(functions) do T[name] = fn end
        if stock_tree then searchStock() end
        for name in pairs(used) do if not lasting[name] then used[name] = nil end end
    end
    T.k = {}
    T.k = T.use("koreader")(options or {})
    return T.k
end
for name, value in pairs(T) do if type(value) == "function" then functions[name] = value end end
return T
