-- The Kobo around the start of narration, for start-world.lua: what answers
-- when the plugin runs a shell command, starts a child process, writes to a
-- FIFO or reads one of the kernel's files. The plugin's own code builds every
-- command and reads every answer; only what the Kobo would say is made up
-- here, from what the session says is connected (s.connected), how loud each
-- pair is (s.volumes), whether the radio is on (s.powered) and which files
-- the book holds (s.archive). A command that is not known here fails the test
-- (s.strange), so nothing is answered by accident.
local M = {}

-- Two pairs of headphones, each with an output, a button node and a level of
-- its own. PulseAudio lists them in the order they connected.
M.PAIRS = {
    ["11:22:33:44:55:66"] = {name = "Invented Headset", event = 4, volume = 37},
    ["AA:BB:CC:DD:EE:FF"] = {name = "Other Headphones", event = 5, volume = 62},
}
function M.sinkOf(address) return "bluez_sink." .. address:gsub(":", "_") .. ".a2dp_sink" end
local function pairOf(sink)
    for address, pair in pairs(M.PAIRS) do if M.sinkOf(address) == sink then return address, pair end end
end
function M.nodeOf(address) return "/dev/input/event" .. M.PAIRS[address].event end

-- A zip archive without compression: names and texts, in order.
function M.zip(file, entries)
    local function n(value, bytes)
        local out = {}
        for i = 1, bytes do out[i] = string.char(value % 256); value = math.floor(value / 256) end
        return table.concat(out)
    end
    local bit = require("bit")
    local function crc(text)
        local c = -1
        for i = 1, #text do
            c = bit.bxor(c, text:byte(i))
            for _ = 1, 8 do c = bit.bxor(bit.rshift(c, 1), bit.band(c, 1) == 1 and 0xEDB88320 or 0) end
        end
        return bit.bnot(c) % 4294967296
    end
    local body, list, at = {}, {}, 0
    for _, e in ipairs(entries) do
        local head = n(0, 8) .. n(crc(e[2]), 4) .. n(#e[2], 4) .. n(#e[2], 4) .. n(#e[1], 2) .. n(0, 2)
        body[#body + 1] = "PK\3\4" .. n(20, 2) .. head .. e[1] .. e[2]
        list[#list + 1] = "PK\1\2" .. n(20, 2) .. n(20, 2) .. head .. n(0, 10) .. n(at, 4) .. e[1]
        at = at + #body[#body]
    end
    local index = table.concat(list)
    local f = assert(io.open(file, "wb"))
    f:write(table.concat(body), index, "PK\5\6", n(0, 4), n(#entries, 2), n(#entries, 2), n(#index, 4), n(at, 4), n(0, 2))
    f:close()
end

-- current(): the running session. W: speed-world.lua.
function M.install(W, current)
    local popen, execute, remove = io.popen, os.execute, os.remove
    W.execute = execute -- the test's own commands, which are no step of the app's
    local listed = {} -- answers of the real unzip, by command

    local function strange(command)
        local s = current()
        s.strange[#s.strange + 1] = command
        error("the test knows no answer to: " .. command)
    end
    local function connected(address)
        for _, a in ipairs(current().connected) do if a == address then return true end end
        return false
    end
    -- D-Bus: one boolean property of the radio or of a pair.
    local function property(command)
        local s = current()
        local device = command:match("/org/bluez/hci0/dev_([%x_]+) ")
        local value
        if device and command:find("Properties.Get", 1, true) and command:find("Connected", 1, true) then
            value = connected((device:gsub("_", ":")))
        elseif not device and command:find("/org/bluez/hci0 ", 1, true) and command:find("Powered", 1, true) then
            value = s.powered
        else
            return
        end
        return "method return\n   variant       boolean " .. tostring(value) .. "\n"
    end
    -- What a command whose output is read says.
    local function answer(command)
        local s = current()
        if command:find("pactl", 1, true) and command:find("list short sinks", 1, true) then
            if s.no_answer then error("no answer") end
            local lines = {}
            -- `lost`: they went between the first output check and the engine's.
            -- `still_listed`: PulseAudio still has the output of a pair that has gone.
            for i, address in ipairs(s.steps and s.lost and {} or s.still_listed or s.connected) do
                lines[i] = i .. "\t" .. M.sinkOf(address) .. "\tmodule-bluez5-device.c\ts16le 2ch 44100Hz\tSUSPENDED\n"
            end
            return table.concat(lines)
        end
        if command:find("^dbus%-send ") then
            local said = property(command)
            if said then return said .. "__EXIT:0\n" end
            if command:find("NameHasOwner", 1, true) then return "" end -- the other Bluetooth stack
        end
        if command:find("unzip", 1, true) then
            if s.unreadable then error("unreadable") end
            -- The real unzip, on the session's own archive in place of its path.
            local from, to = command:find(s.path, 1, true)
            if not from then return strange(command) end
            local real = command:sub(1, from - 1) .. s.archive .. command:sub(to + 1)
            if not listed[real] or s.on_disk then
                local h = popen(real)
                listed[real] = h:read("*a")
                h:close()
            end
            return listed[real]
        end
        local tool = command:match("^command %-v (%S+)")
        if tool then return (tool == "ffmpeg" or tool == "ffprobe") and "/invented/bin/" .. tool .. "\n" or "" end
        if command:find("^'/invented/bin/ffprobe' ") then
            local part = s.book.by_path[command:match(" '([^']+)' 2>/dev/null$")]
            return part and string.format("%.6f\n", part.duration) or ""
        end
        if command:find("/sys/class/input/event*", 1, true) then
            local lines = {}
            for i, address in ipairs(s.connected) do
                local pair = M.PAIRS[address]
                lines[i] = "/sys/class/input/event" .. pair.event .. " " .. pair.name .. " (AVRCP)\n"
            end
            return table.concat(lines)
        end
        if command:find("^gst%-inspect%-1.0") or command:find("^which bluetooth") then return "" end
        return strange(command)
    end
    io.popen = function(command) -- luacheck: ignore
        local text = answer(command)
        local file = {close = function() return true end}
        -- Line by line, then nothing, as a real file does: a caller that reads
        -- lines until the end must come to an end.
        local at = 1
        function file:read(what)
            if what == "*l" then
                if at > #text then return nil end
                local line, next_at = text:match("^([^\n]*)\n?()", at)
                at = next_at
                return line
            elseif type(what) == "number" then
                if at > #text then return nil end
                at = at + what
                return text:sub(at - what, at - 1)
            end
            return text
        end
        function file:lines() return text:gmatch("([^\n]+)\n?") end
        return file
    end

    os.execute = function(command) -- luacheck: ignore
        local s = current()
        if command:find("^test %-S /run/pulse/native ") then return 0 end
        if command:find("^test %-x /usr/bin/paplay ") then return s.other_kobo and 256 or 0 end
        s:note(command == s.remove_files and "partial files removed" or "command run: " .. command)
        -- A session whose book is a real file has its extracted audio in W.tmp.
        if not s.on_disk then return 0 end
        local from, to = command:find(s.plugin_cache, 1, true)
        if from then command = command:sub(1, from - 1) .. s.cache .. command:sub(to + 1) end
        assert(command:find(W.tmp, 1, true), "outside the test's folder: " .. command)
        return execute(command)
    end
    -- The engine's own files in /tmp stay out of the way of other tests: they
    -- are in W.tmp.
    os.remove = function(file) -- luacheck: ignore
        local own = file:match("^/tmp/koreader%-pulse%-(%a+)")
        if own then current():engineStep("old " .. own .. " file removed") end
        if own == "failure" then remove(W.tmp .. "/failure") end
        if file:find("^/tmp/koreader%-") then return true end
        return remove(file)
    end
    -- Seconds since 1970, on the virtual clock.
    M.T0 = 1800000000
    local time = os.time
    os.time = function(t) -- luacheck: ignore
        if t then return time(t) end
        return M.T0 + math.floor(W.now())
    end

    -- pactl as the headphones' volume uses it: lists every output with its
    -- level, or sets one.
    local function pactl(command)
        local s = current()
        for args, out in command:gmatch("/usr/bin/pactl %-%-server=%S+ (.-) >>(%S+)") do
            local f = assert(io.open(out, "a"))
            local sink, level = args:match("^set%-sink%-volume '([^']+)' (%d+)%%$")
            if args == "list sinks" then
                if s.steps then s:engineStep("volume read") end
                for i, address in ipairs(s.connected) do
                    f:write(string.format("Sink #%d\n\tName: %s\n\tMute: no\n\tVolume: front-left: 1 / %d%%"
                        .. " / 0 dB,   front-right: 1 / %d%% / 0 dB\n\tFlags: HARDWARE\n",
                        i, M.sinkOf(address), s.volumes[address], s.volumes[address]))
                end
            elseif sink and pairOf(sink) then
                s.volumes[pairOf(sink)] = tonumber(level)
            else
                strange(command)
            end
            f:close()
        end
    end

    -- Child processes. The child's side runs up to its command, which is kept,
    -- and signals reach it. Only paplay's plays on; the others answer at once.
    local C = package.loaded.ffi.C
    C.WNOHANG, C.EINTR = 1, 4
    C._exit, C.getpid = function() end, function() return 1 end
    local child
    C.execl = function(_, _, _, command) child.command = command end
    C.fileno = function(file) return file end
    C.dup2 = function(file) child.stdout = file; return 1 end
    local count = 0
    local function find(pid)
        local s = current()
        return s.processes[pid] or s.helpers[pid]
    end
    C.setpgid = function(pid)
        local process = pid == 0 and child or find(pid)
        if process then process.group = true end
        return process and 0 or -1
    end
    -- `status`: what the command ended with (the test's; 0 when it is not set).
    C.waitpid = function(pid, status)
        local process = find(pid) or {ended = true}
        status[0] = process.status or 0
        return process.ended and pid or 0
    end
    -- A signal to the group (a negative number) reaches ffmpeg and paplay. One
    -- to the shell alone does not: they go on.
    C.kill = function(pid, signal)
        local process = find(math.abs(pid))
        if pid < 0 and process and not process.group then return -1 end
        if pid > 0 and process and current().processes[pid] then return 0 end
        if process and signal == 9 then process.ended = true end
        if process and signal == 19 then process.stopped = true end
        if process and signal == 18 then process.stopped = nil end
        return process and 0 or -1
    end
    local util = package.loaded["ffi/util"]
    util.runInSubProcess = function(run, with_pipe)
        local s = current()
        count = count + 1
        local pid, process = 1000 + count, {pipe = with_pipe and {} or nil}
        child = process
        run(pid, process.pipe)
        local command = process.command
        if with_pipe then
            -- The worker: its work is done by now, and takes s.worker_s here.
            process.done_at = W.now() + (s.worker_s or 0)
        elseif command:find("paplay", 1, true) then
            s.processes[pid] = process
            return pid
        elseif command:find("/usr/bin/pactl", 1, true) then
            if not command:find(" subscribe ", 1, true) then pactl(command); process.ended = true end
        else
            -- BlueZ in the background: a pair's link, or the players it could
            -- tell what plays (none here).
            local said = property(command) or command:find("ObjectManager.GetManagedObjects", 1, true) and "method return\n"
            if not said then return strange(command) end
            process.stdout:write(said, "\nstatus=0\n")
            process.ended = true
        end
        s.helpers[pid] = process
        return pid, process.pipe
    end
    util.isSubProcessDone = function(pid)
        local process = find(pid)
        if process.done_at and W.now() >= process.done_at - 0.001 then process.ended = true end
        return process.ended == true
    end
    util.terminateSubProcess = function(pid) find(pid).ended, find(pid).killed = true, true end
    util.writeToFD = function(pipe, text) pipe[#pipe + 1] = text end
    -- While it works, what the worker has said of its progress can be read; its
    -- result only once it is done.
    util.getNonBlockingReadSize = function(pipe)
        return pipe[1] and pipe[1]:find("^p %d") and #pipe[1] or 0
    end
    C.read = function(pipe, buf, size)
        buf.text = pipe[1]:sub(1, size)
        pipe[1] = pipe[1]:sub(size + 1)
        if pipe[1] == "" then table.remove(pipe, 1) end
        return #buf.text
    end
    package.loaded.ffi.string = function(buf, size) return buf.text:sub(1, size) end
    util.readAllFromFD = function(pipe) return table.concat(pipe) end
    return M
end

-- The kernel's list of input devices: one button node for each pair connected.
function M.writeInputDevices(file, addresses)
    local f = assert(io.open(file, "w"))
    for _, address in ipairs(addresses) do
        local pair = M.PAIRS[address]
        f:write('N: Name="', pair.name, ' (AVRCP)"\nU: Uniq=', address, "\nS: Sysfs=/devices/virtual/input/input",
            pair.event + 1, "\nH: Handlers=kbd event", pair.event, "\n\n")
    end
    f:close()
end

return M
