-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua forks/audiobook.koplugin/overlayloader.lua
-- tier: read-along
-- needs: zip unzip
-- Reading the narration timing of a read-along book, on a small made-up one with real files and tools:
--  1. every sentence with its text, its place in the page's structure, its times and its recording, in reading order;
--  2. a name in the book never points outside the book's own cache folder;
--  3. the timing cache: written by the first reading, used by the next one and by Home's time left, dropped with
--     the book's old recording when the EPUB changes;
--  4. deleting old caches removes nothing but caches;
--  5. the background loader: the same result from a child process, with progress, errors and cancel.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local k = T.koreader()
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn, package.loaded.logger.err = function() end, function() end -- the plugin's log
local Book = T.use("book")
package.loaded["libs/libkoreader-lfs"] = Book.lfs()
local util = T.module("ffi/util", dofile(T.stock() .. "/ffi/util.lua")) -- the library's stand-in has no pipe
local Overlay = dofile(T.plugin() .. "/epubmediaoverlay.lua")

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
local function mkdir(path) assert(T.run("mkdir -p " .. T.quote(path))); return path end
local function tree(folder) -- every file and folder below it
    local pipe = assert(io.popen("cd " .. T.quote(folder) .. " && find . | sort"))
    local text = pipe:read("*a")
    pipe:close()
    return text
