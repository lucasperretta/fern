--[[--
The Background Bluetooth wake trial: at a wake, the driver write that turns
Bluetooth on runs in a process of its own, and Fern goes on.

On a Libra Colour that write (1 to /dev/wmtBluetooth) lasts about 0.7 s, and
has lasted 2 s. On Fern's own thread it holds every tap and every page. Only
the write moves here: what follows it starts once it has ended well, in
today's order, from btmanager.lua's powerOn.

Nothing may cross the write. Sleep, a second wake, standby, Exit, a restart, a
power-off, a book or Home that closes, Bluetooth turned off or on, Play, a scan,
a connection, and Wi-Fi's own power switch wait for it first (M.finish). A write
that has not ended after M.LIMIT seconds is killed and counts as failed. One that
even a kill cannot end keeps the driver: until it is gone, Bluetooth is neither
turned on nor off, and Wi-Fi does not start.

Loaded once per run, and only when the trial is on at a sleep:
  M.prepare(bt)          at sleep: the guards, on Bluetooth and on what else must wait
  M.arm(bt, valid)       the next power-on that waits, while valid() is true, writes here
  M.during(bt, fn)       the power-on that fn starts writes here
  M.start([done])        the write itself; done(ok) once it has ended
  M.finish(who)          true when no write runs, at the latest a second after the limit
--]]

local ffi = require("ffi")
local ffiutil = require("ffi/util")
local logger = require("logger")
local time = require("ui/time")
require("ffi/posix_h")
pcall(ffi.cdef, "int flock(int, int);")
local C = ffi.C

local LOCK_SH, LOCK_EX, LOCK_NB, SIGKILL = 1, 2, 4, 9

local M = {
    NODE = "/dev/wmtBluetooth",
    LOCK = "/tmp/fern-bluetooth-write",
    LIMIT = 15, -- seconds; the longest write seen on the Kobo took 2
}

local owner -- Fern's own process
local job -- the write that runs

local function elapsed(since) return math.floor(time.to_ms(time.monotonic() - since)) end

-- The system calls, for the tests to replace.
function M.pid() return C.getpid() end
function M.fork(work) return ffiutil.runInSubProcess(work) end
function M.look(pid) -- "running", "ok" or "failed"
    local status = ffi.new("int[1]")
    local ret = C.waitpid(pid, status, C.WNOHANG)
    if ret == 0 or (ret < 0 and ffi.errno() == C.EINTR) then return "running" end
    return ret == pid and status[0] == 0 and "ok" or "failed"
end
function M.kill(pid) C.kill(pid, SIGKILL) end

