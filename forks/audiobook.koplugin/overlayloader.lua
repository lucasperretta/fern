--[[--
Background parse of an EPUB's media overlays.

The first play of a narrated book parses every SMIL file and content
document (one unzip each): 10 s to several minutes on a Kobo. Doing that in
KOReader's own process froze the reader behind a "Loading…" box. Here the
parse runs in a forked child, which returns progress and timing over a
pipe. The parent polls it from UIManager, so pages keep turning while the
book loads. The parser can also save timing to disk for a later session.

@module koplugin.audiobook.overlayloader
--]]

local logger = require("logger")
local buffer = require("string.buffer")
local UIManager = require("ui/uimanager")

local OverlayLoader = {}

local POLL_S = 0.5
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
        if ok and timing then
            local encoded, payload = pcall(buffer.encode, {
                timing = timing,
                chapter_titles = parser._chapter_titles,
                spine_hrefs = parser._spine_hrefs,
                cache_dir = parser._cache_dir,
                epub_fp = epub_fp,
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
                if on_progress then
                    pcall(on_progress, tonumber(cur), tonumber(total))
                end
            elseif line == "ok" then
                -- Everything after the header is binary, including newlines.
                payload = buffer.new()
                payload:put(pending)
                pending = ""
                return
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
            if payload then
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
        UIManager:scheduleIn(payload and TRANSFER_POLL_S or POLL_S, job._tick)
    end

    function job:cancel()
        if self.done then return end
        self.done = true
        UIManager:unschedule(self._tick)
        pcall(ffiutil.terminateSubProcess, pid)
        if fd then
            pcall(function() ffi.C.close(fd) end)
            fd = nil
        end
        -- Reap the child once it has gone, so no zombie is left behind.
        local tries = 0
        local function reap()
            tries = tries + 1
            local ok_d, gone = pcall(ffiutil.isSubProcessDone, pid)
            if (ok_d and gone) or tries > 20 then return end
            UIManager:scheduleIn(1, reap)
        end
        UIManager:scheduleIn(1, reap)
    end

    UIManager:scheduleIn(POLL_S, job._tick)
    return job
end

return OverlayLoader
