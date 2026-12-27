-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/m4bparser.lua forks/audiobook.koplugin/mediaaligner.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- needs: zip unzip
-- A `$`, a backtick or a quote in a file's name is part of the name for every command that gets it: the length probes,
-- the chapters and cover of an audio file, the aligner, and the look inside an EPUB for narration that a library removed.
-- The places where that is not so yet are in tests/reproductions/read-along-shell-names.lua.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()
local Children = T.use("children")
T.use("dialogs").plain()
require("logger").warn = function() end
local dir, quote = T.folder(), T.quote
local Engine, App = dofile(T.plugin() .. "/mediaengine.lua"), dofile(T.plugin() .. "/main.lua")

do
    local paths = {}
    package.loaded.fern_file_actions = { choose = function(spec) paths[#paths+1] = spec end }
    local app = setmetatable({ _init_ok = true, media_sync = {}, _audioOutputReady = function() return true end },
        { __index = App })
    app:openAudioFile()
    app:openMusicPlaylist()
    eq(#paths, 2)
    for _, spec in ipairs(paths) do
        check(spec.file_filter and spec.file_filter("A.M4B") and spec.file_filter("track.opus")
            and not spec.file_filter("a.epub") and not spec.file_filter("track.mp3.txt"))
        check(spec.select_file and spec.select_directory == false and spec.fern_kind == "audio" and type(spec.onConfirm) == "function")
    end
    package.loaded.fern_file_actions = nil
end

-- A stand-in for ffprobe and ffmpeg that notes the file it is asked to open: the last word, or the one after -i.
local opened, tool = dir .. "/opened", dir .. "/tool"
Children.write(tool, "#!/bin/sh\nfor word in \"$@\"; do file=$word; [ \"$last\" = -i ] && break; last=$word; done\n"
    .. "printf %s \"$file\" > " .. quote(opened) .. "\necho 12.5\n", "+x")

local Parser, Aligner = dofile(T.plugin() .. "/m4bparser.lua"), dofile(T.plugin() .. "/mediaaligner.lua")
-- From here on it runs in its own folder, so a command in a name that does run leaves its file there, not in the checkout.
local ffi = require("ffi")
ffi.cdef("int chdir(const char *path);")
check(ffi.C.chdir(dir) == 0, "the test runs in its own folder")
local names = { "The $100 Book.m4b", "A `touch RAN` B.m4b", "It's \"$(touch RAN)\".m4b" }
for _, name in ipairs(names) do
    local path = dir .. "/" .. name
    local engine = Engine:new{}
    engine._findFfprobe = function() return tool end
    eq(engine:_probeDurationFfprobe(path), 12.5, "the length probe answers for " .. name)
    eq(Children.read(opened), path, "it opened " .. name)
    os.remove(opened)
    engine:_probeDurationGstDiscoverer(path) -- where the program is missing, only the shell runs
    engine:_probeDurationMpv(path)
    local parser = Parser:new{ plugin_dir = dir }
    parser._findTool = function() return tool end
    parser:parse(path)
    eq(Children.read(opened), path, "the chapters are read from " .. name)
    os.remove(opened)
    parser:extractCoverArt(path, dir)
    eq(Children.read(opened), path, "the cover is taken from " .. name)
    os.remove(opened)
    local aligner = Aligner:new{}
    aligner._commandExists = function() return true end
    aligner:_detectSilences(path)
    aligner:_getEspeakPhonemes("Costs " .. name)
    check(not Children.exists(dir .. "/RAN"), "no command in the name ran: " .. name)
end

check(T.run("cd " .. quote(dir) .. " && mkdir -p book/OEBPS && echo x > book/OEBPS/storyteller-readaloud.css"
    .. " && cd book && zip -qr ../plain.epub OEBPS"), "a book without its narration is made")
check(App._documentIsStrippedReadalong(App, dir .. "/plain.epub"), "the missing narration is noticed")

T.finish()
