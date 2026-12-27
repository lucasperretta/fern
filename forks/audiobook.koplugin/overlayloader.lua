--[[--
Background parse of an EPUB's media overlays.

The first play of a narrated book parses every SMIL file and content
document, which takes seconds on a Kobo. Doing that in KOReader's own process
froze the reader behind a "Loading…" box. Here the parse runs in a forked
child, which reports its progress over a pipe and saves the timing to disk.
The parent polls it from UIManager, so pages keep turning while the book
loads, then reads the saved timing. When the save failed, the child sends the
timing through the pipe. A second kind of child copies the audio parts out of
the EPUB (OverlayLoader.copy).

@module koplugin.audiobook.overlayloader
--]]

local logger = require("logger")
local buffer = require("string.buffer")
local UIManager = require("ui/uimanager")

local OverlayLoader = {}

local POLL_S = 0.5
local LAST_POLL_S = 0.1 -- once the last file is being read
local TRANSFER_POLL_S = 0.005
local READ_BUDGET = 256 * 1024

local function ffiParts()
    local ok_u, ffiutil = pcall(require, "ffi/util")
    if not (ok_u and ffiutil and ffiutil.runInSubProcess
            and ffiutil.isSubProcessDone and ffiutil.getNonBlockingReadSize
            and ffiutil.readAllFromFD and ffiutil.writeToFD) then
        return nil
    end
    local ok_f, ffi = pcall(require, "ffi")
    if not ok_f then return nil end
    pcall(require, "ffi/posix_h")
    return ffiutil, ffi
end

-- End a child with the commands it started, and reap it once it has gone, so
-- no zombie is left behind.
local function endChild(ffiutil, pid)
    pcall(ffiutil.terminateSubProcess, pid)
    local tries = 0
    local function reap()
        tries = tries + 1
        local ok_d, gone = pcall(ffiutil.isSubProcessDone, pid)
        if (ok_d and gone) or tries > 20 then return end
        UIManager:scheduleIn(1, reap)
    end
    UIManager:scheduleIn(1, reap)
end

--- True when this KOReader can run the parse in a child process.
function OverlayLoader.available()
    return ffiParts() ~= nil
end

--- Start parsing in a child process.
-- @param parser    EpubMediaOverlay instance (copied into the child by fork)
-- @param on_progress function(current, total), called on the UI loop
-- @param on_done   function(result, err), called once on the UI loop
-- @return job table with :cancel(), or nil when a child cannot be started
function OverlayLoader.start(parser, epub_path, plugin_dir, on_progress, on_done)
    local ffiutil, ffi = ffiParts()
    if not ffiutil then return nil end

    local pid, fd = ffiutil.runInSubProcess(function(_pid, wfd)
        local function send(line)
            pcall(ffiutil.writeToFD, wfd, line .. "\n")
        end
        local ok, timing, err, epub_fp = pcall(parser.loadFromEpub, parser, epub_path,
            plugin_dir, function(p)
                if p and p.phase == "smil" and p.current and p.total then
                    send(string.format("p %d %d", p.current, p.total))
                end
            end)
        if ok and timing and parser._timing_saved then
            -- The file just saved holds it all: no second copy through the pipe.
            send("saved " .. epub_fp .. " " .. parser._cache_dir)
        elseif ok and timing then
            local encoded, payload = pcall(buffer.encode, {
                timing = timing,
                chapter_titles = parser._chapter_titles,
                spine_hrefs = parser._spine_hrefs,
                spine_paths = parser._spine_paths,
                cache_dir = parser._cache_dir,
                epub_fp = epub_fp,
                part_sizes = parser._part_sizes,
            })
            if encoded then
                send("ok")
                ffiutil.writeToFD(wfd, payload)
            else
                send("err could not encode timing")
            end
        else
            send("err " .. tostring(ok and err or timing):gsub("\n", " "))
        end
    end, true)
    if not pid or not fd then
        logger.warn("OverlayLoader: could not start the background parse")
        return nil
    end

    local job = { pid = pid, done = false }
    local pending = ""
    local payload, result_err = nil, "no result"
    local saved_fp, saved_in
    local poll = POLL_S

    local function handleChunk(chunk)
        if payload then
            payload:put(chunk)
            return
        end
        pending = pending .. chunk
        while true do
            local line, rest = pending:match("^([^\n]*)\n(.*)$")
            if not line then break end
            pending = rest
            local cur, total = line:match("^p (%d+) (%d+)$")
            if cur then
                if cur == total then poll = LAST_POLL_S end
                if on_progress then
                    pcall(on_progress, tonumber(cur), tonumber(total))
                end
            elseif line == "ok" then
                -- Everything after the header is binary, including newlines.
                payload = buffer.new()
                payload:put(pending)
                pending = ""
                return
            elseif line:match("^saved ") then
                saved_fp, saved_in = line:match("^saved (%S+) (.+)$")
            elseif line:match("^err ") then
                result_err = line:sub(5)
            end
        end
    end

    local function readAvailable()
        local remaining = READ_BUDGET
        while remaining > 0 do
            local available = ffiutil.getNonBlockingReadSize(fd)
            if not available or available <= 0 then return end
            local n = math.min(available, remaining)
            local buf = ffi.new("char[?]", n)
            local got = tonumber(ffi.C.read(fd, buf, n))
            if got <= 0 then return end
            handleChunk(ffi.string(buf, got))
            remaining = remaining - got
        end
    end

    -- The saved timing, as the next start of this book reads it.
    local function readSaved()
        local reader = setmetatable({ _cache_dir = saved_in }, { __index = parser })
        local saved = reader:_loadTimingCache(saved_fp)
        return saved and {
            timing = saved.timing,
            chapter_titles = saved.chapter_titles,
            spine_hrefs = saved.spine_hrefs,
            spine_paths = saved.spine_paths,
            cache_dir = saved_in,
            epub_fp = saved_fp,
            part_sizes = reader._part_sizes,
        }
    end

    local function finish(result, err)
        if job.done then return end
        job.done = true
        UIManager:unschedule(job._tick)
        if on_done then pcall(on_done, result, err) end
    end

    job._tick = function()
        if job.done then return end
        pcall(readAvailable)
        if ffiutil.isSubProcessDone(pid) then
            -- The child has exited: the rest of the pipe is ready, read to EOF.
            local ok_r, rest = pcall(ffiutil.readAllFromFD, fd)
            fd = nil
            if ok_r and rest then handleChunk(rest) end
            if saved_fp then
                local ok, result = pcall(readSaved)
                finish(ok and result or nil, "could not read the saved timing")
            elseif payload then
                local ok, result = pcall(payload.decode, payload)
                if ok and type(result) == "table" and type(result.timing) == "table"
                        and #result.timing > 0 and #payload == 0 then
                    finish(result)
                else
                    finish(nil, "could not decode timing")
                end
            else
                finish(nil, result_err)
            end
            return
        end
        UIManager:scheduleIn(payload and TRANSFER_POLL_S or poll, job._tick)
    end

    function job:cancel()
        if self.done then return end
        self.done = true
        UIManager:unschedule(self._tick)
        endChild(ffiutil, pid)
        if fd then
            pcall(function() ffi.C.close(fd) end)
            fd = nil
        end
    end

    UIManager:scheduleIn(POLL_S, job._tick)
    return job
