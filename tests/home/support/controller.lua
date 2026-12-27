-- Home's Storyteller controller (StorytellerHome.lua) alone, with files, JSON, workers and events in memory.
-- The patch that puts it on Home is not loaded; integration.lua has the whole of it.
--   H.start(transport)          Fern starts: a fresh copy of the module on a fresh network listener,
--                               H.listener. Earlier workers are gone. Returns the module
--   H.model                     the real catalog model, to change one function
--   H.files[path] = text        a file; H.sizes[path] when its size matters; H.writable = false: no writes
--   H.broken = step             storage fails for the cache folder at "open", "write", "close", "rename" or "remove"
--                               ("remove": only the account's saved queue); H.unreadable: a path whose look-up fails
--   H.writes_left = n           a crash: n more changes reach storage, then none does. H.flushed[path]: its content was
--                               flushed before it got its name. H.cache_writes counts files opened in the cache folder
--   H.json(value), H.value(path)   text that stands for a value, and the value in a file
--   H.connected, H.settings     Wi-Fi, and the reader settings. The account is H.sign_in
--   H.home_folder               the Home folder as the setting has it
--   H.links[path] = uuid        the Book link in a book's sidecar; H.sidecars[path]  what Home saved in one
--   H.run(delay)                runs what was scheduled with this delay (0: next tick, 1: a worker's poll),
--                               or everything. What they schedule waits for the next call. H.tasks, in order
--   H.workers                   { task, ended }, last one started last. H.fork(worker) decides what a new one does
--   H.finish(result)            the running worker does its work, or leaves this result, and is polled
--   H.killedByKernel()          it ends without a result
--   H.notices                   the texts of the windows shown; H.notice is the last window
--   H.redraws[box]              how often this area was refreshed; H.redraw is the last request { widget, mode, box, dither }
--   H.logged, H.signs, H.now (seconds), H.system.os
--   H.kills                     running workers that were killed; H.wrong_kills  other signals, or for one that had ended
local ACCOUNT = "5ec2e7000000" -- an invented sign-in, named first because the export's privacy scan takes one written in place for real

return function(T)
    local k = T.koreader()
    local lfs, ffi = require("libs/libkoreader-lfs"), require("ffi")
    local H = { files = {}, sizes = {}, links = {}, sidecars = {}, tasks = {}, workers = {}, notices = {}, logged = {}, signs = {},
        redraws = {}, home_folder = "/Books", kills = 0, wrong_kills = 0, now = 1000, connected = true, writable = true, flushed = {}, cache_writes = 0, free_space = 1e12, wifi_requests = 0,
        settings = k.settings, sign_in = { server_url = "https://fixture.invalid", auth_token = ACCOUNT } }
    local files, sizes = H.files, H.sizes
    H.settings.storyteller_sync = H.sign_in
    H.directory = T.repo .. "/patches/storyteller-home"
    H.dir = "/data/cache/storyteller-home/" .. ACCOUNT .. "/" -- the account's folder

    function lfs.attributes(path, field)
        if path == H.unreadable then return nil, "Input/output error", 5 end
        if not files[path] then return nil, "No such file or directory", 2 end
        local found = { mode = "file", size = sizes[path] or #files[path], access = 7, modification = 1000 }
        if field then return found[field] end
        return found
    end
    -- The files and folders in a folder, from the paths of the files.
    function lfs.dir(folder)
        folder = folder:gsub("/+$", "") .. "/"
        local names, listed, index = {}, {}, 0
        for path in pairs(files) do
            local name = path:sub(1, #folder) == folder and path:sub(#folder + 1):match("^[^/]+")
            if name and not listed[name] then listed[name], names[#names + 1] = true, name end
        end
        table.sort(names)
        return function() index = index + 1; return names[index] end
    end
    -- A value is kept by name, so what a file holds outlives a restart of Fern.
    local values, count = {}, 0
    function H.json(value) count = count + 1; values["json" .. count] = value; return "json" .. count end
    function H.value(path) return values[files[path] or ""] end
    T.module("json", { encode = H.json, decode = function(text) return values[text] end })

    local function cached(path) return path:sub(1, 6) == "/data/" end
    local function lost() -- does this change come after the crash?
        if not H.writes_left then return false end
        H.writes_left = H.writes_left - 1
        return H.writes_left < 0
    end
    local fake_io = { open = function(path, mode)
        if H.open then
            local file, handled = H.open(path, mode)
            if handled then return file end
        end
        if mode == "rb" then
            if not files[path] then return nil end
            return { read = function() return files[path] end, close = function() return true end }
        end
        if not H.writable then return nil end
        local parts, cache = {}, cached(path)
        H.flushed[path] = nil
        if cache then H.cache_writes = H.cache_writes + 1 end
        if cache and H.broken == "open" then return nil end
        return { path = path,
            write = function(_, text)
                if cache and H.broken == "write" then return nil, "No space left on device" end
                parts[#parts + 1] = text
                return true
            end,
            close = function()
                if lost() then return nil end
                files[path] = table.concat(parts)
                if cache and H.broken == "close" then files[path] = ""; return nil, "No space left on device" end
                return true
            end }
    end }
    local temporary = 0
    H.os = setmetatable({
        tmpname = function() temporary = temporary + 1; return "/tmp/job-" .. temporary end,
        remove = function(path)
            if H.removing then H.removing(path) end
            if H.broken == "remove" and path == H.dir .. "queue.json" then return nil, "Read-only file system", 30 end
            if not files[path] then return nil, "No such file or directory", 2 end
            if lost() then return nil, "Input/output error", 5 end
            files[path], sizes[path] = nil, nil
            return true
        end,
        rename = function(from, to)
            if H.broken == "rename" and cached(to) then return nil, "Input/output error", 5 end
            if not files[from] or lost() then return nil end
            for _, what in ipairs({ files, sizes, H.flushed }) do what[to], what[from] = what[from], nil end
            return true
        end,
        time = function() return H.now end,
    }, { __index = os })

    -- Every other call would turn Wi-Fi on or ask for it: they are counted.
    T.module("ui/network/manager", setmetatable({ isConnected = function() return H.connected end,
        isWifiOn = function() return true end }, { __index = function(_, name)
            if name ~= "quietWifi" and name ~= "pending_connection" then
                return function() H.wifi_requests = H.wifi_requests + 1 end
            end
        end }))
    local function add(delay, fn) H.tasks[#H.tasks + 1] = { fn = fn, delay = delay } end
    H.manager = T.module("ui/uimanager", {
        show = function(_, dialog) H.notice = dialog; H.notices[#H.notices + 1] = dialog.text or dialog end,
        close = function() end,
        setDirty = function(_, widget, mode, box, dither)
            if not box then return end
            H.redraws[box] = (H.redraws[box] or 0) + 1
            H.redraw = { widget = widget, mode = mode, box = box, dither = dither }
        end,
        nextTick = function(_, fn) add(0, fn) end,
        scheduleIn = function(_, delay, fn) add(delay, fn) end,
        unschedule = function(_, fn)
            for i = #H.tasks, 1, -1 do if H.tasks[i].fn == fn then table.remove(H.tasks, i) end end
        end,
    })
    function H.run(delay)
        local due = {}
        for i = #H.tasks, 1, -1 do
            if not delay or H.tasks[i].delay == delay then table.insert(due, 1, table.remove(H.tasks, i)) end
        end
        for _, task in ipairs(due) do task.fn() end
    end
    T.use("widgets").plain("ui/widget/buttondialog", "ui/widget/infomessage")
    T.module("apps/filemanager/filemanagerutil", { getHomeFolder = function() return H.home_folder end })
    T.module("docsettings", {
        hasSidecarFile = function(_, path) return H.links[path] ~= nil end,
        open = function(_, path)
            if H.open_sidecar then H.open_sidecar(path) end
            local unsaved = {}
            return { readSetting = function(_, key) return key == "storyteller_book_uuid" and H.links[path] or nil end,
                saveSetting = function(_, key, value) unsaved[key] = value end,
                flush = function() H.sidecars[path] = unsaved end }
        end,
    })
    local function log(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        H.logged[#H.logged + 1] = table.concat(parts, " ")
    end
    T.module("logger", { warn = log, info = log, dbg = function() end })
    T.module("ffi/sha2", { sha256 = function(text) return text:match("%z(.+)$") end }) -- the account's folder is its token:
    -- 12 hexadecimal digits, as a partial's name has them
    T.use("registry") -- Home registers its hold on the automatic sleep timer
    T.module("pluginloader", { getPluginInstance = function() end })
    T.module("kobo_status_sign", { show = function(sign) H.signs[#H.signs + 1] = sign end })
    require("ffi/utf8proc").lowercase = string.lower
    require("util").makePath = function() return true end

    local util = require("ffi/util")
    util.df = function() return 1e12, H.free_space end
    util.fsyncOpenedFile = function(file)
        if file.path then H.flushed[file.path] = true end
        return true
    end
    util.fsyncDirectory = function() return true end
    function util.runInSubProcess(task)
        local worker = { task = task, pid = #H.workers + 1, output = "/tmp/job-" .. temporary }
        H.workers[worker.pid] = worker
        if H.fork then H.fork(worker) end
        return worker.pid
    end
    function util.isSubProcessDone(pid)
        local worker = H.workers[pid]
        worker.reaped = worker.ended or false
        return worker.reaped
    end
    -- The running worker comes to its end: with its own work, or with this result.
    function H.finish(result)
        local worker = H.workers[#H.workers]
        assert(not worker.ended, "a worker is running")
        if result then files[worker.output] = H.json(result) else worker.task() end
        worker.ended = true
        H.run(1)
    end
    function H.killedByKernel() -- it leaves no result
        H.workers[#H.workers].ended = true
        H.run(1)
    end
    H.system = { os = "Other", cast = ffi.cast, cdef = function() end, C = {
        getpid = function() return 1 end, getppid = function() return 1 end,
        prctl = function(...) return H.prctl and H.prctl(...) or 0 end,
        kill = function(pid, signal)
            local wrong = signal ~= 9 or H.workers[pid].ended
            if wrong then H.wrong_kills = H.wrong_kills + 1 else H.kills = H.kills + 1 end
            H.workers[pid].ended = true
        end,
    } }

    H.model = dofile(H.directory .. "/StorytellerHomeModel.lua")
    function H.start(transport)
        for _, worker in ipairs(H.workers) do worker.ended = true end
        for i = #H.tasks, 1, -1 do H.tasks[i] = nil end
        H.listener = T.module("ui/network/networklistener", {})
        transport.redact = transport.redact or tostring
        -- As the real one: a partial with bytes and a checkpoint that can be read.
        transport.canResume = transport.canResume or function(partial)
            return (sizes[partial] or #(files[partial] or "")) > 0 and (files[partial .. ".resume"] or "") ~= ""
        end
        local env = setmetatable({ os = H.os, io = fake_io,
            require = function(name) return name == "ffi" and H.system or require(name) end,
            dofile = function(path)
                return path:match("HomeModel.lua$") and H.model or path:match("HomeTransport.lua$") and transport or {}
            end,
        }, { __index = _G })
        H.home = setfenv(assert(loadfile(H.directory .. "/StorytellerHome.lua")), env)(H.directory)
        return H.home
    end
    return H
end
