-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua
-- tier: reproduction
-- needs: zip unzip
-- A book's file name can run a command.
-- FAULT: two commands put a path between double quotes and only escape `"`, so the shell still expands `$` and
-- backticks in it. The standard player does it for the audio file (mediaengine.lua, `_playFfmpegPipe`): "The $100
-- Book.m4b" does not play, and a name with backticks runs what is between them. The name can also come from inside a
-- book: an audio file of a read-along book keeps its name when it is extracted. The look for narration that a library
-- removed does it for the EPUB (main.lua, `_documentIsStrippedReadalong`), so that hint is missing for such a name.
-- ONCE FIXED: this passes. Then it belongs in forks/audiobook.koplugin/tests/kobo-file-names.lua.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "..") .. "/support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()
T.module("audiobook_gettext", function(text) return text end)
for _, name in ipairs({ "infomessage", "confirmbox", "buttondialog" }) do
    T.module("ui/widget/" .. name, { new = function(_, window) return window end })
end
require("logger").warn = function() end
local root, dir, quote = T.plugin(), T.folder(), T.quote
local Engine, App = dofile(root .. "/mediaengine.lua"), dofile(root .. "/main.lua")
local Overlay = dofile(root .. "/epubmediaoverlay.lua")

local function write(path, text)
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
end
local function read(path)
    local file = io.open(path)
    local text = file and file:read("*a")
    if file then file:close() end
    return text
end
-- A stand-in for ffmpeg that notes the file it is asked to open.
local opened, tool = dir .. "/opened", dir .. "/tool"
write(tool, "#!/bin/sh\nfor word in \"$@\"; do [ \"$last\" = -i ] && printf %s \"$word\" > " .. quote(opened)
    .. "; last=$word; done\n")
check(T.run("chmod +x " .. quote(tool)), "the stand-in is made")

-- Runs the player's command for this file, and says what ffmpeg was asked to open.
local function play(path)
    os.remove(opened)
    local engine, command = Engine:new{}, nil
    engine.backend, engine.backend_cmd, engine.current_path = engine.BACKENDS.FFMPEG_PIPE, tool, path
    engine.commandExists = function() return false end
    engine.plugin = { getSetting = function(_, _, default) return default end, bt_manager = {} }
    engine._spawnPulseWorker = function(_, built) command = built; return true end
    engine._attachDeviceVolume = function() end
    engine:_playFfmpegPipe(1, "bluez_sink.test")
    command = command:gsub("/tmp/koreader%-pulse", (dir:gsub("%%", "%%%%")) .. "/pulse")
    T.run("cd " .. quote(dir) .. " && sh -c " .. quote(command) .. " >/dev/null 2>&1")
    return read(opened)
end

eq(play(dir .. "/plain.m4b"), dir .. "/plain.m4b", "a plain name is opened")
for _, name in ipairs({ "The $100 Book.m4b", "A `touch RAN` B.m4b" }) do
    eq(play(dir .. "/" .. name), dir .. "/" .. name, "the file itself is opened: " .. name)
end
check(not read(dir .. "/RAN"), "a backtick in a file name runs no command")

local function zip(folder, book, part)
    return T.run("cd " .. quote(dir .. "/" .. folder) .. " && zip -qr " .. quote(dir .. "/" .. book) .. " " .. part)
end
T.run("mkdir -p " .. quote(dir .. "/book/OEBPS") .. " " .. quote(dir .. "/audio/Audio") .. " " .. quote(dir .. "/cache"))
write(dir .. "/book/OEBPS/storyteller-readaloud.css", "x")
check(zip("book", "$100 Book.epub", "OEBPS"), "a book without its narration is made")
check(App._documentIsStrippedReadalong(App, dir .. "/$100 Book.epub"), "the missing narration is noticed for a name with $")

local member = "Audio/$(touch RAN_INSIDE).mp3"
write(dir .. "/audio/" .. member, "x")
check(zip("audio", "read-along.epub", "Audio"), "a read-along book is made")
local extracted = setmetatable({}, { __index = Overlay }):_extractAudioFile(dir .. "/read-along.epub", member, dir .. "/cache")
if extracted then play(extracted) end -- refusing the name is as good
check(not read(dir .. "/RAN_INSIDE"), "the name of an audio file inside a book runs no command")

T.finish()
