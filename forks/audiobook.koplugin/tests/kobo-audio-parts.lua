-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua forks/audiobook.koplugin/overlayloader.lua
-- tier: read-along
-- needs: zip unzip
-- The audio of a read-along book, copied out of the EPUB one part at a time, with real files, tools and children:
--  1. reading the timing copies no audio, starts few commands, and saves the same file as reading one by one;
--  2. a part gets its name only whole: after a cancel, a failed write or a wrong size it is not there, and without room for it nothing is copied;
--  3. a missing or damaged part is copied again on its own;
--  4. the background loader hands over the saved timing, and sends it itself when the save failed;
--  5. the child that copies stays small, goes first when memory runs out, and ends with Fern.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local k = T.koreader()
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn, package.loaded.logger.err = function() end, function() end -- the plugin's log
local Book = T.use("book")
package.loaded["libs/libkoreader-lfs"] = Book.lfs()
local ffi = require("ffi")
local running = T.use("running")
local util = T.module("ffi/util", dofile(T.stock() .. "/ffi/util.lua")) -- the library's stand-in has no children
require("ffi/posix_h")
util.getNonBlockingReadSize = function(fd) -- as in kobo-narration-timing.lua
    local p = ffi.new("struct pollfd[1]")
    p[0].fd, p[0].events = fd, ffi.C.POLLIN
    return ffi.C.poll(p, 1, 0) > 0 and 65536 or 0
end
-- The free space: the library reads the Kobo's form of it, which a Mac doesn't have.
local free = math.huge
util.df = function(path)
    T.check(io.open(path .. "/.timing.v2.bin"), "asked of the storage that holds the cache")
    return free, free
end
-- A traced loop hands the encoder whole numbers in another form than the interpreter: the same values, other bytes.
jit.off()
local Overlay = dofile(T.plugin() .. "/epubmediaoverlay.lua")
local Loader = dofile(T.plugin() .. "/overlayloader.lua")

local home = T.folder()
local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end
local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end
local function wait(ready) -- real time for the child, half a second at each look for the app
    for _ = 1, 10000 do
        if ready() then return true end
        ffi.C.usleep(2000)
        k.ui.advance(0.5)
    end
