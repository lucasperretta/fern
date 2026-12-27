-- One worker and one staging folder per file. Only the parent can replace
-- the destination, after the worker has exited and reported success.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local UI = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template
local C = {}
local ops = {
    fork = ffiUtil.runInSubProcess, kill = ffiUtil.terminateSubProcess, done = ffiUtil.isSubProcessDone,
    send = function(fd, status) ffiUtil.writeToFD(fd, status, true) end,
    read = ffiUtil.readAllFromFD,
    schedule = function(fn) UI:scheduleIn(0.25, fn) end,
}
-- A worker inherits this directory lock. After a restart even an orphan
-- still writing its file keeps the next transfer from clearing its folder.
local ffi = require("ffi")
ffi.cdef[[
    int open(const char *, int, ...);
    int flock(int, int);
    int close(int);
]]
local function lock(folder)
    local fd = ffi.C.open(folder, 0)
    if fd < 0 then return end
    if ffi.C.flock(fd, 2 + 4) == 0 then return fd end -- LOCK_EX | LOCK_NB
    ffi.C.close(fd)
end

local function clearStage(folder)
    for name in lfs.dir(folder) do
        if name ~= "." and name ~= ".." and name ~= "partial" then return end
    end
    local path = folder .. "/partial"
    if lfs.symlinkattributes(path, "mode") == "file" then os.remove(path) end
    lfs.rmdir(folder)
end

local function recover(parent)
    for name in lfs.dir(parent) do
        if name:match("^%.fern%-[1-9]%d*%-[1-9]%d*$") then
            local folder = parent .. name
            if lfs.symlinkattributes(folder, "mode") == "directory" then
                local fd = lock(folder)
                if fd then
                    pcall(clearStage, folder)
                    ffi.C.close(fd)
                end
            end
        end
    end
end

local sequence = 0
local function stage(path)
    local parent = path:match("^(.*/)[^/]+$")
    if not parent then return end
    pcall(recover, parent)
    for i = 1, 8 do
        sequence = sequence + 1
        local folder = parent .. ".fern-" .. os.time() .. "-" .. sequence
        if lfs.mkdir(folder) then
            local fd = lock(folder)
            if fd then return folder, fd end
            lfs.rmdir(folder)
            return
        end
    end
end

-- Providers discard response headers. Observe them only in the worker,
-- while using the provider's own authentication, timeout and sink.
local function receive(spec, path)
    local http = package.loaded["socket.http"]
    local native = http and http.request
    local length, downgrade
    if native then
        http.request = function(request, ...)
            local value, code, headers, status = native(request, ...)
            if type(headers) == "table" and type(request) == "table" then
                if code == 200 then
                    local size = headers["content-length"] or headers["Content-Length"]
                    length = size and (tonumber(tostring(size):match("^%s*(%d+)%s*$") or "") or -1)
                elseif type(code) == "number" and code >= 300 and code < 400 and (request.url or ""):lower():match("^https:")
                        and (headers.location or headers.Location or ""):lower():match("^http:") then
                    downgrade = true
                end
            end
            return value, code, headers, status
        end
    end
    -- The stock LTN12 sink discards close errors. Check only the output
    -- handle in this worker, including buffered writes with no known size.
    local open, output, failed = io.open, nil, false
    io.open = function(name, mode)
        if name ~= path or (mode ~= "w" and mode ~= "wb") then return open(name, mode) end
        if output and not output.closed then failed = true; return nil, "already open" end
        local file, err = open(name, mode)
        if not file then failed = true; return nil, err end
        output = {}
        function output:write(...)
            local ok, why = file:write(...)
            if not ok then failed = true; return nil, why end
            return self
        end
        function output:flush()
            local ok, why = file:flush()
            if not ok then failed = true end
            return ok, why
        end
        function output:close()
            self:flush()
            local ok, why = file:close()
            if not ok then failed = true end
            self.closed = true
            return ok, why
        end
        return output
    end
    local ok, code = pcall(spec.download, path)
    io.open = open
    if native then http.request = native end
    if output and not output.closed then pcall(output.close, output); failed = true end
    if downgrade then return "redirect" end
    if not ok or code ~= 200 or not output or failed then return "failed" end
    if length and lfs.attributes(path, "size") ~= length then return "failed" end
    -- Only Cloud storage+ accepts a declared empty file. The parent still
    -- checks the staged size against both this reply and the listing.
    if spec.allowEmpty and (length == 0 or spec.size == 0) then return "empty" end
    return "ok"
end

function C.unchanged(path)
    local old = lfs.attributes(path)
    return function()
        local now = lfs.attributes(path)
        if not old then return not now end
        return now and now.ino == old.ino and now.size == old.size and now.modification == old.modification
    end, old
end

