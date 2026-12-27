-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- rounds: checkout installed
-- Opening a book starts no shell for the startup cleanup when nothing is left
-- over. Any leftover, change or doubt still runs the complete cleanup, compared
-- here in a small simulated Kobo: processes, /tmp and the shell commands.
-- Leaving a book for Home is held to the same: no shell when nothing is left
-- over, and every leftover player ends. Exit and other closes keep them all.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root, dir = T.plugin(), T.folder()
local real_execute, real_open = os.execute, io.open

-- The plugin folder: the real modules and the optional programs a Kobo has.
local plugin_dir = dir .. "/audiobook.koplugin"
assert(real_execute(("mkdir -p '%s' && ln -s '%s'/*.lua '%s'/"):format(plugin_dir, root, plugin_dir)) == 0)
local function touch(path)
    local folder = (plugin_dir .. "/" .. path):match("^(.*)/")
    assert(real_execute("mkdir -p '" .. folder .. "'") == 0)
    local f = assert(real_open(plugin_dir .. "/" .. path, "w"))
    f:write("x")
    f:close()
end
for _, path in ipairs({ "bin/ffmpeg", "espeak-ng/bin/espeak-ng", "sanotts/snt_server", "sanotts/voice/front_q8.bin",
        "sanotts/voice/model_q8.bin", "sanotts/voice-amy/front_meta_q8.bin",
        "sanotts/voice-amy/front_weights_q8.bin", "sanotts/voice-amy/meta_q8.bin",
        "sanotts/voice-amy/weights_q8.bin" }) do
    touch(path)
end

-- ---- The simulated Kobo ------------------------------------------------------
local kobo, settings = true, {}
local cores = 1 -- what the plugin reads at each open: it counts one speech server per core, two at most
local procs, files, commands, listings, hooks, looks, logged
local function process(pid, comm, cmdline, start)
    procs[pid] = { comm = comm, cmdline = cmdline or comm, start = start or 100 + pid }
end
local function reset()
    procs, files, commands, listings, hooks, looks = {}, {}, {}, 0, {}, 0
    process(1, "init", "/sbin/init\0")
    process(2, "kthreadd", "")
    process(300, "dbus-daemon", "/usr/bin/dbus-daemon\0--system\0")
    process(900, "luajit", "./luajit\0./reader.lua\0")