end

local COPY_POLL_S = 0.05
local COPY_END_POLL_S = 2

--- Copy audio parts out of the EPUB in a child process, in this order.
-- @param parser   EpubMediaOverlay instance that knows the parts' sizes
-- @param paths    the parts, at their place in the cache
-- @param behind   true for the copy behind the narration, which yields to it:
--   lowest priority for processor and storage, small writes
-- @param on_done  function(), called once on the UI loop when the child ended
-- @return job table with .paths and :cancel(), or nil without a child process
function OverlayLoader.copy(parser, paths, behind, on_done)
    local ffiutil, ffi = ffiParts()
    if not ffiutil then return nil end
    local fern = ffi.C.getpid()
    local pid = ffiutil.runInSubProcess(function(own_pid)
        -- When memory runs out, this child goes first, never Fern.
        local score = io.open("/proc/self/oom_score_adj", "w")
        if score then
            score:write("1000")
            score:close()
        end
        if behind then
            pcall(function() ffi.C.setpriority(ffi.C.PRIO_PROCESS, 0, 19) end)
            -- The unzip it starts inherits both.
            os.execute("ionice -c 3 -p " .. tonumber(own_pid) .. " >/dev/null 2>&1")
        end
        -- Without Fern (a crash) nothing would end this child.
        local function goOn() return ffi.C.getppid() == fern end
        for _, path in ipairs(paths) do
            -- One failure ends it (no room left, a damaged book).
            if not parser:partReady(path) and not parser:copyPart(path, behind, goOn) then return end
        end
    end)
    if not pid then
        logger.warn("OverlayLoader: could not start copying audio")
        return nil
    end
    -- Set the group on both sides of the fork, so that a cancel in this same
    -- step reaches the child before it has run.
    ffi.C.setpgid(pid, pid)

    local job = { pid = pid, paths = paths, done = false }
    local poll = behind and COPY_END_POLL_S or COPY_POLL_S
    job._tick = function()
        if job.done then return end
        if not ffiutil.isSubProcessDone(pid) then
            UIManager:scheduleIn(poll, job._tick)
            return
        end
        job.done = true
        if on_done then pcall(on_done) end
    end
    function job:cancel()
        if self.done then return end
        self.done = true
        UIManager:unschedule(self._tick)
        endChild(ffiutil, pid)
    end
    UIManager:scheduleIn(poll, job._tick)
    return job
end

return OverlayLoader