end
local function same(got, want, what)
    for i = 1, math.max(#got, #want) do
        for _, field in ipairs{ "fragment_id", "text", "text_doc", "elem_path", "start_time", "end_time", "audio_path" } do
            T.eq((got[i] or {})[field], (want[i] or {})[field], ("%s: sentence %d, %s"):format(what, i, field))
        end
    end
end

-- 1. The whole book ------------------------------------------------------------
local plugin_dir = mkdir(home .. "/it's the plugin") -- a quote in a path must not end the shell's
local book = Book.zip(home .. "/A made-up book.epub", Book.files())
local parser = Overlay:new{}
local steps = {}
local timing, err = parser:loadFromEpub(book, plugin_dir, function(p) steps[#steps + 1] = p.phase .. " " .. p.current end)
T.check(timing, "the book has narration timing, got " .. tostring(err))
local cache = plugin_dir .. "/cache/overlays/" .. parser:_simpleHash(book)
local recording = cache .. "/OEBPS/audio/part[1].mp4"
local two = "../text/chapter%20two.xhtml" -- as the book writes it; paths that are compared have it decoded
local WANT = {
    { fragment_id = "s1", text = "The green lamp & the bell rang.", text_doc = "OEBPS/text/one.xhtml",
        elem_path = "body/p/span", start_time = 0.5, end_time = 2.25, audio_path = recording },
    { fragment_id = "s2", text = "“Look up”", text_doc = "OEBPS/text/one.xhtml",
        elem_path = "body/p/span[2]", start_time = 2.25, end_time = 4, audio_path = recording },
    { fragment_id = "s1", text = "Then the tide came in.", text_doc = "OEBPS/text/chapter two.xhtml",
        elem_path = "body/div/p/span", start_time = 3660, end_time = 3661.5, audio_path = recording },
    { fragment_id = "s2", text = two .. "#s2", text_doc = "OEBPS/text/chapter two.xhtml", -- nothing to say: its place
        elem_path = "body/div/p/span[2]", start_time = 3661.5, end_time = 3672, audio_path = recording },
}
same(timing or {}, WANT, "first reading")
T.eq(read(recording), nil, "reading the book copies no recording")
T.check(parser:copyPart(recording), "the recording is copied when narration needs it")
T.eq(read(recording), "the recording", "the recording is in the cache")
T.eq(table.concat(parser._spine_hrefs, ","), "cover.xhtml,one.xhtml,chapter two.xhtml", "the reading order")
T.eq(parser._chapter_titles["one.xhtml"], "The lamp", "the first chapter's title")
T.eq(parser._chapter_titles["chapter two.xhtml"], "The tide", "the second chapter's title")
T.eq(table.concat(steps, ","), "smil 1,smil 2,done 4", "progress by chapter")

-- Many chapters, listed in any order, are read in the spine's order: neither the manifest's nor the names'.
local many, items, spine = { ["META-INF/container.xml"] = [[<rootfile full-path="package.opf"/>]] }, {}, {}
for i, n in ipairs{ 9, 10, 1, 8, 2, 7, 3, 6 } do
    many[n .. ".xhtml"] = ('<html><body><p><span id="s">Chapter %d.</span></p></body></html>'):format(i)
    many[n .. ".smil"] = ('<smil><par><text src="%d.xhtml#s"/><audio src="a.mp3" clipBegin="0" clipEnd="1"/></par></smil>'):format(n)
    table.insert(items, 1, ('<item id="c%d" href="%d.xhtml" media-overlay="o%d"/><item id="o%d" href="%d.smil"/>'):format(n, n, n, n, n))
    spine[i] = ('<itemref idref="c%d"/>'):format(n)
end
many["a.mp3"] = "x"
many["package.opf"] = "<manifest>" .. table.concat(items) .. "</manifest><spine>" .. table.concat(spine) .. "</spine>"
local texts = {}
for i, sentence in ipairs(Overlay:new{}:loadFromEpub(Book.zip(home .. "/many.epub", many), plugin_dir) or {}) do texts[i] = sentence.text end
T.eq(table.concat(texts, " "), "Chapter 1. Chapter 2. Chapter 3. Chapter 4. Chapter 5. Chapter 6. Chapter 7. Chapter 8.", "eight chapters in reading order")

-- Books without narration say so, and leave no timing behind.
for _, case in ipairs({
    { "no overlay", "OEBPS/package.opf", 'media%-overlay="o%d"', "", "no media overlays found" },
    { "no package file", "META-INF/container.xml", "OEBPS/package", "OEBPS/other", "could not read OPF" },
    { "no spoken sentence", "OEBPS/package.opf", "smil/[ab]%.smil", "smil/none.smil", "no timing data extracted" },
}) do
    local files = Book.files()
    files[case[2]] = files[case[2]]:gsub(case[3], case[4])
    local other = Overlay:new{}
    local path = Book.zip(home .. "/other.epub", files)
    local got, why = other:loadFromEpub(path, plugin_dir)
    T.eq(got, nil, case[1] .. ": no timing")
    T.check(type(why) == "string" and why:find(case[5], 1, true), case[1] .. ": says " .. case[5] .. ", got " .. tostring(why))
    T.check(not other:hasTimingCache(path, plugin_dir), case[1] .. ": no timing cache")
    T.run("rm -rf " .. T.quote(plugin_dir .. "/cache/overlays/" .. other:_simpleHash(path)))
end

-- 2. Names that point outside --------------------------------------------------
for name, ok in pairs({
    ["OEBPS/audio/part[1].mp4"] = true, ["a..b/c.mp3"] = true, ["...hidden.mp3"] = true, ["$(touch x) `y`.mp3"] = true,
    [""] = false, ["/etc/hosts"] = false, [".."] = false, ["../x.mp3"] = false, ["a/../../x.mp3"] = false,
    ["a/.."] = false, ["./x.mp3"] = false, ["a/./x.mp3"] = false, ["a\nb.mp3"] = false, ["a\0b.mp3"] = false,
}) do
    T.eq(Overlay:_validateZipMember(name), ok, ("the name %q in a book"):format(name))
end
T.eq(Overlay:_validateZipMember(nil), false, "no name in a book")
-- Such a book, its files at the top so that nothing is left to take ".." away from. The files it asks for exist.
local overlays = plugin_dir .. "/cache/overlays"
write(overlays .. "/outside.mp3", "not the book's")
local files = Book.files()
local hostile = { ["META-INF/container.xml"] = [[<rootfile full-path="package.opf"/>]],
    ["package.opf"] = [[<manifest><item id="c" href="one.xhtml" media-overlay="o"/><item id="o" href="o.smil"/></manifest>
        <spine><itemref idref="c"/></spine>]],
    ["one.xhtml"] = files["OEBPS/text/one.xhtml"], ["inside.mp3"] = "the book's" }
local smil = {}
local function say(audio) smil[#smil + 1] = ('<par><text src="one.xhtml#s1"/><audio src="%s" clipEnd="1s"/></par>'):format(audio) end
say("../outside.mp3"); say("%2e%2e/outside.mp3"); say(overlays .. "/outside.mp3"); say("$(touch " .. home .. "/planted).mp3"); say("inside.mp3")
hostile["o.smil"] = "<smil>" .. table.concat(smil) .. "</smil>"
local hostile_path = Book.zip(home .. "/hostile.epub", hostile)
local before = tree(home):gsub("[^\n]*/" .. Overlay:_simpleHash(hostile_path) .. "[^\n]*\n", "")
local hostile_parser = Overlay:new{}
local entries = hostile_parser:loadFromEpub(hostile_path, plugin_dir) or {}
T.eq(#entries, 5, "the hostile book's sentences")
for i, name in ipairs{ "..", "an encoded ..", "a full path", "a command" } do
    T.eq(entries[i] and entries[i].audio_path, nil, name .. " in a book's path gives no recording")
end
T.check(entries[5] and hostile_parser:copyPart(entries[5].audio_path or ""), "its own recording can be copied")
T.eq(entries[5] and read(entries[5].audio_path or ""), "the book's", "its own recording still works")
T.eq((tree(home):gsub("[^\n]*/" .. Overlay:_simpleHash(hostile_path) .. "[^\n]*\n", "")), before,
    "nothing outside the hostile book's cache folder changed")

-- 3. The timing cache ----------------------------------------------------------
T.check(read(cache .. "/.timing.v2.bin") and not read(cache .. "/.timing.v2.bin.tmp"), "the first reading wrote the timing cache")
T.check(parser:hasTimingCache(book, plugin_dir), "and it is found")
-- Home's time left: 4 s and then 3672 s are read in one recording, so its last end counts.
T.eq(Overlay:cachedSecondsLeft(book, plugin_dir, recording, 72), 3600, "Home's time left from the written cache")
local again = Overlay:new{ _findOpfPath = function() T.check(false, "a cached book is not parsed again") end }
same(again:loadFromEpub(book, plugin_dir) or {}, WANT, "from the cache")
T.eq(again._chapter_titles["one.xhtml"], "The lamp", "from the cache: a chapter's title")
T.eq(table.concat(again._spine_hrefs, ","), "cover.xhtml,one.xhtml,chapter two.xhtml", "from the cache: the reading order")
-- A cache file that was cut short is read again from the book.
local whole = read(cache .. "/.timing.v2.bin")
write(cache .. "/.timing.v2.bin", whole:sub(1, #whole / 2))
same(Overlay:new{}:loadFromEpub(book, plugin_dir) or {}, WANT, "after a cache cut short")
T.eq(#(read(cache .. "/.timing.v2.bin") or ""), #whole, "and it is written again")
-- Another EPUB under the same name: new recording, new timing.
files = Book.files()
files["OEBPS/audio/part[1].mp4"] = "another recording, longer than the old one"
files["OEBPS/smil/a.smil"] = files["OEBPS/smil/a.smil"]:gsub("1%.02h", "2h")
Book.zip(book, files)
write(cache .. "/left.mp3", "extracted from the old EPUB")
T.check(not parser:hasTimingCache(book, plugin_dir), "a changed EPUB: the old timing cache no longer counts")
parser = Overlay:new{}
timing = parser:loadFromEpub(book, plugin_dir) or {}
T.eq(read(recording), nil, "a changed EPUB: the old recording is gone")
T.check(parser:copyPart(recording), "a changed EPUB: its recording is copied")
T.eq(timing[4] and timing[4].end_time, 7200, "a changed EPUB: the new timing")
T.eq(read(recording), "another recording, longer than the old one", "a changed EPUB: the new recording")
T.eq(read(cache .. "/left.mp3"), nil, "a changed EPUB: nothing of the old one stays")

-- 4. Deleting old caches ---------------------------------------------------------
-- Real folders and the real rm. Three books: one still there, one deleted, one not opened for a year.
local place = mkdir(home .. "/it's another plugin")
local books = mkdir(home .. "/books/sub")
write(plugin_dir .. "/main.lua", "x"); write(place .. "/notes.txt", "x")
mkdir(place .. "/cache/other"); write(place .. "/cache/other/file", "x")
write(books .. "/kept.epub", "x"); write(books .. "/old.epub", "x"); write(books .. "/gone's.epub", "x")
local caches = {}
for _, name in ipairs{ "kept.epub", "old.epub", "gone's.epub" } do
    local path = books .. "/../../books/sub/" .. name -- ".." in the book's own path
    caches[name] = Overlay:_ensureCacheDir(place, path)
    T.check(caches[name]:match("^(.*)/%x+$") == place .. "/cache/overlays", name .. ": its cache is right under the cache folder")
    mkdir(caches[name] .. "/OEBPS"); write(caches[name] .. "/OEBPS/a.mp3", ("x"):rep(1000))
end
os.remove(books .. "/gone's.epub")
T.run("touch -t 202001010000 " .. T.quote(caches["old.epub"] .. "/.epub_fingerprint"))
local function outside() return (tree(home):gsub("[^\n]*another plugin/cache/overlays/[^\n]*\n", "")) end
before = outside()
T.eq(#Overlay.cleanupCaches(place, { min_free_mb = 0, dry_run = true }).deleted, 2, "a dry run names two caches")
T.check(read(caches["old.epub"] .. "/OEBPS/a.mp3"), "a dry run deletes nothing")
local done = Overlay.cleanupCaches(place, { min_free_mb = 0 })
T.eq(#done.deleted, 2, "two caches deleted")
T.eq(read(caches["gone's.epub"] .. "/OEBPS/a.mp3"), nil, "the deleted book's cache is gone")
T.eq(read(caches["old.epub"] .. "/OEBPS/a.mp3"), nil, "the cache of the book not opened for a year is gone")
T.check(read(caches["kept.epub"] .. "/OEBPS/a.mp3"), "the other book's cache stays")
-- The open book's cache stays even when the book was last opened long ago.
T.run("touch -t 202001010000 " .. T.quote(caches["kept.epub"] .. "/.epub_fingerprint"))
T.eq(#Overlay.cleanupCaches(place, { min_free_mb = 0, keep_path = books .. "/../../books/sub/kept.epub" }).deleted, 0, "an old cache of the open book")
-- A full card: every cache but the open book's may go, and still nothing else.
Overlay:_ensureCacheDir(place, books .. "/old.epub")
Overlay.cleanupCaches(place, { min_free_mb = 1e12, max_total_mb = 0, keep_path = books .. "/../../books/sub/kept.epub" })
T.check(read(caches["kept.epub"] .. "/OEBPS/a.mp3"), "a full card: the open book's cache stays")
T.eq(Overlay.cacheUsage(place).books, 1, "a full card: the only one left")
Overlay.cleanupCaches(place, { min_free_mb = 1e12, max_total_mb = 0 })
T.eq(Overlay.cacheUsage(place).books, 0, "a full card, no book open: none left")
T.eq(outside(), before, "nothing outside the cache folder was deleted")

-- 5. The background loader -------------------------------------------------------
-- Stock's own child process and pipe. Only the question how much is ready differs between a computer and the
-- Kobo (stock's FIONREAD is Linux's number), so poll answers it.
local ffi = require("ffi")
require("ffi/posix_h")
util.getNonBlockingReadSize = function(fd)
    local p = ffi.new("struct pollfd[1]")
    p[0].fd, p[0].events = fd, ffi.C.POLLIN
    return ffi.C.poll(p, 1, 0) > 0 and 65536 or 0
end
local Loader = dofile(T.plugin() .. "/overlayloader.lua")
T.check(Loader.available(), "stock can run it in a child process")
local function load(p, path, ready)
    local r = { progress = {}, calls = 0 }
    r.job = Loader.start(p, path, plugin_dir, function(at, all) r.progress[#r.progress + 1] = at .. "/" .. all end,
        function(result, why) r.calls, r.result, r.err = r.calls + 1, result, why end)
    ready = ready or function() return r.calls > 0 end
    -- The child works in real time; the loader's half seconds between two looks at the pipe pass at once.
    for _ = 1, 10000 do -- at least 20 s
        if ready(r) then break end
        ffi.C.usleep(2000)
        k.ui.advance(0.5)
    end
    return r
end
T.run("rm -rf " .. T.quote(cache))
Book.zip(book, Book.files())
parser = Overlay:new{}
local r = load(parser, book)
same(r.result and r.result.timing or {}, WANT, "from the background")
T.eq(table.concat(r.progress, ","), "1/2,2/2", "from the background: progress")
T.eq(r.result and r.result.chapter_titles["one.xhtml"], "The lamp", "from the background: a chapter's title")
T.eq(r.result and table.concat(r.result.spine_hrefs, ","), "cover.xhtml,one.xhtml,chapter two.xhtml", "from the background: the reading order")
T.eq(r.result and r.result.cache_dir, cache, "from the background: the cache folder")
T.eq(parser._cache_dir, nil, "the reader's own process did not read the book")
k.ui.advance(5)
T.eq(r.calls, 1, "from the background: one answer")

r = load(Overlay:new{}, home .. "/no such book.epub")
T.check(r.calls == 1 and not r.result, "a book that is not there: no result")
T.check(tostring(r.err):find("could not find OPF", 1, true), "a book that is not there: the reason, got " .. tostring(r.err))
r = load({ loadFromEpub = function() error("two\nlines") end }, book)
T.check(not r.result and tostring(r.err):find("two lines", 1, true), "an error in the child reaches the reader, got " .. tostring(r.err))
r = load({ loadFromEpub = function() ffi.C.kill(ffi.C.getpid(), 9) end }, book)
T.check(r.calls == 1 and not r.result, "a child that is killed: no result, got " .. tostring(r.err))
-- More than a pipe holds at once (64 KB), with every byte in it.
local long = {}
for i = 1, 6000 do long[i] = { start_time = i, text = "line " .. i .. "\n\0\255" } end
r = load({ loadFromEpub = function() return long end }, book)
local intact = r.result and #r.result.timing == 6000
for i = 1, intact and 6000 or 0 do
    intact = intact and r.result.timing[i].start_time == i and r.result.timing[i].text == long[i].text
end
T.check(intact, "a long book arrives whole")

-- Cancel: the child ends, is collected, and nothing is reported.
local late = home .. "/late"
r = load({ loadFromEpub = function(_, _, _, progress)
    progress{ phase = "smil", current = 1, total = 2 }
    ffi.C.usleep(20000000) -- far longer than the test: only the cancel ends it
    write(late, "still running")
end }, book, function(state) return #state.progress > 0 end)
T.eq(table.concat(r.progress, ","), "1/2", "before the cancel: it runs")
r.job:cancel()
r.job:cancel() -- twice is once
local gone = false
k.ui.wait(function() -- real time: the loader looks once a second
    gone = gone or ffi.C.kill(r.job.pid, 0) ~= 0 -- ended and collected
    return gone
end, 10)
T.check(gone, "after a cancel the child has ended and is collected")
T.eq(r.calls, 0, "after a cancel nothing is reported")
T.eq(read(late), nil, "after a cancel the work stopped")
T.finish()