end
local function pids()
    local list = {}
    for pid in pairs(procs) do list[#list + 1] = pid end
    table.sort(list)
    return list
end
local function handle(text)
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {
        read = function(_, mode)
            if mode == "*l" then at = at + 1 return lines[at] end
            if mode == "*n" then return tonumber(text) end
            return text
        end,
        lines = function() return function() at = at + 1 return lines[at] end end,
        close = function() return true end,
        seek = function() return #text end,
        write = function() return true end,
    }
end
local lfs = { dir = function(path)
    listings = listings + 1
    if hooks.dir then hooks.dir(path, listings) end
    local names = { ".", ".." }
    if path == "/proc" then
        for _, pid in ipairs(pids()) do names[#names + 1] = tostring(pid) end
        names[#names + 1] = "meminfo"
    else
        T.check(path == "/tmp" or path == "/tmp/audiobook_ctrl", path)
        local seen = {}
        for file in pairs(files) do
            local name = file:sub(1, #path + 1) == path .. "/" and file:sub(#path + 2):match("^[^/]+")
            if name and not seen[name] then seen[name] = true names[#names + 1] = name end
        end
    end
    local i = 0
    return function() i = i + 1 return names[i] end
end, attributes = function() end }
io.open = function(path, mode)
    local pid, name = path:match("^/proc/(%d+)/(%w+)$")
    if pid then
        if pid == "1" and name == "comm" then looks = looks + 1 end
        if hooks.open then hooks.open(tonumber(pid), name) end
        local p = procs[tonumber(pid)]
        if not p or p.unreadable == name then return nil, "no", p and 13 or 2 end
        if p.failing == name then
            return { read = function() return nil, "I/O error", 5 end, close = function() end }
        end
        if name == "comm" then return handle(p.comm .. "\n") end
        if name == "cmdline" then return handle(p.cmdline) end
        T.check(name == "stat")
        return handle(("%s (%s) S 1 1 1 0 -1 4 0 0 0 0 0 0 0 0 20 0 1 0 %d 0 0"):format(pid, p.comm, p.start))
    end
    if path == "/sys/devices/system/cpu/possible" then return handle(cores == 1 and "0" or "0-1") end
    if path:match("^/tmp/audiobook") or path:match("^/tmp/piper_server") or path:match("^/tmp/abk_lipc") then
        if files[path] then return handle(files[path]) end
        return nil, "no", 2
    end
    return real_open(path, mode)
end
os.remove = function(path) files[path] = nil return true end
local function matching(test)
    local count = 0
    for _, p in pairs(procs) do if test(p) then count = count + 1 end end
    return count
end
io.popen = function(command)
    commands[#commands + 1] = command
    local name = command:match("^pgrep %-c (%S+) ")
    if name then
        return handle(matching(function(p) return p.comm:find(name, 1, true) end) .. "\n")
    end
    if command:match("^ls /tmp/abk_lipc_") then
        local out = {}
        for file in pairs(files) do if file:match("^/tmp/abk_lipc_.*%.pid$") then out[#out + 1] = file end end
        return handle(table.concat(out, "\n"))
    end
    return handle("")
end
os.execute = function(command)
    commands[#commands + 1] = command
    for name in (command:match("^killall %-9 (.-) 2>") or ""):gmatch("%S+") do
        for pid, p in pairs(procs) do if p.comm == name then procs[pid] = nil end end
    end
    local pid = command:match("^kill %-9 (%d+)")
    if pid then procs[tonumber(pid)] = nil end
    local pattern = command:match("^pkill %-9 %-f '(.-)'")
    if pattern then
        pattern = pattern:gsub("\\%.", "%%."):gsub("_%.%*", "_.*")
        for id, p in pairs(procs) do
            if p.cmdline:gsub("%z", " "):find(pattern) then procs[id] = nil end
        end
    end
    if command:match("^rm %-f ") then
        for word in command:gsub(" 2>/dev/null", ""):gsub('"', ""):sub(7):gmatch("%S+") do
            local glob = "^" .. word:gsub("[%.%-]", "%%%0"):gsub("%*", ".*") .. "$"
            for file in pairs(files) do if file:find(glob) then files[file] = nil end end
        end
    end
    return 0
end
local function ran(text)
    local count = 0
    for _, command in ipairs(commands) do if command:find(text, 1, true) then count = count + 1 end end
    return count
end

-- ---- Module stubs --------------------------------------------------------------
local anything
anything = setmetatable({}, { __index = function() return anything end, __call = function() return anything end })
local real_require = require
local modules = {
    device = setmetatable({
        isAndroid = function() return false end, isKindle = function() return false end,
        isPocketBook = function() return false end, isKobo = function() return kobo end, model = "Kobo_monza",
    }, { __index = function() return anything end }),
    logger = setmetatable({ info = function(_, reason) logged = reason end },
        { __index = function() return function() end end }),
    ["ui/uimanager"] = { scheduleIn = function() end, nextTick = function() end, unschedule = function() end,
        _audiobook_pactl_cleaned = true },
    ["libs/libkoreader-lfs"] = lfs,
    ["ui/widget/container/widgetcontainer"] = { extend = function(self, t)
        return setmetatable(t or {}, { __index = self })
    end },
    audiobook_gettext = function(s) return s end,
}
require = function(name) -- luacheck: ignore
    if modules[name] then return modules[name] end
    if name == "ffi" or name == "bit" then return real_require(name) end
    return anything
end
package.loaded.audiobook_pausedsleep, package.loaded.audiobook_lockscreen = {}, {}

local app = dofile(plugin_dir .. "/main.lua")
app.getSetting = function(_, key, default)
    if settings[key] ~= nil then return settings[key] end
    return default
end
app.setSetting = function(_, key, value) settings[key] = value end
settings._last_plugin_version = dofile(plugin_dir .. "/_meta.lua").version
local function open(document)
    commands = {}
    local plugin = setmetatable({ path = plugin_dir,
        ui = { document = document, menu = { registerToMainMenu = function() end } } }, { __index = app })
    app.init(plugin)
    T.check(plugin._init_ok, plugin._init_error)
    T.check(plugin.media_engine and plugin.media_sync, plugin._media_modules_error)
    return plugin
end
local function cleanup()
    commands, looks, logged = {}, 0, nil
    return app._killOrphanProcessesFromPreviousSession(setmetatable({}, { __index = app }))
end
local book = { file = "book.epub" }

-- ---- Nothing left over -----------------------------------------------------------
reset()
local first = open(nil)
T.check(#commands == 0, "Home started a shell: " .. tostring(commands[1]))
-- A start takes out what was saved for a switch that is gone.
settings.aligned_focus_day_du_trial = true
open(nil)
T.check(settings.aligned_focus_day_du_trial == nil, "the setting of a removed switch stays")
first = open(book)
T.check(#commands == 0, "opening a book started " .. #commands .. " shells: " .. tostring(commands[1]))
T.check(first.tts_engine.sanotts_voice_name == "amy")
-- Each book gets its own player, never the state of the one before.
first.media_engine.is_playing, first.media_sync.state = true, "playing"
first.tts_engine._piper._servers_running = true
local second = open(book)
T.check(#commands == 0)
for _, name in ipairs({ "media_engine", "media_sync", "tts_engine", "sync_controller", "highlight_manager",
        "text_parser", "bt_manager", "session_recorder" }) do
    T.check(second[name] and second[name] ~= first[name], name .. " is shared between books")
end
T.check(not second.media_engine.is_playing and second.media_sync.state == "stopped")
T.check(not second.tts_engine._piper._servers_running)

-- The complete cleanup, command by command.
local COMPLETE = {
    "pgrep -c audioout", "pgrep -c gst-launch", "pgrep -c piper", "pgrep -c espeak",
    "pkill -9 -f 'audiobook_pipeline\\.sh'", "pkill -9 -f 'piper_server_.*\\.sh'",
    "ls /tmp/abk_lipc_*.pid", "rm -f /tmp/audiobook_fifo ", "rm -f /tmp/piper_server_*.pid ",
}
local function complete(why)
    T.check(cleanup() ~= true, why .. ": nothing seemed left over")
    local at = 0
    for _, wanted in ipairs(COMPLETE) do
        repeat
            at = at + 1
            T.check(commands[at], why .. ": the cleanup skipped " .. wanted)
        until commands[at]:find(wanted, 1, true) == 1
    end
end

-- ---- The firmware's speech service ----------------------------------------------
-- Its name contains espeak, so the cleanup counted it at every open, waited
-- 300 ms and never killed it. One complete cleanup settles that for this process.
reset()
local module = "/usr/lib/speech-dispatcher-modules/sd_espeak-ng\0espeak-ng.conf\0"
process(410, "sd_espeak-ng", module, 5000)
open(nil)
T.check(ran("killall -9 espeak-ng") == 1 and ran("usleep 300000") == 1 and procs[410])
open(book)
T.check(#commands == 0, "the firmware's process cost a cleanup again")
-- A new process with the same number or name is a new question.
process(410, "sd_espeak-ng", module, 5001)
complete("reused process ID")
T.check(cleanup() == true and #commands == 0)
process(411, "sd_espeak-ng", module, 5001)
complete("second process")
T.check(cleanup() == true)
process(410, "sd_espeak-ng", module .. "x\0", 5001)
complete("other command line")
T.check(cleanup() == true)
-- A leftover beside it is still seen.
process(500, "espeak-ng", "espeak-ng\0text\0")
complete("leftover beside the speech service")
T.check(not procs[500] and procs[410] and cleanup() == true)

-- Started after the commands of a cleanup: that one never tried to end it.
local cleaned = os.execute
local function startDuring(command, action)
    os.execute = function(asked) -- luacheck: ignore
        local result = cleaned(asked)
        if asked:find(command, 1, true) then action() end
        return result
    end
end
for i, late in ipairs({ { 420, "sd_espeak-ng", module, 9000 }, { 410, "sd_espeak-ng", module, 9001 },
        { 410, "sd_espeak-ng", module .. "x\0", 6003 } }) do
    reset()
    process(410, "sd_espeak-ng", module, 6000 + i)
    startDuring("rm -f /tmp/piper_server_*.pid", function() process(unpack(late)) end)
    complete("before the late process")
    os.execute = cleaned -- luacheck: ignore
    complete("late process")
    T.check(cleanup() == true, "a process that a cleanup left alive costs one again")
end
-- Another process that comes and goes does not make the known one cost again.
reset()
process(410, "sd_espeak-ng", module, 7000)
hooks.open = function(pid) if pid == 900 then process(901, "sh", "sh\0") hooks.open = nil end end
complete("first look with a new process")
T.check(cleanup() == true)
files["/tmp/audiobook_fifo"] = ""
complete("file beside the known process")
T.check(cleanup() == true and #commands == 0)

-- ---- Leftover processes ------------------------------------------------------------
for _, name in ipairs({ "audioout", "gst-launch-1.0", "gst-launch-0.10", "piper", "espeak-ng" }) do
    reset()
    process(500, name, "/x/" .. name .. "\0")
    complete(name)
    T.check(not procs[500] and ran("usleep 300000") == 1, name .. " survived")
    T.check(cleanup() == true)
    -- One that a kill does not end is never taken for the firmware's.
    process(500, name, "/x/" .. name .. "\0")
    local execute = os.execute
    os.execute = function(command) commands[#commands + 1] = command return 1 end -- luacheck: ignore
    complete(name)
    complete(name .. " again")
    os.execute = execute -- luacheck: ignore
end
for _, line in ipairs({ "/bin/sh\0/tmp/audiobook_pipeline.sh\0", "/bin/sh\0/tmp/piper_server_1.sh\0" }) do
    reset()
    process(500, "sh", line)
    complete(line)
    T.check(not procs[500] and cleanup() == true)
end
-- Ours, but no command above names it: the cleanup runs every time.
for _, line in ipairs({ "ld-linux-armhf.so.3\0/x/audiobook.koplugin/espeak-ng/bin/espeak-ng\0",
        "/x/snt_server\0--model\0", "/x/snt_jp_server\0" }) do
    reset()
    process(500, "ld-linux-armhf.", line)
    complete(line)
    complete(line)
end

-- ---- Leftover files --------------------------------------------------------------------
for _, file in ipairs({ "audiobook_fifo", "audiobook_pipeline.sh", "audiobook_ctrl/gst_pid", "audiobook_ctrl/stop",
        "audiobook_ctrl/play", "audiobook_ctrl/done", "piper_server_1.pid", "piper_server_2.piper_pid",
        "piper_server_7.sh", "piper_server_1.log", "abk_lipc_x.pid" }) do
    reset()
    files["/tmp/" .. file] = "777\n"
    complete(file)
    T.check(not files["/tmp/" .. file], file .. " is still there")
    T.check(cleanup() == true)
end
reset()
files["/tmp/audiobook_ctrl/other"], files["/tmp/koreader.log"] = "", ""
T.check(cleanup() == true and #commands == 0)

-- ---- Doubt -------------------------------------------------------------------------------
local function doubt(why, prepare)
    reset()
    prepare()
    complete(why)
end
-- Runs an action when the look reads the given process for the nth time.
local function onRead(pid, nth, action)
    local reads = 0
    hooks.open = function(asked, name)
        if asked ~= pid or name ~= "comm" then return end
        reads = reads + 1
        if reads == nth then action() end
    end
end
for _, name in ipairs({ "comm", "cmdline" }) do
    doubt("unreadable " .. name, function() procs[300].unreadable = name end)
    doubt("failing " .. name, function() procs[300].failing = name end)
end
doubt("empty name", function() procs[300].comm = "" end)
doubt("no init", function() procs[1] = nil end)
-- A list that only moved is looked at again, without a shell.
local function settles(why, most, prepare)
    reset()
    prepare()
    T.check(cleanup() == true and #commands == 0, why .. ": " .. tostring(logged))
    T.check(looks > 1 and looks <= most, why .. ": " .. looks .. " looks")
end
settles("quiet", 2, function() end)
for _, name in ipairs({ "comm", "cmdline" }) do
    settles("vanished before " .. name, 3, function()
        hooks.open = function(pid, what) if pid == 300 and what == name then procs[300] = nil end end
    end)
end
for nth = 1, 2 do
    settles("harmless process appeared " .. nth, 4, function()
        onRead(900, nth, function() process(901, "sh", "sh\0") end)
    end)
    settles("harmless process ended " .. nth, 4, function() onRead(900, nth, function() procs[300] = nil end) end)
    settles("harmless process changed its program " .. nth, 4, function()
        process(500, "sh", "sh\0")
        onRead(900, nth, function() process(500, "ls", "ls\0") end)
    end)
    T.check(nth == 2 or looks == 3, "a changed program under the same ID needs a matching look")
    -- A leftover that starts meanwhile is seen by the next look, which is the last.
    for _, leftover in ipairs({ { "audioout", "/x/audioout\0" }, { "sh", "/bin/sh\0/tmp/piper_server_1.sh\0" },
            { "snt_server", "/x/snt_server\0" } }) do
        doubt(leftover[2] .. " appeared " .. nth, function()
            onRead(900, nth, function() process(901, leftover[1], leftover[2]) end)
        end)
        T.check(logged == "process " .. leftover[1], logged)
        T.check(looks == nth + 2, looks .. " looks") -- one more after the cleanup
    end
end
-- One that never holds still: a fixed number of looks, then the complete cleanup.
local newest
doubt("the list keeps moving", function()
    newest = 1000
    hooks.dir = function(path)
        if path ~= "/proc" then return end
        procs[newest] = nil
        newest = newest + 1
        process(newest, "sh", "sh\0")
    end
end)
T.check(logged == "changed processes" and looks == 6 + 1, tostring(logged) .. ", " .. looks .. " looks")
doubt("a process that can never be read", function() procs[300].unreadable = "comm" end)
T.check(logged == "unclear processes" and looks == 6 + 1, tostring(logged) .. ", " .. looks .. " looks")
-- The same process ID starts another program after it was read.
for nth = 1, 2 do
    doubt("process changed its program " .. nth, function()
        process(500, "sh", "sh\0")
        onRead(nth == 1 and 900 or 300, nth, function() process(500, "audioout", "/x/audioout\0") end)
    end)
    T.check(not procs[500], "the changed process survived")
end
doubt("process changed only its command line", function()
    process(500, "sh", "sh\0")
    onRead(900, 1, function() process(500, "sh", "sh\0/tmp/audiobook_pipeline.sh\0") end)
end)
T.check(not procs[500])
-- A file appears while the processes are read.
for nth = 1, 2 do
    for _, file in ipairs({ "/tmp/audiobook_ctrl/play", "/tmp/audiobook_fifo" }) do
        doubt(file .. " appeared " .. nth, function() onRead(900, nth, function() files[file] = "" end) end)
        T.check(not files[file], file .. " is still there")
    end
end
for _, path in ipairs({ "/proc", "/tmp", "/tmp/audiobook_ctrl" }) do
    doubt("no listing of " .. path, function()
        files["/tmp/audiobook_ctrl/other"] = ""
        hooks.dir = function(asked) if asked == path then error("denied") end end
    end)
end
doubt("speech service without a start time", function()
    process(410, "sd_espeak-ng", module)
    procs[410].unreadable = "stat"
    cleanup()
end)
-- Other devices keep the cleanup as it was.
reset()
kobo = false
complete("not a Kobo")
T.check(listings == 0)
kobo = true

-- ---- Leaving a book ------------------------------------------------------------------------
local ticks = {}
modules["ui/uimanager"].nextTick = function(_, action) ticks[#ticks + 1] = action end
local function tick()
    local due = ticks
    ticks = {}
    for _, action in ipairs(due) do action() end
end
local audio_ends -- how often the player itself was told to stop
local speech_player -- the player of text-to-speech, when it is not the one found at start
-- An open book, about to close: to Home, or in any other way.
local function reading(state, to_home)
    local plugin = open(book)
    plugin.ui.fern_going_home = to_home or nil
    plugin.media_sync.state, plugin.media_engine.is_playing = state, state == "playing"
    if speech_player then plugin.tts_engine.audio_player_type = speech_player end
    audio_ends = 0
    plugin.media_engine.stop = function() audio_ends = audio_ends + 1 end
    commands, looks, ticks = {}, 0, {}
    return plugin
end
local ENDS = { "killall -9 gst-launch-1.0 ", "killall -9 piper snt_server snt_jp_server ",
    "pkill -9 -f 'piper_server_.*\\.sh' ", 'rm -f "/tmp/piper_server_1" ' }
local function ranComplete(why, times)
    for _, command in ipairs(ENDS) do
        T.check(ran(command) >= times, why .. ": " .. command .. "ran " .. ran(command) .. " times")
    end
end
local LEFT = { { "gst-launch-1.0", "/x/gst-launch-1.0\0" }, { "piper", "/x/piper\0" }, { "snt_server", "/x/snt_server\0" },
    { "snt_jp_server", "/x/snt_jp_server\0" }, { "sh", "/bin/sh\0/tmp/piper_server_1.sh\0" } }
for _, case in ipairs({ { "stopped" }, { "playing" }, { "paused" },
        { "stopped", "gst-bt" }, { "playing", "gst-bt" }, { "paused", "gst-bt" } }) do
    local state = case[1]
    speech_player = case[2]
    local what = state .. (speech_player and ", " .. speech_player or "")
    reset()
    local plugin = reading(state, true)
    plugin:onCloseDocument()
    T.check(#commands == 0, what .. ": the close started " .. #commands .. " shells: " .. tostring(commands[1]))
    T.check(looks == 2, what .. ": " .. looks .. " looks")
    T.check(not plugin.tts_engine.none_left, what .. ": later stops would start no shell either")
    T.check(audio_ends == 1 and plugin.media_sync.state == "stopped", what .. ": the player's own end")
    plugin:onCloseWidget()
    T.check(#commands == 0 and looks == 2, what .. ": the second stop looked or started a shell again")

    -- A leftover: the first stop ends it, the second starts nothing.
    for _, left in ipairs(LEFT) do
        reset()
        plugin = reading(state, true)
        process(500, left[1], left[2])
        files["/tmp/piper_server_1"] = ""
        plugin:onCloseDocument()
        T.check(not procs[500] and not files["/tmp/piper_server_1"], what .. ": " .. left[2] .. " survived")
        ranComplete(what, 1)
        local first = #commands
        plugin:onCloseWidget()
        T.check(#commands == first, what .. ": the second stop started shells")
    end

    -- Something ran between the two stops: the second looks again.
    reset()
    plugin = reading(state, true)
    plugin:onCloseDocument()
    tick()
    process(500, "gst-launch-1.0", "/x/gst-launch-1.0\0")
    plugin:onCloseWidget()
    T.check(not procs[500], what .. ": a player started between the stops survived")

    -- Exit, another book, USB storage: every command, both times. One more for the files of a second server.
    for count = 1, 2 do
        cores = count
        reset()
        plugin = reading(state)
        plugin:onCloseDocument()
        ranComplete(what .. ", no way to Home", 1)
        local once = #commands
        T.check(ran('rm -f "/tmp/piper_server_2" ') == count - 1, what .. ": the second server's files with " .. count .. " cores")
        plugin:onCloseWidget()
        ranComplete(what .. ", no way to Home", 2)
        T.check(once == (speech_player and 10 or 9) + count and #commands == 2 * once and looks == 0,
            what .. ", " .. count .. " cores: " .. once .. " shells, then " .. #commands - once)
    end
    cores = 1
end
speech_player = nil
-- A failed look, a first stop that failed, and a stop while the book stays open.
reset()
local plugin = reading("stopped", true)
hooks.dir = function(path) if path == "/proc" then error("denied") end end
plugin:onCloseDocument()
ranComplete("no listing of the processes", 1)
reset()
plugin = reading("stopped", true)
local shutdown = plugin.tts_engine._piper.shutdown
plugin.tts_engine._piper.shutdown = function() error("boom") end
plugin:onCloseDocument()
plugin.tts_engine._piper.shutdown = shutdown
process(500, "piper", "/x/piper\0")
plugin:onCloseWidget()
T.check(not procs[500], "a leftover survived after a first stop that failed")
reset()
plugin = reading("stopped", true)
plugin:stopReadAlong()
ranComplete("the book stays open", 1)
reset()
kobo = false
plugin = reading("stopped", true)
plugin:onCloseDocument()
plugin:onCloseWidget()
ranComplete("not a Kobo", 1)
kobo = true
-- What the shells left behind in memory is reset without them too.
reset()
plugin = reading("stopped", true)
local piper = plugin.tts_engine._piper
piper._servers_starting, piper._slots_busy, piper._servers = true, 2, { { pid = 77 } }
plugin:onCloseDocument()
T.check(#commands == 0 and not piper._servers_starting and piper._slots_busy == 0 and not next(piper._servers))

-- ---- The voice of text-to-speech -------------------------------------------------------------
local function voice(plugin)
    local engine = plugin.tts_engine
    return table.concat({ tostring(engine.sanotts_voice_name), tostring(engine.sanotts_voice_dir),
        tostring((engine.sanotts_voice_cfg or {}).engine), engine.backend }, " ")
end
for _, saved in ipairs({ "amy", "kristin", "fr", "missing" }) do
    settings.sanotts_voice = saved
    reset()
    local clean = voice(open(book))
    T.check(#commands == 0, commands[1])
    -- With a server left over, its stop still runs before the saved voice is used.
    process(500, "snt_server", "/x/snt_server\0")
    files["/tmp/piper_server_1"] = ""
    T.check(voice(open(book)) == clean, saved)
    if saved == "amy" then
        T.check(ran("killall -9 piper snt_server snt_jp_server") == 1)
        T.check(not procs[500] and not files["/tmp/piper_server_1"])
    end
end
settings.sanotts_voice = nil
assert(real_execute("rm -r '" .. plugin_dir .. "/sanotts'") == 0)
reset()
local without = open(book)
T.check(#commands == 0 and without.tts_engine.sanotts_voice_name == nil)

-- ---- The three single shells -------------------------------------------------------------------
-- Old covers: only an existing folder is searched.
touch("cache/covers/old.jpg")
open(book)
T.check(#commands == 1 and commands[1]:match("^find '.*/cache/covers' %-type f %-mtime %+30 %-delete"))
-- The session recorder asks for md5sum while recording, once.
local recorder = without.session_recorder
recorder._recording, recorder._shot_supported, recorder._session_dir = true, true, dir
recorder._hashFile = function() return nil end
recorder._hashAvailable = function() commands[#commands + 1] = "md5sum" return true end
commands = {}
recorder:_captureFrame()
recorder:_captureFrame()
T.check(ran("md5sum") == 1, "md5sum asked " .. ran("md5sum") .. " times")
-- A hash that worked proves that hashing works: no question after a later failure,
-- and the frame that could not be hashed is dropped, not saved again.
recorder._hash_available, recorder._last_frame_hash = nil, "abc"
recorder._last_frame_time, recorder._last_frame_file = os.time(), "frame.png"
recorder._screenshotInterval = function() return 3600 end
recorder._hashAvailable = function() commands[#commands + 1] = "md5sum" return false end
commands = {}
local frames = recorder._screenshot_count
for _, hash in ipairs({ "abc", false, "abc", false }) do
    recorder._hashFile = function() return hash or nil end
    recorder:_captureFrame()
end
T.check(ran("md5sum") == 0, "asked for md5sum after a hash had worked")
T.check(recorder._screenshot_count == frames, "the same frame was saved again")
-- The debug log makes its folder only when it is missing.
local log = dofile(plugin_dir .. "/debuglog.lua")
commands = {}
log.init(plugin_dir)
T.check(#commands == 0)
log.init(dir .. "/new")
T.check(#commands == 1 and commands[1]:match("^mkdir %-p "))
T.finish()
