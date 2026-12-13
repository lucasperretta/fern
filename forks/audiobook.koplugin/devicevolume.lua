--[[--
The narration volume on the Kobo PulseAudio path: the PulseAudio volume of
the headphone sink, set and read with pactl while the audio plays, so a
change needs no restart. Headset-side changes (absolute volume) come back
through a long-lived `pactl subscribe`.

Every pactl call runs in its own process group, never on the UI thread: a
timer polls waitpid. Short calls run behind the same Python alarm as the
installed btmanager.lua (the firmware has no `timeout` command; the alarm
survives exec, so the 1 s limit belongs to pactl itself). `subscribe` runs
for the whole session, so it cannot take that limit: close() kills it, and
the plugin's startup cleanup kills one left by a crash.

At most one set runs at a time; a newer level waiting behind it replaces an
older one (latest wins), so a burst of presses costs two or three calls. A
set is read back once no newer one waits.

Fallbacks, each logged once: two failed sink sets in a row switch to the
paplay stream's own volume (sink input); two failed stream sets mark the
device volume failed, and the engine goes back to its decoder gain.

    local DeviceVolume = dofile(plugin_dir .. "devicevolume.lua")
    local dv = DeviceVolume.new{ sink = sink_name }
    dv:read(function(pct, info) end)     -- nil on failure; info.muted, info.hw
    dv:set(pct, function(ok, pct) end)   -- pct: the level read back
    dv:watch(function(pct) end)          -- levels changed outside Fern
    dv:setStreamGroup(pid)               -- the audio worker's process group
    dv:close()                           -- stops the watcher and every call

@module devicevolume
--]]

local ffi = require("ffi")
local logger = require("logger")

local DeviceVolume = {
    PACTL = "/usr/bin/pactl",
    SERVER = "unix:/run/pulse/native",
    -- The installed btmanager.lua's wrapper (Fern's monza-pulse-query patch).
    LIMIT = [[/usr/bin/python3 -IS -c 'import os, signal, sys; signal.signal(signal.SIGALRM, signal.SIG_DFL); signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGALRM}); signal.alarm(1); os.execv(sys.argv[1], sys.argv[1:])' ]],
    TMP = "/tmp",
    PROC = "/proc",
    POLL_S = 0.05,
    -- Kill a call the alarm did not end (Python itself stuck).
    DEADLINE_S = 3,
    WATCH_S = 0.5,
    WATCH_DEBOUNCE_S = 0.2,
    EVENTS_MAX = 16384,
    -- Consecutive failures before the next fallback.
    FAILURES = 2,
    -- Stream mode with no stream: retries this far apart before "missing".
    STREAM_WAITS = 3,
    STREAM_WAIT_S = 0.3,
}
DeviceVolume.__index = DeviceVolume

for _, decl in ipairs{
    "int fork(void);",
    "int setpgid(int pid, int pgid);",
    "int execl(const char *path, const char *arg, ...);",
    "void _exit(int status);",
    "int waitpid(int pid, int *status, int options);",
    "int kill(int pid, int sig);",
} do
    pcall(ffi.cdef, decl)
end
local WNOHANG = 1

local function UIManager() return require("ui/uimanager") end

local function quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function spawn(cmd)
    local function child()
        ffi.C.setpgid(0, 0)
        ffi.C.execl("/bin/sh", "sh", "-c", cmd, nil)
        ffi.C._exit(127)
    end
    local pid
    local ok, util = pcall(require, "ffi/util")
    if ok and type(util) == "table" and util.runInSubProcess then
        pid = util.runInSubProcess(child)
    else
        pid = ffi.C.fork()
        if pid == 0 then child() end
        if pid < 0 then pid = nil end
    end
    if not pid then return nil end
    ffi.C.setpgid(pid, pid)
    return { pid = pid, status = ffi.new("int[1]") }
end

-- True once the process is collected; proc.code is its exit code, or nil
-- when a signal ended it.
local function reaped(proc)
    if proc.done then return true end
    local r = ffi.C.waitpid(proc.pid, proc.status, WNOHANG)
    if r == 0 then return false end
    proc.done = true
    local st = r == proc.pid and proc.status[0] or -1
    if st >= 0 and st % 128 == 0 then proc.code = math.floor(st / 256) % 256 end
    return true
end

local function killGroup(proc)
    if proc.done then return end
    ffi.C.kill(-proc.pid, 9)
    ffi.C.kill(proc.pid, 9)
    local function reap()
        if not reaped(proc) then UIManager():scheduleIn(0.1, reap) end
    end
    reap()
end

local function readFile(path, from)
    local f = io.open(path, "rb")
    if not f then return nil end
    if from and from > 0 then f:seek("set", from) end
    local text = f:read("*a")
    f:close()
    return text
