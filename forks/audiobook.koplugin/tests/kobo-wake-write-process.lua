-- run-host:
-- covers: forks/audiobook.koplugin/wakewrite.lua
-- tier: read-along
-- The process and the lock of the Background Bluetooth wake trial, with real processes and real time. However the
-- write ends, by itself, with an error, killed, stopped at its limit or after a crash of Fern, no process and no lock is
-- left. Another process of Fern, as Wi-Fi's worker is, waits for the write too. tests/kobo-wake-write.lua has the wakes.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local P = T.use("process")
local ffi = require("ffi")
local C = ffi.C
local k = T.koreader({ now = P.now })
local util, folder = require("ffi/util"), T.folder()
util.usleep = P.usleep
util.runInSubProcess = P.runInSubProcess
require("logger").warn = function() end
package.loaded["ui/network/manager"] = nil

local takes, does
util.writeToSysfs = function(value, node) -- in the write's process
    eq(value, "1", "it turns Bluetooth on")
    eq(node, "/dev/wmtBluetooth", "at the driver's node")
    P.usleep(takes * 1000000)
    if does == "error" then error("the driver's node is gone") end
    return does == "ok"
end
local function load()
    local trial = dofile(T.plugin() .. "/wakewrite.lua")
    trial.LOCK = folder .. "/write"
    return trial
end
local trial = load()
local function exists() local file = io.open(trial.LOCK, "r"); if file then file:close() end; return file ~= nil end
local function seconds(since) return (P.now() - since) / 1000000 end
local function start(how, time)
    does, takes = how, time
    local told
    local began = P.now()
    local job = trial.start(function(ok) told = ok end)
    check(job and job.pid and job.result == nil, how .. ": the write runs in a process of its own")
    check(seconds(began) < time, how .. ": Fern goes on")
    return job, function() return told end, began
end
local function over(name, job)
    local status = ffi.new("int[1]")
    eq(C.waitpid(job.pid, status, C.WNOHANG), -1, name .. ": its process is collected")
    check(not exists() and not trial.held(), name .. ": and its lock gone")
end

-- Fern waits for it, and a process that Fern forked waits for it as well.
for how, good in pairs({ ok = true, no = false, error = false }) do
    local job, told, began = start(how, 0.4)
    check(trial.held(), how .. ": the lock says that it runs")
    local worker = P.runInSubProcess(function()
        local from = P.now()
        check(trial.finish("Wi-Fi on"), how .. ": the worker waits for the end")
        check(seconds(from) > 0.1, how .. ": for as long as the write runs")
        check(trial.finish("Wi-Fi on") and not trial.held(), how .. ": and then goes on")
    end)
    check(trial.finish("sleep"), how .. ": Fern waits for the end")
    check(seconds(began) >= 0.4, how .. ": for as long as the write runs")
    eq(told(), good, how .. ": the answer")
    eq(job.result, good, how .. ": is kept")
    over(how, job)
    P.isSubProcessDone(worker, true)
end

-- Killed by something else, as when the Kobo runs out of memory.
do
    local job, told = start("ok", 5)
    C.kill(job.pid, 9)
    check(trial.finish("sleep"), "killed: nothing to wait for")
    eq(told(), false, "killed: it failed")
    over("killed", job)
end

-- Stopped at the limit.
do
    trial.LIMIT = 0.3
    local job, told, began = start("ok", 5)
    check(trial.finish("sleep"), "stopped: the wait ends")
    check(seconds(began) >= 0.3 and seconds(began) < 2, "stopped: at the limit")
    eq(told(), false, "stopped: it failed")
    over("stopped", job)
    trial.LIMIT = 15
end

-- A process forked during the write doesn't keep the lock when the write is over.
do
    local job = start("ok", 0.2)
    local other = P.runInSubProcess(function() P.usleep(600000) end)
    check(trial.finish("sleep"), "another process: the write ends")
    check(not P.isSubProcessDone(other), "another process: it still runs")
    over("another process", job)
    P.isSubProcessDone(other, true)
end

-- Fern crashes during the write: it ends by itself, and until then a new Fern starts no other one.
do
    does, takes = "ok", 0.6
    local crashed = P.runInSubProcess(function()
        check(load().start(), "a crash: the write runs")
        C._exit(0) -- without a word to anyone
    end)
    P.isSubProcessDone(crashed, true)
    trial = load()
    check(trial.held(), "a crash: the write goes on")
    local told
    local second = trial.start(function(ok) told = ok end)
    check(second.result == false and told == false and not second.pid, "a crash: no second write beside it")
    local from = P.now()
    while trial.held() and seconds(from) < 3 do P.usleep(10000) end
    check(not trial.held(), "a crash: the lock is free once the write is over")
    local job = start("ok", 0.05)
    check(trial.finish("sleep") and job.result, "a crash: then the next write works")
    over("a crash", job)
end

-- No lock, no process: Fern writes itself.
trial.LOCK = folder .. "/none/write"
eq(trial.start(), nil, "no lock: no process either")
trial.LOCK = folder .. "/write"
trial.fork = function() return false end
eq(trial.start(), nil, "no process")
check(not exists() and trial.finish("sleep"), "and no lock is left")
T.finish()