end
-- The commands started while `run` runs, in this process.
local function commands(run)
    local popen, execute, list = io.popen, os.execute, {}
    io.popen = function(command, ...) list[#list + 1] = command; return popen(command, ...) end -- luacheck: ignore
    os.execute = function(command) list[#list + 1] = command; return execute(command) end -- luacheck: ignore
    run()
    io.popen, os.execute = popen, execute -- luacheck: ignore
    local unzips = {}
    for _, command in ipairs(list) do if command:find("unzip", 1, true) then unzips[#unzips + 1] = command end end
    return unzips
end

-- Forty chapters, each its own part: names with spaces, quotes, "[", escapes, an accent, and bytes of every kind.
local bytes = {}
for i = 0, 255 do bytes[#bytes + 1] = string.char(i) end
bytes = table.concat(bytes)
local odd = {[2] = "it's $(two)", [3] = "[three]", [4] = "fo ur", [6] = "sé&x", [7] = "se*ven", [8] = "-eight"}
local function bigBook(path, count)
    local files = {["META-INF/container.xml"] = [[<rootfile full-path="OPS/package.opf"/>]]}
    local items, spine, parts = {}, {}, {}
    for i = 1, count do
        local name = odd[i] or "c" .. i
        local written = name:gsub(" ", "%%20")
        files["OPS/text/" .. name .. ".xhtml"] = ('<html><body><p><span id="s1">Sentence %d.</span></p></body></html>\n'):format(i)
        files["OPS/smil/" .. name .. ".smil"] = ('<smil><par><text src="../text/%s.xhtml#s1"/><audio src="../audio/%s.mp4"'
            .. ' clipBegin="0s" clipEnd="%d.5s"/></par></smil>'):format(written, written, i)
        parts["OPS/audio/" .. name .. ".mp4"] = bytes:rep(i * 40) .. i
        items[i] = ('<item id="c%d" href="text/%s.xhtml" media-overlay="o%d"/><item id="o%d" href="smil/%s.smil"/>'):format(i, written, i, i, written)
        spine[i] = ('<itemref idref="c%d"/>'):format(i)
    end
    for name, text in pairs(parts) do files[name] = text end
    files["OPS/package.opf"] = "<manifest>" .. table.concat(items) .. "</manifest><spine>" .. table.concat(spine) .. "</spine>"
    return Book.zip(path, files), parts
end

-- 1. Reading the timing -------------------------------------------------------------
local plugin_dir = home .. "/it's the plugin"
local book, parts = bigBook(home .. "/A made-up book.epub", 40)
local cache = plugin_dir .. "/cache/overlays/" .. Overlay:_simpleHash(book)
local parser = Overlay:new{}
local timing
local together = commands(function() timing = parser:loadFromEpub(book, plugin_dir) end)
T.check(timing and #timing == 40, "the timing of forty chapters")
local saved = read(cache .. "/.timing.v2.bin")
local there = 0
for name in pairs(parts) do if read(cache .. "/" .. name) then there = there + 1 end end
T.eq(there, 1, "only the part whose name unzip would read as a pattern is copied while it reads")
T.check(#together <= 16, "commands for the archive while it reads, got " .. #together)

-- One by one, as before, into the same folder: the saved file is the same, byte for byte.
T.run("rm -rf " .. T.quote(cache))
local single = Overlay:new{_readTogether = function() end, _partPath = function(self, epub, src)
    return self:_extractAudioFile(epub, src, self._cache_dir)
end}
local alone = commands(function() single:loadFromEpub(book, plugin_dir) end)
T.check(#alone > 100, "one command each without it, got " .. #alone)
T.check(read(cache .. "/.timing.v2.bin") == saved, "the saved timing is the same byte for byte")
local original = {}
for name in pairs(parts) do original[name] = read(cache .. "/" .. name) end

-- Any doubt about the cut, and each file is read alone.
for what, change in pairs{
    ["a listed size that is wrong"] = function(p)
        local list = p._listArchive
        p._listArchive = function(...)
            local sizes, names = list(...)
            sizes["OPS/smil/c20.smil"] = sizes["OPS/smil/c20.smil"] + 3
            return sizes, names
        end
    end,
    ["another order than the list's"] = function(p)
        local list = p._listArchive
        p._listArchive = function(...)
            local sizes, names = list(...)
            local turned = {}
            for i, name in ipairs(names) do turned[#names + 1 - i] = name end
            return sizes, turned
        end
    end,
    ["more output than the list says"] = function(p) -- cut after its first tag, the last file looks whole
        local list = p._listArchive
        p._listArchive = function(...)
            local sizes, names = list(...)
            local last
            for _, name in ipairs(names) do
                if (name:find("%.xhtml$") or name:find("%.smil$")) and not name:find("*", 1, true) then last = name end
            end
            sizes[last] = #"<smil>" -- or "<html>"
            return sizes, names
        end
    end,
    ["no list"] = function(p) p._listArchive = function() return {}, {} end end,
} do
    T.run("rm -rf " .. T.quote(cache))
    local p = Overlay:new{}
    change(p)
    p:loadFromEpub(book, plugin_dir)
    T.check(read(cache .. "/.timing.v2.bin") == saved, what .. ": the saved timing is the same")
end

-- 2. A part gets its name only whole -------------------------------------------------
T.run("rm -rf " .. T.quote(cache))
parser = Overlay:new{}
parser:loadFromEpub(book, plugin_dir)
local function copy(p, paths, behind)
    local ended = false
    local job = Loader.copy(p, paths, behind, function() ended = true end)
    T.check(job and wait(function() return ended end), "the copy ends")
end
local first, second = cache .. "/OPS/audio/[three].mp4", cache .. "/OPS/audio/c30.mp4"
T.check(not parser:partReady(first), "a part not copied yet isn't ready")
copy(parser, {first, second})
T.check(parser:partReady(first) and parser:partReady(second), "both are ready after the copy")
T.eq(read(cache .. "/.part.tmp"), nil, "nothing is left beside them")
local all = {}
for name in pairs(parts) do all[#all + 1] = cache .. "/" .. name end
copy(parser, all, true)
for name in pairs(parts) do
    T.check(read(cache .. "/" .. name) == original[name], name .. ": the same bytes as before")
    T.check(original[name] == nil or original[name] == parts[name], name .. ": the book's bytes")
end

local function broken(what, change)
    os.remove(second)
    local p = setmetatable({}, {__index = parser})
    local undo = change(p)
    T.eq(p:copyPart(second, true, p.go_on), false, what .. ": the copy says so")
    if undo then undo() end
    T.eq(read(second), nil, what .. ": no part")
    T.eq(read(cache .. "/.part.tmp"), nil, what .. ": nothing left over")
end
broken("another size than the archive's", function(p) p._part_sizes = {[second] = parser._part_sizes[second] + 1} end)
broken("not written to storage", function()
    local sync = util.fsyncOpenedFile
    util.fsyncOpenedFile = function() return false end
    return function() util.fsyncOpenedFile = sync end
end)
broken("a write that fails", function()
    local open = io.open
    io.open = function(path, mode) -- luacheck: ignore
        if mode ~= "wb" then return open(path, mode) end
        open(path, "wb"):close()
        return open(path, "rb") -- every write to it fails
    end
    return function() io.open = open end -- luacheck: ignore
end)
broken("no room for it", function(p)
    free = p._part_sizes[second] - 1
    local popen = io.popen
    io.popen = function() T.check(false, "no room: nothing is copied") end -- luacheck: ignore
    return function() free, io.popen = math.huge, popen end -- luacheck: ignore
end)
broken("Fern gone", function(p) p.go_on = function() return false end end)

-- A failed part ends the copy; the parts behind it are not tried.
os.remove(first); os.remove(second)
copy(setmetatable({_part_sizes = {[first] = 1, [second] = parser._part_sizes[second]}}, {__index = parser}), {first, second}, true)
T.check(not read(first) and not read(second), "a failed part ends the copy")

-- Cancel in the middle of a part: both processes end, and the part isn't there.
local long = home .. "/long.epub"
Book.zip(long, {["META-INF/container.xml"] = [[<rootfile full-path="p.opf"/>]],
    ["p.opf"] = [[<manifest><item id="c" href="c.xhtml" media-overlay="o"/><item id="o" href="o.smil"/></manifest><spine><itemref idref="c"/></spine>]],
    ["c.xhtml"] = [[<html><body><span id="s">One.</span></body></html>]],
    ["o.smil"] = [[<smil><par><text src="c.xhtml#s"/><audio src="a.mp4" clipEnd="1s"/></par></smil>]],
    ["a.mp4"] = ("\0"):rep(64 * 1024 * 1024)})
local long_parser = Overlay:new{}
local part = long_parser:loadFromEpub(long, plugin_dir)[1].audio_path
local job = Loader.copy(long_parser, {part}, true, function() T.check(false, "a cancelled copy reports nothing") end)
local tmp = part:match("^(.*)/") .. "/.part.tmp"
local begun
for _ = 1, 20000 do -- without the app's clock: it goes on at once
    begun = read(tmp)
    if begun and #begun > 0 then break end
    ffi.C.usleep(500)
end
job:cancel()
T.check(begun and #begun < 64 * 1024 * 1024, "cancelled while it copies")
T.check(wait(function() return not running(-job.pid) end), "the copy and its unzip have ended")
T.eq(read(part), nil, "a cancelled copy leaves no part")
copy(long_parser, {part})
T.eq(#(read(part) or ""), 64 * 1024 * 1024, "the next copy is whole")

-- Only a large foreground copy in a small ZIP uses the archive reader.
do
    local old, loadlib = package.loaded["ffi/archiver"], ffi.loadlib
    local unzip = io.popen
    local size = long_parser._part_sizes[part]
    local member = "a.mp4"
    local reader, opens, pipes, mode = {}, 0, 0, nil
    function reader:new() return self end
    function reader:open() opens = opens + 1; self.archive, self.index = {left = size}, 0; return true end
    function reader:seek() return {path = member} end
    function reader:close() end
    -- The library reports an unsupported method before it can read bytes.
    package.loaded["ffi/archiver"] = {Reader = reader}
    function reader:iterate()
        local i = 0
        return function()
            i = i + 1
            self.index = i
            if i == 1 or i == 2 and mode == "duplicate" then
                return {path = member, mode = "file", size = size}
            end
        end
    end
    ffi.loadlib = function()
        return {
            AE_IFREG = 32768,
            archive_entry_pathname = function() return mode == "different header" and "b.mp4" or member end,
            archive_entry_size = function() return size end,
            archive_entry_filetype = function() return 32768 end,
            archive_error_string = function()
                return mode == "unsupported" and "Unsupported ZIP compression method (1: shrinking)" or "ZIP bad CRC"
            end,
            archive_read_data = function(stream, buffer, limit)
                if mode == "unsupported" then return -25 end
                if stream.left == 0 and mode == "bad CRC" then return -20 end
                local count = math.min(stream.left, limit)
                ffi.fill(buffer, count, 0)
                stream.left = stream.left - count
                return count
            end,
        }
    end
    io.popen = function(...) pipes = pipes + 1; return unzip(...) end
    local function trial(label, state, expected_opens, expected_pipes, success, path, go_on)
        os.remove(part)
        mode, opens, pipes = state, 0, 0
        local p = setmetatable({_epub_path = path or long}, {__index = long_parser})
        T.eq(p:copyPart(part, false, go_on), success, label)
        T.eq(opens, expected_opens, label .. ": archive opens")
        T.eq(pipes, expected_pipes, label .. ": unzip calls")
        T.eq(p:partReady(part), success, label .. ": part published")
        T.eq(read(tmp), nil, label .. ": no temporary part")
    end
    trial("large foreground part", nil, 1, 0, true)
    trial("duplicate name keeps unzip", "duplicate", 1, 1, true)
    trial("opened header changed", "different header", 1, 1, true)
    trial("unsupported compression keeps unzip", "unsupported", 1, 1, true)
    trial("checksum failure stops publication", "bad CRC", 1, 0, false)
    local checks = 0
    trial("canceled after one chunk", nil, 1, 0, false, nil, function()
        checks = checks + 1
        return checks == 1
    end)
    -- Change only the directory entry count in the footer. The real unzip
    -- still reads the archive. The direct reader must never open it.
    local large_zip = home .. "/large-directory.epub"
    local content = assert(read(long))
    local footer = content:sub(-22)
    assert(footer:sub(1, 4) == "PK\005\006")
    write(large_zip, content:sub(1, -23) .. footer:sub(1, 8)
        .. string.char(16, 39, 16, 39) .. footer:sub(13))
    trial("large directory stays on unzip", nil, 0, 1, true, large_zip)
    package.loaded["ffi/archiver"], ffi.loadlib, io.popen = old, loadlib, unzip
end

-- Canceled in the step it was started in, before its child has run at all.
os.remove(part)
local pids = {}
for i = 1, 30 do
    local quick = Loader.copy(long_parser, {part}, true, function() end)
    quick:cancel()
    pids[i] = quick.pid
end
T.check(wait(function()
    for _, pid in ipairs(pids) do if ffi.C.kill(pid, 0) == 0 then return false end end
    return true
end), "a copy canceled at once has ended")
T.check(not io.open(part), "a copy canceled at once leaves no part")

-- The copy behind the narration yields to it: last for the processor and the storage, in small writes.
local tools = home .. "/tools"
T.run("mkdir -p " .. T.quote(tools))
write(tools .. "/ionice", "#!/bin/sh\necho \"$@\" > " .. T.quote(home .. "/ionice said") .. "\n")
T.run("chmod +x " .. T.quote(tools .. "/ionice"))
pcall(ffi.cdef, "int setenv(const char *, const char *, int);")
local path_before = os.getenv("PATH")
ffi.C.setenv("PATH", tools .. ":" .. path_before, 1)
local function ps(what, pid) -- a number the system says of a process, from outside it
    local pipe = io.popen("ps -o " .. what .. "= -p " .. pid)
    local number = tonumber(pipe:read("*a"))
    pipe:close()
    return number
end
local function copying(file) -- until the first bytes are there
    for _ = 1, 20000 do
        local text = io.open(file, "rb")
        local size = text and text:seek("end") or 0
        if text then text:close() end
        if size > 0 then return true end
        ffi.C.usleep(500)
    end
end
local open_file = io.open
io.open = function(path, ...) -- luacheck: ignore
    return open_file(path == "/proc/self/oom_score_adj" and home .. "/goes first" or path, ...)
end
for _, behind in ipairs{true, false} do
    os.remove(part); os.remove(tmp); os.remove(home .. "/ionice said"); os.remove(home .. "/goes first")
    job = Loader.copy(long_parser, {part}, behind, function() end)
    T.check(copying(tmp), "it copies")
    local nice = ps("nice", job.pid)
    T.eq(read(home .. "/ionice said"), behind and "-c 3 -p " .. job.pid .. "\n" or nil, "the priority for the storage")
    T.eq(read(home .. "/goes first"), "1000", "the child goes first when memory runs out")
    T.eq(nice == 19, behind, "the lowest priority for the processor only behind the narration, got " .. tostring(nice))
    job:cancel()
    T.check(wait(function() return not running(-job.pid) end), "ended")
end
ffi.C.setenv("PATH", path_before, 1)
io.open = open_file -- luacheck: ignore
local sync, syncs = util.fsyncOpenedFile, 0
util.fsyncOpenedFile = function(...) syncs = syncs + 1; return sync(...) end
os.remove(part)
T.check(long_parser:copyPart(part, true) and syncs >= 64, "64 MB in writes of a megabyte, got " .. syncs)
os.remove(part); syncs = 0
T.check(long_parser:copyPart(part) and syncs == 1, "a part that is waited for in one, got " .. syncs)
util.fsyncOpenedFile = sync

-- Fern gone, by a crash: nobody is left to end the copy, so it ends itself.
os.remove(part); os.remove(tmp)
local fern = util.runInSubProcess(function()
    Loader.copy(long_parser, {part, part .. ".next"}, true, function() end)
    copying(tmp)
end)
T.check(copying(tmp) and wait(function() return util.isSubProcessDone(fern) end), "Fern is gone while a part is copied")
local function size(path)
    local file = io.open(path, "rb")
    local bytes = file and file:seek("end")
    if file then file:close() end
    return bytes
end
ffi.C.usleep(1500000)
T.eq(size(part), nil, "without Fern no part is finished")
T.eq(size(tmp), nil, "and nothing of it is left")

-- Memory: the child carries Fern's whole heap, in which the collector falls behind. Bytes that don't repeat.
local random = home .. "/random.epub"
T.run("mkdir -p " .. T.quote(home .. "/random") .. " && cd " .. T.quote(home .. "/random")
    .. " && unzip -q " .. T.quote(long) .. " -x a.mp4 && head -c 300000000 /dev/urandom > a.mp4"
    .. " && zip -q -0 -r " .. T.quote(random) .. " .")
local random_parser = Overlay:new{}
local random_part = random_parser:loadFromEpub(random, plugin_dir)[1].audio_path
local heap = {}
for i = 1, 400000 do heap[i] = {i} end
collectgarbage()
local most, first_seen, finished = 0, nil, false
job = Loader.copy(random_parser, {random_part}, false, function() finished = true end)
for _ = 1, 2000 do
    local rss = ps("rss", job.pid)
    if rss and rss > 0 then most, first_seen = math.max(most, rss / 1024), first_seen or rss / 1024 end
    ffi.C.usleep(5000)
    k.ui.advance(0.5)
    if finished then break end
end
T.eq(size(random_part), 300000000, "the large part is whole")
local own = collectgarbage("count") / 1024
T.check(#heap == 400000 and most > 0 and most < own + 60, ("the child's memory for 300 MB beside a heap of %d MB: %d MB"):format(own, most))
heap = nil -- luacheck: ignore

-- 3. A missing or damaged part ---------------------------------------------------------
parser = Overlay:new{}
parser:loadFromEpub(book, plugin_dir)
copy(parser, all, true)
os.remove(first)
write(second, parts["OPS/audio/c30.mp4"]:sub(1, 100))
local again = Overlay:new{_findOpfPath = function() T.check(false, "the book is not read again") end}
T.check(again:loadFromEpub(book, plugin_dir, nil, true), "the saved timing is used with parts missing")
T.check(not again:partReady(first) and not again:partReady(second), "a missing and a damaged part are not ready")
T.check(again:partReady(cache .. "/OPS/audio/c10.mp4"), "the others are")
copy(again, {first, second})
T.check(read(first) == parts["OPS/audio/[three].mp4"] and read(second) == parts["OPS/audio/c30.mp4"], "both are whole again")
T.check(read(cache .. "/.timing.v2.bin") == saved, "the saved timing is as it was")
-- Home's time left needs the timing only.
os.remove(first)
T.check(Overlay:cachedSecondsLeft(book, plugin_dir, second, 0), "Home's time left with a part missing")

-- An earlier build's cache has no sizes: nothing is asked while its parts are there.
os.remove(cache .. "/.parts.v1")
copy(parser, {first})
again = Overlay:new{_listArchive = function() T.check(false, "no list while every part is there") end}
T.check(again:loadFromEpub(book, plugin_dir, nil, true) and again:partReady(first), "an earlier build's cache is used as it is")
os.remove(first)
again = Overlay:new{_findOpfPath = function() T.check(false, "an earlier build's book is not read again") end}
T.check(again:loadFromEpub(book, plugin_dir, nil, true) and not again:partReady(first), "with a part missing too")
copy(again, {first})
T.check(read(first) == parts["OPS/audio/[three].mp4"], "and that part is copied")
-- The list of sizes empty, cut or gone after a power loss: the archive is asked again, and no whole part is lost.
os.remove(first)
local whole_list = read(cache .. "/.parts.v1")
for what, text in pairs{empty = "", cut = whole_list:sub(1, #whole_list / 2), zeros = ("\0"):rep(500)} do
    write(cache .. "/.parts.v1", text)
    again = Overlay:new{_findOpfPath = function() T.check(false, what .. ": the book is not read again") end}
    T.check(again:loadFromEpub(book, plugin_dir, nil, true), what .. ": the saved timing is used")
    T.check(not again:partReady(first) and again:partReady(second), what .. ": only the missing part is missing")
    write(cache .. "/.parts.v1", text)
    copy(again, {first})
    again = Overlay:new{}
    again:loadFromEpub(book, plugin_dir, nil, true)
    write(second, "damaged")
    T.check(not again:partReady(second), what .. ": every part has its size again")
    copy(again, {second})
    T.eq(read(cache .. "/.parts.v1") and #read(cache .. "/.parts.v1"), #whole_list, what .. ": the list is whole again")
    os.remove(first)
end
-- It gets its name only once it is on storage.
do
    local listing = Overlay:new{}
    listing._cache_dir, listing._part_sizes = cache, {[first] = 1}
    util.fsyncOpenedFile = function() return false end
    listing:_savePartSizes()
    util.fsyncOpenedFile = sync
    T.eq(#(read(cache .. "/.parts.v1") or ""), #whole_list, "a list that isn't on storage takes no whole one's place")
end
copy(again, {first})
-- A part that the book doesn't have: read again, as before.
os.remove(first); os.remove(cache .. "/.parts.v1")
again = Overlay:new{_listArchive = function() return {}, {} end}
T.eq(again:loadFromEpub(book, plugin_dir, nil, true), nil, "a part that isn't in the book")

-- 4. The hand-over -----------------------------------------------------------------------
local buffer = require("string.buffer")
local function load(p)
    T.run("rm -rf " .. T.quote(cache))
    local result
    local new, piped = buffer.new, false
    buffer.new = function(...) piped = true; return new(...) end -- what the loader collects a sent timing in
    Loader.start(p, book, plugin_dir, nil, function(r) result = r or {} end)
    T.check(wait(function() return result end), "the loader answers")
    buffer.new = new
    return result, piped
end
local by_file, piped = load(Overlay:new{})
T.check(not piped, "a saved timing isn't sent through the pipe too")
local by_pipe
by_pipe, piped = load(Overlay:new{_saveTimingCache = function() end})
T.check(piped, "one that couldn't be saved is")
for _, field in ipairs{"timing", "spine_hrefs", "spine_paths", "cache_dir", "epub_fp"} do
    T.check(by_file[field] and buffer.encode(by_file[field]) == buffer.encode(by_pipe[field]), field .. ": the same both ways")
end
local function sorted(map)
    local lines = {}
    for name, value in pairs(map or {}) do lines[#lines + 1] = name .. "=" .. value end
    table.sort(lines)
    return table.concat(lines, "\n")
end
-- Without its list of sizes the saved timing can't be read back: the pipe again.
local no_list
no_list, piped = load(Overlay:new{_savePartSizes = function() end})
T.check(piped and no_list.timing and sorted(no_list.part_sizes) == sorted(by_file.part_sizes), "sizes that couldn't be saved are sent with the timing")
T.check(sorted(by_file.part_sizes) == sorted(by_pipe.part_sizes) and by_file.part_sizes[first], "the parts' sizes: the same both ways")
T.eq(sorted(by_file.chapter_titles), sorted(by_pipe.chapter_titles), "the titles: the same both ways")
-- A timing file that couldn't be written whole isn't taken for one.
local open = io.open
local p = Overlay:new{}
p._cache_dir = cache
T.check(p:_saveTimingCache("1:1", by_pipe.timing), "a save says it worked")
io.open = function(path, mode) -- luacheck: ignore
    local file, why = open(path, mode)
    if not (file and path:find(".timing", 1, true)) then return file, why end
    return {write = function() return nil, "No space left on device" end, close = function() return file:close() end}
end
T.check(not p:_saveTimingCache("1:1", by_pipe.timing), "a save that fails says so")
io.open = open -- luacheck: ignore
T.eq(read(cache .. "/.timing.v2.bin.tmp"), nil, "and leaves nothing")
T.finish()