-- A process that Fern forked (Wi-Fi's workers) has a copy of all this, can't
-- wait for a sibling, and asks the lock instead.
owner = M.pid()

--- A write runs, asked from any process. The writing process alone holds the
--- lock, so the kernel frees it however that process ends.
function M.held()
    local file = io.open(M.LOCK, "r")
    if not file then return false end
    local free = C.flock(C.fileno(file), LOCK_SH + LOCK_NB) == 0
    file:close()
    return not free
end

local function settle(ended, ok)
    if ended.result ~= nil then return end
    ended.result = ok
    logger.warn("Audiobook: wake — Bluetooth write in the background:", ok and "ok" or "failed",
        "after", elapsed(ended.started), "ms")
    if ended.done then ended.done(ok) end
end

local function look()
    local current = job
    if not current then return end
    local state = M.look(current.pid)
    if state ~= "running" then
        job = nil
        os.remove(M.LOCK)
        if current.killed then logger.warn("Audiobook: wake — the stopped Bluetooth write is gone") end
        settle(current, state == "ok")
    elseif not current.killed and elapsed(current.started) >= M.LIMIT * 1000 then
        current.killed = time.monotonic()
        logger.warn("Audiobook: wake — Bluetooth write stopped at its limit of", M.LIMIT, "s")
        M.kill(current.pid)
        settle(current, false)
    end
end

-- Collects the process, also when nobody waits for its answer any more.
local function poll()
    look()
    if job then require("ui/uimanager"):scheduleIn(job.killed and 1 or 0.05, poll) end
end

--- True when no write runs (any more). Waits for one. False when it could not
--- even be stopped.
function M.finish(who)
    local copy = M.pid() ~= owner
    if not copy and not job then return true end
    local started, limit = time.monotonic(), (M.LIMIT + 45) * 1000
    local waited = false
    while true do
        if copy then
            if not M.held() then break end
            if elapsed(started) >= limit then return false end
        else
            look()
            if not job then break end
            if job.killed and elapsed(job.killed) >= 1000 then return false end
        end
        waited = true
        ffiutil.usleep(20000)
    end
    if waited then
        logger.warn("Audiobook:", who, "waited", elapsed(started), "ms for the Bluetooth write")
    end
    return true
end

--- The write, in a process of its own. Returns its job (result: nil while it
--- runs, then true or false), or nil when none could start: then the caller
--- writes as it does without the trial.
function M.start(done)
    local lock = not job and io.open(M.LOCK, "w")
    if not (job or lock) then return nil end
    local mine = lock and C.flock(C.fileno(lock), LOCK_EX + LOCK_NB) == 0
    for _ = 1, 5 do -- somebody may be asking M.held() right now
        if mine or not lock then break end
        ffiutil.usleep(1000)
        mine = C.flock(C.fileno(lock), LOCK_EX + LOCK_NB) == 0
    end
    if not mine then -- never two: only the write of a Fern that crashed can still be there
        if lock then lock:close() end
        logger.warn("Audiobook: wake — an earlier Bluetooth write still runs")
        if done then done(false) end
        return { result = false }
    end
    local started = time.monotonic()
    local pid = M.fork(function()
        -- KOReader gives such a process a low priority. This one has a reader waiting.
        C.setpriority(C.PRIO_PROCESS, 0, 0)
        local ok, written = pcall(ffiutil.writeToSysfs, "1", M.NODE)
        C._exit(ok and written and 0 or 1)
    end)
    lock:close() -- the lock lives on in the new process, and only there
    if not pid then
        os.remove(M.LOCK)
        return nil
    end
    job = { pid = pid, started = started, done = done }
    logger.warn("Audiobook: wake — Bluetooth write started in the background")
    require("ui/uimanager"):scheduleIn(0.05, poll)
    return job
end

-- For btmanager.lua's powerOn, inside its coroutine: the write's answer, or nil to write there.
-- The moment the write ends, powerOn goes on up to its next wait. So whatever waited for the
-- write also finds the first look at the adapter made, or the failure told, as on Fern's thread.
local function write(bt, wait)
    local pending = bt._readalong_power
    local mine = M.start()
    if not mine then return nil end
    mine.done = function() -- not given to start: one that fails at once has powerOn's answer below
        if not (pending and pending.step and bt._readalong_power == pending) then return end
        require("ui/uimanager"):unschedule(pending.step)
        pending.step()
    end
    while mine.result == nil do wait(0.5) end
    return mine.result
end

function M.arm(bt, valid)
    bt.writeAtWake = function(manager, wait)
        manager.writeAtWake = nil
        if valid() then return write(manager, wait) end
    end
end

function M.during(bt, fn)
    M.arm(bt, function() return true end)
    fn() -- powerOn gets to its write at once
    bt.writeAtWake = nil
end

local function before(object, name, who, must)
    local own = object[name]
    if type(own) ~= "function" then return end
    object[name] = function(...)
        if not M.finish(who) and must then return false end
        return own(...)
    end
end

--- Bluetooth's own switch waits for a write that runs, and nobody asks a radio
--- that is still on its way. A request is withdrawn, and a device forgotten,
--- only after the write: powerOn has then made its first look and asked the
--- adapter to be on, which it does for nobody once the request is gone. A new
--- request waits too: it never joins a write that fails, but writes once more.
--- A tap that looks at the wake's request before it asks calls waitForWakeWrite.
function M.guard(bt)
    if bt._wake_write_guard then return end
    bt._wake_write_guard = true
    local isPowered = bt.isPowered
    function bt.isPowered(...)
        if job and (M.pid() == owner or M.held()) then return false end
        return isPowered(...)
    end
    before(bt, "powerOn", "Bluetooth on", true)
    before(bt, "powerOff", "Bluetooth off", true)
    before(bt, "powerOnReadAlong", "Bluetooth on")
    before(bt, "restoreReadAlongBluetooth", "a reconnect")
    before(bt, "cancelReadAlongBluetooth", "a withdrawn reconnect")
    before(bt, "remove", "Forget device")
    bt.waitForWakeWrite = M.finish
end

local guarded = {}
function M.prepare(bt)
    M.guard(bt)
    -- KOReader's own way to sleep turns Wi-Fi off before the plugin hears of the
    -- sleep, and Exit, a restart and a power-off end here.
    local Device = require("device")
    if not guarded[Device] then
        guarded[Device] = true
        before(Device, "onPowerEvent", "sleep or wake")
        before(Device, "standby", "standby")
        before(Device, "exit", "Exit")
        before(Device, "powerOff", "power-off")
        before(Device, "reboot", "restart")
    end
    -- One radio for both. Wi-Fi's workers read these when they get there, 6 s after
    -- the wake, so a slow Bluetooth write holds the worker and not Fern.
    local network = package.loaded["ui/network/manager"]
    if type(network) == "table" and not guarded[network] then
        guarded[network] = true
        before(network, "turnOnWifi", "Wi-Fi on", true)
        before(network, "turnOffWifi", "Wi-Fi off")
        if network.quietWifi then before(network.quietWifi, "enable_radio", "Wi-Fi on", true) end
    end
end

return M