end

local function average(line)
    local sum, n = 0, 0
    for pct in line:gmatch("(%d+)%%") do
        sum, n = sum + tonumber(pct), n + 1
    end
    if n > 0 then return math.floor(sum / n + 0.5) end
end

--- Parses `pactl list sinks` for the named sink: its level (the channel
--- average, 0 when muted), index, mute and hardware-volume flag.
function DeviceVolume.parseSinks(text, name)
    local found
    local blocks, current = {}, nil
    for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
        local index = line:match("^Sink #(%d+)")
        if index then
            current = { index = tonumber(index), lines = {} }
            blocks[#blocks + 1] = current
        elseif current then
            current.lines[#current.lines + 1] = line
        end
    end
    for _, b in ipairs(blocks) do
        local info = { index = b.index }
        for _, line in ipairs(b.lines) do
            local key, value = line:match("^%s*([%w ]-):%s*(.*)$")
            if key == "Name" then
                info.name = value
            elseif key == "Mute" then
                info.muted = value == "yes"
            elseif key == "Volume" then
                info.volume = average(value)
            elseif key == "Flags" then
                info.hw = value:find("HW_VOLUME_CTRL", 1, true) ~= nil
            end
        end
        if info.name == name and info.volume then
            found = info
            break
        end
    end
    if not found then return nil end
    found.pct = found.muted and 0 or found.volume
    return found
end

--- Parses `pactl list sink-inputs` for paplay streams. Returns a list of
--- {index, sink, pid, volume, muted}.
function DeviceVolume.parseSinkInputs(text)
    local inputs, current = {}, nil
    for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
        local index = line:match("^Sink Input #(%d+)")
        if index then
            current = { index = tonumber(index) }
            inputs[#inputs + 1] = current
        elseif current then
            local key, value = line:match("^%s*([%w ]-):%s*(.*)$")
            if key == "Sink" then
                current.sink = tonumber(value)
            elseif key == "Mute" then
                current.muted = value == "yes"
            elseif key == "Volume" then
                current.volume = average(value)
            end
            local prop, pvalue = line:match('^%s*([%w%.]+) = "(.*)"$')
            if prop == "application.process.binary" then
                current.binary = pvalue
            elseif prop == "application.process.id" then
                current.pid = tonumber(pvalue)
            end
        end
    end
    local out = {}
    for _, input in ipairs(inputs) do
        if input.binary == "paplay" and input.volume then
            input.pct = input.muted and 0 or input.volume
            out[#out + 1] = input
        end
    end
    return out
end

local next_id = 0

function DeviceVolume.new(o)
    next_id = next_id + 1
    local self = setmetatable({
        sink = assert(o and o.sink, "sink"),
        id = next_id,
        mode = "sink",
        failures = 0,
        procs = {},
        seq = 0,
    }, DeviceVolume)
    return self
end

-- Runs one pactl command line (several joined by ";" share the call) and
-- hands its output to done(ok, text).
function DeviceVolume:_run(args_list, done)
    if self.closed then return done(false) end
    self.seq = self.seq + 1
    local out = string.format("%s/koreader-pactl-%d-%d", self.TMP, self.id, self.seq)
    local parts = {}
    for _, args in ipairs(args_list) do
        parts[#parts + 1] = "LC_ALL=C " .. self.LIMIT .. self.PACTL .. " --server=" .. self.SERVER
            .. " " .. args .. " >>" .. out .. " 2>/dev/null"
    end
    os.remove(out)
    -- The shell's own report of a call the alarm ended goes nowhere too.
    local proc = spawn("exec 2>/dev/null; " .. table.concat(parts, "; "))
    if not proc then return done(false) end
    self.procs[proc] = true
    local polls, limit = 0, math.ceil(self.DEADLINE_S / self.POLL_S)
    local function poll()
        if not reaped(proc) then
            polls = polls + 1
            if polls >= limit and not proc.killed then
                proc.killed = true
                logger.warn("DeviceVolume: pactl did not end; killed")
                ffi.C.kill(-proc.pid, 9)
                ffi.C.kill(proc.pid, 9)
            end
            UIManager():scheduleIn(self.POLL_S, poll)
            return
        end
        self.procs[proc] = nil
        local text = readFile(out)
        os.remove(out)
        if self.closed then return end
        done(proc.code == 0 and not proc.killed, text)
    end
    UIManager():scheduleIn(self.POLL_S, poll)
end

--- Reads the level. done(pct, info): pct nil on failure.
function DeviceVolume:read(done)
    done = done or function() end
    if self.mode == "input" then
        return self:_run({ "list sink-inputs" }, function(ok, text)
            local input = ok and self:_ourInput(text)
            if input then self.level = input.pct end
            done(input and input.pct or nil, input or nil)
        end)
    end
    self:_run({ "list sinks" }, function(ok, text)
        local info = ok and DeviceVolume.parseSinks(text, self.sink)
        if info then
            self.index, self.muted, self.level = info.index, info.muted, info.pct
            if self.hw == nil then
                self.hw = info.hw
                logger.info("DeviceVolume: device volume mode=", info.hw and "headset" or "sink")
            end
        end
        done(info and info.pct or nil, info or nil)
    end)
end

-- The paplay stream on our sink: once the audio worker's process group is
-- known, only the stream in that group (from /proc). After a seek the old
-- stream can still be listed while the new one is not yet; it is never
-- written or read back for the new one (nil: no stream yet).
function DeviceVolume:_ourInput(text)
    local inputs = DeviceVolume.parseSinkInputs(text)
    local candidates = {}
    for _, input in ipairs(inputs) do
        if not self.index or not input.sink or input.sink == self.index then
            candidates[#candidates + 1] = input
        end
    end
    if not self.stream_group then return candidates[1] end
    for _, input in ipairs(candidates) do
        local stat = input.pid and readFile(self.PROC .. "/" .. input.pid .. "/stat")
        local pgrp = stat and tonumber(stat:match("^%d+ %b() %S+ %d+ (%d+)"))
        if pgrp == self.stream_group then return input end
    end
end

function DeviceVolume:setStreamGroup(pgid)
    self.stream_group = pgid
end

local function clamp(pct)
    pct = math.floor((tonumber(pct) or 0) + 0.5)
    return math.max(0, math.min(100, pct))
end

--- Sets the level; done(ok, pct) once it is read back. A set waiting behind
--- a running one is replaced by a newer one (its callback is dropped).
--- done(false, nil, "missing"): the sink is gone; nothing failed.
function DeviceVolume:set(pct, done)
    if self.closed or self.mode == "failed" then
        if done then done(false) end
        return
    end
    self.pending = { pct = clamp(pct), done = done }
    if not self.busy then self:_next() end
end

function DeviceVolume:_fallback()
    if self.mode == "sink" then
        self.mode = "input"
        logger.warn("DeviceVolume: sink volume failed; using the stream volume")
    else
        self.mode = "failed"
        logger.warn("DeviceVolume: stream volume failed; device volume off")
    end
    self.failures = 0
end

function DeviceVolume:_next()
    local job = self.pending
    self.pending = nil
    if not job or self.closed then
        self.busy = false
        return
    end
    if self.mode == "failed" then
        self.busy = false
        if job.done then job.done(false) end
        return
    end
    self.busy = true
    local function failed()
        self.failures = self.failures + 1
        if self.failures >= self.FAILURES then self:_fallback() end
        -- Retry this level (in the new mode) unless a newer one waits.
        local retry = self.pending or job
        self.pending = retry
        if self.mode == "failed" then
            self.pending = nil
            self.busy = false
            if retry.done then retry.done(false) end
            return
        end
        return self:_next()
    end
    local function finish(ok)
        if not ok then
            -- A sink that is gone (headphones off) is no failure of the
            -- device volume: the newest level answers "missing" and the
            -- mode stays.
            return self:_run({ "list sinks" }, function(listed, text)
                local gone = listed and not DeviceVolume.parseSinks(text, self.sink)
                if not gone then return failed() end
                local last = self.pending or job
                self.pending, self.busy = nil, false
                logger.info("DeviceVolume: no sink; level kept for later")
                if last.done then last.done(false, nil, "missing") end
            end)
        end
        self.failures = 0
        if self.pending then return self:_next() end
        self:read(function(level)
            self.busy = false
            -- A newer level waits: this read-back is already out of date.
            if self.pending then return self:_next() end
            if level then self:_skipOwnEvents() end
            if job.done then job.done(level ~= nil, level) end
        end)
    end
    -- No paplay stream (a restart in between, or none yet) is no failure:
    -- try again shortly, then the newest level answers "missing".
    local function noStream()
        local last = self.pending or job
        self.pending = nil
        last.waits = (job.waits or 0) + 1
        if last.waits > self.STREAM_WAITS then
            self.busy = false
            logger.info("DeviceVolume: no stream; level kept for later")
            if last.done then last.done(false, nil, "missing") end
            return
        end
        UIManager():scheduleIn(self.STREAM_WAIT_S, function()
            if self.closed then return end
            if self.pending then self.pending.waits = last.waits end
            self.pending = self.pending or last
            self:_next()
        end)
    end
    if self.mode == "input" then
        return self:_run({ "list sink-inputs" }, function(ok, text)
            local input = ok and self:_ourInput(text)
            if not input then
                if ok then return noStream() end
                return finish(false)
            end
            local cmds = {}
            if input.muted then cmds[#cmds + 1] = "set-sink-input-mute " .. input.index .. " 0" end
            cmds[#cmds + 1] = "set-sink-input-volume " .. input.index .. " " .. job.pct .. "%"
            self:_run(cmds, finish)
        end)
    end
    local cmds = {}
    if self.muted then cmds[#cmds + 1] = "set-sink-mute " .. quote(self.sink) .. " 0" end
    cmds[#cmds + 1] = "set-sink-volume " .. quote(self.sink) .. " " .. job.pct .. "%"
    self:_run(cmds, finish)
end

--- Reports levels changed outside Fern (the headset's own buttons, with
--- absolute volume) to on_change(pct). Sink mode only.
function DeviceVolume:watch(on_change)
    self.on_change = on_change
    if self.watcher or self.closed then return end
    local path = string.format("%s/koreader-pactl-events-%d", self.TMP, self.id)
    os.remove(path)
    local proc = spawn("LC_ALL=C exec " .. self.PACTL .. " --server=" .. self.SERVER
        .. " subscribe >>" .. path .. " 2>/dev/null")
    if not proc then
        logger.warn("DeviceVolume: could not start pactl subscribe")
        return
    end
    local w = { proc = proc, path = path, offset = 0 }
    self.watcher = w
    local function tick()
        if self.watcher ~= w then return end
        -- Paused: no wakeups; the events wait in the file for the next tick.
        if self.idle then
            w.parked = true
            return
        end
        if reaped(proc) then
            logger.warn("DeviceVolume: pactl subscribe ended")
            os.remove(path)
            self.watcher = nil
            return
        end
        local text = readFile(path, w.offset)
        if text and #text > 0 then
            w.offset = w.offset + #text
            local index = self.index and tostring(self.index)
            -- A new sink may be ours again (headphones back) with a new index.
            for kind, idx in text:gmatch("Event '(%a+)' on sink #(%d+)") do
                if (kind == "change" and idx == index) or kind == "new" then
                    self:_scheduleWatchRead()
                    break
                end
            end
            if w.offset > self.EVENTS_MAX then
                local f = io.open(path, "w")
                if f then f:close() end
                w.offset = 0
            end
        end
        UIManager():scheduleIn(self.WATCH_S, tick)
    end
    w.tick = tick
    UIManager():scheduleIn(self.WATCH_S, tick)
end

--- While idle (narration paused) the watcher does not wake the UI; the
--- changes made meanwhile are read when it wakes.
function DeviceVolume:setIdle(idle)
    self.idle = idle and true or nil
    local w = self.watcher
    if not idle and w and w.parked and not self.closed then
        w.parked = nil
        UIManager():scheduleIn(self.WATCH_S, w.tick)
    end
end

-- After a set's read-back: the change events so far are our own set's, and
-- the read-back already has the level, so the watcher does not read again.
function DeviceVolume:_skipOwnEvents()
    if self.watch_read then
        UIManager():unschedule(self.watch_read)
        self.watch_read = nil
    end
    local w = self.watcher
    local f = w and io.open(w.path, "r")
    if not f then return end
    w.offset = f:seek("end") or w.offset
    f:close()
end

function DeviceVolume:_scheduleWatchRead()
    if self.watch_read or self.mode ~= "sink" then return end
    local run
    run = function()
        if self.watch_read ~= run then return end
        self.watch_read = nil
        -- A set of ours reads its own level back.
        if self.busy or self.pending or self.closed then return end
        local before = self.level
        self:read(function(pct)
            if pct and pct ~= before and not (self.busy or self.pending) and self.on_change then
                self.on_change(pct)
            end
        end)
    end
    self.watch_read = run
    UIManager():scheduleIn(self.WATCH_DEBOUNCE_S, run)
end

function DeviceVolume:close()
    if self.closed then return end
    self.closed = true
    self.pending, self.busy = nil, false
    local UI = UIManager()
    if self.watch_read then
        UI:unschedule(self.watch_read)
        self.watch_read = nil
    end
    local w = self.watcher
    self.watcher = nil
    if w then
        UI:unschedule(w.tick)
        killGroup(w.proc)
        os.remove(w.path)
    end
    for proc in pairs(self.procs) do killGroup(proc) end
    self.procs = {}
end

--- Shell command for the startup cleanup: a `pactl subscribe` left by an
--- earlier KOReader process.
DeviceVolume.CLEANUP = "pkill -f 'pactl --server=unix:/run/pulse/native [s]ubscribe' 2>/dev/null; "
    .. "rm -f /tmp/koreader-pactl-* 2>/dev/null"

return DeviceVolume
