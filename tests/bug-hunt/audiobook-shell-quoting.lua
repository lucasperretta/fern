-- Bug hunt reproduction (audiobook batch): file paths reach sh inside double
-- quotes with only `"` escaped, so `$` and backticks in a book's file name
-- are expanded by the shell.
--   mediaengine.lua:1888 + :2018-2022  Kobo PulseAudio decode command
--   mediaengine.lua:943-951            ffprobe duration probe
--   main.lua:1831                      _documentIsStrippedReadalong (unzip -l)
-- Run: luajit tests/bug-hunt/audiobook-shell-quoting.lua <audiobook fork> <empty tmp dir>
-- Fails on today's code (exit 1) and prints what the shell did with each path.
local root = assert(arg[1], "pass the audiobook fork dir")
local dir = assert(arg[2], "pass an empty temporary directory")
local noop = function() end

package.loaded['ui/uimanager'] = { getTime = function() return 1 end, unschedule = noop,
    scheduleIn = noop, nextTick = noop, show = noop }
package.loaded['ui/time'] = { to_ms = function(v) return v * 1000 end }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
package.loaded['device'] = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end }
for _, k in ipairs({ 'ui/event', 'ui/geometry', 'ui/widget/infomessage' }) do package.loaded[k] = {} end
package.loaded['ui/widget/container/widgetcontainer'] = { extend = function(_, t) return t end }
package.loaded['audiobook_gettext'] = function(s) return s end
-- Stock util.shell_escape (frontend/util.lua), used by main.lua:1803.
package.loaded['util'] = { shell_escape = function(args)
    local out = {}
    for i, a in ipairs(args) do out[i] = "'" .. a:gsub("'", "'\\''") .. "'" end
    return table.concat(out, " ")
end }
local original_dofile = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return original_dofile(path) end

local Engine = dofile(root .. '/mediaengine.lua')
local Plugin = dofile(root .. '/main.lua')