function C.start(spec, backend)
    local io = backend or ops
    local folder, lockfd = stage(spec.path)
    if not folder then spec.finish("failed"); return end
    local j = { temp = folder .. "/partial", bytes = 0 }
    local function finish(state, reason)
        j.finished = true
        os.remove(j.temp)
        lfs.rmdir(folder)
        ffi.C.close(lockfd)
        spec.finish(state, reason)
    end
    local started, pid, pipe = pcall(io.fork, function(_, fd)
        io.send(fd, receive(spec, j.temp))
    end, true)
    if not started or not pid then finish("failed"); return end
    function j:cancel()
        if self.finished or self.canceling then return end
        self.canceling = true
        io.kill(pid)
    end
    local function poll()
        if j.finished then return end
        if spec.valid and not spec.valid() then j:cancel() end
        if io.done(pid) then
            local success = io.read(pipe)
            if j.canceling then return finish("canceled") end
            local size = lfs.attributes(j.temp, "size")
            local complete = success == "ok" and size and size > 0 or success == "empty" and size == 0
            if complete and (not spec.size or size == spec.size) then
                if spec.canSave and not spec.canSave() then return finish("failed", "changed") end
                if os.rename(j.temp, spec.path) then return finish("complete") end
            end
            return finish("failed", success == "redirect" and "redirect" or nil)
        end
        if j.canceling then
            -- An immediate tap may have preceded the child's setpgid.
            io.kill(pid)
        else
            local bytes = lfs.attributes(j.temp, "size") or 0
            if bytes ~= j.bytes then
                j.bytes = bytes
                if spec.progress then spec.progress(bytes) end
            end
        end
        io.schedule(poll)
    end
    io.schedule(poll)
    return j
end

-- Match the decimal units and precision of getFriendlySize. The total
-- fixes the scale even when the first chunk is only a few bytes.
function C.amount(bytes, total)
    if not total then return util.getFriendlySize(bytes) end
    local unit = total > 1e9 and 1e9 or total > 1e6 and 1e6 or total > 1000 and 1000 or 1
    local current = unit == 1 and tostring(bytes) or string.format("%.1f", bytes / unit)
    return current .. " / " .. util.getFriendlySize(total)
end

function C.progress(model, cancel)
    local many = model.index ~= nil
    local w = W.frame{
        title = many and _("Downloading files…") or _("Downloading…"), icon = "opening-clock",
        actions = { { label = many and _("Pause") or _("Cancel"), cancel = true, run = cancel, id = "cancel" } },
        buildBody = function(win, x, y, width, m, room)
            x, width = x + 8, width - 16
            local at = y + 30
            local function line(text)
                local b = win:limitText(win:box(text, m.text, width), math.max(80, room - (at-y) - 165))
                win:place(b, x, at)
                at = at + b:getSize().h
            end
            if many then line(T(_("File %1 of %2"), model.index, model.total)) end
            line(model.name)
            at = at + 30
            local n, total = model.bytes or 0, model.size
            local fraction = many and (model.index-1)/model.total or total and total > 0 and math.min(1, n/total)
            win:rect(x, at, width, 40, "tint", 12)
            if fraction and fraction > 0 then
                local fill = math.max(1, math.floor(width * fraction))
                win:rect(x, at, fill, 40, "fill", math.min(12, math.floor(fill/2)))
            end
            if not many then
                local amount = C.amount(n, total)
                win:place(win:box(amount, 34, width, { fg = "muted", align = "right" }), x, at+54)
                if fraction then
                    win:place(win:box(math.floor(fraction*100) .. " %", 34, 215, { fg = "muted" }), x, at+54)
                end
            end
            return math.max(252, at-y+132)
        end,
    }
    return w
end

function C.result(name, state, retry, open)
    local done, canceled = state == "complete", state == "canceled"
    local title = done and _("Download complete") or canceled and _("Download canceled") or _("Could not save file")
    local help = done and (open and _("Would you like to read the downloaded book now?") or "")
        or canceled and _("Nothing was saved on the Kobo.") or _("Check the free space and the connection.")
    local actions = { { cancel = true, label = done and open and _("Read later") or _("Close") } }
    if done and open then actions[2] = W.primary(_("Read now"), open)
    elseif not done then actions[2] = W.primary(canceled and _("Download again") or _("Retry"), retry) end
    return W.frame{ title = title, body = name .. (help ~= "" and "\n" .. help or ""), actions = actions,
        icon = state == "failed" and "book-action-warning" or nil }
end

-- Provider state is inherited at fork. The child never opens a window.
function C.provider(base, item, plus)
    if plus then
        local provider = base.provider
        if type(provider) ~= "table" or type(provider.downloadFile) ~= "function" or provider.base ~= base then return end
        return function(path) return provider.downloadFile(item.url, path) end
    end
    if base.type == "dropbox" then
        return function(path)
            return require("apps/cloudstorage/dropboxapi"):downloadFile(item.url, base.password, path)
        end
    elseif base.type == "webdav" then
        return function(path)
            local api = require("apps/cloudstorage/webdavapi")
            return api:downloadFile(api:getJoinedPath(base.address, item.url), base.username, base.password, path)
        end
    elseif base.type == "ftp" then
        return function(path)
            local api = require("apps/cloudstorage/ftpapi")
            local url = api:generateUrl(base.address, util.urlEncode(base.username), util.urlEncode(base.password))
            local sink = require("ltn12").sink.file(assert(io.open(path, "wb")))
            if api:ftpGet(url .. item.url, "retr", sink) then return 200 end
        end
    end
end

package.loaded.fern_cloud_transfer = C
return C