local function sq(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function write(path, body, mode)
    local f = assert(io.open(path, "w")); f:write(body); f:close()
    if mode then os.execute("chmod " .. mode .. " " .. sq(path)) end
end
local function read(path)
    local f = io.open(path, "r"); if not f then return nil end
    local s = f:read("*a"); f:close(); return s
end

-- A fake ffmpeg/ffprobe that records the argument after -i (or the last one).
local argv_log = dir .. "/argv.log"
local fake = dir .. "/fake-tool"
write(fake, "#!/bin/sh\nprev=\nfor a in \"$@\"; do last=$a; if [ \"$prev\" = -i ]; then echo \"$a\" >> "
    .. sq(argv_log) .. "; fi; prev=$a; done\n[ \"$1\" = -v ] && echo \"$last\" >> " .. sq(argv_log)
    .. "\nexit 0\n", "+x")

local failures = 0
local function check(what, ok, detail)
    print((ok and "ok   " or "FAIL ") .. what .. (detail and ("\n       " .. detail) or ""))
    if not ok then failures = failures + 1 end
end

-- 1. Kobo PulseAudio decode command (Fern's pipeline) ----------------------
local names = { "The $100 Startup.m4b", "A `touch INJECTED` B.m4b" }
for _, name in ipairs(names) do
    os.remove(argv_log); os.remove(dir .. "/INJECTED")
    local path = dir .. "/" .. name
    write(path, "audio")
    local e = Engine:new{}
    e.backend = e.BACKENDS.FFMPEG_PIPE
    e.backend_cmd = fake
    e.current_path = path
    e.commandExists = function() return false end
    e.plugin = { getSetting = function(_, _, d) return d end, bt_manager = {} }
    local captured
    e._spawnPulseWorker = function(_, cmd) captured = cmd; return true end
    e:_playFfmpegPipe(1, "bluez_sink.test")
    assert(captured, "no Pulse command was built")
    -- Keep the paplay stderr and failure files inside the test folder.
    captured = captured:gsub("/tmp/koreader%-pulse", dir .. "/pulse")
    os.execute("cd " .. sq(dir) .. " && sh -c " .. sq(captured) .. " >/dev/null 2>&1")
    local got = (read(argv_log) or ""):gsub("\n$", "")
    check("Pulse decode command opens " .. name, got == path, "ffmpeg -i received: " .. got)
    if name:find("`", 1, true) then
        check("backtick in file name runs no command", not io.open(dir .. "/INJECTED", "r"),
            "the shell ran `touch INJECTED`")
    end
end

-- 2. ffprobe duration probe at load() --------------------------------------
os.remove(argv_log)
local probe_path = dir .. "/The $100 Startup.m4b"
local e = Engine:new{}
e._findFfprobe = function() return fake end
e:_probeDurationFfprobe(probe_path)
local got = (read(argv_log) or ""):gsub("\n$", "")
check("ffprobe probes " .. probe_path:match("[^/]+$"), got == probe_path, "ffprobe received: " .. got)

-- 3. Stripped read-along hint (main.lua:1831) -------------------------------
local book_dir = dir .. "/book"
os.execute("mkdir -p " .. sq(book_dir .. "/OEBPS"))
write(book_dir .. "/OEBPS/storyteller-readaloud.css", ".x{}")
local epub = dir .. "/$100 Story.epub"
local plain = dir .. "/Plain Story.epub"
os.execute("cd " .. sq(book_dir) .. " && zip -qr " .. sq(epub) .. " OEBPS && cp " .. sq(epub) .. " " .. sq(plain))
local plugin = setmetatable({}, { __index = Plugin })
check("control: stripped read-along detected for a plain name",
    plugin:_documentIsStrippedReadalong(plain) == true)
check("stripped read-along detected for a name with $",
    plugin:_documentIsStrippedReadalong(epub) == true,
    "unzip -l received the path with $100 expanded, so the hint is lost")

-- 4. Media-overlay member name from book content ---------------------------
-- _validateZipMember accepts `$(...)`, extraction itself is single-quoted and
-- safe, but the extracted cache path then reaches the Pulse command.
local Overlay = dofile(root .. '/epubmediaoverlay.lua')
local overlay = setmetatable({}, { __index = Overlay })
local member = "Audio/$(touch OVERLAY_INJECTED).mp3"
check("member validation refuses a `$(...)` name", not overlay:_validateZipMember(member))
local src = dir .. "/overlay-src"
os.execute("mkdir -p " .. sq(src .. "/Audio"))
write(src .. "/" .. member, "audio")
local overlay_epub = dir .. "/overlay.epub"
os.execute("cd " .. sq(src) .. " && zip -qr " .. sq(overlay_epub) .. " Audio")
local cache_dir = dir .. "/cache"
os.execute("mkdir -p " .. sq(cache_dir))
local audio = overlay:_extractAudioFile(overlay_epub, member, cache_dir)
if audio then
    os.remove(dir .. "/OVERLAY_INJECTED")
    local oe = Engine:new{}
    oe.backend = oe.BACKENDS.FFMPEG_PIPE
    oe.backend_cmd = fake
    oe.current_path = audio
    oe.commandExists = function() return false end
    oe.plugin = { getSetting = function(_, _, d) return d end, bt_manager = {} }
    local captured
    oe._spawnPulseWorker = function(_, cmd) captured = cmd; return true end
    oe:_playFfmpegPipe(1, "bluez_sink.test")
    captured = captured:gsub("/tmp/koreader%-pulse", dir .. "/pulse")
    os.execute("cd " .. sq(dir) .. " && sh -c " .. sq(captured) .. " >/dev/null 2>&1")
    check("overlay audio member name runs no command", not io.open(dir .. "/OVERLAY_INJECTED", "r"),
        "playing the extracted member ran `touch OVERLAY_INJECTED`")
else
    check("overlay member extracted (setup)", false, "extraction returned nil")
end

print(failures == 0 and "PASS (bug not reproduced)" or ("BUG REPRODUCED: " .. failures .. " check(s) failed"))
os.exit(failures == 0 and 0 or 1)
